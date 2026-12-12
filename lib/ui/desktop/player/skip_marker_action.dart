enum SkipMarkerSide { opening, ending }

enum SkipMarkerRejection {
  noSession,
  live,
  busy,
  unknownDuration,
  invalidPosition,
  outsideWindow,
  overlap,
}

/// Shared decision for toolbar prediction and the host's persistence guard.
class SkipMarkerDecision {
  const SkipMarkerDecision({
    required this.side,
    required this.positionMs,
    required this.valueMs,
    required this.limitMs,
    this.rejection,
  });

  final SkipMarkerSide side;
  final int positionMs;
  final int valueMs;
  final int limitMs;
  final SkipMarkerRejection? rejection;
  bool get allowed => rejection == null;
  String get label => side == SkipMarkerSide.ending ? '片尾' : '片头';

  String get message => switch (rejection) {
    SkipMarkerRejection.noSession => '当前播放没有可编辑的跳过点',
    SkipMarkerRejection.live => '直播没有片头片尾',
    SkipMarkerRejection.busy => '正在切换或刷新，请稍后设置片头 / 片尾',
    SkipMarkerRejection.unknownDuration => '时长未知，暂时无法设置片头 / 片尾',
    SkipMarkerRejection.invalidPosition => '播放位置无效，请在开始与结束之间设置片头 / 片尾',
    SkipMarkerRejection.outsideWindow =>
      '仅允许在$label附近的 ${formatSkipMarkerMs(limitMs)} 内设置，请先调整播放位置',
    SkipMarkerRejection.overlap => '片头与片尾重叠，请调整后再设置',
    null =>
      side == SkipMarkerSide.ending
          ? '设为片尾（${formatSkipMarkerMs(positionMs)}，距结束 ${formatSkipMarkerMs(valueMs)}）'
          : '设为片头（${formatSkipMarkerMs(positionMs)}）',
  };
}

SkipMarkerDecision assessSkipMarker({
  required int positionMs,
  required int durationMs,
  int openingMs = 0,
  int endingMs = 0,
  SkipMarkerSide? side,
  bool hasSession = true,
  bool isLive = false,
  bool busy = false,
}) {
  final chosen =
      side ??
      (positionMs <= durationMs - positionMs
          ? SkipMarkerSide.opening
          : SkipMarkerSide.ending);
  final valueMs = chosen == SkipMarkerSide.ending
      ? durationMs - positionMs
      : positionMs;
  final limitMs = (durationMs ~/ 2).clamp(0, 600000);
  final otherMs = chosen == SkipMarkerSide.ending ? openingMs : endingMs;
  final SkipMarkerRejection? rejection;
  if (isLive) {
    rejection = SkipMarkerRejection.live;
  } else if (!hasSession) {
    rejection = SkipMarkerRejection.noSession;
  } else if (busy) {
    rejection = SkipMarkerRejection.busy;
  } else if (durationMs <= 0) {
    rejection = SkipMarkerRejection.unknownDuration;
  } else if (positionMs <= 0 || positionMs >= durationMs) {
    rejection = SkipMarkerRejection.invalidPosition;
  } else if (valueMs > limitMs) {
    rejection = SkipMarkerRejection.outsideWindow;
  } else if (otherMs > 0 && valueMs + otherMs >= durationMs - 1000) {
    rejection = SkipMarkerRejection.overlap;
  } else {
    rejection = null;
  }
  return SkipMarkerDecision(
    side: chosen,
    positionMs: positionMs,
    valueMs: valueMs,
    limitMs: limitMs,
    rejection: rejection,
  );
}

String formatSkipMarkerMs(int ms) {
  final duration = Duration(milliseconds: ms);
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}
