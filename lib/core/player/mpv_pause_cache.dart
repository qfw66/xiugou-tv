import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:media_kit/media_kit.dart' show NativePlayer;

import 'models/player_settings.dart';

enum _Phase { waiting, preparing, reading, enabling, active, closed }

/// A file-local fallback when mpv requested disk caching but opened no file.
/// The demuxer owns the temporary file, buffered packets and their lifetime.
final class MpvPauseCache {
  MpvPauseCache(this._native, {Future<int> Function(String) freeBytes = _freeBytes})
      : _free = freeBytes;

  static const _gib = 1 << 30;
  static const _reserve = 4 * _gib;
  static const _limit = 6 * _gib;
  static const _margin = 128 << 20;
  static const _memoryLimit = 512 << 20;
  final NativePlayer _native;
  final Future<int> Function(String) _free;
  _Phase _phase = _Phase.waiting;
  bool get closed => _phase == _Phase.closed;
  late final String _directory;
  int _memoryAtSwitch = 0;
  int _checkAt = _margin;
  int _stopAt = 0;
  int _missing = 0;
  bool _checking = false;

  static bool matchesSource(String url, String? line) {
    if (line == null || !line.contains('夸父原')) return false;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.isScheme('http') || uri.host != '127.0.0.1' ||
        !uri.hasPort || uri.port < 1 || uri.port > 65535 ||
        uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      return false;
    }
    try {
      final parts = uri.pathSegments;
      return parts.length == 2 && parts.first == 'proxy' &&
          RegExp(r'^[^/\\\x00-\x1f]+\.mkv$', caseSensitive: false).hasMatch(parts.last);
    } on FormatException {
      return false;
    }
  }

  static bool eligible(int seconds, int? size, Duration duration) =>
      seconds > PlayerSettings.defaults.cacheSecs && seconds <= PlayerSettings.maxCacheSecs &&
      size != null && size >= 16 * _gib && duration.inSeconds >= 1 &&
      size / duration.inMilliseconds * 1000 * seconds > _memoryLimit;

  // The file is append-only. Leave headroom for writes between samples.
  static int writeLimit(int available) =>
      (available - _reserve - _margin).clamp(0, _limit - _margin);

  void update(Map<String, dynamic>? state, {required int seconds,
      required int? size, required Duration duration}) {
    if (closed) return;
    final memory = state?['fw-bytes'];
    if (state == null || memory is! int || memory < 0 || !eligible(seconds, size, duration)) {
      return close();
    }
    final disk = state['file-cache-bytes'];
    switch (_phase) {
      case _Phase.waiting:
        if (disk != null || state['idle'] != false) return close();
        _phase = _Phase.preparing;
        unawaited(_prepare(memory));
      case _Phase.preparing:
        if (disk != null || state['idle'] != false) close();
      case _Phase.reading:
        // Adjacent off/on writes can coalesce. Wait for a new demuxer read.
        if (disk != null || state['idle'] != false || ++_missing > 40) return close();
        if (memory <= _memoryAtSwitch) return;
        _missing = 0;
        _phase = _Phase.enabling;
        unawaited(_enable());
      case _Phase.active:
        if (disk is! int || disk < 0) {
          if (++_missing >= 8) close();
          return;
        }
        _missing = 0;
        if (disk >= _stopAt) return close();
        if (!_checking && disk >= _checkAt) {
          _checking = true;
          unawaited(_checkSpace(disk));
        }
      case _Phase.enabling:
      case _Phase.closed:
        return;
    }
  }

  Future<String> _get(String name) => _native.getProperty(name, waitForInitialization: false);

  // Keep only the directory file-local. On unload mpv restores file-local
  // options *after* the engine has set the next session's live/VOD policy.
  Future<void> _set(String name, String value) => _native.setProperty(
      name == 'demuxer-cache-dir' ? 'file-local-options/$name' : name,
      value, waitForInitialization: false);

  Future<void> _prepare(int memory) async {
    try {
      _directory = Directory.systemTemp.path;
      _stopAt = writeLimit(await _free(_directory));
      if (closed || _stopAt < _memoryLimit || await _get('pause') != 'yes' ||
          closed || await _get('demuxer-cache-dir') != '' ||
          closed || await _get('cache-on-disk') != 'yes' || closed) {
        return close();
      }
      _memoryAtSwitch = memory;
      _phase = _Phase.reading;
      await _set('cache-on-disk', 'no');
      if (!closed && await _get('cache-on-disk') != 'no') close();
    } catch (_) {
      close();
    }
  }

  Future<void> _enable() async {
    try {
      if (await _get('pause') != 'yes' || closed) return close();
      await _set('demuxer-cache-dir', _directory);
      if (closed || await _get('demuxer-cache-dir') != _directory || closed) {
        return close();
      }
      await _set('cache-on-disk', 'yes');
      if (closed || await _get('cache-on-disk') != 'yes' || closed) return close();
      _phase = _Phase.active;
    } catch (_) {
      close();
    }
  }

  Future<void> _checkSpace(int disk) async {
    try {
      final remaining = writeLimit(await _free(_directory));
      if (closed || remaining <= _margin) return close();
      _stopAt = (disk + remaining).clamp(0, _limit - _margin);
      _checkAt = disk + _margin;
    } catch (_) {
      close();
    } finally {
      _checking = false;
    }
  }

  void resume() {
    if (_phase != _Phase.active) close();
  }

  void close() {
    final previous = _phase;
    _phase = _Phase.closed;
    // With initialization disabled media_kit dispatches the native write
    // immediately. Never schedule a second write after the file has changed.
    if (previous == _Phase.reading) {
      unawaited(_set('cache-on-disk', 'yes').catchError((Object _) {}));
    } else if (previous == _Phase.enabling || previous == _Phase.active) {
      unawaited(_set('cache-on-disk', 'no').catchError((Object _) {}));
    }
  }
}

Future<int> _freeBytes(String directory) async {
  if (!Platform.isWindows || !RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(directory)) return 0;
  return Isolate.run(() => _availableBytes(directory)).timeout(const Duration(seconds: 2));
}

int _availableBytes(String directory) {
  final kernel = DynamicLibrary.open('kernel32.dll');
  final query = kernel.lookupFunction<
      Int32 Function(Pointer<Uint16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
      int Function(Pointer<Uint16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)>('GetDiskFreeSpaceExW');
  final allocate = kernel.lookupFunction<Pointer<Void> Function(Uint32, UintPtr),
      Pointer<Void> Function(int, int)>('GlobalAlloc');
  final free = kernel.lookupFunction<Pointer<Void> Function(Pointer<Void>),
      Pointer<Void> Function(Pointer<Void>)>('GlobalFree');
  final memory = allocate(0x40, 8 + (directory.length + 1) * 2);
  if (memory == nullptr) return 0;
  try {
    final path = (memory.cast<Uint64>() + 1).cast<Uint16>();
    path.asTypedList(directory.length).setAll(0, directory.codeUnits);
    final bytes = memory.cast<Uint64>();
    return query(path, bytes, nullptr, nullptr) == 0 ? 0 : bytes.value;
  } finally {
    free(memory);
  }
}
