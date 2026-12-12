import 'package:flutter/material.dart';

import '../../core/settings/models/appearance_preferences.dart';
import '../../core/settings/models/custom_theme_style.dart';
import 'app_palette.dart';

/// Null preserves every built-in profile's exact Material defaults.
CustomThemeStyle? resolveThemeStyle(
  AppearancePreferences preferences, {
  AppearanceProfile profile = AppearanceProfile.popular,
}) => switch (preferences.themeSelection) {
  AppThemeSelection.defaultTheme => null,
  AppThemeSelection.custom => preferences.customTheme,
};

/// Export the actual effective roles for both brightnesses of this layout.
CustomThemeStyle exportThemeStyle(
  AppearancePreferences preferences, {
  AppearanceProfile profile = AppearanceProfile.popular,
}) =>
    resolveThemeStyle(preferences, profile: profile) ??
    CustomThemeStyle(
      light: AppPalette.forProfile(
        profile,
        Brightness.light,
      ).toSemanticColors(),
      dark: AppPalette.forProfile(profile, Brightness.dark).toSemanticColors(),
    );
