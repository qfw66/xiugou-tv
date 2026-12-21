import 'dart:async';

import 'package:media_kit/media_kit.dart';

/// Serializes operations on one native decoder playing converted SegmentBase.
class DashMpv {
  DashMpv({
    required this.read,
    required this.command,
    this.timeout = const Duration(seconds: 4),
  });

  factory DashMpv.forPlayer(NativePlayer player) =>
      DashMpv(read: player.getProperty, command: player.command);

  final Future<String> Function(String) read;
  final Future<void> Function(List<String>) command;
  final Duration timeout;
  static const _options = 'demuxer-lavf-o';
  static const _flags = 'fflags=+noparse+nofillin';
  bool _ownsFlags = false;
  Future<void> _tail = Future.value();
  Future<void>? _pending;
  String? _openingPath;
  Stopwatch? _lastSeek;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  // A timeout only ends the caller's wait. Keep the actual command as a
  // barrier until its reply, even if mpv still reports the previous idle state.
  Future<void> _dispatch(Future<void> Function() send, {bool seek = false}) {
    final operation = Future<void>.sync(send);
    final barrier = operation.then<void>((_) {}, onError: (Object _) {});
    _pending = barrier;
    barrier.then((_) {
      if (!identical(_pending, barrier)) return;
      _pending = null;
      if (seek) _lastSeek = Stopwatch()..start();
    });
    return operation.timeout(timeout);
  }

  /// Keep the user's other demuxer options, including quoted protocol lists.
  Future<void> configure(bool enabled) => _serialize(() async {
    await _pending?.timeout(timeout);
    if (enabled == _ownsFlags) return;
    final options = (await read(_options).timeout(timeout)).split(',');
    if (enabled) {
      if (options.any((s) => s.startsWith('fflags='))) return;
      await _dispatch(() => command(['change-list', _options, 'append', _flags]));
      _ownsFlags = true;
    } else {
      if (options.contains(_flags)) {
        await _dispatch(() => command(['change-list', _options, 'remove', 'fflags']));
      }
      _ownsFlags = false;
    }
  });

  Future<void> open(String path, Future<void> Function() load) =>
      _serialize(() async {
        await _pending?.timeout(timeout);
        _openingPath = path;
        try {
          await _dispatch(load);
        } catch (_) {
          _openingPath = null;
          rethrow;
        }
      });

  Future<bool> seek(
    Future<void> Function() send, {
    required bool Function() current,
  }) => _serialize(() async {
    if (!current()) return false;
    await _waitForIdle(current);
    if (!current()) return false;
    await _dispatch(send, seek: true);
    return true;
  });

  Future<void> _waitForIdle(bool Function() current, {bool retiring = false}) async {
    final watch = Stopwatch()..start();
    Duration remaining() {
      final left = timeout - watch.elapsed;
      if (left <= Duration.zero) {
        throw TimeoutException('DASH seek did not settle', timeout);
      }
      return left;
    }
    Future<String> property(String name) {
      final budget = remaining();
      return read(name).timeout(budget);
    }

    await _pending?.timeout(remaining());
    while (current()) {
      final path = _openingPath;
      if (retiring && watch.elapsedMilliseconds >= 100 &&
          (await property('path')).isEmpty && await property('idle-active') == 'yes') {
        _openingPath = null;
        return;
      }
      // A queued seek can be acknowledged before seeking becomes observable.
      if ((_lastSeek?.elapsedMilliseconds ?? 100) >= 100 &&
          (path == null || (await property('path') == path &&
              double.tryParse(await property('time-pos'))?.isFinite == true)) &&
          await property('seeking') == 'no' && current() &&
          !(await property('demuxer-cache-state')).contains('"debug-seeking"')) {
        if (current()) _openingPath = null;
        return;
      }
      final left = remaining();
      const step = Duration(milliseconds: 25);
      await Future<void>.delayed(left < step ? left : step);
    }
  }

  Future<void> drain() => _serialize(() => _waitForIdle(() => true, retiring: true));

  /// After a bounded grace period the owner must still close this decoder.
  /// A stop superseded by another session can be cancelled until dispatch.
  Future<void> release(Future<void> Function() close, {bool Function()? current}) =>
      _serialize(() async {
        bool active() => current?.call() ?? true;
        if (!active()) return;
        try {
          await _waitForIdle(active, retiring: true);
        } catch (_) {
          // A busy or unreadable decoder still owns resources.
        }
        if (!active()) return;
        _openingPath = null;
        _lastSeek = null;
        await _dispatch(close);
      });
}
