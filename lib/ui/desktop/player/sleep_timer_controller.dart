import 'dart:async';

import 'package:flutter/foundation.dart';

enum SleepTimerMode { off, afterEpisode, countdown }

class SleepTimerState {
  const SleepTimerState({
    required this.mode,
    this.remaining,
    this.totalMinutes = 0,
  });

  static const SleepTimerState off = SleepTimerState(mode: SleepTimerMode.off);

  final SleepTimerMode mode;
  final Duration? remaining;
  final int totalMinutes;

  bool get active => mode != SleepTimerMode.off;

  String get shortLabel => switch (mode) {
        SleepTimerMode.off => '关闭',
        SleepTimerMode.afterEpisode => '播完本集后暂停',
        SleepTimerMode.countdown => _formatRemaining(remaining ?? Duration.zero),
      };

  static String _formatRemaining(Duration d) {
    final totalSecs = d.inSeconds < 0 ? 0 : d.inSeconds;
    final mins = totalSecs ~/ 60;
    final secs = totalSecs % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  @override
  bool operator ==(Object other) =>
      other is SleepTimerState &&
      other.mode == mode &&
      other.remaining == remaining &&
      other.totalMinutes == totalMinutes;

  @override
  int get hashCode => Object.hash(mode, remaining, totalMinutes);
}

/// 播放器定时关闭控制器（支持倒计时 N 分钟或播完当前集自动暂停）。
class SleepTimerController {
  SleepTimerController({required this.onTriggered});

  final VoidCallback onTriggered;

  static const List<int> presetMinutes = [15, 30, 45, 60, 90];

  final ValueNotifier<SleepTimerState> state = ValueNotifier<SleepTimerState>(
    SleepTimerState.off,
  );

  Timer? _tickTimer;
  DateTime? _deadline;
  bool _disposed = false;

  void setCountdown(Duration duration, {int? totalMinutes}) {
    if (_disposed) return;
    _tickTimer?.cancel();
    if (duration <= Duration.zero) {
      cancel();
      return;
    }
    _deadline = DateTime.now().add(duration);
    final mins = totalMinutes ?? duration.inMinutes;
    state.value = SleepTimerState(
      mode: SleepTimerMode.countdown,
      remaining: duration,
      totalMinutes: mins,
    );
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  void setMinutes(int minutes) {
    if (minutes <= 0) {
      cancel();
      return;
    }
    setCountdown(Duration(minutes: minutes), totalMinutes: minutes);
  }

  void setAfterEpisode() {
    if (_disposed) return;
    _tickTimer?.cancel();
    _tickTimer = null;
    _deadline = null;
    state.value = const SleepTimerState(mode: SleepTimerMode.afterEpisode);
  }

  void cancel() {
    _tickTimer?.cancel();
    _tickTimer = null;
    _deadline = null;
    if (!_disposed) {
      state.value = SleepTimerState.off;
    }
  }

  /// 当前剧集自然播放完成时调用；若处于「播完本集」模式则立即触发并清零。
  bool onEpisodeCompleted() {
    if (_disposed || state.value.mode != SleepTimerMode.afterEpisode) {
      return false;
    }
    cancel();
    onTriggered();
    return true;
  }

  void _onTick() {
    if (_disposed) return;
    final deadline = _deadline;
    if (deadline == null) return;
    final left = deadline.difference(DateTime.now());
    if (left <= Duration.zero) {
      cancel();
      onTriggered();
      return;
    }
    state.value = SleepTimerState(
      mode: SleepTimerMode.countdown,
      remaining: left,
      totalMinutes: state.value.totalMinutes,
    );
  }

  void dispose() {
    _disposed = true;
    _tickTimer?.cancel();
    _tickTimer = null;
    state.dispose();
  }
}
