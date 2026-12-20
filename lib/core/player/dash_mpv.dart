import 'dart:async';

import 'package:media_kit/media_kit.dart';

/// One per native player, including private preload and preview players.
/// Used only for the fragmented MP4 manifests we converted from SegmentBase.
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
  String? _openingPath;
  Stopwatch? _lastSeek;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// The MOV demuxer already returns complete packets. Parsing them again in
  /// DASH can trap an interrupted fragment read inside libavformat. Edit one
  /// key only: mpv's text readback loses the quoting of protocol_whitelist.
  Future<void> configure(bool enabled) => _serialize(() async {
    if (enabled == _ownsFlags) return;
    final options = (await read(_options)).split(',');
    if (enabled) {
      if (options.any((s) => s.startsWith('fflags='))) return;
      await command([
        'change-list',
        _options,
        'append',
        _flags,
      ]).timeout(timeout);
      _ownsFlags = (await read(_options)).split(',').contains(_flags);
    } else {
      if (options.contains(_flags)) {
        await command([
          'change-list',
          _options,
          'remove',
          'fflags',
        ]).timeout(timeout);
      }
      _ownsFlags = false;
    }
  });

  /// The load reply precedes the first seek. Each converted MPD has a unique
  /// loopback URI; the previous file's `seeking=no` cannot certify this open.
  Future<void> open(String path, Future<void> Function() load) =>
      _serialize(() async {
        _openingPath = path;
        try {
          await load().timeout(timeout);
        } catch (_) {
          _openingPath = null;
          rethrow;
        }
      });

  /// A command reply is not seek completion. A second interrupt during the
  /// fragment reopen can stall both playback and subsequent native teardown.
  Future<bool> seek(
    Future<void> Function() send, {
    required bool Function() current,
  }) => _serialize(() async {
    if (!current()) return false;
    await _waitForIdle(current);
    if (!current()) return false;
    // Bound the command itself, not just a waiter on the serialization tail.
    // A lost reply still requires fresh idle evidence before the next command.
    _lastSeek = Stopwatch()..start();
    await send().timeout(timeout);
    _lastSeek = Stopwatch()..start();
    return true;
  });

  Future<void> _waitForIdle(
    bool Function() current, {
    bool retiring = false,
  }) async {
    final watch = Stopwatch()..start();
    while (current()) {
      final path = _openingPath;
      // A failed load has no time-pos. Only release/replace may accept a
      // fully idle player with no file. A user seek still needs a real frame.
      if (retiring &&
          watch.elapsedMilliseconds >= 100 &&
          (await read('path')).isEmpty &&
          await read('idle-active') == 'yes') {
        _openingPath = null;
        return;
      }
      // mpv may acknowledge a queued seek before `seeking` becomes visible.
      if ((_lastSeek?.elapsedMilliseconds ?? 100) >= 100 &&
          (path == null ||
              (await read('path') == path &&
                  double.tryParse(await read('time-pos'))?.isFinite == true)) &&
          await read('seeking') == 'no' &&
          current() &&
          !(await read('demuxer-cache-state')).contains('"debug-seeking"')) {
        if (current()) _openingPath = null;
        return;
      }
      if (watch.elapsed >= timeout) {
        throw TimeoutException('DASH seek did not settle', timeout);
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }

  /// Invalidate pending targets first. A timeout is *not* permission to
  /// interrupt a busy demuxer. Replacement can fail; release can be deferred.
  Future<void> drain() =>
      _serialize(() => _waitForIdle(() => true, retiring: true));

  /// Return control to the UI even if a network start is slow. The queued
  /// stop stays cancellable until dispatch; disposal owns the player outright.
  Future<void> release(
    Future<void> Function() close, {
    bool Function()? current,
  }) {
    bool active() => current?.call() ?? true;
    final work = _serialize(() async {
      while (active()) {
        try {
          await _waitForIdle(active, retiring: true);
        } on TimeoutException {
          continue;
        }
        if (active()) await close();
        return;
      }
    });
    return work.timeout(timeout, onTimeout: () {});
  }
}
