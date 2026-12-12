import 'dart:async';

import 'package:flutter/foundation.dart';

import 'decode_diagnostics.dart';
import 'models/player_state.dart';
import 'mpv_player_engine.dart';

/// Read-only, session-bound diagnostics for visible playback information.
/// Buffer starvation is not a decoder restart; only a media/open epoch change
/// invalidates the last confirmed decoder. Polling also detects real fallbacks
/// which need not produce a playback-status event.
class DecodeDiagnosticsReader extends ChangeNotifier {
  DecodeDiagnosticsReader(this.engine, {bool enabled = true})
    : _enabled = enabled {
    _subscriptions = [
      engine.statusStream.listen((_) => _scheduleRefresh()),
      engine.dimensionsStream.listen((_) => _scheduleRefresh()),
    ];
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_identity != engine.decodeSessionIdentity ||
          !identical(_spec, engine.currentSpec) ||
          (_active && engine.isVideoDisabled)) {
        _refresh();
      } else if (_active && !_pending) {
        unawaited(_read());
      }
    });
  }

  final MpvPlayerEngine engine;
  late final List<StreamSubscription<Object?>> _subscriptions;
  late final Timer _timer;
  Object? _identity;
  MediaPlaySpec? _spec;
  bool _enabled;
  bool _active = false;
  bool _buffering = false;
  bool _pending = false;
  bool _disposed = false;
  int _sample = 0;
  DecodeDiagnostics? _value;
  bool _unknown = true;
  bool _refreshScheduled = false;

  DecodeDiagnostics? get value => _value;
  bool get active => _active;
  bool get refreshing => _active && (_buffering || _unknown);

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    _refresh();
  }

  void _scheduleRefresh() {
    if (_disposed || _refreshScheduled) return;
    _refreshScheduled = true;
    scheduleMicrotask(() {
      _refreshScheduled = false;
      _refresh();
    });
  }

  void _refresh() {
    if (_disposed) return;
    final identity = engine.decodeSessionIdentity;
    final spec = engine.currentSpec;
    final status = engine.status;
    final active =
        _enabled &&
        spec != null &&
        !engine.isVideoDisabled &&
        (status == PlaybackStatus.playing ||
            status == PlaybackStatus.paused ||
            status == PlaybackStatus.buffering);
    if (identity != _identity || !identical(spec, _spec) || !active) {
      _sample++;
      _pending = false;
      _value = null;
      _unknown = true;
    }
    _identity = identity;
    _spec = spec;
    _active = active;
    _buffering = status == PlaybackStatus.buffering;
    notifyListeners();
    if (active) unawaited(_read());
  }

  Future<void> _read() async {
    final sample = ++_sample;
    final identity = _identity;
    final spec = _spec;
    _pending = true;
    DecodeDiagnostics? next;
    try {
      next = await engine.readDecodeDiagnostics();
    } catch (_) {
      // A temporarily unavailable property is not evidence of software decode.
    }
    if (_disposed || sample != _sample || !_active) return;
    _pending = false;
    if (identity != engine.decodeSessionIdentity ||
        !identical(spec, engine.currentSpec)) {
      _refresh();
      return;
    }
    // mpv can report `no` before any video decoder exists.
    final confirmed =
        next != null &&
        next.hasVideo &&
        (next.current != 'no' ||
            next.codec.isNotEmpty ||
            (next.width > 0 && next.height > 0));
    _unknown = !confirmed;
    if (confirmed) _value = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _sample++;
    _timer.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }
}
