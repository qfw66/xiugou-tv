import 'package:flutter/material.dart';

/// A 幕布的语义色；旧字段仅作为角色别名，避免迁移期间出现两套选中语义。
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.bg,
    required this.s1,
    required this.s2,
    required this.s3,
    required this.pop,
    required this.raise,
    required this.line,
    required this.lineStrong,
    required this.ctl,
    required this.t1,
    required this.t2,
    required this.t3,
    required this.accent,
    required this.accentHover,
    required this.onAccent,
    required this.ink,
    required this.wash,
    required this.danger,
    required this.dangerFill,
    required this.onDanger,
    required this.success,
    required this.warning,
    required this.live,
    required this.scrim,
    required this.sourceInputSelection,
  });

  final Color bg, s1, s2, s3, pop, raise, line, lineStrong, ctl;
  final Color t1, t2, t3, accent, accentHover, onAccent, ink, wash;
  final Color danger, dangerFill, onDanger, success, warning, live, scrim;
  final Color sourceInputSelection;

  Color get focus => ink;
  Color get selectionOutline => bg == light.bg
      ? const Color(0xFF759EE6)
      : const Color(0xFF627BA8);
  Color get background => bg;
  Color get panel => s1;
  Color get card => s2;
  Color get raised => s3;
  Color get border => line;
  Color get borderSubtle => line;
  Color get borderStrong => lineStrong;
  Color get divider => line;
  Color get textTitle => t1;
  Color get textMain => t1;
  Color get textBody => t2;
  Color get textSub => t3;
  Color get textDim => t3;
  Color get accentInk => ink;
  Color get selectionInk => ink;
  Color get accentWash => wash;
  Color get selectionFill => wash;
  Color get onSelectionInk => bg;
  Color get hover => s3;
  Color get pressed => wash;
  Color get playerChrome => AppOverlay.panel;
  Color get playerText => AppOverlay.foreground;

  static const windowCloseHover = Color(0xFFE81123);

  static const dark = AppPalette(
    bg: Color(0xFF0B0C0F),
    s1: Color(0xFF121419),
    s2: Color(0xFF191C22),
    s3: Color(0xFF22262E),
    pop: Color(0xFF191C22),
    raise: Color(0xFF2C313B),
    line: Color(0xFF23272F),
    lineStrong: Color(0xFF343A45),
    ctl: Color(0xFF6B7482),
    t1: Color(0xFFF2F4F7),
    t2: Color(0xFFB4BCC8),
    t3: Color(0xFF8791A0),
    accent: Color(0xFFF2F4F7),
    accentHover: Color(0xFFFFFFFF),
    onAccent: Color(0xFF0B0C0F),
    ink: Color(0xFF9EC1FF),
    wash: Color(0xFF18263D),
    danger: Color(0xFFFF7B7B),
    dangerFill: Color(0xFFD43C3C),
    onDanger: Color(0xFFFFFFFF),
    success: Color(0xFF5FD39A),
    warning: Color(0xFFF2C14E),
    live: Color(0xFFD92D2D),
    scrim: Color(0xB8040508),
    sourceInputSelection: Color(0xFF386EB5),
  );

  static const light = AppPalette(
    bg: Color(0xFFF4F5F7),
    s1: Color(0xFFFFFFFF),
    s2: Color(0xFFECEEF2),
    s3: Color(0xFFE3E6EC),
    pop: Color(0xFFFFFFFF),
    raise: Color(0xFFFFFFFF),
    line: Color(0xFFE1E4EA),
    lineStrong: Color(0xFFC9CED8),
    ctl: Color(0xFF7A8494),
    t1: Color(0xFF14171C),
    t2: Color(0xFF454D5A),
    t3: Color(0xFF5A6372),
    accent: Color(0xFF14171C),
    accentHover: Color(0xFF2B313B),
    onAccent: Color(0xFFFFFFFF),
    ink: Color(0xFF1F5FD1),
    wash: Color(0xFFDFEAFF),
    danger: Color(0xFFC0282D),
    dangerFill: Color(0xFFC9302F),
    onDanger: Color(0xFFFFFFFF),
    success: Color(0xFF136C41),
    warning: Color(0xFF855600),
    live: Color(0xFFD92D2D),
    scrim: Color(0x7A141820),
    sourceInputSelection: Color(0xFF6688CC),
  );

  static AppPalette of(BuildContext context) =>
      Theme.of(context).extension<AppPalette>() ?? dark;

  @override
  AppPalette copyWith() => this;

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppPalette(
      bg: mix(bg, other.bg),
      s1: mix(s1, other.s1),
      s2: mix(s2, other.s2),
      s3: mix(s3, other.s3),
      pop: mix(pop, other.pop),
      raise: mix(raise, other.raise),
      line: mix(line, other.line),
      lineStrong: mix(lineStrong, other.lineStrong),
      ctl: mix(ctl, other.ctl),
      t1: mix(t1, other.t1),
      t2: mix(t2, other.t2),
      t3: mix(t3, other.t3),
      accent: mix(accent, other.accent),
      accentHover: mix(accentHover, other.accentHover),
      onAccent: mix(onAccent, other.onAccent),
      ink: mix(ink, other.ink),
      wash: mix(wash, other.wash),
      danger: mix(danger, other.danger),
      dangerFill: mix(dangerFill, other.dangerFill),
      onDanger: mix(onDanger, other.onDanger),
      success: mix(success, other.success),
      warning: mix(warning, other.warning),
      live: mix(live, other.live),
      scrim: mix(scrim, other.scrim),
      sourceInputSelection: mix(
        sourceInputSelection,
        other.sourceInputSelection,
      ),
    );
  }
}

/// 压在海报、剧照、视频上的颜色不随页面明暗变化，也不使用实时模糊。
abstract final class AppOverlay {
  static const foreground = Color(0xFFF2F4F7);
  static const ink = Color(0xFF0B0C0F);
  static const fill = Color(0x1FFFFFFF);
  static const fillHover = Color(0x38FFFFFF);
  static const line = Color(0x47FFFFFF);
  static const track = Color(0x38FFFFFF);
  static const buffer = Color(0x6BFFFFFF);
  static const chip = Color(0xAD080A0E);
  static const panel = Color(0xF00E1015);
  static const star = Color(0xFFF2C14E);
  static const scrim = Color(0xB8040508);
}

extension AppPaletteContext on BuildContext {
  AppPalette get palette => AppPalette.of(this);
  Color get glassBorder => palette.lineStrong;
  Color get sidebarBackground => palette.s1;
  Color get glassPill => AppOverlay.chip;
}
