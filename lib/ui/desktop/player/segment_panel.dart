import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/player/hls_ad_analysis.dart';
import '../../../core/segments/segment_models.dart';

/// 片段在时间轴上的颜色（固定色、不随主题，压在视频画面上保持醒目）。
abstract final class SegmentColors {
  static const Color introOutro = Color(0xFF22C55E); // 绿：片头 / 片尾
  static const Color ad = Color(0xFFFACC15); // 黄：广告
  static const Color recapPreview = Color(0xFF38BDF8); // 蓝：前情回顾 / 下集预告
  static const Color other = Color(0xFFA78BFA); // 紫：其他
  static const Color highlight = Color(0xFFF472B6); // 粉：精彩时刻

  static Color of(SegmentCategory category, SegmentAction action) {
    if (action == SegmentAction.highlight) return highlight;
    return switch (category) {
      SegmentCategory.intro || SegmentCategory.outro => introOutro,
      SegmentCategory.ad => ad,
      SegmentCategory.recap || SegmentCategory.preview => recapPreview,
      SegmentCategory.other => other,
    };
  }
}

/// 时间轴上的一个色块：起止为本集时长的比例（0–1）。
class SegmentMark {
  const SegmentMark({required this.id, required this.start, required this.end, required this.color});
  final String id;
  final double start;
  final double end;
  final Color color;

  @override
  bool operator ==(Object other) =>
      other is SegmentMark && other.id == id && other.start == start && other.end == end && other.color == color;

  @override
  int get hashCode => Object.hash(id, start, end, color);
}

/// Clipped times and coordinates on the original media timeline. Only the
/// session's trusted intervals reach this mapper; hints never become marks.
typedef AdTimelineRange = ({double start, double end, Duration from, Duration to});

String? adTimelineLabel(List<AdTimelineRange> ranges, double? fraction) {
  if (fraction == null) return null;
  for (final range in ranges) {
    if (range.start <= fraction && fraction < range.end) {
      if (range.from == range.to) return '广告跳过点 ${formatSegmentTime(range.from.inMilliseconds)}';
      return '广告 ${formatSegmentTime(range.from.inMilliseconds)}–${formatSegmentTime(range.to.inMilliseconds)}';
    }
  }
  return null;
}

List<AdTimelineRange> adTimelineRanges(List<HlsAdInterval> intervals, Duration duration,
    {HlsAdSplice? splice}) {
  final us = duration.inMicroseconds;
  if (us <= 0 || intervals.isEmpty) return const [];
  final ranges = <AdTimelineRange>[];
  if (splice != null) {
    // A removed insert has no playable width. Keep a small cue on both tracks.
    for (final cut in splice.cuts) {
      final at = cut.at.inMicroseconds / us;
      ranges.add((start: (at - .0015).clamp(0.0, 1.0),
          end: (at + .0015).clamp(0.0, 1.0), from: cut.at, to: cut.at));
    }
    return ranges;
  }
  for (final interval in intervals) {
    final from = interval.start.inMicroseconds.clamp(0, us);
    final to = interval.end.inMicroseconds.clamp(0, us);
    if (from >= to) continue;
    ranges.add((start: from / us, end: to / us,
      from: Duration(microseconds: from), to: Duration(microseconds: to)));
  }
  return ranges;
}

/// 进度条轨道：默认圆角轨道之上叠画片段色块（滑点仍画在最上层）。
class SegmentTrackShape extends RoundedRectSliderTrackShape {
  const SegmentTrackShape(this.marks, {this.adRanges = const [], this.glass = false});
  final bool glass;
  final List<AdTimelineRange> adRanges;
  final List<SegmentMark> marks;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox, offset: offset, sliderTheme: sliderTheme,
      isEnabled: isEnabled, isDiscrete: isDiscrete,
    );
    if (rect.isEmpty) return;
    final canvas = context.canvas;
    final rtl = textDirection == TextDirection.rtl;
    final radius = Radius.circular(rect.height / 2);
    Color color(Color? disabled, Color? enabled) =>
        Color.lerp(disabled, enabled, enableAnimation.value)!;
    double at(double fraction) => rect.left + rect.width * (rtl ? 1 - fraction : fraction);
    void layer(double edge, Color color) {
      final fill = rtl
          ? Rect.fromLTRB(edge, rect.top, rect.right, rect.bottom)
          : Rect.fromLTRB(rect.left, rect.top, edge, rect.bottom);
      if (!fill.isEmpty) {
        canvas.drawRRect(RRect.fromRectAndRadius(fill, radius), Paint()..color = color);
      }
    }

    canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), Paint()..color =
        color(sliderTheme.disabledInactiveTrackColor, sliderTheme.inactiveTrackColor));
    if (secondaryOffset != null &&
        (rtl ? secondaryOffset.dx < thumbCenter.dx : secondaryOffset.dx > thumbCenter.dx)) {
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(rect, radius));
      canvas.drawRect(
        Rect.fromLTRB(
          rtl ? secondaryOffset.dx : thumbCenter.dx,
          rect.top,
          rtl ? thumbCenter.dx : secondaryOffset.dx,
          rect.bottom,
        ),
        Paint()..color = color(sliderTheme.disabledSecondaryActiveTrackColor,
            sliderTheme.secondaryActiveTrackColor),
      );
      canvas.restore();
    }
    layer(thumbCenter.dx, color(sliderTheme.disabledActiveTrackColor, sliderTheme.activeTrackColor));
    // Ads remain visible on both the played and buffered sides. If an online
    // segment overlaps, keep its upper half and reserve the lower half for ads.
    void paintAds({required bool lowerHalf}) {
      if (adRanges.isEmpty) return;
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(rect, radius));
      final paint = Paint()..color = glass ? const Color(0xFFFFC568) : SegmentColors.ad;
      for (final ad in adRanges) {
        canvas.drawRect(Rect.fromLTRB(
          at(rtl ? ad.end : ad.start), lowerHalf ? rect.center.dy : rect.top,
          at(rtl ? ad.start : ad.end), rect.bottom,
        ), paint);
      }
      canvas.restore();
    }
    paintAds(lowerHalf: false);
    if (glass && isEnabled) {
      canvas.drawCircle(thumbCenter, 10.5, Paint()..color = const Color(0x2E7BEFE4));
    }
    if (marks.isEmpty) return;
    for (final m in marks) {
      if (m.start == m.end) continue;
      final left = at(rtl ? m.end : m.start);
      final right = at(rtl ? m.start : m.end);
      canvas.drawRRect(
        RRect.fromLTRBR(left, rect.top, right < left + 2 ? left + 2 : right, rect.bottom,
            Radius.circular(rect.height / 2)),
        Paint()..color = glass ? const Color(0xFFC5ADFF).withValues(alpha: m.color.a) : m.color,
      );
    }
    paintAds(lowerHalf: true);
    for (final m in marks) {
      if (m.start != m.end) continue;
      final tick = Rect.fromCenter(center: Offset(at(m.start), rect.center.dy),
        width: 2, height: rect.height + 6);
      canvas.drawRRect(RRect.fromRectAndRadius(tick, Radius.circular(tick.width / 2)),
        Paint()..color = m.color);
    }
  }

  @override
  bool operator ==(Object other) => other is SegmentTrackShape &&
      other.glass == glass && listEquals(other.marks, marks) && listEquals(other.adRanges, adRanges);

  @override
  int get hashCode => Object.hash(glass, Object.hashAll(marks), Object.hashAll(adRanges));
}

String formatSegmentTime(int ms) {
  final d = Duration(milliseconds: ms < 0 ? 0 : ms);
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}
