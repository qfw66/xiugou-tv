import 'dart:async';

import '../../../core/player/models/player_settings.dart';
import '../../../core/player/models/player_state.dart';

/// 协调播放期间的窗口行为：起播自动全屏、后台播放（默认关闭时最小化/隐藏自动暂停与恢复续播）、
/// 以及播放中自动进入画中画（小窗）。
///
/// 纯状态机设计：通过回调读取状态和触发动作，便于无原生窗口依赖的单元测试。
class PlaybackBehaviorController {
  PlaybackBehaviorController({
    required this.isPlaying,
    required this.isPaused,
    required this.isPip,
    required this.isFullScreen,
    required this.isMinimized,
    required this.isFocused,
    required this.isVisible,
    required this.canAutoPip,
    this.isForegroundVisible,
    required this.pause,
    required this.resume,
    required this.enterFullScreen,
    required this.enterPip,
    bool autoFullScreenOnPlay = false,
    bool backgroundPlayback = false,
    AutoPipMode autoPipMode = AutoPipMode.off,
    this.blurDebounce = const Duration(milliseconds: 180),
  })  // ignore: prefer_initializing_formals
      : _autoFullScreenOnPlay = autoFullScreenOnPlay,
        // ignore: prefer_initializing_formals
        _backgroundPlayback = backgroundPlayback,
        // ignore: prefer_initializing_formals
        _autoPipMode = autoPipMode;
  final bool Function() isPlaying;
  final bool Function() isPaused;
  final bool Function() isPip;
  final bool Function() isFullScreen;
  final bool Function() isMinimized;
  final bool Function() isFocused;
  final bool Function() isVisible;
  final bool Function() canAutoPip;
  final bool Function()? isForegroundVisible;
  final Future<void> Function() pause;
  final Future<void> Function() resume;
  final Future<void> Function() enterFullScreen;
  final Future<void> Function() enterPip;
  final Duration blurDebounce;
  bool _autoFullScreenOnPlay;
  bool _backgroundPlayback;
  AutoPipMode _autoPipMode;

  bool _autoFullScreenConsumed = false;
  bool _pausedByBackground = false;
  bool _backgroundPauseInFlight = false;
  bool _resumeAfterBackgroundPause = false;
  int _backgroundPauseEpoch = 0;
  bool _disposed = false;
  Timer? _blurPipTimer;
  Timer? _resumeRaceTimer;

  bool get _foregroundVisible => isForegroundVisible?.call() ?? true;
  bool get pausedByBackground => _pausedByBackground;
  bool get autoFullScreenConsumed => _autoFullScreenConsumed;

  /// 当开启「最小化时自动画中画」且当前正在播放、满足入小窗条件时，
  /// 优先进入小窗而不是最小化隐藏到系统托盘。
  bool get shouldSuppressMinimizeToTray =>
      !_disposed &&
      _autoPipMode == AutoPipMode.onMinimize &&
      !isPip() &&
      isPlaying() &&
      canAutoPip();

  void updateSettings({
    required bool autoFullScreenOnPlay,
    required bool backgroundPlayback,
    required AutoPipMode autoPipMode,
  }) {
    final prevAutoFs = _autoFullScreenOnPlay;
    _autoFullScreenOnPlay = autoFullScreenOnPlay;
    _backgroundPlayback = backgroundPlayback;
    _autoPipMode = autoPipMode;
    if (!autoFullScreenOnPlay) {
      _autoFullScreenConsumed = false;
    } else if (!prevAutoFs && isPlaying()) {
      _maybeAutoFullScreen();
    }
    if (autoPipMode != AutoPipMode.onBlur) {
      _blurPipTimer?.cancel();
      _blurPipTimer = null;
    }
    if (backgroundPlayback && (_pausedByBackground || _resumeAfterBackgroundPause)) {
      _pausedByBackground = false;
      _clearPendingResumeRace();
    }
  }

  void _clearPendingResumeRace() {
    _resumeAfterBackgroundPause = false;
    _resumeRaceTimer?.cancel();
    _resumeRaceTimer = null;
  }

  /// 播放状态变化时调用。
  void onPlaybackStatusChanged(PlaybackStatus status) {
    if (_disposed) return;
    if (status == PlaybackStatus.playing) {
      _pausedByBackground = false;
      _clearPendingResumeRace();
      _maybeAutoFullScreen();
      return;
    }
    _blurPipTimer?.cancel();
    _blurPipTimer = null;
    if (status == PlaybackStatus.paused) {
      if (_resumeAfterBackgroundPause) {
        _clearPendingResumeRace();
        if (!isMinimized() && isVisible() && !isPip()) {
          unawaited(resume());
        }
      }
      return;
    }
    if (status == PlaybackStatus.idle ||
        status == PlaybackStatus.completed ||
        status == PlaybackStatus.error) {
      _pausedByBackground = false;
      _clearPendingResumeRace();
    }
  }

  /// 窗口最小化、失焦、可见性或画中画状态变化时调用。
  void onWindowStateChanged() {
    if (_disposed) return;
    final minimized = isMinimized();
    final visible = isVisible();
    final focused = isFocused();
    final pip = isPip();
    final foreground = _foregroundVisible;

    if (focused ||
        pip ||
        minimized ||
        !foreground ||
        _autoPipMode != AutoPipMode.onBlur ||
        !visible) {
      _blurPipTimer?.cancel();
      _blurPipTimer = null;
    }

    // 1. 最小化时自动画中画优先于后台暂停 / 最小化到托盘。
    if (_autoPipMode == AutoPipMode.onMinimize &&
        minimized &&
        !pip &&
        foreground &&
        isPlaying() &&
        canAutoPip()) {
      _pausedByBackground = false;
      _clearPendingResumeRace();
      unawaited(enterPip());
      return;
    }

    // 2. 切出窗口（失焦）时自动画中画：排除最小化态，防抖过滤弹出菜单、系统通知等瞬时焦点闪烁。
    if (_autoPipMode == AutoPipMode.onBlur &&
        !focused &&
        visible &&
        !minimized &&
        !pip &&
        foreground &&
        isPlaying() &&
        canAutoPip()) {
      _blurPipTimer ??= Timer(blurDebounce, () {
        _blurPipTimer = null;
        if (_disposed) return;
        if (_autoPipMode != AutoPipMode.onBlur) return;
        if (isFocused() ||
            !isVisible() ||
            isMinimized() ||
            isPip() ||
            !_foregroundVisible) {
          return;
        }
        if (!isPlaying() || !canAutoPip()) return;
        _pausedByBackground = false;
        _clearPendingResumeRace();
        unawaited(enterPip());
      });
      return;
    }

    // 3. 后台播放（默认关闭）：最小化或隐藏到托盘时自动暂停，恢复窗口后自动续播。
    final hiddenOrMinimized = minimized || !visible;
    if (hiddenOrMinimized && !pip) {
      _clearPendingResumeRace();
      if (!_backgroundPlayback && isPlaying()) {
        _pausedByBackground = true;
        _backgroundPauseInFlight = true;
        final epoch = ++_backgroundPauseEpoch;
        unawaited(
          pause().whenComplete(() {
            if (_disposed || epoch != _backgroundPauseEpoch) return;
            _backgroundPauseInFlight = false;
            if (_resumeAfterBackgroundPause &&
                !isMinimized() &&
                isVisible() &&
                !isPip() &&
                isPaused()) {
              _clearPendingResumeRace();
              unawaited(resume());
            }
          }),
        );
      }
    } else if (!hiddenOrMinimized) {
      if (_pausedByBackground) {
        _pausedByBackground = false;
        if (isPaused()) {
          _clearPendingResumeRace();
          unawaited(resume());
        } else if (_backgroundPauseInFlight) {
          _resumeAfterBackgroundPause = true;
          _resumeRaceTimer?.cancel();
          _resumeRaceTimer = Timer(const Duration(seconds: 2), () {
            _resumeAfterBackgroundPause = false;
            _resumeRaceTimer = null;
          });
        }
      }
    }
  }

  void _maybeAutoFullScreen() {
    if (_disposed || !_autoFullScreenOnPlay || _autoFullScreenConsumed) return;
    if (!_foregroundVisible) return;
    if (isFullScreen() || isPip() || isMinimized() || !isVisible()) return;
    _autoFullScreenConsumed = true;
    unawaited(enterFullScreen());
  }

  void dispose() {
    _disposed = true;
    _blurPipTimer?.cancel();
    _blurPipTimer = null;
    _clearPendingResumeRace();
  }
}
