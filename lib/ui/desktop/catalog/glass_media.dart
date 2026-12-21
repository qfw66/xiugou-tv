import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';

/// Shared by the catalog, saved posters and landscape playback history.
class GlassMediaMetrics {
  GlassMediaMetrics(BuildContext context, this.width)
    : scaler = MediaQuery.textScalerOf(context),
      title = TextStyle(
        color: context.palette.t1,
        fontSize: width <= 575 ? 13 : (width * .0108).clamp(14.0, 19.0),
        height: 1.5,
        fontWeight: FontWeight.w600,
      ),
      subtitle = TextStyle(
        color: context.palette.t2,
        fontSize: width <= 575 ? 11 : (width * .0091).clamp(12.0, 16.0),
        height: 1.65,
      );

  final double width;
  final TextScaler scaler;
  final TextStyle title, subtitle;

  double get gap => GlassTokens.gap(width);
  double get rowGap => width <= 720 ? 20 : 26;
  double get radius => GlassTokens.coverRadius(width);
  double get top => width <= 575 ? 7 : 10;
  double get spacing => width <= 575 ? 0 : 4;

  int columns(double available, {bool wide = false}) {
    final count = GlassTokens.columns(width, wide: wide);
    // Leave room for scaled captions and the controls on landscape artwork.
    final minWidth = (wide ? 140 : 90) * math.max(1.0, scaler.scale(14) / 14);
    return ((available + gap) / (minWidth + gap)).floor().clamp(1, count);
  }

  double captionHeight({bool byline = false}) =>
      top +
      (scaler.scale(title.fontSize!) * title.height!).ceil() +
      spacing +
      (scaler.scale(subtitle.fontSize!) * subtitle.height!).ceil() *
          (byline ? 2 : 1);

  BoxDecoration outline(bool active) => BoxDecoration(
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: active ? const Color(0xcec4ecff) : const Color(0x28ffffff),
      width: active ? 2 : 1,
    ),
  );
}

class GlassCoverTag extends StatelessWidget {
  const GlassCoverTag(this.label, {super.key, this.score = false});

  final String label;
  final bool score;

  @override
  Widget build(BuildContext context) {
    final small = MediaQuery.sizeOf(context).width <= 575;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0x99091321),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: small ? 5 : 8, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            if (score)
              const Icon(Icons.star_rounded, size: 13, color: Color(0xffffd573)),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: small ? 10 : 12,
                  height: 1.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
