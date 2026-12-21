import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../config/models/history_record.dart';

/// A disposable thumbnail cache alongside the active portable data files.
class WatchSnapshotStore {
  WatchSnapshotStore(String dataDirectory, {this.maxEntries = 150, this.sendThumbnail})
    : _directory = Directory(p.join(dataDirectory, 'watch_snapshots')) {
    RangeError.checkValueInInterval(maxEntries, 1, 150, 'maxEntries');
  }

  static const _maxEdge = 400;
  static const _maxEncodedBytes = 512 * 1024;
  static final _ownedFile = RegExp(r'^([a-f0-9]{64})\.\d+\.\d+\.\d+\.png$');
  static final _stagedFrame = RegExp(r'^\.frame\.\d+\.\d+\.\d+\.jpg$');
  final Directory _directory;
  final int maxEntries;
  /// Detached decoders stage frames locally. The main process owns the cache
  /// and publishes revisions to mounted cards.
  final Future<bool> Function(String key, String encoded)? sendThumbnail;
  final _files = <String, String>{};
  int _nextVersion = 0;
  final _revision = ValueNotifier(0);
  Future<void>? _loading;
  Future<void> _writes = Future.value();
  bool _disposed = false;

  ValueListenable<int> get revision => _revision;

  /// Server timestamps and progress change with every sync. Only an account
  /// and its exact movie/episode ID identify an Emby frame.
  static String embyKeyFor(String account, String item) => sha256
      .convert(utf8.encode(jsonEncode(['emby', account, item])))
      .toString();

  /// History IDs alone are not unique across sites and can be reused after a
  /// record is replaced. Progress changes do not change this identity.
  static String keyFor(String? configIdentity, HistoryRecord record) {
    final siteKey = record.siteKey?.trim() ?? '';
    if (record.isEmby && siteKey.startsWith('emby:')) {
      return embyKeyFor(siteKey.substring(5), record.vodId);
    }
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              configIdentity,
              if (siteKey.isNotEmpty)
                ['key', siteKey]
              else
                ['name', record.siteName?.trim()],
              record.id,
              record.vodId,
              record.episodeName,
              record.timestamp,
            ]),
          ),
        )
        .toString();
  }

  /// Synchronous lookup of the asynchronously populated index, not a disk read.
  File? fileFor(String? configIdentity, HistoryRecord record) =>
      fileForKey(keyFor(configIdentity, record));

  File? fileForKey(String key) {
    final name = _files[key];
    return !_disposed && name != null ? _file(name) : null;
  }

  Future<void> load() => _loading ??= _loadIndex();

  Future<void> _loadIndex() async {
    try {
      if (_disposed || !await _directory.exists()) return;
      final entries = <({String key, String name, DateTime modified})>[];
      await for (final entity in _directory.list(followLinks: false)) {
        if (_disposed) return;
        final name = p.basename(entity.path);
        if (entity is File && _stagedFrame.hasMatch(name)) {
          // A forced process exit may have interrupted the finally below.
          // Do not remove another running instance's fresh capture.
          final stat = await entity.stat();
          if (stat.type == FileSystemEntityType.file &&
              DateTime.now().difference(stat.modified) > const Duration(minutes: 5)) {
            await _delete(entity);
          }
          continue;
        }
        final match = _ownedFile.firstMatch(name);
        if (entity is! File || match == null) continue;
        final stat = await entity.stat();
        if (stat.type == FileSystemEntityType.file &&
            stat.size > 0 &&
            stat.size <= _maxEncodedBytes) {
          entries.add((key: match[1]!, name: name, modified: stat.modified));
        }
      }
      if (_disposed) return;
      entries.sort((a, b) {
        final byTime = a.modified.compareTo(b.modified);
        return byTime == 0 ? a.name.compareTo(b.name) : byTime;
      });
      for (final entry in entries) {
        if (_disposed) return;
        final previous = _files.remove(entry.key);
        _files[entry.key] = entry.name;
        if (previous != null) await _delete(_file(previous));
      }
      await _evict();
      if (!_disposed && _files.isNotEmpty) _revision.value++;
    } on FileSystemException {
      // An inaccessible cache is equivalent to a missing thumbnail.
    }
  }

  /// Stages mpv's native JPEG inside the disposable cache. It never enters
  /// the index: only a validated, downscaled PNG can become a history image.
  Future<Uint8List?> readVideoFrame(Future<bool> Function(String) write, {
    required bool Function() isCurrent,
  }) async {
    bool current() => !_disposed && isCurrent();
    if (!current()) return null;
    final version = '${DateTime.now().microsecondsSinceEpoch}.$pid.${_nextVersion++}';
    final file = _file('.frame.$version.jpg');
    try {
      await _directory.create(recursive: true);
      if (!current() || !await write(file.absolute.path) || !current()) return null;
      // mpv reports a failed command through its log, not the command Future.
      final size = await file.length();
      if (size <= 0 || size > 32 * 1024 * 1024 || !current()) return null;
      return await file.readAsBytes();
    } on FileSystemException {
      return null;
    } finally {
      await _delete(file);
    }
  }

  /// Saves an immutable image for the latest exit, keeping the old image until
  /// the replacement is valid. A new path also invalidates Flutter's file key.
  Future<bool> save(
    String? configIdentity,
    HistoryRecord record,
    Uint8List screenshot, {
    required bool Function() isCurrent,
  }) => saveForKey(keyFor(configIdentity, record), screenshot, isCurrent: isCurrent);

  /// The caller derives [key] from its own session. Only thumbnail bytes cross
  /// the window boundary, with a second decode and validation on receipt.
  Future<bool> receiveThumbnail(String key, Object? encoded, {
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent() || encoded is! String || encoded.isEmpty ||
        encoded.length > ((_maxEncodedBytes + 2) ~/ 3) * 4) return false;
    try {
      final bytes = base64Decode(encoded);
      if (bytes.length > _maxEncodedBytes) return false;
      return await saveForKey(key, bytes, isCurrent: isCurrent);
    } on FormatException {
      return false;
    }
  }

  Future<bool> saveForKey(String key, Uint8List screenshot, {
    required bool Function() isCurrent,
  }) {
    if (sendThumbnail == null && !RegExp(r'^[a-f0-9]{64}$').hasMatch(key)) {
      return Future.value(false);
    }
    final result = _writes.then((_) => _save(key, screenshot, isCurrent));
    _writes = result.then<void>((_) {});
    return result;
  }

  Future<bool> _save(
    String key,
    Uint8List screenshot,
    bool Function() isCurrent,
  ) async {
    bool current() => !_disposed && isCurrent();
    File? temporary;
    try {
      if (!current()) return false;
      await load();
      if (!current()) return false;
      final bytes = await _thumbnail(screenshot);
      if (bytes == null ||
          bytes.lengthInBytes > _maxEncodedBytes ||
          !current()) {
        return false;
      }
      final send = sendThumbnail;
      if (send != null) return await send(key, base64Encode(bytes));
      await _directory.create(recursive: true);
      if (!current()) return false;
      final version = '${DateTime.now().microsecondsSinceEpoch}.$pid.${_nextVersion++}';
      final name = '$key.$version.png';
      final dest = _file(name);
      temporary = _file('.$name.tmp');
      await temporary.writeAsBytes(bytes);
      if (!current()) return false;
      await temporary.rename(dest.path);
      temporary = null;
      if (!current()) {
        await _delete(dest);
        return false;
      }
      final previous = _files.remove(key);
      _files[key] = name;
      await _evict();
      if (!_disposed) _revision.value++;
      await _delete(_file(previous ?? '$key.png'));
      return true;
    } on Exception {
      return false;
    } finally {
      if (temporary != null) await _delete(temporary);
    }
  }

  static Future<Uint8List?> _thumbnail(Uint8List screenshot) async {
    if (screenshot.isEmpty) return null;
    final buffer = await ui.ImmutableBuffer.fromUint8List(screenshot);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      codec = await descriptor.instantiateCodec(
        targetWidth: width >= height && width > _maxEdge ? _maxEdge : null,
        targetHeight: height > width && height > _maxEdge ? _maxEdge : null,
      );
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  Future<void> _evict() async {
    while (!_disposed && _files.length > maxEntries) {
      final oldest = _files.remove(_files.keys.first)!;
      await _delete(_file(oldest));
    }
  }

  File _file(String name) => File(p.join(_directory.path, name));

  static Future<void> _delete(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // An open or already removed cache file cannot block playback.
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _revision.dispose();
  }
}
