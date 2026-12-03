import '../../../core/player/playback_commands.dart';
import '../window/desktop_integration.dart';

class PlayerFocusGuard {
  PlayerFocusGuard({
    required Future<DesktopWindowState> Function() readWindowState,
    // Keep the public named argument independent of the private callback field.
    // ignore: prefer_initializing_formals
  }) : _readWindowState = readWindowState;

  final Future<DesktopWindowState> Function() _readWindowState;
  int _revision = 0;
  PlaybackInteractionOrigin _origin = PlaybackInteractionOrigin.background;

  int get revision => _revision;

  int beginInteraction(PlaybackInteractionOrigin origin) {
    _revision++;
    _origin = origin;
    return _revision;
  }

  void _revokeIfCurrent(int revision) {
    if (revision != _revision) return;
    _revision++;
    _origin = PlaybackInteractionOrigin.background;
  }

  Future<bool> mayRequestFocus({required int revision}) async {
    if (revision != _revision ||
        _origin != PlaybackInteractionOrigin.foreground) {
      return false;
    }
    try {
      final state = await _readWindowState();
      if (revision != _revision ||
          _origin != PlaybackInteractionOrigin.foreground) {
        return false;
      }
      if (!state.visible || state.minimized || !state.foreground) {
        _revokeIfCurrent(revision);
        return false;
      }
      return true;
    } catch (_) {
      _revokeIfCurrent(revision);
      return false;
    }
  }
}
