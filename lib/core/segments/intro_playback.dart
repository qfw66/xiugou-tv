import 'dart:async';

import 'package:flutter/foundation.dart';

import '../player/models/player_state.dart';
import '../player/mpv_player_engine.dart';
import '../settings/settings_repository.dart';
import 'intro_db.dart';
import 'segment_models.dart';

/// Owned by the window actually decoding the media, not by the library or
/// the detached window's RPC host. Only the current cut lives in memory.
class IntroPlayback extends ChangeNotifier {
  IntroPlayback(this.engine, this.settings, {IntroDbClient? client})
      : _client = client ?? IntroDbClient() {
    _subscriptions.addAll([
      settings.historyPreferencesStream.listen((_) => _sync()),
      settings.playSkipPreferencesStream.listen((_) => _sync()),
      engine.statusStream.listen((_) => _sync()),
      engine.durationStream.listen((_) => _sync()),
      engine.specUpdates.listen((_) => _sync()),
    ]);
    engine.hlsAds.addListener(_sync);
    _sync();
  }

  final MpvPlayerEngine engine;
  final SettingsRepository settings;
  final IntroDbClient _client;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  MediaPlaySpec? _spec;
  MediaPlaySpec? _requested;
  int _duration = 0;
  int _revision = 0;
  Timer? _debounce;
  List<IntroSegment> _segments = const [];
  bool _loading = false;
  bool get loading => current && _loading;
  bool _disposed = false;

  bool get _allowed => !_disposed && !settings.playSkipReadFailed && settings.playSkipPreferences.introDbEnabled &&
      !settings.historyReadFailed && !settings.historyPreferences.incognito &&
      engine.currentSpec?.isLive == false && engine.currentSpec?.introMedia != null &&
      engine.hlsAds.activeSplice == null;

  bool get current => _spec != null && identical(engine.currentSpec, _spec) && _allowed &&
      (engine.duration.inMilliseconds - _duration).abs() <= 500;

  bool get hasSegments => _segments.isNotEmpty && current;

  void _sync() {
    if (_disposed) return;
    if (current) return;
    // A rolling playlist can keep changing its reported length. Invalidate
    // stale markers, but never turn duration events into a polling loop.
    if (!identical(engine.currentSpec, _requested) || !_allowed) _requested = null;
    final wasVisible = _segments.isNotEmpty || _loading;
    _reset();
    if (wasVisible) notifyListeners();
    if (!_allowed || _requested != null || engine.duration <= Duration.zero ||
        (engine.status != PlaybackStatus.playing && engine.status != PlaybackStatus.paused)) {
      return;
    }
    final spec = _spec = engine.currentSpec!;
    final duration = _duration = engine.duration.inMilliseconds;
    final revision = _revision;
    _loading = true;
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      if (revision != _revision || !current) return;
      _requested = spec;
      final result = await _client.lookup(spec.introMedia!, duration);
      if (revision != _revision || !current) return;
      _loading = false;
      _segments = result;
      notifyListeners();
    });
  }

  /// Marks and actions must make the same priority decision. Exclude ranges
  /// and categories already covered by local opening/ending skips.
  List<IntroSegment> visible({int opening = 0, int ending = 0}) {
    if (!hasSegments) return const [];
    final duration = engine.duration.inMilliseconds;
    return [for (final s in _segments)
      if (s.endMs <= duration && s.startMs >= opening && s.endMs <= duration - ending &&
          !(s.category == SegmentCategory.intro && opening > 0) &&
          !(s.category == SegmentCategory.outro && ending > 0)) s,
    ];
  }

  bool canAutoSkip(IntroSegment s) => hasSegments && s.reliable &&
      engine.status == PlaybackStatus.playing &&
      settings.playSkipPreferences.introDbAuto.contains(s.category) &&
      !_segments.any((other) => other != s && other.startMs <= s.endMs && other.endMs >= s.startMs);

  void _reset() {
    _loading = false;
    _revision++;
    _debounce?.cancel();
    _client.cancel();
    _spec = null;
    _segments = const [];
  }

  @override
  void dispose() {
    _disposed = true;
    engine.hlsAds.removeListener(_sync);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _reset();
    super.dispose();
  }
}
