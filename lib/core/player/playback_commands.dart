import 'models/player_state.dart';
import 'mpv_player_engine.dart';

enum PlaybackInteractionOrigin { foreground, background }

enum PlaybackToggleResult { playing, paused }

/// Playback business logic shared by local controls and background commands.
Future<PlaybackToggleResult?> togglePlayback(MpvPlayerEngine engine) async {
  if (engine.currentSpec == null) return null;
  final playing =
      engine.status == PlaybackStatus.playing ||
      (engine.isRecoveringPausedResume && !engine.isPlaybackPaused);
  if (playing) {
    await engine.pause();
    return PlaybackToggleResult.paused;
  }
  await engine.resume();
  return PlaybackToggleResult.playing;
}

/// Overlapping commands are ignored, never replayed after the current action.
class PlaybackActionGate {
  bool _busy = false;
  bool get busy => _busy;

  Future<T?> run<T>(Future<T?> Function() action) async {
    if (_busy) return null;
    _busy = true;
    try {
      return await action();
    } finally {
      _busy = false;
    }
  }
}
