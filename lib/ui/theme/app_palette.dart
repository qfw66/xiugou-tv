import 'package:flutter/material.dart';

import '../../core/settings/models/appearance_preferences.dart';
import '../../core/settings/models/custom_theme_style.dart';

/// A 幕布的语义色；旧字段仅作为角色别名，避免迁移期间出现两套选中语义。
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    this.classicBrightness,
    this.brightness = Brightness.dark,
    this.semanticOverrides = const {},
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
  final Brightness? classicBrightness;
  bool get classic => classicBrightness != null;
  final Brightness brightness;
  final Map<String, Color> semanticOverrides;
  bool get hasOverrides => semanticOverrides.isNotEmpty;
  bool get _light => brightness == Brightness.light;

  Color get focus => selectionInk;
  Color get selectionOutline =>
      semanticOverrides['selectionOutline'] ?? (_light ? const Color(0xFF759EE6) : const Color(0xFF627BA8));
  Color get background => bg;
  Color get panel => s1;
  Color get card => s2;
  Color get raised => s3;
  Color get border => semanticOverrides['border'] ?? (classic
      ? (_light ? const Color(0xFFE2E2EA) : const Color(0xFF262634))
      : line);
  Color get borderSubtle => line;
  Color get borderStrong => lineStrong;
  Color get divider => line;
  Color get textTitle =>
      semanticOverrides['textTitle'] ?? (classic ? (_light ? const Color(0xFF14141A) : Colors.white) : t1);
  Color get textMain => t1;
  Color get textBody => t2;
  Color get textSub => semanticOverrides['textSub'] ?? (classic
      ? (_light ? const Color(0xFF5B5B6C) : const Color(0xFFA2A2B0))
      : t3);
  Color get textDim => t3;
  Color get accentInk => ink;
  Color get selectionInk => semanticOverrides['selectionInk'] ?? (classic
      ? (_light ? const Color(0xFF1D4ED8) : const Color(0xFF83C4FF))
      : ink);
  Color get accentWash => wash;
  Color get selectionFill => semanticOverrides['selectionFill'] ?? (classic
      ? (_light ? const Color(0xFFC5D9F8) : const Color(0xFF163A60))
      : wash);
  Color get onSelectionInk => semanticOverrides['onSelectionInk'] ?? (classic && _light ? Colors.white : bg);
  Color get hover => semanticOverrides['hover'] ?? (classic
      ? (_light ? const Color(0xFFEDEDF3) : const Color(0xFF2A2A38))
      : s3);
  Color get pressed => semanticOverrides['pressed'] ?? (classic
      ? (_light ? const Color(0xFFE3E3EC) : const Color(0xFF323242))
      : wash);
  Color get playerChrome => semanticOverrides['playerChrome'] ?? (classic
      ? (_light ? const Color(0xE6FFFFFF) : const Color(0xCC000000))
      : AppOverlay.panel);
  Color get playerText => semanticOverrides['playerText'] ?? (classic
      ? (_light ? const Color(0xFF1B1B22) : Colors.white)
      : AppOverlay.foreground);
  Color get playerMenu => classic
      ? raised
      : ThemeData.estimateBrightnessForColor(playerChrome) == Brightness.light
      ? pop
      : AppPalette.dark.pop;
  Color get glassBorder => semanticOverrides['glassBorder'] ?? (classic
      ? (_light ? const Color(0x12000000) : const Color(0x1FFFFFFF)) : lineStrong);
  Color get sidebarBackground => semanticOverrides['sidebarBackground'] ??
      (classic && !_light ? const Color(0xFF131318) : s1);
  Color get glassPill => semanticOverrides['glassPill'] ??
      (classic ? const Color(0x99000000) : AppOverlay.chip);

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
    brightness: Brightness.light,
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

  /// v1.2.0 d57c239 的真实色值，映射到当前语义角色。
  static const classicDark = AppPalette(
    classicBrightness: Brightness.dark,
    brightness: Brightness.dark,
    bg: Color(0xFF101014),
    s1: Color(0xFF15151E),
    s2: Color(0xFF1B1B25),
    s3: Color(0xFF202026),
    pop: Color(0xFF15151E),
    raise: Color(0xFF202026),
    line: Color(0xFF242430),
    lineStrong: Color(0xFF2E2E3C),
    ctl: Color(0xFF9292A0),
    t1: Color(0xFFE6E6F0),
    t2: Color(0xFFBCBCCA),
    t3: Color(0xFF9292A0),
    accent: Color(0xFF414A5B),
    accentHover: Color(0xFF323242),
    onAccent: Colors.white,
    ink: Color(0xFF94A3B8),
    wash: Color(0xFF232632),
    danger: Color(0xFFF05252),
    dangerFill: Color(0xFFD32F2F),
    onDanger: Colors.white,
    success: Color(0xFF4CAF50),
    warning: Color(0xFFFFB300),
    live: Color(0xFFF05252),
    scrim: Color(0x8C000000),
    sourceInputSelection: Color(0xFF3568AD),
  );

  static const classicLight = AppPalette(
    classicBrightness: Brightness.light,
    brightness: Brightness.light,
    bg: Color(0xFFF5F5F8),
    s1: Colors.white,
    s2: Colors.white,
    s3: Color(0xFFF0F0F5),
    pop: Colors.white,
    raise: Color(0xFFF0F0F5),
    line: Color(0xFFE8E8EF),
    lineStrong: Color(0xFFD2D2DC),
    ctl: Color(0xFF6A6A7C),
    t1: Color(0xFF1B1B22),
    t2: Color(0xFF3A3A46),
    t3: Color(0xFF6A6A7C),
    accent: Color(0xFFD8E3F8),
    accentHover: Color(0xFFE3E3EC),
    onAccent: Color(0xFF2A3550),
    ink: Color(0xFF334155),
    wash: Color(0xFFE4EBFA),
    danger: Color(0xFFC62828),
    dangerFill: Color(0xFFC62828),
    onDanger: Colors.white,
    success: Color(0xFF2E7D32),
    warning: Color(0xFF925800),
    live: Color(0xFFC62828),
    scrim: Color(0x8CFFFFFF),
    sourceInputSelection: Color(0xFF6688CC),
  );

  static const liquidGlassDark = AppPalette(
    brightness: Brightness.dark,
    bg: Color(0xFF0A0C10),
    s1: Color(0x7A1C2029),
    s2: Color(0xB8212631),
    s3: Color(0xD42A303E),
    pop: Color(0xF5151820),
    raise: Color(0xE8242934),
    line: Color(0x22FFFFFF),
    lineStrong: Color(0x47FFFFFF),
    ctl: Color(0xFF8B95A5),
    t1: Color(0xFFF6F7F9),
    t2: Color(0xFFC0C6D0),
    t3: Color(0xFF9AA3B2),
    accent: Color(0xFF60A5FA),
    accentHover: Color(0xFF93C5FD),
    onAccent: Color(0xFF081426),
    ink: Color(0xFF82B8FF),
    wash: Color(0x2660A5FA),
    danger: Color(0xFFFF8F96),
    dangerFill: Color(0xFFC93542),
    onDanger: Colors.white,
    success: Color(0xFF5DD8A0),
    warning: Color(0xFFFFCA6B),
    live: Color(0xFFFF5A67),
    scrim: Color(0x9405070B),
    sourceInputSelection: Color(0xFF2D5B8E),
  );

  static const liquidGlassLight = AppPalette(
    brightness: Brightness.light,
    bg: Color(0xFFF4F5F8),
    s1: Color(0xC2FFFFFF),
    s2: Color(0xE6F8F9FB),
    s3: Color(0xF5FFFFFF),
    pop: Color(0xFAFFFFFF),
    raise: Color(0xF2FFFFFF),
    line: Color(0x24161B26),
    lineStrong: Color(0x47161B26),
    ctl: Color(0xFF646E7E),
    t1: Color(0xFF11141A),
    t2: Color(0xFF474F5E),
    t3: Color(0xFF565F70),
    accent: Color(0xFF0A66D6),
    accentHover: Color(0xFF0854B2),
    onAccent: Colors.white,
    ink: Color(0xFF0A66D6),
    wash: Color(0x1E0A66D6),
    danger: Color(0xFFB3262E),
    dangerFill: Color(0xFFC8323D),
    onDanger: Colors.white,
    success: Color(0xFF156E49),
    warning: Color(0xFF8A5600),
    live: Color(0xFFC82D39),
    scrim: Color(0x700A0C10),
    sourceInputSelection: Color(0xFF7CA7DF),
  );

  static AppPalette forProfile(
    AppearanceProfile profile,
    Brightness brightness,
  ) => switch ((profile, brightness)) {
    (AppearanceProfile.classic, Brightness.dark) => classicDark,
    (AppearanceProfile.classic, Brightness.light) => classicLight,
    (AppearanceProfile.popular, Brightness.dark) => dark,
    (AppearanceProfile.popular, Brightness.light) => light,
    (AppearanceProfile.liquidGlass, Brightness.dark) => liquidGlassDark,
    (AppearanceProfile.liquidGlass, Brightness.light) => liquidGlassLight,
  };

  /// Full effective roles, including the classic aliases consumed by widgets.
  Map<String, int> toSemanticColors() => {
    'bg': bg.toARGB32(), 's1': s1.toARGB32(), 's2': s2.toARGB32(),
    's3': s3.toARGB32(), 'pop': pop.toARGB32(), 'raise': raise.toARGB32(),
    'line': line.toARGB32(), 'lineStrong': lineStrong.toARGB32(), 'ctl': ctl.toARGB32(),
    't1': t1.toARGB32(), 't2': t2.toARGB32(), 't3': t3.toARGB32(),
    'accent': accent.toARGB32(), 'accentHover': accentHover.toARGB32(),
    'onAccent': onAccent.toARGB32(), 'ink': ink.toARGB32(), 'wash': wash.toARGB32(),
    'danger': danger.toARGB32(), 'dangerFill': dangerFill.toARGB32(),
    'onDanger': onDanger.toARGB32(), 'success': success.toARGB32(),
    'warning': warning.toARGB32(), 'live': live.toARGB32(), 'scrim': scrim.toARGB32(),
    'sourceInputSelection': sourceInputSelection.toARGB32(),
    'selectionOutline': selectionOutline.toARGB32(), 'border': border.toARGB32(),
    'textTitle': textTitle.toARGB32(), 'textSub': textSub.toARGB32(),
    'selectionInk': selectionInk.toARGB32(), 'selectionFill': selectionFill.toARGB32(),
    'onSelectionInk': onSelectionInk.toARGB32(), 'hover': hover.toARGB32(),
    'pressed': pressed.toARGB32(), 'playerChrome': playerChrome.toARGB32(),
    'playerText': playerText.toARGB32(), 'glassBorder': glassBorder.toARGB32(),
    'sidebarBackground': sidebarBackground.toARGB32(), 'glassPill': glassPill.toARGB32(),
  };

  static AppPalette fromStyle(CustomThemeStyle style, AppearanceProfile profile, Brightness brightness) {
    final colors = brightness == Brightness.light ? style.light : style.dark;
    Color color(String name) => Color(colors[name]!);
    return AppPalette(
      brightness: brightness,
      classicBrightness: profile == AppearanceProfile.classic ? brightness : null,
      semanticOverrides: Map.unmodifiable(colors.map((key, value) => MapEntry(key, Color(value)))),
      bg: color('bg'), s1: color('s1'), s2: color('s2'), s3: color('s3'),
      pop: color('pop'), raise: color('raise'), line: color('line'),
      lineStrong: color('lineStrong'), ctl: color('ctl'), t1: color('t1'),
      t2: color('t2'), t3: color('t3'), accent: color('accent'),
      accentHover: color('accentHover'), onAccent: color('onAccent'),
      ink: color('ink'), wash: color('wash'), danger: color('danger'),
      dangerFill: color('dangerFill'), onDanger: color('onDanger'),
      success: color('success'), warning: color('warning'), live: color('live'),
      scrim: color('scrim'), sourceInputSelection: color('sourceInputSelection'),
    );
  }

  static AppPalette of(BuildContext context) =>
      Theme.of(context).extension<AppPalette>() ?? dark;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! AppPalette || brightness != other.brightness ||
        classicBrightness != other.classicBrightness) {
      return false;
    }
    final colors = toSemanticColors(), otherColors = other.toSemanticColors();
    return colors.entries.every((entry) => otherColors[entry.key] == entry.value);
  }

  @override
  int get hashCode => Object.hash(brightness, classicBrightness,
      Object.hashAll(toSemanticColors().values));

  @override
  AppPalette copyWith() => this;

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppPalette(
      classicBrightness: t < .5 ? classicBrightness : other.classicBrightness,
      brightness: t < .5 ? brightness : other.brightness,
      semanticOverrides: {
        for (final key in {...semanticOverrides.keys, ...other.semanticOverrides.keys})
          key: mix(Color(toSemanticColors()[key]!), Color(other.toSemanticColors()[key]!)),
      },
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
  Color get glassBorder => palette.glassBorder;
  Color get sidebarBackground => palette.sidebarBackground;
  Color get glassPill => palette.glassPill;
}
