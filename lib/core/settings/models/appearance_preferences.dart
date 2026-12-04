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
  popular('流行版');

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
/// version 2 的可选 `profile` 字段缺省为流行版；兼容没有样式的旧配置。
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
  final TmdbPreferences tmdb;

  const AppearancePreferences({
    this.wallpaperFileName,
    this.themeMode = AppThemeMode.system,
    this.profile = AppearanceProfile.popular,
    this.sidebarCollapsed = false,
    this.tmdb = const TmdbPreferences(),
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
        themeMode: themeMode,
        sidebarCollapsed: sidebarCollapsed,
      );

  AppearancePreferences withThemeMode(AppThemeMode mode) =>
      AppearancePreferences(
        wallpaperFileName: wallpaperFileName,
        profile: profile,
        themeMode: mode,
        tmdb: tmdb,
        sidebarCollapsed: sidebarCollapsed,
      );

  AppearancePreferences withSidebarCollapsed(bool value) =>
      AppearancePreferences(
        wallpaperFileName: wallpaperFileName,
        profile: profile,
        themeMode: themeMode,
        sidebarCollapsed: value,
        tmdb: tmdb,
      );

  AppearancePreferences withTmdb(TmdbPreferences value) =>
      AppearancePreferences(
        wallpaperFileName: wallpaperFileName,
        profile: profile,
        themeMode: themeMode,
        sidebarCollapsed: sidebarCollapsed,
        tmdb: value,
      );

  AppearancePreferences withProfile(AppearanceProfile value) =>
      AppearancePreferences(
        wallpaperFileName: wallpaperFileName,
        themeMode: themeMode,
        profile: value,
        sidebarCollapsed: sidebarCollapsed,
        tmdb: tmdb,
      );

  static AppearancePreferences fromJson(Map<String, dynamic> json) {
    final version = json['version'];
    if (version is! int || !readableVersions.contains(version)) {
      throw const FormatException('外观偏好格式无效');
    }
    final rawProfile = json['profile'];
    final profile = rawProfile == null
        ? AppearanceProfile.popular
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
    final raw = json['wallpaperFileName'];
    if (raw != null && raw is! String) throw const FormatException('外观偏好格式无效');
    final name = (raw as String?)?.trim() ?? '';
    if (name.isNotEmpty && !fileNamePattern.hasMatch(name)) {
      throw const FormatException('外观偏好格式无效');
    }
    return AppearancePreferences(
      wallpaperFileName: name.isEmpty ? null : name,
      themeMode: themeMode,
      profile: profile,
      sidebarCollapsed: sidebarCollapsed,
      tmdb: TmdbPreferences.fromJson(json['tmdb']),
    );
  }

  Map<String, dynamic> toJson() => {
    'version': formatVersion,
    'wallpaperFileName': wallpaperFileName,
    'themeMode': themeMode.name,
    'profile': profile.name,
    'sidebarCollapsed': sidebarCollapsed,
    if (tmdb != const TmdbPreferences()) 'tmdb': tmdb.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is AppearancePreferences &&
      other.wallpaperFileName == wallpaperFileName &&
      other.profile == profile &&
      other.themeMode == themeMode &&
      other.sidebarCollapsed == sidebarCollapsed &&
      other.tmdb == tmdb;

  @override
  int get hashCode => Object.hash(
    wallpaperFileName,
    themeMode,
    profile,
    sidebarCollapsed,
    tmdb,
  );

  @override
  String toString() =>
      'AppearancePreferences(wallpaperFileName: $wallpaperFileName, '
      'themeMode: ${themeMode.name}, profile: ${profile.name}, sidebarCollapsed: $sidebarCollapsed)';
}
