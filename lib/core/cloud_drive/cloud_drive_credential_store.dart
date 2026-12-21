import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../config/windows_config_storage.dart';
import '../storage/data_restore_guard.dart';
import 'cloud_drive_models.dart';

class CloudDriveCredentialStoreException extends FormatException {
  const CloudDriveCredentialStoreException(super.message);
}

abstract interface class CloudDriveCredentialStore {
  Future<Map<CloudDriveProvider, CloudDriveCredential>> readAll();
  Future<void> writeAll(Map<CloudDriveProvider, CloudDriveCredential> entries);
}

/// 使用系统凭据保护通道（Windows DPAPI）加密保存网盘统一登录凭据。
class FileCloudDriveCredentialStore implements CloudDriveCredentialStore {
  static const fileName = 'cloud_drive_credentials.bin';
  static const lockFileName = 'cloud_drive_credentials.lock';
  static const _maxBytes = 512 * 1024;
  static Future<void> _writes = Future<void>.value();
  static int _sequence = 0;

  final Future<Directory> Function() _directory;
  final MethodChannel _channel;

  FileCloudDriveCredentialStore({
    Future<Directory> Function()? directory,
    MethodChannel? channel,
  }) : _directory = directory ?? WindowsConfigStorage().getStorageDirectory,
       _channel = channel ?? const MethodChannel('xiugou/webdav_secrets');

  @override
  Future<Map<CloudDriveProvider, CloudDriveCredential>> readAll() async {
    try {
      await _writes;
      final dir = await _directory();
      final file = File(p.join(dir.path, fileName));
      if (!await file.exists()) return const {};
      if (await file.length() > _maxBytes) {
        throw const FormatException('oversized');
      }
      final lock = await File(
        p.join(dir.path, lockFileName),
      ).open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        if (!await file.exists()) return const {};
        if (await file.length() > _maxBytes) {
          throw const FormatException('oversized');
        }
        final encrypted = await file.readAsBytes();
        final clear = await _channel.invokeMethod<Uint8List>(
          'unprotect',
          encrypted,
        );
        if (clear == null || clear.isEmpty || clear.length > _maxBytes) {
          throw const FormatException('empty');
        }
        final Object? decoded = jsonDecode(utf8.decode(clear));
        if (decoded is! Map ||
            decoded['version'] != 1 ||
            decoded['accounts'] is! List) {
          throw const FormatException('invalid-schema');
        }
        final result = <CloudDriveProvider, CloudDriveCredential>{};
        for (final raw in decoded['accounts'] as List) {
          final item = CloudDriveCredential.fromJson(raw);
          if (item != null && item.isConfigured) {
            result[item.provider] = item;
          }
        }
        return Map.unmodifiable(result);
      } finally {
        await lock.close();
      }
    } catch (_) {
      throw const CloudDriveCredentialStoreException(
        '已保存的网盘登录凭据无法读取，请重新登录后保存',
      );
    }
  }

  @override
  Future<void> writeAll(Map<CloudDriveProvider, CloudDriveCredential> entries) {
    final operation = _writes.then((_) async {
      if (dataRestorePendingRestart) {
        throw const DataRestorePendingRestartException();
      }
      final dir = await _directory();
      await dir.create(recursive: true);
      final lock = await File(
        p.join(dir.path, lockFileName),
      ).open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        if (dataRestorePendingRestart) {
          throw const DataRestorePendingRestartException();
        }
        final target = File(p.join(dir.path, fileName));
        final configured = entries.values
            .where((entry) => entry.isConfigured)
            .map((entry) => entry.toJson())
            .toList(growable: false);
        if (configured.isEmpty) {
          if (await target.exists()) await target.delete();
          return;
        }
        final clear = Uint8List.fromList(
          utf8.encode(
            jsonEncode({'version': 1, 'accounts': configured}),
          ),
        );
        final Uint8List? encrypted;
        try {
          if (clear.length > _maxBytes) {
            throw const CloudDriveCredentialStoreException(
              '网盘凭据体积过大，请精简 Cookie 内容',
            );
          }
          encrypted = await _channel.invokeMethod<Uint8List>('protect', clear);
        } finally {
          clear.fillRange(0, clear.length, 0);
        }
        if (encrypted == null ||
            encrypted.isEmpty ||
            encrypted.length > _maxBytes) {
          throw const CloudDriveCredentialStoreException('系统未能安全保存网盘登录凭据');
        }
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
    _writes = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return operation.onError((Object error, StackTrace stack) {
      if (error is DataRestorePendingRestartException) throw error;
      if (error is CloudDriveCredentialStoreException) throw error;
      throw const CloudDriveCredentialStoreException(
        '网盘登录凭据未保存，请检查数据目录权限或重试',
      );
    });
  }
}
