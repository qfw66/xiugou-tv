import 'package:flutter/material.dart';

/// 幕布界面的形状尺度；旧字段保持兼容，新组件按语义选用。
abstract final class AppRadii {
  static const double hairline = 2;
  static const double xs = 6;
  static const double sm = 10;
  static const double md = 14;
  static const double lg = 20;
  static const double pill = 999;
}

abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double page = 48;
}

abstract final class AppMotion {
  static const Duration fast = Duration(milliseconds: 120);
  static const Duration enter = Duration(milliseconds: 200);
  static const Duration exit = fast;
  static const Duration base = enter;
  static const Duration slow = Duration(milliseconds: 320);
  static const Duration heroFade = Duration(milliseconds: 600);
  static const Duration rowScroll = slow;

  /// 悬停即时反馈，不让移出后的颜色滞留。
  static const Duration hover = Duration.zero;
  static const Curve ease = Cubic(.2, .8, .2, 1);

  static bool reduced(BuildContext context) {
    final media = MediaQuery.maybeOf(context);
    return (media?.disableAnimations ?? false) ||
        (media?.accessibleNavigation ?? false);
  }

  static Duration durationOf(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;
}

abstract final class AppType {
  static const double caption = 12;
  static const double micro = caption;
  static const double label = 13;
  static const double body = 14;
  static const double title = 15;
  static const double lead = title;
  static const double heading = 18;
  static const double h2 = heading;
  static const double h1 = 26;
  static const double display = 40;
  static const String family = 'Segoe UI Variable Display';
  static const List<String> fallback = [
    'Segoe UI',
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'sans-serif',
  ];
  static const String monoFamily = 'Cascadia Mono';
  static const List<String> monoFallback = [
    'Consolas', 'Microsoft YaHei UI', 'Microsoft YaHei', 'monospace',
  ];
  static const List<FontFeature> numbers = [FontFeature.tabularFigures()];
}

abstract final class AppFocus {
  static const double ringWidth = 2;
  static const double ringOffset = 2;
}

abstract final class AppShadows {
  static List<BoxShadow> level1(Brightness brightness) => [
    BoxShadow(
      color: brightness == Brightness.dark
          ? const Color(0x6603060E)
          : const Color(0x1A162036),
      offset: const Offset(0, 1),
      blurRadius: 2,
    ),
  ];
  static List<BoxShadow> level2(Brightness brightness) => [
    BoxShadow(
      color: brightness == Brightness.dark
          ? const Color(0x8003060E)
          : const Color(0x24162036),
      offset: const Offset(0, 8),
      blurRadius: 24,
    ),
  ];
  static List<BoxShadow> level3(Brightness brightness) => [
    BoxShadow(
      color: brightness == Brightness.dark
          ? const Color(0x9903060E)
          : const Color(0x33162036),
      offset: const Offset(0, 24),
      blurRadius: 64,
    ),
  ];
  static List<BoxShadow> cardHover(Color glowColor) => [
    BoxShadow(
      color: glowColor.withValues(alpha: .12),
      blurRadius: 12,
      offset: const Offset(0, 4),
    ),
  ];
  static List<BoxShadow> subtleDepth() => level2(Brightness.dark);
}

abstract final class AppGradients {
  static const LinearGradient posterCardMask = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0, .45, .75, 1],
    colors: [
      Color(0x000B0C0F),
      Color(0x1A0B0C0F),
      Color(0x990B0C0F),
      Color(0xF00B0C0F),
    ],
  );
}
