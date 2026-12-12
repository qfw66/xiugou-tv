import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../config/windows_config_storage.dart';
import '../storage/data_restore_guard.dart';
import 'mdblist_oauth_tokens.dart';

abstract interface class MdblistOAuthCredentialStore {
  Future<MdblistOAuthTokens?> read();
  Future<void> write(MdblistOAuthTokens tokens);
  Future<void> clear();
}

abstract interface class MdblistApiKeyStore {
  Future<String?> read();
  Future<void> write(String key);
  Future<void> clear();
}

class FileMdblistOAuthCredentialStore
    extends _MdblistSecretFile<MdblistOAuthTokens>
    implements MdblistOAuthCredentialStore {
  FileMdblistOAuthCredentialStore({
    Future<Directory> Function()? directory,
    MethodChannel? channel,
  }) : super(fileName, lockFileName, directory, channel);

  static const fileName = 'mdblist_oauth_tokens.bin';
  static const lockFileName = 'mdblist_oauth_tokens.lock';

  @override
  String _encode(MdblistOAuthTokens tokens) => jsonEncode(tokens.toJson());

  @override
  MdblistOAuthTokens _decode(String text) =>
      MdblistOAuthTokens.fromJson(jsonDecode(text));
}

class FileMdblistApiKeyStore extends _MdblistSecretFile<String>
    implements MdblistApiKeyStore {
  FileMdblistApiKeyStore({
    Future<Directory> Function()? directory,
    MethodChannel? channel,
  }) : super(fileName, lockFileName, directory, channel);

  static const fileName = 'mdblist_api_key.bin';
  static const lockFileName = 'mdblist_api_key.lock';

  @override
  String _encode(String key) {
    if (key.trim().isEmpty) throw const FormatException();
    return key;
  }

  @override
  String _decode(String text) => _encode(text);
}

abstract class _MdblistSecretFile<T> {
  _MdblistSecretFile(
    this._fileName,
    this._lockFileName,
    Future<Directory> Function()? directory,
    MethodChannel? channel,
  ) : _directory = directory ?? WindowsConfigStorage().getStorageDirectory,
      _channel = channel ?? const MethodChannel('xiugou/webdav_secrets');

  static const _maxBytes = 16 * 1024;
  static Future<void> _writes = Future<void>.value();
  static int _sequence = 0;

  final String _fileName;
  final String _lockFileName;
  final Future<Directory> Function() _directory;
  final MethodChannel _channel;

  String _encode(T value);
  T _decode(String text);

  Future<T?> read() async {
    try {
      await _writes;
      final directory = await _directory();
      final file = File(p.join(directory.path, _fileName));
      if (!await file.exists()) return null;
      if (await file.length() > _maxBytes) throw const FormatException();
      final lock = await File(
        p.join(directory.path, _lockFileName),
      ).open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        if (!await file.exists()) return null;
        if (await file.length() > _maxBytes) throw const FormatException();
        final encrypted = await file.readAsBytes();
        final clear = await _channel.invokeMethod<Uint8List>(
          'unprotect',
          encrypted,
        );
        if (clear == null || clear.isEmpty || clear.length > _maxBytes) {
          throw const FormatException();
        }
        // 通道可能返回只读字节视图；只解码，不修改或复制系统返回的明文。
        return _decode(utf8.decode(clear));
      } finally {
        await lock.close();
      }
    } catch (_) {
      throw const MdblistCredentialStoreException('MDBList 授权凭据无法读取');
    }
  }

  Future<void> write(T value) => _serialize(() async {
    if (dataRestorePendingRestart) {
      throw const DataRestorePendingRestartException();
    }
    final directory = await _directory();
    await directory.create(recursive: true);
    final lock = await File(
      p.join(directory.path, _lockFileName),
    ).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      if (dataRestorePendingRestart) {
        throw const DataRestorePendingRestartException();
      }
      final clear = utf8.encode(_encode(value));
      final Uint8List? encrypted;
      try {
        if (clear.length > _maxBytes) throw const FormatException();
        encrypted = await _channel.invokeMethod<Uint8List>('protect', clear);
      } finally {
        clear.fillRange(0, clear.length, 0);
      }
      if (encrypted == null ||
          encrypted.isEmpty ||
          encrypted.length > _maxBytes) {
        throw const MdblistCredentialStoreException('系统未能安全保存 MDBList 授权凭据');
      }
      final target = File(p.join(directory.path, _fileName));
      final temporary = File('${target.path}.tmp-$pid-${++_sequence}');
      try {
        await temporary.writeAsBytes(encrypted, flush: true);
        if (dataRestorePendingRestart) {
          throw const DataRestorePendingRestartException();
        }
        await temporary.rename(target.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
    } finally {
      await lock.close();
    }
  });

  Future<void> clear() => _serialize(() async {
    if (dataRestorePendingRestart) {
      throw const DataRestorePendingRestartException();
    }
    final directory = await _directory();
    final file = File(p.join(directory.path, _fileName));
    if (!await file.exists()) return;
    final lock = await File(
      p.join(directory.path, _lockFileName),
    ).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      final exists = await file.exists();
      if (dataRestorePendingRestart) {
        throw const DataRestorePendingRestartException();
      }
      if (exists) await file.delete();
    } finally {
      await lock.close();
    }
  });

  Future<void> _serialize(Future<void> Function() operation) {
    final result = _writes.then((_) => operation());
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result.catchError((Object error) {
      if (error is DataRestorePendingRestartException ||
          error is MdblistCredentialStoreException) {
        throw error;
      }
      throw const MdblistCredentialStoreException(
        'MDBList 授权凭据未能安全保存，请检查数据目录后重试',
      );
    });
  }
}

class MdblistCredentialStoreException implements Exception {
  const MdblistCredentialStoreException(this.message);

  final String message;

  @override
  String toString() => message;
}
