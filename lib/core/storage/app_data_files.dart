/// 应用数据目录中的持久化文件注册表。
///
/// 单一事实来源：缓存清理（SET-09）用它判断「哪些文件名可以出现在临时文件
/// 白名单里」，数据备份（SET-10）用它生成备份白名单。新增持久化文件时必须
/// 先在这里登记，再决定是否进入备份。
library;

/// 重启操作标记不属于资料文件，不能随迁移复制或随备份导出。
const String appDataResetMarkerFileName = 'reset_pending.json';

/// 旧版引导标记；仅保留原资料迁移与重置规则，不再由启动流程读写。
const String firstRunGuideStateFileName = 'guide_state.json';

/// 数据文件类别；备份与迁移可以采用不同范围。
enum AppDataCategory {
  configSnapshot,
  configSource,
  window,
  favorite,
  history,
  preference,
  live,
  player,

  /// 外观文件参与迁移；备份服务只导出内嵌主题，不携带本机壁纸引用。
  appearance,

  /// 仅当前系统用户可解密，不随普通数据备份导出。
  credentials,

  /// 随资料迁移，但不参与默认目录选择，也不随备份导出。
  guideState,

  /// 可从当前账号服务器重新获取的本机缓存，不随备份导出。
  serverCache,
}

class AppDataFile {
  final String name;
  final AppDataCategory category;

  /// 是否可能含订阅地址 / 请求头 / 令牌等敏感内容（用于备份提示）。
  final bool sensitive;

  const AppDataFile(this.name, this.category, {this.sensitive = false});
}

/// 应用数据目录中的持久化文件；新增文件须在此登记。
const List<AppDataFile> appDataFiles = [
  AppDataFile('appearance_preferences.json', AppDataCategory.appearance),
  AppDataFile(
    'cached_vod_config.json',
    AppDataCategory.configSnapshot,
    sensitive: true,
  ),
  AppDataFile('config_import_preferences.json', AppDataCategory.preference),
  // 配置源目录 v1：entries + 独立 categories（含空分类）；兼容旧版数组。
  AppDataFile(
    'config_sources.json',
    AppDataCategory.configSource,
    sensitive: true,
  ),
  AppDataFile(
    'current_config.json',
    AppDataCategory.configSnapshot,
    sensitive: true,
  ),
  AppDataFile(
    'current_config_before_aggregate.json',
    AppDataCategory.configSnapshot,
    sensitive: true,
  ),
  AppDataFile('desktop_controls_preferences.json', AppDataCategory.preference),
  AppDataFile('desktop_window.json', AppDataCategory.window, sensitive: true),
  AppDataFile('favorites.json', AppDataCategory.favorite),
  AppDataFile(firstRunGuideStateFileName, AppDataCategory.guideState),
  AppDataFile('history.json', AppDataCategory.history),
  AppDataFile('history_preferences.json', AppDataCategory.preference),
  AppDataFile('home_site_preferences.json', AppDataCategory.preference),
  // 直链播放方式记忆（issue #9-1）：只存主机名 → live / vod，不含路径或令牌。
  AppDataFile('live_direct_modes.json', AppDataCategory.live),
  // §33 直播收藏：与点播收藏分开存（模型不同），但同属「收藏」这一类，
  // 所以跟随 backupAppDataFiles 一起进备份 —— 用户换机后两个收藏都要在。
  AppDataFile('live_favorites.json', AppDataCategory.favorite),
  // 上次直播频道：频道键里含播放地址，按敏感处理。
  AppDataFile('live_last.json', AppDataCategory.live, sensitive: true),
  // 独立直播源（当前项 + 历史 + 独立分类目录）：含订阅地址，按敏感处理。
  AppDataFile(
    'live_source_history.json',
    AppDataCategory.live,
    sensitive: true,
  ),
  AppDataFile('live_sources.json', AppDataCategory.live, sensitive: true),
  // §14 安全 DNS 选择：属于偏好，随备份走
  AppDataFile('network_preferences.json', AppDataCategory.preference),
  AppDataFile('track_selection_preferences.json', AppDataCategory.preference),
  AppDataFile('play_skip_preferences.json', AppDataCategory.preference),
  AppDataFile('player_settings.json', AppDataCategory.player),
  AppDataFile('search_history.json', AppDataCategory.history, sensitive: true),
  AppDataFile('search_preferences.json', AppDataCategory.preference),
  AppDataFile('self_check_preferences.json', AppDataCategory.preference),
  AppDataFile('startup_preferences.json', AppDataCategory.preference),
  AppDataFile(
    'mdblist_api_key.bin',
    AppDataCategory.credentials,
    sensitive: true,
  ),
  AppDataFile('mdblist_api_key.lock', AppDataCategory.credentials),
  AppDataFile(
    'mdblist_oauth_tokens.bin',
    AppDataCategory.credentials,
    sensitive: true,
  ),
  AppDataFile('mdblist_oauth_tokens.lock', AppDataCategory.credentials),
  AppDataFile(
    'webdav_connections.bin',
    AppDataCategory.credentials,
    sensitive: true,
  ),
  AppDataFile('webdav_connections.lock', AppDataCategory.credentials),
  AppDataFile(
    'cloud_drive_credentials.bin',
    AppDataCategory.credentials,
    sensitive: true,
  ),
  AppDataFile('cloud_drive_credentials.lock', AppDataCategory.credentials),
  AppDataFile(
    'emby_profiles.bin',
    AppDataCategory.credentials,
    sensitive: true,
  ),
  AppDataFile('emby_profiles.lock', AppDataCategory.credentials),
  AppDataFile('emby_servers.json', AppDataCategory.preference, sensitive: true),
  AppDataFile('emby_recent.json', AppDataCategory.history, sensitive: true),
  AppDataFile(
    'emby_favorites.json',
    AppDataCategory.serverCache,
    sensitive: true,
  ),
];

/// 文件名集合，供临时文件基名白名单使用。
final Set<String> appDataFileNames = Set<String>.unmodifiable(
  appDataFiles.map((file) => file.name),
);

/// 备份白名单：排除窗口状态、本机凭据、服务端缓存和本目录的引导决定。
List<AppDataFile> get backupAppDataFiles => appDataFiles
    .where(
      (file) =>
          file.category != AppDataCategory.window &&
          file.category != AppDataCategory.credentials &&
          file.category != AppDataCategory.serverCache &&
          file.category != AppDataCategory.guideState,
    )
    .toList(growable: false);

/// 备份白名单文件名集合。
final Set<String> backupAppDataFileNames = Set<String>.unmodifiable(
  backupAppDataFiles.map((file) => file.name),
);

bool isAppDataFileName(String name) => appDataFileNames.contains(name);

bool isBackupAppDataFileName(String name) =>
    backupAppDataFileNames.contains(name);
