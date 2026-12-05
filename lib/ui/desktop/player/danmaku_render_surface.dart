import 'package:flutter/material.dart';

/// Shared paint helpers for the Flutter-composited danmaku overlays.
///
/// Keep opacity on glyphs and outline shadows themselves rather than placing a
/// full-video-sized offscreen layer around every animated frame.
class DanmakuRenderSurface {
  DanmakuRenderSurface._();

  static Color withOpacity(Color color, double opacity) {
    int channel(double component) =>
        (component * 255).round().clamp(0, 255).toInt();
    final alpha = (channel(color.a) * opacity.clamp(0.0, 1.0))
        .round()
        .clamp(0, 255)
        .toInt();
    return Color.fromARGB(
      alpha,
      channel(color.r),
      channel(color.g),
      channel(color.b),
    );
  }

  static List<Shadow> outlineShadows({
    required double strokeWidth,
    required double opacity,
  }) => [
    if (strokeWidth > 0 && opacity > 0)
      for (final offset in const [
        Offset(1, 0),
        Offset(-1, 0),
        Offset(0, 1),
        Offset(0, -1),
        Offset(0.7, 0.7),
        Offset(-0.7, 0.7),
        Offset(0.7, -0.7),
        Offset(-0.7, -0.7),
      ])
        Shadow(
          color: withOpacity(const Color(0xE6000000), opacity),
          offset: offset * strokeWidth,
        ),
  ];
}
