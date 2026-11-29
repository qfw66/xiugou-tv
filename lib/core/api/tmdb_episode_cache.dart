import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../settings/models/tmdb_preferences.dart';

typedef TmdbSeriesIdentity = ({int id, List<int> seasonNumbers});
typedef CachedTmdbEpisode = ({String name, String? stillPath});

/// Disposable TMDB episode data. The caller supplies a dedicated cache folder.
class TmdbEpisodeCache {
  TmdbEpisodeCache({required Future<Directory> Function() directory})
    : _directory = directory;

  static const _version = 1;
  static const _metadataTtl = Duration(days: 7);
  static const _temporaryTtl = Duration(hours: 1);
  static const _quotaRefresh = Duration(minutes: 10);
  static const _entryHeadroom = 32;
  static const _maxSeriesBytes = 8 * 1024;
  static const _maxSeasons = 512;
  static const _maxEpisodes = 1024;
  static const _maxNumber = 0x7fffffff;
  static const _maxNameLength = 512;
  static const _maxPathLength = 192;
  static int _nextTemp = 0;

  final Future<Directory> Function() _directory;
  final _quotas = <_CacheKind, _Quota>{};
  Future<void> _writes = Future<void>.value();

  Future<TmdbSeriesIdentity?> readSeries(String identity) async {
    final data = await _readMetadata(
      'series-${_hash(identity)}',
      maxBytes: _maxSeriesBytes,
    );
    if (data == null) return null;
    final id = _number(data['id']);
    final seasons = _seasonNumbers(data['seasonNumbers']);
    if (id == null || seasons == null) return null;
    return (id: id, seasonNumbers: seasons);
  }

  Future<void> writeSeries(String identity, TmdbSeriesIdentity series) async {
    final seasons = _seasonNumbers(series.seasonNumbers);
    if (_number(series.id) == null || seasons == null) return;
    await _writeMetadata('series-${_hash(identity)}', {
      'id': series.id,
      'seasonNumbers': seasons,
    });
  }

  Future<Map<int, CachedTmdbEpisode>?> readSeason(
    int tmdbId,
    int seasonNumber,
  ) async {
    if (!_validSeason(tmdbId, seasonNumber)) return null;
    final data = await _readMetadata('season-$tmdbId-$seasonNumber');
    if (data == null ||
        _number(data['id']) != tmdbId ||
        _number(data['seasonNumber'], allowZero: true) != seasonNumber) {
      return null;
    }
    final rows = data['episodes'];
    if (rows is! List<Object?> || rows.isEmpty || rows.length > _maxEpisodes) {
      return null;
    }
    final episodes = <int, CachedTmdbEpisode>{};
    var hasContent = false;
    for (final row in rows) {
      if (row is! Map<String, Object?>) return null;
      final number = _number(row['number']);
      final name = row['name'];
      final rawPath = row['stillPath'];
      final stillPath = _stillPath(rawPath);
      if (number == null ||
          episodes.containsKey(number) ||
          name is! String ||
          name.length > _maxNameLength ||
          (rawPath != null && stillPath == null)) {
        return null;
      }
      episodes[number] = (name: name, stillPath: stillPath);
      if (stillPath != null || name.trim().isNotEmpty) hasContent = true;
    }
    return hasContent
        ? Map<int, CachedTmdbEpisode>.unmodifiable(episodes)
        : null;
  }

  Future<void> writeSeason(
    int tmdbId,
    int seasonNumber,
    Map<int, CachedTmdbEpisode> episodes,
  ) async {
    if (!_validSeason(tmdbId, seasonNumber) ||
        episodes.isEmpty ||
        episodes.length > _maxEpisodes) {
      return;
    }
    final rows = <Map<String, Object?>>[];
    var hasContent = false;
    for (final entry in episodes.entries) {
      final episode = entry.value;
      final stillPath = _stillPath(episode.stillPath);
      if (_number(entry.key) == null ||
          episode.name.length > _maxNameLength ||
          (episode.stillPath != null && stillPath == null)) {
        return;
      }
      if (stillPath != null || episode.name.trim().isNotEmpty)
        hasContent = true;
      rows.add({
        'number': entry.key,
        'name': episode.name,
        'stillPath': stillPath,
      });
    }
    // Blank rows still carry official episode numbers in a usable season.
    if (!hasContent) return;
    await _writeMetadata('season-$tmdbId-$seasonNumber', {
      'id': tmdbId,
      'seasonNumber': seasonNumber,
      'episodes': rows,
    });
  }

  Future<Uint8List?> readStill(String stillPath) async {
    final path = _stillPath(stillPath);
    if (path == null) return null;
    return _read(_CacheKind.still, _hash(path));
  }

  /// Stores encoded bytes after the image provider has verified decoding.
  Future<void> writeStill(String stillPath, Uint8List bytes) async {
    final path = _stillPath(stillPath);
    if (path == null) return;
    await _write(_CacheKind.still, _hash(path), bytes);
  }

  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  static int? _number(Object? value, {bool allowZero = false}) =>
      value is int && value >= (allowZero ? 0 : 1) && value <= _maxNumber
      ? value
      : null;

  static bool _validSeason(int id, int season) =>
      _number(id) != null && _number(season, allowZero: true) != null;

  static List<int>? _seasonNumbers(Object? values) {
    if (values is! List<Object?> || values.length > _maxSeasons) return null;
    final seasons = <int>{};
    for (final value in values) {
      final number = _number(value, allowZero: true);
      if (number == null || !seasons.add(number)) return null;
    }
    return List<int>.unmodifiable(seasons);
  }

  static String? _stillPath(Object? path) =>
      path is String && path.length <= _maxPathLength
      ? TmdbImageEndpoint.filePath(path)
      : null;

  static bool _expired(DateTime modified, DateTime now) =>
      now.difference(modified) >= _metadataTtl;

  Future<Map<String, Object?>?> _readMetadata(
    String key, {
    int? maxBytes,
  }) async {
    final bytes = await _read(_CacheKind.metadata, key, maxBytes: maxBytes);
    if (bytes == null) return null;
    try {
      final data = jsonDecode(utf8.decode(bytes));
      if (data is! Map<String, Object?> || _number(data['v']) != _version) {
        return null;
      }
      return data;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeMetadata(String key, Map<String, Object?> fields) =>
      _write(
        _CacheKind.metadata,
        key,
        utf8.encode(jsonEncode({'v': _version, ...fields})),
      );

  Future<Uint8List?> _read(_CacheKind kind, String key, {int? maxBytes}) async {
    try {
      final root = await _directory();
      final file = File(p.join(root.path, kind.folder, '$key${kind.suffix}'));
      if (kind == _CacheKind.metadata) {
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file ||
            _expired(stat.modified, DateTime.now())) {
          return null;
        }
      }
      final handle = await file.open();
      try {
        final length = await handle.length();
        if (length <= 0 || length > (maxBytes ?? kind.fileBytes)) return null;
        final bytes = await handle.read(length);
        return bytes.length == length ? bytes : null;
      } finally {
        await handle.close();
      }
    } catch (_) {
      return null;
    }
  }

  Future<void> _write(_CacheKind kind, String key, List<int> bytes) {
    if (bytes.isEmpty || bytes.length > kind.fileBytes) {
      return Future<void>.value();
    }
    return _writes = _writes.then<void>((_) async {
      File? temporary;
      try {
        final root = await _directory();
        final directory = Directory(p.join(root.path, kind.folder));
        await directory.create(recursive: true);
        if (!await _reserve(directory, kind, bytes.length)) return;
        final stamp = DateTime.now().microsecondsSinceEpoch;
        final name = '.write-$pid-$stamp-${_nextTemp++}.tmp';
        temporary = File(p.join(directory.path, name));
        await temporary.writeAsBytes(bytes, flush: true);
        await temporary.rename(p.join(directory.path, '$key${kind.suffix}'));
        temporary = null;
      } catch (_) {
        // The cache is optional; failed writes must not affect the caller.
      } finally {
        if (temporary != null) await _delete(temporary);
      }
    });
  }

  Future<bool> _reserve(Directory directory, _CacheKind kind, int bytes) async {
    final now = DateTime.now();
    var quota = _quotas[kind];
    if (quota == null ||
        quota.path != directory.path ||
        !now.isBefore(quota.until) ||
        quota.entries <= 0 ||
        quota.bytes < bytes) {
      quota = await _prune(directory, kind, now);
    }
    if (quota.entries <= 0 || quota.bytes < bytes) return false;
    // Count replacements as new entries until the next scan. This is cheaper
    // than a stat on every write and conservatively bounds disk growth.
    _quotas[kind] = (
      path: quota.path,
      until: quota.until,
      entries: quota.entries - 1,
      bytes: quota.bytes - bytes,
    );
    return true;
  }

  Future<_Quota> _prune(
    Directory directory,
    _CacheKind kind,
    DateTime now,
  ) async {
    final candidates = <({File file, FileStat stat})>[];
    var entries = 0;
    var bytes = 0;
    await for (final file in directory.list(followLinks: false)) {
      if (file is! File) continue;
      final name = p.basename(file.path);
      final temporary = name.startsWith('.write-') && name.endsWith('.tmp');
      if (!temporary && !name.endsWith(kind.suffix)) continue;
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) continue;
      final discard = temporary
          ? now.difference(stat.modified) >= _temporaryTtl
          : stat.size <= 0 ||
                stat.size > kind.fileBytes ||
                (kind == _CacheKind.metadata && _expired(stat.modified, now));
      if (discard && await _delete(file)) continue;
      entries++;
      bytes += stat.size;
      if (!temporary) candidates.add((file: file, stat: stat));
    }
    final entryTarget = kind.maxEntries - _entryHeadroom;
    final byteTarget = kind.maxBytes - 4 * kind.fileBytes;
    if (entries > entryTarget || bytes > byteTarget) {
      candidates.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
      for (final candidate in candidates) {
        if (entries <= entryTarget && bytes <= byteTarget) break;
        if (await _delete(candidate.file)) {
          entries--;
          bytes -= candidate.stat.size;
        }
      }
    }
    return (
      path: directory.path,
      until: now.add(_quotaRefresh),
      entries: kind.maxEntries - entries,
      bytes: kind.maxBytes - bytes,
    );
  }

  static Future<bool> _delete(File file) async {
    try {
      await file.delete();
      return true;
    } catch (_) {
      return false;
    }
  }
}

typedef _Quota = ({String path, DateTime until, int entries, int bytes});

enum _CacheKind {
  metadata('metadata', '.json', 128 * 1024, 8 * 1024 * 1024, 128),
  still('stills', '.bin', 4 * 1024 * 1024, 120 * 1024 * 1024, 384);

  const _CacheKind(
    this.folder,
    this.suffix,
    this.fileBytes,
    this.maxBytes,
    this.maxEntries,
  );

  final String folder;
  final String suffix;
  final int fileBytes;
  final int maxBytes;
  final int maxEntries;
}
