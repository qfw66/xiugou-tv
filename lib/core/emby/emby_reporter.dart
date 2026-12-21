import 'dart:async';
import '../player/models/player_state.dart';
import '../player/models/track_info.dart';
import '../player/player_engine.dart';
import 'emby_video.dart';

/// One observer, in the process that owns the decoder. The authenticated
/// parent handles transport and records the last confirmed position on loss.
class EmbyPlaybackReporter {
  EmbyPlaybackReporter(
    this.engine,
    this.send, {
    Stream<Duration>? seeks,
    Duration interval = const Duration(seconds: 10),
  }) {
    _subscriptions.addAll([
      engine.statusStream.listen(_status),
      engine.positionStream.listen((at) {
        if (_owns && at >= Duration.zero) _position = at;
      }),
      engine.durationStream.listen((length) {
        if (_owns && length > Duration.zero) _length = length;
      }),
      engine.rateStream.distinct().listen(
        (_) => _progress('PlaybackRateChange'),
      ),
      engine.volumeStream.distinct().listen((_) {
        _volume?.cancel();
        _volume = Timer(
          const Duration(milliseconds: 150),
          () => _progress('VolumeChange'),
        );
      }),
      engine.audioTracksStream
          .map(_selected)
          .distinct()
          .listen((_) => _progress('AudioTrackChange')),
      engine.subtitleTracksStream
          .map(_selected)
          .distinct()
          .listen((_) => _progress('SubtitleTrackChange')),
      if (seeks != null)
        seeks.listen((target) {
          if (_owns) {
            _position = target;
            _progress('TimeUpdate');
          }
        }),
    ]);
    _timer = Timer.periodic(interval, (_) => _progress('TimeUpdate'));
    _status(engine.status);
  }
  final PlayerEngine engine;
  final Future<void> Function(Json) send;
  late final String? _owner = engine.currentSpec?.embyId;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Timer? _timer, _volume;
  bool _started = false, _stopped = false, _paused = false;
  late Duration _position = engine.position;
  late Duration _length = engine.duration;
  Future<void>? _closing;
  bool get _owns =>
      !_stopped && _owner != null && engine.currentSpec?.embyId == _owner;
  static String? _selected(List<TrackInfo> list) =>
      list.where((e) => e.isSelected).firstOrNull?.id;
  Json _snapshot(String event) => {
    'event': event,
    'at': ticksOf(_position),
    'length': ticksOf(_length),
    'paused': _paused,
    'rate': engine.rate,
    'volume': engine.volume.round().clamp(0, 100),
    'audio': _selected(engine.audioTracks),
    'subtitle': _selected(engine.subtitleTracks),
  };
  void _status(PlaybackStatus state) {
    if (_stopped) return;
    if (!_owns || state == PlaybackStatus.idle) {
      unawaited(stop());
      return;
    }
    if (state == PlaybackStatus.error || state == PlaybackStatus.completed) {
      unawaited(
        stop(
          completed: state == PlaybackStatus.completed,
          failed: state == PlaybackStatus.error,
        ),
      );
      return;
    }
    if (state != PlaybackStatus.playing && state != PlaybackStatus.paused) {
      return;
    }
    final paused = state == PlaybackStatus.paused;
    final changed = paused != _paused;
    _paused = paused;
    if (!_started) {
      _started = true;
      _position = engine.position > Duration.zero
          ? engine.position
          : engine.currentSpec?.startPosition ?? Duration.zero;
      _length = engine.duration;
      send(_snapshot('start')).ignore();
    } else if (changed) {
      _progress(paused ? 'Pause' : 'Unpause');
    }
  }

  void _progress(String event) {
    if (_owns && _started) send(_snapshot(event)).ignore();
  }

  Future<void> stop({bool completed = false, bool failed = false}) =>
      _closing ??= _finish(completed, failed);
  Future<void> _finish(bool completed, bool failed) async {
    _stopped = true;
    _timer?.cancel();
    _volume?.cancel();
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    final event = {
      ..._snapshot('stop'),
      'completed': completed && _started,
      'failed': failed,
    };
    try {
      await send(event).timeout(const Duration(seconds: 2));
    } catch (_) {
      /* parent disconnect uses its last snapshot */
    }
  }
}
