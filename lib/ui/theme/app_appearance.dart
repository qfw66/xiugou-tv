import 'package:flutter/material.dart';

import '../../core/settings/models/appearance_preferences.dart';

/// 本次运行的布局与材质策略；由启动时冻结的 profile 构建主题。
@immutable
class AppAppearance extends ThemeExtension<AppAppearance> {
  const AppAppearance(this.profile);

  final AppearanceProfile profile;
  bool get isClassic => profile == AppearanceProfile.classic;
  bool get isLiquidGlass => profile == AppearanceProfile.liquidGlass;
  bool get usesCurtain => !isClassic;
  bool get usesCinematicDetails => !isClassic;

  static AppAppearance of(BuildContext context) =>
      Theme.of(context).extension<AppAppearance>() ??
      const AppAppearance(AppearanceProfile.popular);

  @override
  AppAppearance copyWith({AppearanceProfile? profile}) =>
      AppAppearance(profile ?? this.profile);

  @override
  AppAppearance lerp(covariant AppAppearance? other, double t) =>
      other == null || t < .5 ? this : other;
  @override
  bool operator ==(Object other) =>
      other is AppAppearance && profile == other.profile;

  @override
  int get hashCode => profile.hashCode;
}

/// v1.2.0 的几何与字级；不改动流行版使用的全局令牌。
abstract final class ClassicTokens {
  static const double xsRadius = 4;
  static const double smallRadius = 8;
  static const double mediumRadius = 12;
  static const double largeRadius = 16;
  static const double body = 12;
  static const double label = 13;
  static const double title = 14;
  static const double section = 16;
  static const double heading = 18;
  static const double pageTitle = 20;
  static const double display = 38;
  static const Duration motionExit = Duration(milliseconds: 140);
  static const Duration rowScroll = Duration(milliseconds: 350);
  static const Curve ease = Curves.easeOutCubic;
}
