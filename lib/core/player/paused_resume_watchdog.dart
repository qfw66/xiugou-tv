import 'dart:async';

/// Watches for a transport stall after playback resumes from a long pause.
final class PausedResumeWatchdog {
  PausedResumeWatchdog({
    Duration minimumPause = const Duration(seconds: 30),
    Duration stallThreshold = const Duration(seconds: 8),
    Duration watchWindow = const Duration(seconds: 60),
    Duration tickInterval = const Duration(seconds: 1),
  }) : assert(!minimumPause.isNegative),
       assert(!stallThreshold.isNegative),
       assert(watchWindow > Duration.zero),
       assert(tickInterval > Duration.zero),
       _minimumPause = minimumPause,
       _stallThreshold = stallThreshold,
       _watchWindow = watchWindow,
       _tickInterval = tickInterval;

  final Duration _minimumPause;
  final Duration _stallThreshold;
  final Duration _watchWindow;
  final Duration _tickInterval;

  Stopwatch? _pauseClock;
  Stopwatch? _watchClock;
  Timer? _timer;
  Duration _lastMovement = Duration.zero;
  Duration _position = Duration.zero;
  Duration _buffer = Duration.zero;

  bool get isArmed => _timer != null;
  bool get wasPausedLongEnough => _pauseClock != null &&
      _pauseClock!.elapsed >= _minimumPause;

  void paused() {
    if (_pauseClock != null) return;
    cancel();
    _pauseClock = Stopwatch()..start();
  }

  void cancel() {
    _pauseClock?.stop();
    _pauseClock = null;
    _timer?.cancel();
    _timer = null;
    _watchClock?.stop();
    _watchClock = null;
  }

  void arm({
    required Duration position,
    required Duration buffer,
    required bool Function() isCurrent,
    required bool Function() hasTransportStall,
    required void Function() onStall,
    bool knownFailure = false,
  }) {
    final pauseClock = _pauseClock;
    if (pauseClock == null) return;
    _pauseClock = null;
    pauseClock.stop();
    if (!knownFailure && pauseClock.elapsed < _minimumPause) return;

    _position = position;
    _buffer = buffer;
    _lastMovement = Duration.zero;
    final clock = Stopwatch()..start();
    _watchClock = clock;
    _timer = Timer.periodic(_tickInterval, (timer) {
      if (clock.elapsed >= _watchWindow) {
        cancel();
        return;
      }
      final current = isCurrent();
      if (_timer != timer) return;
      if (!current) {
        cancel();
        return;
      }
      if (clock.elapsed - _lastMovement < _stallThreshold ||
          !hasTransportStall() ||
          _timer != timer) {
        return;
      }
      cancel();
      onStall();
    });
  }

  void observe({required Duration position, required Duration buffer}) {
    final clock = _watchClock;
    if (clock == null) return;
    if (position > _position || buffer > _buffer) {
      _lastMovement = clock.elapsed;
    }
    _position = position;
    _buffer = buffer;
  }
}
