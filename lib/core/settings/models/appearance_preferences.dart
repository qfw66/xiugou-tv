import 'dart:convert';
import 'custom_theme_style.dart';

import 'mdblist_preferences.dart';
import 'tmdb_preferences.dart';

/// 主题模式（持久化用 `dark|light|system`）。
enum AppThemeMode {
  dark('深色'),
  light('浅色'),
  system('跟随系统');

  const AppThemeMode(this.label);

  final String label;

  static AppThemeMode? tryParse(Object? raw) {
    if (raw is! String) return null;
    for (final mode in AppThemeMode.values) {
      if (mode.name == raw) return mode;
    }
    return null;
  }
}

/// 主界面样式。选择只在下一次启动时应用。
enum AppearanceProfile {
  classic('经典版'),
  popular('流行版'),
  liquidGlass('Liquid Glass');

  const AppearanceProfile(this.label);
  final String label;

  static AppearanceProfile? tryParse(Object? raw) {
    if (raw is! String) return null;
    for (final profile in values) {
      if (profile.name == raw) return profile;
    }
    return null;
  }
}

/// 外观偏好：样式、主题、壁纸与 TMDB。
///
/// 持久化于应用数据目录的 `appearance_preferences.json`。
/// `profile` 缺省为流行版；仅在缺省且旧主题为液态玻璃时迁移为玻璃样式。
/// `themeMode` 缺省跟随系统，兼容 version 1，写入一律为 version 2。
///
/// 壁纸只存**文件名**（形如 `current.jpg`）：图片本体由 `WallpaperStore`
/// 复制到 `wallpaper/` 子目录，因此用户移动 / 删除原图不会让壁纸失效；
/// 「恢复默认」只删副本，**不触碰用户原图**。
///
/// 读取规则：版本 / 顶层结构 / 字段类型非法时抛出 [FormatException]（调用方保留原文件）。
class AppearancePreferences {
  static const int formatVersion = 2;

  /// 可读取的历史版本：1 没有主题字段。
  static const Set<int> readableVersions = {1, 2};

  /// 文件名允许的字符集：不含路径分隔符，配合 `WallpaperStore` 的目录约束。
  static final RegExp fileNamePattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

  /// 当前壁纸副本的文件名（相对 `wallpaper/` 目录）；null 表示使用默认背景。
  final String? wallpaperFileName;

  /// 主题模式；未选择时跟随系统。
  final AppThemeMode themeMode;

  /// 保存给下次启动；不是当前运行采用的样式。
  final AppearanceProfile profile;
  final bool sidebarCollapsed;
  final bool embyContinueExpanded;
  final MdblistPreferences mdblist;
  final TmdbPreferences tmdb;
  final AppThemeSelection themeSelection;
  final CustomThemeStyle? customTheme;

  /// Damaged inline theme data is retained through unrelated preference edits.
  /// Only an explicit theme save/reset replaces it; reading never rewrites files.
  final Map<String, dynamic>? damagedThemeFields;
  final String? themeWarning;

  const AppearancePreferences({
    this.wallpaperFileName,
    this.themeMode = AppThemeMode.system,
    this.profile = AppearanceProfile.popular,
    this.sidebarCollapsed = false,
    this.embyContinueExpanded = false,
    this.tmdb = const TmdbPreferences(),
    this.mdblist = const MdblistPreferences(),
    this.themeSelection = AppThemeSelection.defaultTheme,
    this.customTheme,
    this.damagedThemeFields,
    this.themeWarning,
  });
  /// 未设置壁纸（默认外观）。
  static const AppearancePreferences none = AppearancePreferences();

  bool get hasWallpaper =>
      wallpaperFileName != null && wallpaperFileName!.isNotEmpty;

  AppearancePreferences withWallpaper(String? fileName) =>
      AppearancePreferences(
        wallpaperFileName: fileName,
        profile: profile,
        tmdb: tmdb,
        mdblist: mdblist,
        themeMode: themeMode,
        sidebarCollapsed: sidebarCollapsed,
        embyContinueExpanded: embyContinueExpanded,
        themeSelection: themeSelection,
        customTheme: customTheme,
        damagedThemeFields: damagedThemeFields,
        themeWarning: themeWarning,
      );

  AppearancePreferences withThemeMode(AppThemeMode mode) =>
      AppearancePreferences(
        wallpaperFileName: wallpaperFileName,
        profile: profile,
        themeMode: mode,
        tmdb: tmdb,
        mdblist: mdblist,
        sidebarCollapsed: sidebarCollapsed,
        embyContinueExpanded: embyContinueExpanded,
        themeSelection: themeSelection,
        customTheme: customTheme,
        damagedThemeFields: damagedThemeFields,
        themeWarning: themeWarning,
      );

  AppearancePreferences withSidebarCollapsed(bool value) =>
      AppearancePreferences(
        wallpaperFileName: wallpaperFileName,
        profile: profile,
        themeMode: themeMode,
        sidebarCollapsed: value,
        embyContinueExpanded: embyContinueExpanded,
        tmdb: tmdb,
        mdblist: mdblist,
        themeSelection: themeSelection,
        customTheme: customTheme,
        damagedThemeFields: damagedThemeFields,
        themeWarning: themeWarning,
      );

  AppearancePreferences withEmbyContinueExpanded(bool value) =>
      AppearancePreferences(
        wallpaperFileName: wallpaperFileName,
        profile: profile,
        themeMode: themeMode,
        sidebarCollapsed: sidebarCollapsed,
        embyContinueExpanded: value,
        tmdb: tmdb,
        mdblist: mdblist,
        themeSelection: themeSelection,
        customTheme: customTheme,
        damagedThemeFields: damagedThemeFields,
        themeWarning: themeWarning,
      );

  AppearancePreferences withTmdb(TmdbPreferences value) =>
      AppearancePreferences(
        wallpaperFileName: wallpaperFileName,
        profile: profile,
        themeMode: themeMode,
        sidebarCollapsed: sidebarCollapsed,
        embyContinueExpanded: embyContinueExpanded,
        tmdb: value,
        mdblist: mdblist,
        themeSelection: themeSelection,
        customTheme: customTheme,
        damagedThemeFields: damagedThemeFields,
        themeWarning: themeWarning,
      );
  AppearancePreferences withMdblist(MdblistPreferences value) =>
      AppearancePreferences(
        wallpaperFileName: wallpaperFileName,
        profile: profile,
        themeMode: themeMode,
        sidebarCollapsed: sidebarCollapsed,
        embyContinueExpanded: embyContinueExpanded,
        tmdb: tmdb,
        mdblist: value,
        themeSelection: themeSelection,
        customTheme: customTheme,
        damagedThemeFields: damagedThemeFields,
        themeWarning: themeWarning,
      );

  AppearancePreferences withProfile(AppearanceProfile value) =>
      AppearancePreferences(
        wallpaperFileName: wallpaperFileName,
        themeMode: themeMode,
        profile: value,
        sidebarCollapsed: sidebarCollapsed,
        embyContinueExpanded: embyContinueExpanded,
        tmdb: tmdb,
        mdblist: mdblist,
        themeSelection: themeSelection,
        customTheme: customTheme,
        damagedThemeFields: damagedThemeFields,
        themeWarning: themeWarning,
      );

  /// Called explicitly by the theme editor; preserves every unrelated field.
  AppearancePreferences withThemeStyle(
    AppThemeSelection selection,
    CustomThemeStyle? style,
  ) => AppearancePreferences(
    wallpaperFileName: wallpaperFileName,
    themeMode: themeMode,
    profile: profile,
    sidebarCollapsed: sidebarCollapsed,
    embyContinueExpanded: embyContinueExpanded,
    tmdb: tmdb,
    mdblist: mdblist,
    themeSelection: selection,
    customTheme: style,
  );
  /// Rebase just theme fields while an unrelated appearance save is queued.
  AppearancePreferences withThemeFrom(AppearancePreferences source) =>
      AppearancePreferences(
        wallpaperFileName: wallpaperFileName,
        themeMode: themeMode,
        profile: profile,
        sidebarCollapsed: sidebarCollapsed,
        embyContinueExpanded: embyContinueExpanded,
        tmdb: tmdb,
        mdblist: mdblist,
        themeSelection: source.themeSelection,
        customTheme: source.customTheme,
        damagedThemeFields: source.damagedThemeFields,
        themeWarning: source.themeWarning,
      );

  static AppearancePreferences fromJson(Map<String, dynamic> json) {
    final version = json['version'];
    if (version is! int || !readableVersions.contains(version)) {
      throw const FormatException('外观偏好格式无效');
    }
    final rawProfile = json['profile'];
    final fallbackProfile = json['themeSelection'] == 'liquidGlass'
        ? AppearanceProfile.liquidGlass
        : AppearanceProfile.popular;
    final profile = rawProfile == null
        ? fallbackProfile
        : AppearanceProfile.tryParse(rawProfile);
    if (profile == null) throw const FormatException('外观偏好格式无效');
    final rawMode = json['themeMode'];
    if (rawMode != null && rawMode is! String) {
      throw const FormatException('外观偏好格式无效');
    }
    AppThemeMode themeMode;
    if (rawMode == null) {
      themeMode = AppThemeMode.system;
    } else {
      final parsed = AppThemeMode.tryParse(rawMode);
      if (parsed == null) throw const FormatException('外观偏好格式无效');
      themeMode = parsed;
    }

    final rawCollapsed = json['sidebarCollapsed'];
    if (rawCollapsed != null && rawCollapsed is! bool) {
      throw const FormatException('外观偏好格式无效');
    }
    final sidebarCollapsed = rawCollapsed == true;
    final rawEmbyContinueExpanded = json['embyContinueExpanded'];
    if (rawEmbyContinueExpanded != null && rawEmbyContinueExpanded is! bool) {
      throw const FormatException('外观偏好格式无效');
    }
    final embyContinueExpanded = rawEmbyContinueExpanded == true;
    final raw = json['wallpaperFileName'];
    if (raw != null && raw is! String) throw const FormatException('外观偏好格式无效');
    final name = (raw as String?)?.trim() ?? '';
    if (name.isNotEmpty && !fileNamePattern.hasMatch(name)) {
      throw const FormatException('外观偏好格式无效');
    }
    var selection = AppThemeSelection.defaultTheme;
    CustomThemeStyle? customTheme;
    String? themeWarning;
    Map<String, dynamic>? damagedThemeFields;
    try {
      if (json.containsKey('themeSelection')) {
        final parsed = AppThemeSelection.tryParse(json['themeSelection']);
        if (parsed == null) throw const FormatException('themeSelection：未知主题');
        selection = parsed;
      }
      if (json['customTheme'] != null) {
        customTheme = CustomThemeStyle.fromJson(json['customTheme']);
        if (customTheme.toCode().length > CustomThemeStyle.maxCodeLength) {
          throw const FormatException('customTheme：样式代码不能超过 32768 个字符');
        }
      }
      if (selection == AppThemeSelection.custom && customTheme == null) {
        throw const FormatException('customTheme：缺少自定义样式');
      }
    } on FormatException catch (error) {
      selection = AppThemeSelection.defaultTheme;
      customTheme = null;
      damagedThemeFields = Map.unmodifiable({
        if (json.containsKey('themeSelection')) 'themeSelection': json['themeSelection'],
        if (json.containsKey('customTheme')) 'customTheme': json['customTheme'],
      });
      themeWarning = '主题配置损坏，已使用默认主题。${error.message}。原始代码已保留，可编辑后重新保存或恢复默认。';
    }
    return AppearancePreferences(
      wallpaperFileName: name.isEmpty ? null : name,
      themeMode: themeMode,
      profile: profile,
      sidebarCollapsed: sidebarCollapsed,
      embyContinueExpanded: embyContinueExpanded,
      tmdb: TmdbPreferences.fromJson(json['tmdb']),
      mdblist: MdblistPreferences.fromJson(json['mdblist']),
      themeSelection: selection,
      customTheme: customTheme,
      damagedThemeFields: damagedThemeFields,
      themeWarning: themeWarning,
    );
  }

  Map<String, dynamic> toJson() => {
    'version': formatVersion,
    'wallpaperFileName': wallpaperFileName,
    'themeMode': themeMode.name,
    'profile': profile.name,
    'sidebarCollapsed': sidebarCollapsed,
    if (embyContinueExpanded) 'embyContinueExpanded': true,
    if (damagedThemeFields != null) ...damagedThemeFields!
    else ...{
      if (themeSelection != AppThemeSelection.defaultTheme) 'themeSelection': themeSelection.name,
      if (customTheme != null) 'customTheme': customTheme!.toJson(),
    },
    if (tmdb != const TmdbPreferences()) 'tmdb': tmdb.toJson(),
    if (mdblist != const MdblistPreferences()) 'mdblist': mdblist.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is AppearancePreferences &&
      other.wallpaperFileName == wallpaperFileName &&
      other.profile == profile &&
      other.themeMode == themeMode &&
      other.sidebarCollapsed == sidebarCollapsed &&
      other.embyContinueExpanded == embyContinueExpanded &&
      other.themeSelection == themeSelection &&
      other.customTheme == customTheme &&
      _damageCode(other.damagedThemeFields) == _damageCode(damagedThemeFields) &&
      other.tmdb == tmdb &&
      other.mdblist == mdblist;

  @override
  int get hashCode => Object.hash(
    wallpaperFileName,
    themeMode,
    profile,
    sidebarCollapsed,
    embyContinueExpanded,
    themeSelection,
    customTheme,
    _damageCode(damagedThemeFields),
    tmdb,
    mdblist,
  );

  @override
  String toString() =>
      'AppearancePreferences(wallpaperFileName: $wallpaperFileName, '
      'themeMode: ${themeMode.name}, profile: ${profile.name}, sidebarCollapsed: $sidebarCollapsed, embyContinueExpanded: $embyContinueExpanded)';
}

String _damageCode(Object? value) => jsonEncode(value, toEncodable: (raw) => raw.toString());
