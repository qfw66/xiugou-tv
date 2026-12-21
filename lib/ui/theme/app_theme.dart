import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../../core/settings/models/appearance_preferences.dart';
import '../../core/settings/models/custom_theme_style.dart';
import 'app_appearance.dart';
import 'app_palette.dart';
import 'app_tokens.dart';
import 'classic_app_theme.dart';

final _appThemeCache = <(Brightness, AppPalette, AppearanceProfile, CustomThemeStyle?, TargetPlatform), ThemeData>{};

/// Material 存量控件与新组件共享字号、边界和交互色。
ThemeData buildAppTheme({
  required Brightness brightness,
  required AppPalette palette,
  AppearanceProfile profile = AppearanceProfile.popular,
  CustomThemeStyle? style,
}) {
  final cacheKey = (brightness, palette, profile, style, defaultTargetPlatform);
  final cached = _appThemeCache[cacheKey];
  if (cached != null) return cached;
  final built = _buildAppThemeUncached(
    brightness: brightness,
    palette: palette,
    profile: profile,
    style: style,
  );
  if (_appThemeCache.length >= 16) {
    _appThemeCache.remove(_appThemeCache.keys.first);
  }
  _appThemeCache[cacheKey] = built;
  return built;
}

ThemeData _buildAppThemeUncached({
  required Brightness brightness,
  required AppPalette palette,
  AppearanceProfile profile = AppearanceProfile.popular,
  CustomThemeStyle? style,
}) {
  if (style != null) {
    palette = AppPalette.fromStyle(style, profile, brightness);
  } else if (profile == AppearanceProfile.liquidGlass) {
    palette = AppPalette.forProfile(profile, brightness);
  }
  if (profile == AppearanceProfile.classic) {
    return buildClassicAppTheme(
      brightness: brightness,
      paletteOverride: style == null && !palette.classic
          ? AppPalette.forProfile(profile, brightness) : palette,
      style: style,
    );
  }
  final glass = profile == AppearanceProfile.liquidGlass;
  TextStyle text(
    double size,
    double height, {
    FontWeight weight = FontWeight.w400,
    Color? color,
    double? spacing,
  }) => TextStyle(
    fontFamily: AppType.family,
    fontFamilyFallback: AppType.fallback,
    fontSize: size,
    height: height / size,
    fontWeight: weight,
    color: color ?? palette.t1,
    letterSpacing: spacing,
    fontFeatures: AppType.numbers,
  );
  final textTheme = TextTheme(
    displayLarge: text(
      AppType.display,
      46,
      weight: FontWeight.w700,
      spacing: -.4,
    ),
    displayMedium: text(
      AppType.display,
      46,
      weight: FontWeight.w700,
      spacing: -.4,
    ),
    displaySmall: text(
      AppType.display,
      46,
      weight: FontWeight.w700,
      spacing: -.4,
    ),
    headlineLarge: text(AppType.h1, 32, weight: FontWeight.w700),
    headlineMedium: text(AppType.h1, 32, weight: FontWeight.w700),
    headlineSmall: text(AppType.h2, 24, weight: FontWeight.w600),
    titleLarge: text(glass ? 21 : AppType.h2, glass ? 28 : 24, weight: FontWeight.w600),
    titleMedium: text(AppType.title, 21, weight: FontWeight.w600),
    titleSmall: text(AppType.title, 21, weight: FontWeight.w600),
    bodyLarge: text(AppType.body, 22),
    bodyMedium: text(AppType.body, 22),
    bodySmall: text(AppType.caption, 18, color: palette.t3),
    labelLarge: text(AppType.label, 18, weight: FontWeight.w500),
    labelMedium: text(AppType.label, 18, weight: FontWeight.w500),
    labelSmall: text(AppType.caption, 18),
  );
  final scheme = ColorScheme(
    brightness: brightness,
    primary: palette.accent,
    onPrimary: palette.onAccent,
    secondary: palette.ink,
    onSecondary: palette.onSelectionInk,
    error: palette.dangerFill,
    onError: palette.onDanger,
    surface: palette.s1,
    onSurface: palette.t1,
    surfaceContainer: palette.s1,
    surfaceContainerLow: palette.s1,
    surfaceContainerHigh: palette.s2,
    surfaceContainerHighest: palette.s3,
    outline: palette.ctl,
    outlineVariant: palette.lineStrong,
    onSurfaceVariant: palette.t2,
  );
  final baseButton = ButtonStyle(
    animationDuration: Duration.zero,
    textStyle: WidgetStatePropertyAll(textTheme.labelLarge),
    minimumSize: const WidgetStatePropertyAll(Size(36, 36)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    ),
    shape: const WidgetStatePropertyAll(StadiumBorder()),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    overlayColor: WidgetStateProperty.fromMap({
      WidgetState.pressed: palette.ink.withValues(alpha: .12),
      WidgetState.hovered: palette.s3,
      WidgetState.any: Colors.transparent,
    }),
    side: WidgetStateProperty.fromMap({
      WidgetState.focused: BorderSide(color: palette.focus, width: 2),
      WidgetState.any: BorderSide.none,
    }),
  );
  OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(glass ? 13 : AppRadii.sm),
        borderSide: BorderSide(color: color, width: width),
      );
  return ThemeData(
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: palette.bg,
    canvasColor: palette.s1,
    dividerColor: palette.line,
    fontFamily: AppType.family,
    fontFamilyFallback: AppType.fallback,
    textTheme: textTheme,
    iconTheme: IconThemeData(color: palette.t2, size: 20),
    disabledColor: palette.t3,
    splashFactory: NoSplash.splashFactory,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: palette.s2,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: inputBorder(palette.ctl),
      enabledBorder: inputBorder(palette.ctl),
      disabledBorder: inputBorder(palette.lineStrong),
      focusedBorder: inputBorder(palette.focus, 2),
      errorBorder: inputBorder(palette.danger),
      focusedErrorBorder: inputBorder(palette.danger, 2),
      hintStyle: textTheme.bodyMedium!.copyWith(color: palette.t3),
      labelStyle: textTheme.labelLarge!.copyWith(color: palette.t2),
      errorStyle: textTheme.bodySmall!.copyWith(color: palette.danger),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: palette.pop,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(glass ? 28 : AppRadii.lg),
        side: BorderSide(color: palette.lineStrong),
      ),
      titleTextStyle: textTheme.titleLarge,
      contentTextStyle: textTheme.bodyMedium,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: palette.pop,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      menuPadding: const EdgeInsets.all(6),
      textStyle: textTheme.labelLarge,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(glass ? 16 : AppRadii.md),
        side: BorderSide(color: palette.lineStrong),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(palette.pop),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(8),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(glass ? 16 : AppRadii.md),
          ),
        ),
        side: WidgetStatePropertyAll(BorderSide(color: palette.lineStrong)),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: palette.ink,
      selectionColor: palette.wash,
      selectionHandleColor: palette.ink,
    ),
    textButtonTheme: TextButtonThemeData(
      style: baseButton.copyWith(
        foregroundColor: WidgetStateProperty.fromMap({
          WidgetState.disabled: palette.t3,
          WidgetState.any: palette.ink,
        }),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: baseButton.copyWith(
        backgroundColor: WidgetStatePropertyAll(palette.s2),
        foregroundColor: WidgetStateProperty.fromMap({
          WidgetState.disabled: palette.t3,
          WidgetState.any: palette.t1,
        }),
        side: WidgetStateProperty.fromMap({
          WidgetState.focused: BorderSide(color: palette.focus, width: 2),
          WidgetState.any: BorderSide(color: palette.lineStrong),
        }),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: baseButton.copyWith(
        backgroundColor: WidgetStateProperty.fromMap({
          WidgetState.disabled: palette.s3,
          WidgetState.pressed: Color.alphaBlend(
            palette.ink.withValues(alpha: .12),
            palette.accent,
          ),
          WidgetState.hovered: palette.accentHover,
          WidgetState.any: palette.accent,
        }),
        foregroundColor: WidgetStateProperty.fromMap({
          WidgetState.disabled: palette.t3,
          WidgetState.any: palette.onAccent,
        }),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.fromMap({
        WidgetState.disabled: palette.t3,
        WidgetState.selected: palette.ink,
        WidgetState.any: palette.t2,
      }),
      trackColor: WidgetStateProperty.fromMap({
        WidgetState.selected: palette.wash,
        WidgetState.any: palette.s2,
      }),
      trackOutlineColor: WidgetStateProperty.fromMap({
        WidgetState.selected: palette.ink,
        WidgetState.any: palette.ctl,
      }),
      overlayColor: WidgetStateProperty.fromMap({
        WidgetState.disabled: Colors.transparent,
        WidgetState.pressed: palette.ink.withValues(alpha: .12),
        WidgetState.focused: palette.ink.withValues(alpha: .12),
        WidgetState.hovered: palette.ink.withValues(alpha: .08),
        WidgetState.any: Colors.transparent,
      }),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: palette.ink,
      inactiveTrackColor: palette.lineStrong,
      thumbColor: palette.ink,
      overlayColor: palette.ink.withValues(alpha: .12),
      valueIndicatorColor: palette.t1,
      valueIndicatorTextStyle: textTheme.bodySmall!.copyWith(color: palette.bg),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: palette.ink),
    tooltipTheme: TooltipThemeData(
      exitDuration: Duration.zero,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      textStyle: textTheme.bodySmall!.copyWith(color: palette.bg),
      decoration: BoxDecoration(
        color: palette.t1,
        borderRadius: BorderRadius.circular(AppRadii.xs),
      ),
    ),
    extensions: [palette, AppAppearance(profile)],
  );
}
