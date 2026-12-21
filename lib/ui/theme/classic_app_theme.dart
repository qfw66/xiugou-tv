import 'package:flutter/material.dart';

import '../../core/settings/models/appearance_preferences.dart';
import '../../core/settings/models/custom_theme_style.dart';
import 'app_appearance.dart';
import 'app_palette.dart';
import 'app_tokens.dart';

/// 适配 v1.2.0 d57c239 的 AppTheme；保留旧 Material 尺寸与 Segoe UI 字体。
ThemeData buildClassicAppTheme({
  required Brightness brightness,
  AppPalette? paletteOverride,
  CustomThemeStyle? style,
}) {
  final palette = style != null
      ? AppPalette.fromStyle(style, AppearanceProfile.classic, brightness)
      : paletteOverride ?? AppPalette.forProfile(AppearanceProfile.classic, brightness);
  const typography = TextStyle(
    fontFamily: AppType.family,
    fontFamilyFallback: AppType.fallback,
  );
  final scheme = ColorScheme(
    brightness: brightness,
    primary: palette.accent,
    onPrimary: palette.onAccent,
    secondary: palette.accent,
    onSecondary: palette.onAccent,
    error: palette.danger,
    onError: palette.hasOverrides ? palette.onDanger : Colors.white,
    surface: palette.card,
    onSurface: palette.textMain,
  );
  return ThemeData(
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: palette.background,
    canvasColor: palette.panel,
    dividerColor: palette.divider,
    dialogTheme: DialogThemeData(
      backgroundColor: palette.panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ClassicTokens.largeRadius),
        side: BorderSide(color: palette.divider),
      ),
      titleTextStyle: typography.copyWith(
        color: palette.textTitle,
        fontSize: ClassicTokens.heading,
        fontWeight: FontWeight.w600,
      ),
      contentTextStyle: typography.copyWith(
        color: palette.textBody,
        fontSize: ClassicTokens.title,
        height: 1.5,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: palette.panel,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      menuPadding: const EdgeInsets.all(6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ClassicTokens.mediumRadius),
        side: BorderSide(color: palette.divider),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(palette.panel),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(8),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ClassicTokens.mediumRadius),
          ),
        ),
        side: WidgetStatePropertyAll(BorderSide(color: palette.divider)),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: palette.selectionInk,
      selectionColor: palette.hasOverrides ? palette.selectionFill : brightness == Brightness.dark
          ? const Color(0xFF1A2B43)
          : const Color(0xFFE7EFFF),
      selectionHandleColor: palette.selectionInk,
    ),
    fontFamily: AppType.family,
    fontFamilyFallback: AppType.fallback,
    textTheme: palette.hasOverrides
        ? ThemeData(brightness: brightness).textTheme.apply(
            bodyColor: palette.t1, displayColor: palette.textTitle)
        : null,
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: palette.accentInk),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(foregroundColor: palette.accentInk),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty<Color?>.fromMap({
        WidgetState.disabled: null,
        WidgetState.selected: scheme.onPrimary,
        WidgetState.any: scheme.onSurface,
      }),
      overlayColor: WidgetStateProperty<Color?>.fromMap({
        WidgetState.disabled: null,
        WidgetState.pressed: palette.accentInk.withValues(alpha: .12),
        WidgetState.focused: palette.accentInk.withValues(alpha: .12),
        WidgetState.hovered: palette.accentInk.withValues(alpha: .08),
        WidgetState.any: null,
      }),
    ),
    tooltipTheme: const TooltipThemeData(exitDuration: Duration.zero),
    extensions: [palette, const AppAppearance(AppearanceProfile.classic)],
  );
}
