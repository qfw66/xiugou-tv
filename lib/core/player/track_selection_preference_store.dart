import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../storage/data_restore_guard.dart';
import '../config/windows_config_storage.dart';
import 'models/track_info.dart';
import 'track_selection_preference.dart';

abstract interface class TrackSelectionPreferenceStore {
  Future<TrackSelectionPreferences?> read(String key);

  Future<void> write(String key, TrackType type, TrackSelectionIntent? intent);

  Future<void> flush();
}

class FileTrackSelectionPreferenceStore
    implements TrackSelectionPreferenceStore {
  FileTrackSelectionPreferenceStore({Future<Directory> Function()? directory})
    : _directory = directory ?? WindowsConfigStorage().getStorageDirectory;

  static const String fileName = 'track_selection_preferences.json';
  static const int schemaVersion = 1;
  static const int maxEntries = 1000;

  final Future<Directory> Function() _directory;
  Future<void> _writeChain = Future<void>.value();
  int _temporarySequence = 0;

  Future<File> _file() async =>
      File(p.join((await _directory()).path, fileName));

  Future<Map<String, TrackSelectionPreferences>> _readAll() async {
    final file = await _file();
    if (!await file.exists()) return <String, TrackSelectionPreferences>{};
    final content = await file.readAsString();
    if (content.trim().isEmpty) return <String, TrackSelectionPreferences>{};
    return decodeEntries(jsonDecode(content));
  }

  static Map<String, TrackSelectionPreferences> decodeEntries(Object? decoded) {
    if (decoded is! Map ||
        decoded['version'] != schemaVersion ||
        decoded['entries'] is! Map) {
      throw const FormatException('轨道偏好文件版本或结构无效');
    }
    final entries = decoded['entries'] as Map;
    if (entries.length > maxEntries) throw const FormatException('轨道偏好条目过多');
    final result = <String, TrackSelectionPreferences>{};
    for (final entry in entries.entries) {
      if (entry.key is! String || (entry.key as String).isEmpty) {
        throw const FormatException('轨道偏好键无效');
      }
      result[entry.key as String] = TrackSelectionPreferences.fromJson(
        entry.value,
      );
    }
    return result;
  }

  @override
  Future<TrackSelectionPreferences?> read(String key) async {
    await _writeChain;
    final value = (await _readAll())[key];
    return value;
  }

  @override
  Future<void> write(String key, TrackType type, TrackSelectionIntent? intent) {
    if (key.isEmpty) return Future<void>.value();
    final operation = _writeChain.catchError((Object _) {}).then((_) async {
      if (dataRestorePendingRestart) {
        throw const DataRestorePendingRestartException();
      }
      final entries = await _readAll();
      final next = (entries[key] ?? const TrackSelectionPreferences())
          .withIntent(type, intent);
      if (next.audio == null && next.subtitle == null && next.video == null) {
        entries.remove(key);
      } else {
        entries.remove(key);
        entries[key] = next;
      }
      while (entries.length > maxEntries) {
        entries.remove(entries.keys.first);
      }
      final file = await _file();
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp-$pid-${++_temporarySequence}');
      try {
        await temporary.writeAsString(
          jsonEncode({
            'version': schemaVersion,
            'entries': {
              for (final entry in entries.entries)
                entry.key: entry.value.toJson(),
            },
          }),
          flush: true,
        );
        await temporary.rename(file.path);
      } finally {
        try {
          if (await temporary.exists()) await temporary.delete();
        } on FileSystemException {
          // Keep the previous file if atomic replacement fails.
        }
      }
    });
    _writeChain = operation;
    return operation;
  }

  @override
  Future<void> flush() => _writeChain;
}

class MemoryTrackSelectionPreferenceStore
    implements TrackSelectionPreferenceStore {
  final Map<String, TrackSelectionPreferences> _entries = {};

  @override
  Future<TrackSelectionPreferences?> read(String key) async => _entries[key];

  @override
  Future<void> write(
    String key,
    TrackType type,
    TrackSelectionIntent? intent,
  ) async {
    if (key.isEmpty) return;
    final next = (_entries[key] ?? const TrackSelectionPreferences())
        .withIntent(type, intent);
    if (next.audio == null && next.subtitle == null && next.video == null) {
      _entries.remove(key);
    } else {
      _entries[key] = next;
    }
  }

  @override
  Future<void> flush() async {}
}
