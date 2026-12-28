import 'dart:async';
import 'package:flutter/scheduler.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'package:window_manager/window_manager.dart' show windowManager;
import 'core/companion/process_job.dart';
import 'core/player/detached_playback_protocol.dart';
import 'core/emby/emby_repository.dart';
import 'core/emby/emby_playback.dart';
import 'core/emby/emby_catalog.dart';
import 'core/emby/emby_activity.dart';
import 'core/emby/emby_search.dart';
import 'core/emby/emby_api.dart' show EmbyException;
import 'ui/desktop/emby/emby_catalog_controls.dart';
import 'ui/desktop/emby/emby_settings_panel.dart';
import 'core/player/detached_playback_storage.dart';
import 'core/player/detached_site_api.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart' show getApplicationCacheDirectory;
import 'package:flutter/foundation.dart' show mapEquals, ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey, PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart' show Video, NoVideoControls;
import 'ui/desktop/dialogs/cancellable_load_dialog.dart';
import 'ui/desktop/dialogs/app_dialog.dart';
import 'ui/desktop/dialogs/aggregate_import_host.dart';
import 'ui/desktop/dialogs/desktop_close_choice_dialog.dart';
import 'ui/desktop/dialogs/config_auth_dialog.dart';
import 'ui/desktop/components/curtain_components.dart';
import 'core/api/cms_json_api.dart';
import 'core/api/douban_repository.dart';
import 'core/api/models/vod_models.dart';
import 'core/api/mdblist_api_key.dart';
import 'core/api/mdblist_repository.dart';
import 'core/api/mdblist_oauth.dart';
import 'core/api/mdblist_oauth_credential_store.dart';
import 'core/api/netdisk_share_links.dart';
import 'core/api/parse_engine.dart';
import 'core/api/playback_resolution.dart';
import 'core/api/play_failure_text.dart';
import 'core/api/rating_picker.dart';
import 'core/api/search_cancel_token.dart';
import 'core/api/search_engine.dart';
import 'core/api/site_detail_web.dart';
import 'core/api/tmdb_episode_cache.dart' show TmdbEpisodeCache;
import 'core/api/tmdb_repository.dart';
import 'core/companion/java_firewall_service.dart';
import 'ui/desktop/dialogs/java_firewall_recovery_dialog.dart';
import 'ui/desktop/dialogs/search_site_selection_dialog.dart';
import 'core/app_info.dart';
import 'core/companion/companion_ui_channel.dart';
import 'core/companion/companion_spider_api.dart';
import 'core/companion/browser_verification_request.dart';
import 'core/companion/companion_process_manager.dart';
import 'core/cloud_drive/cloud_drive_repository.dart';
import 'core/api/site_api.dart';
import 'core/config/config_credentials.dart';
import 'core/config/config_repository.dart';
import 'core/config/cat_local_package.dart';
import 'core/config/local_python_config_importer.dart';
import 'core/config/models/builtin_sites.dart';
import 'core/config/models/config_source_summary.dart';
import 'core/config/config_source_switcher.dart';
import 'core/config/models/history_record.dart';
import 'core/config/models/home_site_preference.dart';
import 'core/config/models/vod_config.dart';
import 'core/live/live_playback_mode.dart';
import 'core/live/live_repository.dart';
import 'core/live/live_playlist_detection.dart';
import 'core/live/live_source.dart';
import 'core/live/live_source_history.dart';
import 'core/live/live_switch_reconcile.dart';
import 'core/live/live_text_loader.dart';
import 'core/live/epg_repository.dart';
import 'core/history/history_match.dart';
import 'core/history/history_resume.dart';
import 'core/history/search_history_repository.dart';
import 'core/danmaku/danmaku_api.dart';
import 'core/net/http_client_factory.dart';
import 'core/net/tmdb_image_router.dart';
import 'core/danmaku/danmaku_cache.dart';
import 'core/danmaku/danmaku_controller.dart';
import 'core/danmaku/danmaku_settings.dart';
import 'core/danmaku/live_danmaku_client.dart';
import 'core/player/models/player_settings.dart';
import 'core/player/models/player_state.dart';
import 'core/player/hls_playlist_probe.dart';
import 'core/player/mpv_player_engine.dart';
import 'core/player/track_selection_preference.dart';
import 'core/player/track_selection_preference_store.dart';
import 'core/player/muted_playback_hint.dart';
import 'core/player/playback_http_headers.dart';
import 'core/player/playback_history_tracker.dart';
import 'core/player/watch_snapshot_store.dart';
import 'core/player/playback_intent.dart';
import 'core/player/playback_commands.dart';
import 'core/player/auto_line_switch_controller.dart';
import 'core/player/companion_proxy_recovery.dart';
import 'core/player/line_switch_planner.dart';
import 'core/player/player_data_reset.dart';
import 'core/settings/models/appearance_preferences.dart';
import 'core/settings/models/desktop_controls_preferences.dart';
import 'core/settings/models/config_source_entry.dart';
import 'core/settings/models/play_skip_preferences.dart';
import 'core/settings/models/player_shortcut_bindings.dart';
import 'core/settings/models/search_preferences.dart';
import 'core/settings/models/tmdb_preferences.dart';
import 'core/settings/models/startup_preferences.dart';
import 'core/settings/settings_repository.dart';
import 'core/settings/wallpaper_store.dart';
import 'core/storage/cache_maintenance.dart';
import 'core/storage/app_data_reset.dart';
import 'core/storage/data_directory_manager.dart';
import 'core/storage/data_backup_service.dart';
import 'core/storage/data_restore_guard.dart';
import 'core/update/installer_launcher.dart';
import 'core/update/update_controller.dart';
import 'core/update/update_downloader.dart';
import 'core/update/update_mirror_catalog.dart';
import 'core/update/update_preferences.dart';
import 'core/update/update_preferences_notifier.dart';
import 'core/update/update_preferences_store.dart';
import 'core/update/update_service.dart';
import 'ui/desktop/catalog/category_filter_bar.dart';
import 'ui/desktop/catalog/catalog_folder_browser.dart';
import 'ui/desktop/catalog/douban_poster_image.dart';
import 'ui/desktop/catalog/poster_image.dart';
import 'ui/desktop/catalog/rating_pick_button.dart';
import 'ui/desktop/catalog/site_information_dialog.dart';
import 'ui/desktop/catalog/vod_detail_dialog.dart';
import 'ui/desktop/home/home_resume_posters.dart';
import 'ui/desktop/home/netflix_home_view.dart';
import 'ui/desktop/home/site_home_feed.dart';
import 'ui/desktop/catalog/search_site_groups.dart';
import 'ui/desktop/dialogs/depot_selection_dialog.dart';
import 'ui/desktop/catalog/curtain_catalog_page.dart';
import 'ui/desktop/library/curtain_library_page.dart';
import 'ui/desktop/library/history_resume_dialog.dart';
import 'ui/desktop/library/watch_artwork.dart';
import 'ui/desktop/wallpaper/wallpaper_size_probe.dart';
import 'ui/desktop/dialogs/live_channels_dialog.dart';
import 'ui/desktop/dialogs/live_import_dialog.dart';
import 'core/push/push_share_catalog.dart';
import 'core/push/push_share_media.dart';
import 'ui/desktop/dialogs/push_stream_dialog.dart';
import 'ui/desktop/dialogs/site_selector_dialog.dart';
import 'ui/desktop/dialogs/spider_dialog_host.dart';
import 'ui/desktop/dialogs/browser_verification_banner.dart';
import 'ui/desktop/dialogs/update_dialog.dart';
import 'ui/desktop/player/desktop_video_player.dart';
import 'ui/desktop/player/episode_drawer.dart';
import 'ui/desktop/player/live_source_picker.dart';
import 'ui/desktop/player/live_danmaku_binding.dart';
import 'ui/desktop/player/playback_mode_badge.dart';
import 'ui/desktop/settings/about_update_section.dart';
import 'ui/desktop/settings/settings_page.dart';
import 'ui/desktop/shell/classic_desktop_layout.dart';
import 'ui/desktop/shell/curtain_navigation.dart';
import 'ui/desktop/shell/curtain_welcome.dart';
import 'ui/desktop/widgets/artwork_title_bar_style.dart';
import 'ui/desktop/widgets/desktop_title_bar.dart'
    show desktopTitleBarHeightOf;
import 'ui/desktop/widgets/app_message.dart';
import 'ui/desktop/widgets/desktop_config_source_menu.dart';
import 'ui/desktop/widgets/desktop_window_frame.dart';
import 'ui/desktop/widgets/dialog_drag_strip.dart';
import 'ui/desktop/widgets/home_search_bar_host.dart';
import 'ui/desktop/widgets/tmdb_artwork_image.dart';
import 'ui/desktop/widgets/tmdb_title_logo.dart';
import 'ui/desktop/widgets/window_corner_mask.dart';
import 'ui/desktop/window/desktop_controls_controller.dart';
import 'ui/desktop/window/desktop_integration.dart';
import 'ui/desktop/window/desktop_window_manager.dart';
import 'ui/desktop/window/mac_desktop_menu.dart';
import 'ui/theme/app_appearance.dart';
import 'ui/theme/app_palette.dart';
import 'ui/theme/liquid_glass.dart';
import 'ui/theme/app_tokens.dart';
import 'ui/theme/app_theme.dart';
import 'ui/theme/app_theme_style.dart';
import 'core/player/cross_site_failover_planner.dart';
import 'core/player/cross_site_search_service.dart';
import 'core/player/playback_source_loader.dart';
import 'core/player/external_player_launcher.dart';
import 'core/player/detail_site_choice.dart';
import 'ui/desktop/player/skip_marker_action.dart';

part 'playback_source_actions.dart';
part 'playback_external_actions.dart';
part 'catalog_navigation_state.dart';
part 'playback_episode_preload.dart';
part 'desktop_playback_controls.dart';
part 'playback_detail_navigation.dart';
part 'detached_playback_app.dart';
part 'emby_actions.dart';

// --- 全局依赖 Provider ---

final configRepositoryProvider = Provider<ConfigRepository>((ref) {
  throw UnimplementedError(
      'ConfigRepository 必须在启动时通过 ProviderScope overrides 注入');
});

final windowManagerProvider = Provider<DesktopWindowManager>((ref) {
  throw UnimplementedError(
      'DesktopWindowManager 必须在启动时通过 ProviderScope overrides 注入');
});

final desktopControlsProvider = Provider<DesktopControlsController>((ref) {
  throw UnimplementedError(
      'DesktopControlsController 必须在启动时通过 ProviderScope overrides 注入');
});

final playerEngineProvider = Provider<MpvPlayerEngine>((ref) {
  throw UnimplementedError(
      'MpvPlayerEngine 必须在启动时通过 ProviderScope overrides 注入');
});

final trackPreferenceStoreProvider = Provider<TrackSelectionPreferenceStore>(
  (ref) => MemoryTrackSelectionPreferenceStore(),
);

final settingsRepositoryProvider = Provider<SettingsRepository>((ref) {
  throw UnimplementedError(
      'SettingsRepository 必须在启动时通过 ProviderScope overrides 注入'
  );
});

/// 正式启动显式注入；测试宿主可使用临时仓库，不默认访问真实用户资料。
final searchHistoryRepositoryProvider = Provider<SearchHistoryRepository?>((ref) => null,);

/// 搜索显示与聚合开关偏好（随设置保存 / 读取实时更新）
final searchPreferencesProvider = StreamProvider<SearchPreferences>((ref) {
  return ref.watch(settingsRepositoryProvider).searchPreferencesStream;
});

/// 外观偏好（SET-08：壁纸；主题）；随设置保存 / 读取实时更新
final appearancePreferencesProvider =
    StreamProvider<AppearancePreferences>((ref) {
  return ref.watch(settingsRepositoryProvider).appearancePreferencesStream;
});

final activeThemePreferencesProvider = StreamProvider<AppearancePreferences>((ref) {
  return ref.watch(settingsRepositoryProvider).activeThemePreferencesStream;
});

/// 当前主题模式；「跟随系统」由 MaterialApp 依平台亮度解析。
final themeModeProvider = Provider<AppThemeMode>((ref) {
  final preferences = ref.watch(appearancePreferencesProvider).valueOrNull ??
      ref.read(settingsRepositoryProvider).appearancePreferences;
  return preferences.themeMode;
});

Future<void> _setTitleTheme(WidgetRef ref, AppThemeMode mode) async {
  final repository = ref.read(settingsRepositoryProvider);
  try {
    await repository.updateAppearancePreferences(
      repository.appearancePreferences.withThemeMode(mode),
    );
  } catch (_) {
    showAppMessage('主题偏好未能保存，请在设置的外观页处理后重试',
        type: AppMessageType.error);
  }
}

/// 壁纸副本管理。像素探针依赖 `dart:ui`，因此在这里（UI 层）装配。
final wallpaperStoreProvider = Provider<WallpaperStore>(
    (ref) => WallpaperStore(probeSize: probeWallpaperImageSize));

/// 本次启动解析出的有效主入口。
///
/// 默认点播首页（与既有行为一致）；应用启动时由 main() 依据启动偏好注入。
final startupEntryProvider = Provider<StartupEntry>((ref) => StartupEntry.vod);

/// 设置中心是否打开（独立全屏页，覆盖主视图与播放器）
final settingsPageOpenProvider = StateProvider<bool>((ref) => false);
final _settingsMountedProvider = StateProvider<bool>((ref) => false);
final _classicSidebarCollapsedProvider = StateProvider<bool>((ref) => false);
final _settingsNavigationProvider =
    StateProvider<({SettingsSection section, int aboutRequestId, int openRequestId})>(
  (ref) => (section: SettingsSection.configSources, aboutRequestId: 0, openRequestId: 0),
);

// --- 配置源徽标与切换（方案 B · Phase 1）---

/// 成功加载过的配置源历史（远程订阅 / 本地文件，最近使用在前）。
final configSourcesProvider = StreamProvider<List<ConfigSourceEntry>>((ref) {
  return ref.watch(settingsRepositoryProvider).configSourcesStream;
});

/// 顶栏「当前配置源」徽标的展示信息（方案 §4.1）。
final configSourceSummaryProvider = Provider<ConfigSourceSummary>((ref) {
  final config = ref.watch(vodConfigProvider);
  final repository = ref.watch(configRepositoryProvider);
  final entries = ref.watch(configSourcesProvider).valueOrNull ??
      ref.watch(settingsRepositoryProvider).configSources;
  return buildConfigSourceSummary(
    kind: repository.currentSourceKind,
    location: repository.currentSourceLocation,
    entries: entries,
    hasConfig: config.sites.isNotEmpty || config.lives.isNotEmpty,
    icon: repository.currentSourceIcon,
    iconResolved: true,
    isDepot: repository.currentSourceLocation == null
        ? null
        : repository.currentSourceIsDepot,
  );
});

final _desktopConfigSwitchBusyProvider = StateProvider<bool>((ref) => false);

// --- 检测更新（BACKLOG §8）---

final updatePreferencesStoreProvider =
    Provider<UpdatePreferencesStore>((ref) => UpdatePreferencesStore());

final updatePreferencesProvider =
    StateNotifierProvider<UpdatePreferencesNotifier, UpdatePreferences>((ref) {
  final notifier =
      UpdatePreferencesNotifier(ref.watch(updatePreferencesStoreProvider));
  unawaited(notifier.load());
  return notifier;
});

final updateServiceProvider = Provider<UpdateService>((ref) {
  final service = UpdateService();
  ref.onDispose(service.dispose);
  return service;
});

final updateMirrorCatalogProvider = Provider<UpdateMirrorCatalog>((ref) {
  final catalog = UpdateMirrorCatalog();
  ref.onDispose(catalog.dispose);
  return catalog;
});

final updateDownloaderProvider = Provider<UpdateDownloader>((ref) {
  final downloader = UpdateDownloader();
  unawaited(downloader.pruneStaleOnStartup());
  ref.onDispose(downloader.close);
  return downloader;
});

final installerLauncherProvider =
    Provider<InstallerLauncher>((ref) => InstallerLauncher());

final updateControllerProvider =
    StateNotifierProvider<UpdateController, UpdateUiState>((ref) {
  return UpdateController(
    service: ref.watch(updateServiceProvider),
    mirrorCatalog: ref.watch(updateMirrorCatalogProvider),
    downloader: ref.watch(updateDownloaderProvider),
    launcher: ref.watch(installerLauncherProvider),
    preferences: ref.read(updatePreferencesProvider.notifier),
    closeApp: () => ref.read(windowManagerProvider).close(),
  );
});

/// 打开更新对话框（检查结果、下载进度、安装确认都在同一框内切换）。
Future<void> showUpdateDialog(BuildContext context) => showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _UpdateDialogHost(),
    );

final cmsApiProvider = Provider<CmsJsonApi>((ref) => CmsJsonApi());
final _tmdbEpisodeCacheProvider = Provider<TmdbEpisodeCache>((ref) {
  return TmdbEpisodeCache(directory: () async {
    final root = await getApplicationCacheDirectory();
    return Directory(p.join(root.path, 'tmdb-episodes'));
  });
});

final tmdbRepositoryProvider = Provider<TmdbRepository>((ref) {
  final repo = TmdbRepository(episodeCache: ref.watch(_tmdbEpisodeCacheProvider));
  final imageRoutes = TmdbImageRouter.shared;
  ref.listen(
    appearancePreferencesProvider.select((prefs) =>
      (prefs.valueOrNull?.tmdb ?? const TmdbPreferences()).routeProbeInterval),
    (_, interval) => imageRoutes.configure(interval),
    fireImmediately: true,
  );
  ref.onDispose(() {
    imageRoutes.configure(null);
    repo.dispose();
  });
  return repo;
});
final mdblistOAuthAccountProvider = Provider<MdblistOAuthAccount>((ref) {
  final account = MdblistOAuthAccount(store: FileMdblistOAuthCredentialStore());
  ref.onDispose(account.dispose);
  return account;
});
final mdblistApiKeyAccountProvider = Provider<MdblistApiKeyAccount>((ref) {
  final account = MdblistApiKeyAccount(store: FileMdblistApiKeyStore());
  ref.onDispose(account.dispose);
  return account;
});
final mdblistRepositoryProvider = Provider<MdblistRepository>((ref) {
  final account = ref.watch(mdblistOAuthAccountProvider);
  final apiKeyAccount = ref.watch(mdblistApiKeyAccountProvider);
  final repo = MdblistRepository(
    accessToken: account.accessToken,
    apiKey: apiKeyAccount.apiKey,
  );
  ref.onDispose(repo.dispose);
  return repo;
});
final cloudDriveRepositoryProvider = Provider<CloudDriveRepository>((ref) {
  final manager = CompanionProcessManager();
  late final CloudDriveRepository repo;
  repo = CloudDriveRepository(
    onSyncCompanion: (_) async {
      await manager.synchronizeCloudAccounts();
    },
  );
  Future<Map<String, dynamic>> readAccounts() async {
    await repo.ensureLoaded();
    return repo.companionPayload();
  }

  manager.cloudAccountsProvider = readAccounts;
  unawaited(repo.ensureLoaded());
  ref.onDispose(() {
    if (identical(manager.cloudAccountsProvider, readAccounts)) {
      manager.cloudAccountsProvider = null;
    }
    repo.dispose();
  });
  return repo;
});
final Provider<SiteApi> siteApiProvider = Provider<SiteApi>((ref) {
  final manager = CompanionProcessManager();
  ref.read(cloudDriveRepositoryProvider);
  final recovery = JavaFirewallRecovery(
    platform: MethodChannelJavaFirewallPlatform(),
    currentTarget: () => manager.firewallTarget,
    prompt: (snapshot) async {
      final context = desktopCloseNavigatorKey.currentState?.overlay?.context;
      if (context == null) return JavaFirewallChoice.notNow;
      return showJavaFirewallRecoveryDialog(context, snapshot);
    },
    onResult: (result) async {
      final context = desktopCloseNavigatorKey.currentState?.overlay?.context;
      if (context != null) await showJavaFirewallRecoveryResult(context, result);
    },
  );
  final api = SiteApi(
    companionManager: manager,
    adDomains: () => ref.read(configRepositoryProvider).currentVodConfig.ads,
    javaFirewallRecovery: (failure) async => (await recovery.recover(failure)).canRetry,
    cmsApi: ref.watch(cmsApiProvider),
    // 伴随服务懒启动后由 SiteApi 把当前开关推给 Java 侧
    selfCheckEnabled: () =>
        ref.read(settingsRepositoryProvider).selfCheckPreferences.enabled,
  );
  // 每次加载配置都让伴随服务释放旧配置的资源：否则类加载器、python 子进程、
  // 代理端口只增不减，换几次配置后加固源会因端口池耗尽而无法播放。
  final sub = ref.read(configRepositoryProvider).configLoadedStream.listen((_) {
    // 配置一加载就把 jar 在后台准备好（下载壳 → 解密载荷 → dex2jar，首次要十几秒）。
    // 否则第一次点详情/播放会踩超时，表现成「必须先做一次全局搜索才能激活」。
    unawaited(() async {
      if (ref.read(detachedPlaybackCoordinatorProvider).deferSourceReset()) return;
      await api.resetCompanionSpiders();
      ref.read(liveRepositoryProvider).notifyScriptReset();
      await api.prewarmCompanionJars(
          ref.read(configRepositoryProvider).currentVodConfig.sites);
    }());
  });
  final readyPort = api.companionManager.readyPort;
  var previousPort = readyPort.value;
  void onCompanionReady() {
    final port = readyPort.value;
    if (port != null && port != previousPort) {
      ref.read(liveRepositoryProvider).notifyScriptReset();
    }
    previousPort = port;
  }

  readyPort.addListener(onCompanionReady);
  ref.onDispose(() {
    unawaited(sub.cancel());
    readyPort.removeListener(onCompanionReady);
    api.companionSpiderApi.browserVerification.dispose();
  });
  // 启动阶段：配置在 runApp 之前就加载完了，configLoadedStream 那一次事件没有监听者，
  // 所以这里再主动预热一次（否则首次使用仍要「先全局搜索一次」才激活）。
  unawaited(api.prewarmCompanionJars(
      ref.read(configRepositoryProvider).currentVodConfig.sites
    ));
  return api;
});
final parseEngineProvider = Provider<ParseEngine>((ref) => ParseEngine());

/// 载荷界面通道：跟随 companion 进程长轮询弹窗 / Toast 事件（配置中心的扫码登录、填写 cookie）。
final companionUiChannelProvider = Provider<CompanionUiChannel>((ref) {
  final manager = ref.watch(siteApiProvider).companionManager;
  final channel = CompanionUiChannel(
    readyPort: manager.readyPort,
    onActivity: manager.notifyActivity,
  )..start();
  ref.onDispose(channel.dispose);
  return channel;
});
final searchEngineProvider = Provider<SearchEngine>(
    (ref) => SearchEngine(siteApi: ref.watch(siteApiProvider)));

/// 豆瓣「热播」数据源（§17）：内存缓存 8 分钟，失败不缓存。
final doubanRepositoryProvider =
    Provider<DoubanRepository>((ref) => DoubanRepository());

final liveRepositoryProvider = Provider<LiveRepository>((ref) {
  final repository = LiveRepository(
    loadScript: (source) => ref.read(siteApiProvider).fetchLiveSource(source),
  );
  ref.onDispose(repository.dispose);
  return repository;
});

final _liveSourceHistoryProvider = StreamProvider<LiveSourceHistory>((ref) async* {
  final repository = ref.watch(liveRepositoryProvider);
  yield await repository.loadSourceHistory();
  yield* repository.sourceHistoryChanges.map((_) => repository.sourceHistory);
});

/// ⑤-2/⑤-3 直播运行态：当前频道列表与高亮索引（播放器抽屉 / ←→ 切台共用）。
/// 仅本次运行内有效；跨启动的「上次频道」走 live_last.json。
class LivePlaybackRuntime {
  final List<Live> channels;
  final int index;
  final String? sourceLocation;

  /// 静态频道对账可更新目录地址而不重开；原播放地址仍归属 [index]。
  final String? retainedPlaybackUrl;

  /// 只有已提交的参数对象拥有该频道身份；失败选台可保留另一个 [index]。
  final ({MediaPlaySpec spec, Live channel})? committedPlayback;

  const LivePlaybackRuntime({
    required this.channels,
    required this.index,
    this.sourceLocation,
    this.retainedPlaybackUrl,
    this.committedPlayback,
  });
}

final liveRuntimeProvider = StateProvider<LivePlaybackRuntime?>((ref) => null);
final _livePreviewProvider = StateProvider<bool>((ref) => false);
final _livePreviewReturnProvider = StateProvider<int>((ref) => 0);
final _returningPlayerProvider = StateProvider<bool>((ref) => false);
final _playbackDetailReturnPendingProvider = StateProvider<bool>((ref) => false);
final _autoLivePreviewProvider = StreamProvider<bool>((ref) => ref
    .watch(settingsRepositoryProvider).startupPreferencesStream
    .map((prefs) => prefs.autoPreviewLive).distinct());

bool _autoLivePreview(WidgetRef ref) =>
    ref.read(settingsRepositoryProvider).startupPreferences.autoPreviewLive;

Future<bool> _restorePlayerWindow(WidgetRef ref) async {
  try {
    if (await ref.read(windowManagerProvider).restoreForNavigation()) return true;
  } on PlatformException {
    // Leave the controls available if native restoration failed.
  }
  if (ref.context.mounted) {
    showAppMessage('未能恢复原窗口，请退出全屏后重试', type: AppMessageType.warning);
  }
  return false;
}

Future<void> _returnFromPlayer(WidgetRef ref, VoidCallback stop,
    {PlaybackIntent? preparingToCancel}) async {
  final client = ref.read(detachedPlaybackClientProvider);
  if (client != null) {
    await client.close();
    return;
  }
  final returning = ref.read(_returningPlayerProvider.notifier);
  if (returning.state) return;
  returning.state = true;
  // 还原窗口可能异步完成；等待时保留返回控件，但不能再接收本次起播结果。
  if (preparingToCancel != null) {
    _invalidatePlayPreparation(ref, leavingPlayer: true);
  }
  final epoch = _playbackSessionEpoch;
  final preparationEpoch = _playPreparationEpoch;
  final spec = ref.read(activePlaySpecProvider);
  try {
    final restored = await _restorePlayerWindow(ref);
    if (!ref.context.mounted ||
        epoch != _playbackSessionEpoch ||
        !identical(ref.read(activePlaySpecProvider), spec) ||
        (preparingToCancel != null &&
            preparationEpoch != _playPreparationEpoch)) return;
    if (!restored) {
      if (preparingToCancel != null && !preparingToCancel.isFailed) {
        ref.read(playbackIntentProvider.notifier).state =
            preparingToCancel.copyWith(
              status: PlaybackPrepareStatus.failed,
              error: '已取消播放准备',
            );
      }
      return;
    }
    final inWorkspace = ref.read(homeSearchBridgeProvider).destination == CurtainDestination.live;
    if (inWorkspace && _autoLivePreview(ref)) {
      final engine = ref.read(playerEngineProvider);
      if (_livePlayingIndex(spec, ref.read(liveRuntimeProvider)) >= 0 &&
          (engine.status == PlaybackStatus.playing ||
              engine.status == PlaybackStatus.paused ||
              engine.status == PlaybackStatus.buffering)) {
        ref.read(_livePreviewProvider.notifier).state = true;
        ref.read(liveEntryLoadingProvider.notifier).state = false;
        if (engine.status == PlaybackStatus.paused) unawaited(engine.resume());
        return;
      }
      ref.read(_livePreviewReturnProvider.notifier).state++;
    }
    if (spec != null && !_isLivePage(spec, ref.read(liveRuntimeProvider))) {
      await ref.read(playbackHistoryTrackerProvider).captureExitSnapshot(spec);
      if (!ref.context.mounted || epoch != _playbackSessionEpoch ||
          !identical(ref.read(activePlaySpecProvider), spec)) {
        return;
      }
    }
    _liveLaunchSerial++;
    ref.read(livePlaybackProbingProvider.notifier).state = false;
    ref.read(_livePreviewProvider.notifier).state = false;
    stop();
  } finally {
    if (returning.mounted) returning.state = false;
  }
}

/// 直播页「播放方式」菜单的选择：本次运行内按频道地址生效，不落盘。
final livePlaybackChoicesProvider =
    StateProvider<Map<String, LivePlaybackChoice>>((ref) => const {});

/// 起播前正在只读清单识别播放方式（左上角胶囊转圈、顶栏常显）。
final livePlaybackProbingProvider = StateProvider<bool>((ref) => false);

/// 自动识别没有结论（超时 / 网络失败）的地址：本次运行内不再自动探测，
/// 再进同一频道直接按直播起播、不再多等；菜单里选「自动识别」仍会重新探测。
final Set<String> _liveProbeFailedUrls = <String>{};

/// 每次起播直播频道 +1：探测期间又换了台，旧的探测结果直接作废。
int _liveLaunchSerial = 0;

/// ⑤ 修复：直播入口「先进入播放页再加载」的加载态。
/// true 时播放页可见（即使尚无播放规格）并显示居中加载指示；加载完成或
/// 用户中途返回即复位（迟到的起播结果按此作废，不产生幽灵播放）。
final liveEntryLoadingProvider = StateProvider<bool>((ref) => false);
final epgRepositoryProvider = Provider<EpgRepository>((ref) {
  final repository = EpgRepository();
  ref.onDispose(repository.dispose);
  return repository;
});

/// 存储与缓存盘点 / 清理（SET-09）。默认使用真实 %APPDATA%/XiugouTV。
final cacheMaintenanceProvider =
    Provider<CacheMaintenance>((ref) => CacheMaintenance());

/// 数据备份与恢复（SET-10）。读取前等待配置 / 设置保存链落定。
final dataBackupServiceProvider = Provider<DataBackupService>((ref) {
  return DataBackupService(
    appVersion: () => appVersionLabel ?? '未知版本',
    flushPendingWrites: () async {
      await Future.wait([
        ref.read(configRepositoryProvider).flushPendingWrites(),
        ref.read(settingsRepositoryProvider).flushPendingWrites(),
        ref.read(liveRepositoryProvider).flushPendingWrites(),
        ref.read(searchHistoryRepositoryProvider)?.flush() ?? Future<void>.value(),
        ref.read(trackPreferenceStoreProvider).flush(),
      ]);
    },
  );
});

final watchSnapshotStoreProvider = Provider<WatchSnapshotStore>((ref) {
  final store = WatchSnapshotStore(DataDirectoryManager.currentPath,
      sendThumbnail: ref.watch(detachedPlaybackClientProvider)?.sendThumbnail);
  ref.onDispose(store.dispose);
  unawaited(store.load());
  return store;
});

/// 播放进度跟踪器：把播放位置持续写回历史记录（断点续播数据源）
final playbackHistoryTrackerProvider = Provider<PlaybackHistoryTracker>((ref) {
  final engine = ref.watch(playerEngineProvider);
  final capturesFrames = engine.runtimeType == MpvPlayerEngine;
  final tracker = PlaybackHistoryTracker(
    engine: engine,
    repository: ref.watch(configRepositoryProvider),
    snapshotStore: capturesFrames ? ref.watch(watchSnapshotStoreProvider) : null,
    writeSnapshot: capturesFrames ? engine.writeWatchSnapshot : null,
  );
  ref.onDispose(tracker.dispose);
  return tracker;
});

/// 自动换线提示（SET-12）：由播放器外层监听并显示顶部浮层消息。
final lineSwitchNoticeProvider = StateProvider<String?>((ref) => null);

/// 播放器内手动换线（SET-12 重做）：与自动换线共用同一条执行链路。
final manualLineSwitchProvider =
    Provider<Future<void> Function(PlaybackSession, int)>((ref) {
  return (session, sourceIndex) =>
      _manualSwitchToLine(ref, session, sourceIndex);
});

/// 早期错误自动换线控制器（SET-12）。
final autoLineSwitchProvider = Provider<AutoLineSwitchController>((ref) {
  final controller = AutoLineSwitchController(
    engine: ref.watch(playerEngineProvider),
    canSwitch: (epoch) {
      if (epoch != _playbackSessionEpoch) return false;
      if (ref.read(settingsPageOpenProvider)) return false;
      if (ref.read(playerRefreshBusyProvider) ||
          ref.read(playbackSourceChangeProvider) != null) {
        return false;
      }
      final session = ref.read(activePlaybackSessionProvider);
      if (ref.read(playerEngineProvider).failedPausedResumePosition != null) return false;
      final spec = ref.read(activePlaySpecProvider);
      return session != null &&
          !session.switching &&
          spec != null &&
          !spec.isLive;
    },
    onCandidate: (candidate, position, epoch) =>
        _autoSwitchToLine(ref, candidate, position, epoch),
    onNotice: (message) =>
        ref.read(lineSwitchNoticeProvider.notifier).state = message,
    onBusyChanged: (busy) =>
        ref.read(playerAutoSwitchBusyProvider.notifier).state = busy,
    isEnabled: () =>
        ref.read(settingsRepositoryProvider).playerSettings.autoLineSwitch,
    onSameSiteExhausted: ref.read(autoCrossSiteRecoveryProvider),
    isSameSiteExhaustionEnabled: () => _autoCrossSiteEnabled(ref),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

/// 本地 companion 代理播放中断后的有界自恢复控制器在主视图 `initState` 创建：
/// 它需要 `WidgetRef`（内部走 `_refreshPlayback`），不能放在 Provider 里。



/// 同步响应式 VodConfig 状态 Notifier
class VodConfigNotifier extends StateNotifier<VodConfig> {
  final ConfigRepository _repo;
  StreamSubscription? _sub;

  VodConfigNotifier(this._repo) : super(_repo.currentVodConfig) {
    _sub = _repo.vodConfigStream.listen((cfg) {
      state = cfg;
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final vodConfigProvider =
    StateNotifierProvider<VodConfigNotifier, VodConfig>((ref) {
  final repo = ref.watch(configRepositoryProvider);
  return VodConfigNotifier(repo);
});

/// 同步响应式 Site 状态 Notifier
class CurrentSiteNotifier extends StateNotifier<Site?> {
  final ConfigRepository _repo;
  StreamSubscription? _sub;

  CurrentSiteNotifier(this._repo) : super(_repo.selectedSite) {
    _sub = _repo.siteStream.listen((site) {
      state = site;
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final currentSiteProvider =
    StateNotifierProvider<CurrentSiteNotifier, Site?>((ref) {
  final repo = ref.watch(configRepositoryProvider);
  return CurrentSiteNotifier(repo);
});

/// 同步响应式 History 状态 Notifier
class HistoryNotifier extends StateNotifier<List<HistoryRecord>> {
  final ConfigRepository _repo;
  StreamSubscription? _sub;

  HistoryNotifier(this._repo) : super(_repo.historyRecords) {
    _sub = _repo.historyStream.listen((list) {
      state = list;
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final historyProvider =
    StateNotifierProvider<HistoryNotifier, List<HistoryRecord>>((ref) {
  final repo = ref.watch(configRepositoryProvider);
  return HistoryNotifier(repo);
});

/// 同步响应式 Favorites 状态 Notifier
class FavoritesNotifier extends StateNotifier<List<VodItem>> {
  final ConfigRepository _repo;
  StreamSubscription? _sub;

  FavoritesNotifier(this._repo) : super(_repo.favorites) {
    _sub = _repo.favoritesStream.listen((list) {
      state = list;
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final favoritesProvider =
    StateNotifierProvider<FavoritesNotifier, List<VodItem>>((ref) {
  final repo = ref.watch(configRepositoryProvider);
  return FavoritesNotifier(repo);
});

/// 同步响应式直播收藏状态（§33）。直播频道与点播影片是两份独立数据，
/// 因此各自一个 Notifier；抽屉「收藏频道」置顶分类（§34）从这里取键。
class LiveFavoritesNotifier extends StateNotifier<List<Live>> {
  final ConfigRepository _repo;
  StreamSubscription? _sub;

  LiveFavoritesNotifier(this._repo) : super(List.unmodifiable(_repo.liveFavorites)) {
    _sub = _repo.liveFavoritesStream.listen((list) {
      state = List.unmodifiable(list);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final liveFavoritesProvider =
    StateNotifierProvider<LiveFavoritesNotifier, List<Live>>((ref) {
  final repo = ref.watch(configRepositoryProvider);
  return LiveFavoritesNotifier(repo);
});

/// 弹窗探测（§40）：有模态弹窗时窗口仍要能拖动。
final _dialogObserverProvider = Provider<DialogRouteObserver>((ref) => DialogRouteObserver());

final activePlaySpecProvider = StateProvider<MediaPlaySpec?>((ref) => null);

/// §16 起播准备态：非空时立刻把播放页亮出来（解析仍在原链路里跑）。
///
/// 只用它决定「播放页是否出现」与「页内骨架/失败面板显示什么」，
/// 不参与会话、换线与历史——那些仍由 `activePlaySpec` / `PlaybackSession` 负责。
final playbackIntentProvider = StateProvider<PlaybackIntent?>((ref) => null);

/// §43 弹幕加载器（全应用一份；换集 / 退出由 [_DanmakuSessionSync] 驱动）。
final danmakuControllerProvider = Provider<DanmakuController>((ref) {
  final settings = ref.watch(settingsRepositoryProvider);
  final initial = settings.playerSettings.danmaku;
  final source = resolveDanmakuSource(initial.source);
  final controller = DanmakuController(
    source: source,
    // 自定义接口地址 / 协议是用户设置（不是构建配置）：填了就能用，改了就换客户端重拉。
    customApiUrl: initial.customApiUrl,
    customProtocol: initial.customApiProtocol,
    cache: DanmakuCache(p.join(DataDirectoryManager.currentPath, 'danmaku')),
  );
  final subscription = settings.playerSettingsStream.listen((next) {
    unawaited(controller.updateCustomInterface(
      next.danmaku.customApiUrl,
      protocol: next.danmaku.customApiProtocol,
    ));
    unawaited(controller.selectSource(resolveDanmakuSource(next.danmaku.source)));
  });
  ref.onDispose(() {
    unawaited(subscription.cancel());
    controller.dispose();
  });
  return controller;
});

/// §43 弹幕入口是否可用：内置接口（构建配置）或用户自定义接口（设置里填的）任一可用即可。
bool danmakuNavAvailable(DanmakuSettings settings) =>
    danmakuServiceConfiguredWith(settings.customApiUrl);

/// §43 本次播放的弹幕开关覆盖：null = 跟随设置默认值；退出播放页时复位。
final danmakuSessionOverrideProvider = StateProvider<bool?>((ref) => null);

final liveDanmakuClientProvider = Provider<LiveDanmakuClient>((ref) {
  final manager = ref.watch(siteApiProvider).companionManager;
  final client = LiveDanmakuClient(onActivity: manager.notifyActivity);
  ref.onDispose(client.dispose);
  return client;
});


/// 最近一次「点选集」的入参，供准备态「重试」复用（只存数据，不存闭包）。
final pendingPlayProvider =
    StateProvider<({VodItem item, EpisodeSelection selection, Site? site})?>(
        (ref) => null);

/// 准备态的作废计数：每次发起/取消都自增，迟到的解析结果直接丢弃。
int _playPreparationEpoch = 0;

/// §16 带准备态的起播：立意图 → 播放页先出现 → 解析 → 成功接管 / 失败留在页内。
///
/// 顶层函数（而非某个 State 的方法）是因为「播放页」与「详情/选集弹窗」分属两个类，
/// 两边都要能触发同一套逻辑。
Future<void> startEpisodePlaybackWithIntent(
  WidgetRef ref,
  VodItem item,
  EpisodeSelection selection, {
  Site? targetSite,
}) async {
  final epoch = ++_playPreparationEpoch;
  _playbackSessionEpoch++;
  ref.read(playbackSourceChangeProvider)?.cancelToken.cancel();
  final episode = selection.episodes[selection.index];
  final intent = PlaybackIntent(
    title: item.name,
    subtitle: '${episode.name} · ${selection.sourceName}',
    cover: item.pic,
  );
  ref.read(pendingPlayProvider.notifier).state =
      (item: item, selection: selection, site: targetSite);
  ref.read(playbackIntentProvider.notifier).state = intent;

  final result = await () async {
    try {
      return await _startEpisodePlayback(
        ref,
        item: item,
        sourceName: selection.sourceName,
        episodes: selection.episodes,
        index: selection.index,
        targetSite: targetSite,
        sources: selection.sources,
        sourceIndex: selection.sourceIndex,
        resumeRecord: selection.resumeRecord,
      );
    } catch (error) {
      // 骨架不能永远转：异常也收敛成失败态（可重试）。
      return (
        error: '播放解析异常：$error',
        resumeMatch: null,
        missingAddress: false,
      );
    }
  }();
  // 期间用户点了「返回」或又发起新一次播放：本次结果作废。
  if (!ref.context.mounted || epoch != _playPreparationEpoch) return;
  if (result.error != null) {
    // 保留当前选集，用户仍可重试、换源或返回。
    ref.read(playbackIntentProvider.notifier).state = intent.copyWith(
      status: result.missingAddress
          ? PlaybackPrepareStatus.missingAddress
          : PlaybackPrepareStatus.failed,
      error: result.error,
    );
    return;
  }
  // 成功：真实播放规格已就位，撤掉准备态。
  ref.read(playbackIntentProvider.notifier).state = null;
  ref.read(pendingPlayProvider.notifier).state = null;
  _showResumeHint(ref, result.resumeMatch);
}

/// 准备态「重试」：用同一份待播数据再跑一次。
Future<void> retryPlayPreparation(WidgetRef ref) async {
  final retry = ref.read(_embyRetryProvider);
  if (retry != null && ref.read(pendingPlayProvider) == null) {
    await retry();
    return;
  }
  final pending = ref.read(pendingPlayProvider);
  if (pending == null) return;
  await startEpisodePlaybackWithIntent(ref, pending.item, pending.selection,
      targetSite: pending.site);
}

void _invalidatePlayPreparation(WidgetRef ref, {bool leavingPlayer = false}) {
  _playPreparationEpoch++;
  final sourceChange = ref.read(playbackSourceChangeProvider);
  sourceChange?.cancelToken.cancel();
  if (sourceChange == null || leavingPlayer) {
    _playbackSessionEpoch++;
  }
}

/// 作废在途结果并清理准备态，由调用方决定是否离开播放器。
void cancelPlayPreparation(WidgetRef ref) {
  _invalidatePlayPreparation(ref);
  ref.read(_embyRetryProvider.notifier).state = null;
  ref.read(pendingPlayProvider.notifier).state = null;
  ref.read(playbackIntentProvider.notifier).state = null;
}

void _cancelPreparationFromPlayer(WidgetRef ref) {
  final intent = ref.read(playbackIntentProvider);
  if (intent == null) return;
  if (ref.read(activePlaySpecProvider) != null) {
    cancelPlayPreparation(ref);
    return;
  }
  unawaited(_returnFromPlayer(ref, () => cancelPlayPreparation(ref),
      preparingToCancel: intent
    ));
}

/// 音量落盘防抖（§36）：拖动音量条会连续上报，500ms 内的多次只写最后一次。
Timer? _volumeCommitTimer;
double? _pendingVolumeCommit;

/// 记住用户调好的音量（§36）：写进 player_settings.defaultVolume，全局一个值。
///
/// 静音（0）**不写入** —— 否则「静音一次」会让下次起播的默认音量也变成 0，
/// 用户会以为播放器坏了。静音状态本身不跨会话记忆，符合已批准口径。
void _commitPlaybackVolume(WidgetRef ref, double value) {
  if (value <= 0) return;
  _pendingVolumeCommit = value;
  _volumeCommitTimer?.cancel();
  _volumeCommitTimer = Timer(const Duration(milliseconds: 500), () {
    final target = _pendingVolumeCommit;
    _pendingVolumeCommit = null;
    if (target == null) return;
    final repo = ref.read(settingsRepositoryProvider);
    final current = repo.playerSettings.defaultVolume;
    if ((current - target).abs() < 0.5) return;
    unawaited(repo.updatePlayerSettings(
      repo.playerSettings.copyWith(
        defaultVolume: target.clamp(0.0, 100.0).roundToDouble(),
      ),
    ));
  });
}

/// 记住用户手动选择的播放倍速（仅开启「记住播放倍速」时落盘到 defaultRate）。
void _commitPlaybackRate(WidgetRef ref, double value) {
  final repo = ref.read(settingsRepositoryProvider);
  final settings = repo.playerSettings;
  if (!settings.rememberPlaybackRate) return;
  final clamped = double.parse(
    value.clamp(PlayerSettings.minRate, PlayerSettings.maxRate).toStringAsFixed(2),
  );
  if ((settings.defaultRate - clamped).abs() < 0.005) return;
  unawaited(repo.updatePlayerSettings(
    settings.copyWith(defaultRate: clamped),
  ));
}
/// 静音起播提醒的去重表（§36 / §36-R）：按「影片身份」去重，换片重新提示。
final MutedPlaybackHintRegistry _mutedHintRegistry =
    MutedPlaybackHintRegistry();

/// 静音起播提醒：**每部影片最多一次**（同一部片内切集/暂停继续不重复打扰）。
void _showMutedHintForSpec(WidgetRef ref) {
  final spec = ref.read(playerEngineProvider).currentSpec;
  if (spec == null) return;
  final key = MutedPlaybackHintRegistry.keyFor(
    title: spec.title,
    url: spec.url,
  );
  if (!_mutedHintRegistry.shouldHint(key)) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    showAppMessage('当前是静音，点音量按钮即可恢复', type: AppMessageType.info);
  });
}

/// 播放会话（点播剧集上下文，仅内存）：供播放器内「上一集 / 下一集」使用。
///
/// 详情页选集、播放内切集、历史续播都会建立；直播 / 推送直链不建立会话。
class PlaybackSession {
  final VodItem item;
  final String sourceName;
  final List<VodEpisode> episodes;
  final int index;
  /// 换到顺序不同的线路后，仍用原选集的集号继续匹配。
  final int episodeNumber;
  final Site? site;

  /// 同一详情页的全部播放线路（SET-12 自动换线候选）。
  final List<PlayFrom> sources;
  final TvBoxIntro? tvBoxIntro;

  /// 当前线路在 [sources] 中的下标。
  final int sourceIndex;

  /// 已尝试过的线路键（`lineSwitchKey`）；每个会话只增不减。
  ///
  /// 语义是「用过」（含当前线路、含手动切换成功的线路），**不是「失败」**；
  /// 只服务自动换线候选过滤，不能拿来判断 UI 是否可点。
  final Set<String> triedLines;

  /// 本会话里**确认失败**的线路键（解析为空 / 启动抛错）；切集时清空。
  ///
  /// 抽屉与线路面板的「不可点」只认这个集合：否则从 A 切到 B 后，
  /// A 因为「已试过」被永久禁用，用户再也换不回来。
  final Set<String> failedLines;

  /// 切换进行中：两个切集按钮一并禁用，防止重复触发。
  final bool switching;

  const PlaybackSession({
    required this.item,
    required this.sourceName,
    required this.episodes,
    required this.index,
    int? episodeNumber,
    required this.site,
    this.sources = const [],
    this.tvBoxIntro,
    this.sourceIndex = 0,
    this.triedLines = const {},
    this.failedLines = const {},
    this.switching = false,
  }) : episodeNumber = episodeNumber ?? index + 1;

  bool get hasPrev => index > 0;

  bool get hasNext => index < episodes.length - 1;

  PlaybackSession copyWith({
    int? index,
    bool? switching,
    String? sourceName,
    List<VodEpisode>? episodes,
    List<PlayFrom>? sources,
    TvBoxIntro? tvBoxIntro,
    int? sourceIndex,
    Set<String>? triedLines,
    Set<String>? failedLines,
  }) =>
      PlaybackSession(
        item: item,
        sourceName: sourceName ?? this.sourceName,
        episodes: episodes ?? this.episodes,
        index: index ?? this.index,
        episodeNumber: episodes != null || index == null || index == this.index
            ? episodeNumber
            : null,
        site: site,
        sources: sources ?? this.sources,
        tvBoxIntro: tvBoxIntro ?? this.tvBoxIntro,
        sourceIndex: sourceIndex ?? this.sourceIndex,
        triedLines: triedLines ?? this.triedLines,
        failedLines: failedLines ?? this.failedLines,
        switching: switching ?? this.switching,
      );
}

final activePlaybackSessionProvider =
    StateProvider<PlaybackSession?>((ref) => null);

typedef _PlaybackTitleMatch = ({
  VodItem item,
  String? siteKey,
  TmdbPreferences settings,
  TmdbMovie movie,
});

final _playbackTitleMatchProvider =
    StateProvider<_PlaybackTitleMatch?>((ref) => null);

bool _sameTitleMatch(_PlaybackTitleMatch? match, VodItem item,
        String? siteKey, TmdbPreferences settings) =>
    match != null && identical(match.item, item) &&
    match.siteKey == siteKey && match.settings == settings;

// Use the same site, item and release evidence as the detail page. Episode
// changes keep this key; changing films drops the previous subscription.
final _playbackTitleLogoProvider = FutureProvider.autoDispose.family<
    ImageProvider?,
    ({VodItem item, String? siteKey, List<PlayFrom> sources})>((ref, media) {
  final prefs = ref.watch(appearancePreferencesProvider.select(
        (value) => value.valueOrNull?.tmdb,
      )) ??
      ref.read(settingsRepositoryProvider).appearancePreferences.tmdb;
  if (!prefs.cinematic) return null;
  final item = media.siteKey == null || media.siteKey == media.item.siteKey
      ? media.item
      : media.item.copyWith(siteKey: media.siteKey);
  final tmdb = ref.watch(tmdbRepositoryProvider);

  ImageProvider? logoFor(TmdbMovie? match) {
    final url = match?.logo?.trim();
    return url == null || url.isEmpty ? null : tmdbTitleLogoImage(url);
  }

  final played = ref.read(_playbackTitleMatchProvider);
  final cached = _sameTitleMatch(played, media.item, media.siteKey, prefs)
      ? played!.movie
      : tmdb.cachedForDetail(item, prefs, sources: media.sources);
  if (cached != null) return logoFor(cached);
  final cancel = CancelToken();
  ref.onDispose(() => cancel.cancel());
  return tmdb.lookup(item, prefs, sources: media.sources, cancel: cancel)
      .then(logoFor);
});

/// 选集抽屉正在浏览的线路。null 表示跟随实际播放线路；只切目录时不改播放真相。
final episodeBrowseSourceIndexProvider = StateProvider<int?>((ref) => null);

/// §15 详情弹窗「当前集」：仅同站同片且有播放会话时返回快照，否则 `null`。
///
/// 只看会话、不看 `activePlaySpec`：关闭播放器会先清空规格，随后才恢复详情弹窗，
/// 用规格会把「播放中返回选集」这条主路径判成没有当前集。
CurrentEpisode? currentEpisodeForDetail({
  required PlaybackSession? session,
  required String vodId,
  required String? siteKey,
}) {
  if (session == null) return null;
  if (session.item.id != vodId) return null;
  if (session.site?.key != siteKey) return null;
  final index = session.index;
  if (index < 0 || index >= session.episodes.length) return null;
  return CurrentEpisode(
    sourceName: session.sourceName,
    index: index,
    episodeName: session.episodes[index].name,
  );
}

/// 详情左栏「上次播放」：同站同片最近一条历史；没有返回 `null`。
///
/// 历史按 `vodId + 集名` 存多条，这里只取时间最新的一条，站点不同不算同一部。
HistoryRecord? latestHistoryForDetail(
  Iterable<HistoryRecord> records, {
  required String vodId,
  required String? siteKey,
}) {
  HistoryRecord? latest;
  for (final record in records) {
    if (record.vodId != vodId || record.siteKey != siteKey) continue;
    if (latest == null || record.timestamp > latest.timestamp) latest = record;
  }
  return latest;
}

/// 片头 / 片尾偏好（响应式）：播放器按钮回显与设置页共用同一来源。
final playSkipPreferencesProvider = StreamProvider<PlaySkipPreferences>((ref) {
  final repository = ref.watch(settingsRepositoryProvider);
  return repository.playSkipPreferencesStream;
});

/// 播放刷新忙碌态（仅内存）。
///
/// 刷新进行中：刷新按钮与切集按钮一并禁用，避免两条启动链路竞争。
final playerRefreshBusyProvider = StateProvider<bool>((ref) => false);

/// 自动换线忙碌态（仅内存）：换线解析 / 启动期间禁用刷新与切集。
final playerAutoSwitchBusyProvider = StateProvider<bool>((ref) => false);

/// 播放会话变更代际（全局递增）。
///
/// 建立 / 关闭会话与每次发起切集都会递增；切换流程在解析与启动前后校验，
/// 迟到的异步结果在代际不一致时必须作废（不播放、不写历史、不更新 UI）。
int _playbackSessionEpoch = 0;

/// 长按临时加速期间用户原本的倍速；未在长按时为 null。
///
/// 切集 / 换线要继承「用户倍速」，而长按期间 `engine.rate` 读到的是临时倍率；
/// 自动连播不经播放器按键入口，取值时长按可能还没被取消。
double? _holdBaseRate;

/// 起播前应继承的倍速（见 [_holdBaseRate]）。
double _inheritableRate(MpvPlayerEngine engine) => _holdBaseRate ?? engine.rate;

/// 当前「刷新」的持有者代际：只有持有者可以复位忙碌态（避免旧刷新清掉新刷新的忙碌态）。
int? _refreshOwnerEpoch;

// --- 点播剧集播放管线（详情页选集与播放内切集共用同一链路） ---

/// 配置或站点可独立于播放代际变化；异步结果提交前必须同时核验三者。
bool Function() _playbackRequestStaleGuard(WidgetRef ref) {
  final epoch = _playbackSessionEpoch;
  final repository = ref.read(configRepositoryProvider);
  final config = repository.currentVodConfig;
  final siteKey = repository.selectedSite?.key;
  return () =>
      !ref.context.mounted ||
      epoch != _playbackSessionEpoch ||
      !identical(config, repository.currentVodConfig) ||
      siteKey != repository.selectedSite?.key;
}

/// 统一的播放启动入口（保持既有语义）：
/// - [historyRecordId] 非空时开启进度跟踪（点播）；为空时停止跟踪（直播 / 推送直链不进历史）；
/// - 跟踪必须在 `play()` 之前挂上，以免漏掉起播后的首批位置事件；
/// - [restoreRecordId] 启动失败时把跟踪对象改回仍在其位的那条记录（不写错记录）；
/// - [isStale] 引擎启动窗口内的作废判定：为 true 时不提交播放规格，避免迟到结果
///   把已关闭的播放器重新唤醒（幽灵播放）。
Future<void> _launchPlayback(WidgetRef ref, MediaPlaySpec spec,
    {String? historyRecordId,
    PlaybackSession? detachedSession,
    String? restoreRecordId,
    bool Function()? isStale,
    _LiveCatalogPlaybackSnapshot? liveCatalog,
    bool preserveRate = false,
    bool keepSettingsOpen = false,
    MpvEpisodePreload? preloaded,
    PlaybackInteractionOrigin interactionOrigin =
        PlaybackInteractionOrigin.foreground}) async {
  bool stale() => !ref.context.mounted || (isStale?.call() ?? false);
  if (stale()) {
    if (preloaded != null && ref.context.mounted) {
      ref.read(playerEngineProvider).cancelNextEpisodePreload(preloaded);
    }
    return;
  }
  if (ref.read(detachedPlaybackClientProvider) == null && Platform.isWindows &&
      ref.read(settingsRepositoryProvider).playerSettings.independentPlaybackWindow) {
    final coordinator = ref.read(detachedPlaybackCoordinatorProvider);
    try {
      await coordinator.open(spec,
        playbackSession: detachedSession ?? ref.read(activePlaybackSessionProvider),
        historyRecordId: historyRecordId, liveRuntime: ref.read(liveRuntimeProvider), isStale: stale);
      if (preloaded != null) ref.read(playerEngineProvider).cancelNextEpisodePreload(preloaded);
      await ref.read(playbackHistoryTrackerProvider).stop();
      await ref.read(playerEngineProvider).stop();
      ref.read(activePlaySpecProvider.notifier).state = null;
      ref.read(playbackIntentProvider.notifier).state = null;
      ref.read(settingsPageOpenProvider.notifier).state = false;
      return;
    } catch (_) {
      showAppMessage('独立播放窗口打开失败，已切回当前窗口播放', type: AppMessageType.warning);
    }
    if (stale()) return;
  } else if (ref.read(detachedPlaybackClientProvider) == null &&
      ref.read(detachedPlaybackCoordinatorProvider).active) {
    await ref.read(detachedPlaybackCoordinatorProvider).shutdown();
  }
  beginPlaybackInteraction(ref, interactionOrigin);
  // invariant: 只有显式选台或同频道事务传入目录归属，独立来源不继承旧频道。
  final catalogSnapshot =
      liveCatalog ?? _LiveCatalogPlaybackSnapshot.forChannel(spec, null);
  final tracker = ref.read(playbackHistoryTrackerProvider);
  final engine = ref.read(playerEngineProvider);
  final savedRate =
      preserveRate && !spec.isLive ? _inheritableRate(engine) : null;
  Future<void> discardStaleOpen() async {
    // invariant: 只能清理本次仍持有的打开结果，不能停止后续请求的引擎或历史跟踪。
    if (!identical(engine.currentSpec, spec)) return;
    tracker.track(null, flushPrevious: false);
    await engine.stop();
  }

  if (historyRecordId == null) {
    ref.read(autoLineSwitchProvider).disarm();
  }
  String? snapshotOwner;
  if (historyRecordId != null) {
    snapshotOwner = tracker.track(historyRecordId, waitForSnapshotCommit: true);
  } else {
    unawaited(tracker.stop());
  }
  try {
    if (preloaded == null) {
      await engine.play(spec);
    } else {
      await engine.playPreloaded(spec, preloaded);
    }
    if (!stale() && savedRate != null) {
      await engine.setRate(savedRate);
    }
  } catch (_) {
    if (stale()) {
      await discardStaleOpen();
      rethrow;
    }
    // 启动失败：跟踪对象改回原记录（flushPrevious: false 避免把原集位置写进目标集记录）
    tracker.track(restoreRecordId, flushPrevious: false, waitForSnapshotCommit: true);
    rethrow;
  }
  if (stale()) {
    await discardStaleOpen();
    return;
  }
  final committed = catalogSnapshot.rebase(spec, ref.read(liveRuntimeProvider));
  ref.read(liveRuntimeProvider.notifier).state = committed.runtime;
  ref.read(activePlaySpecProvider.notifier).state = committed.spec;
  _observeEmby(ref, spec, committed.spec);
  if (historyRecordId != null) tracker.bindSnapshot(snapshotOwner, spec, committed.spec);
  // 起播时收起设置中心，避免视频在隐藏状态下播放
  if (!keepSettingsOpen) {
    ref.read(settingsPageOpenProvider.notifier).state = false;
  }
}

// --- ⑤ 直播播放（入口直连 / 切台 / 抽屉与管理弹窗共用） ---

/// 直播频道收藏的两处入口（播放器抽屉 / 主视图频道弹窗）共用同一套回调，
/// 避免各写一份失败处理。落盘失败会提示并 rethrow，弹窗据此回退星标。
class LiveFavoriteActions {
  final Set<String> keys;
  final Future<void> Function(Live) toggle;

  const LiveFavoriteActions({required this.keys, required this.toggle});
}

LiveFavoriteActions _liveFavoriteActions(WidgetRef ref) {
  final repo = ref.read(configRepositoryProvider);
  return LiveFavoriteActions(
    keys: repo.liveFavorites.map((e) => e.key).toSet(),
    toggle: (channel) async {
      try {
        await repo.toggleLiveFavorite(channel);
      } on DataRestorePendingRestartException catch (error) {
        showAppMessage(error.message, type: AppMessageType.error);
        rethrow;
      } catch (_) {
        showAppMessage('收藏保存失败，请稍后重试', type: AppMessageType.error);
        rethrow;
      }
    },
  );
}

/// 起播指定直播频道：更新运行态（抽屉 / 切台的单一数据源）、记录启动入口与
/// 「上次频道」（以用户选择为准——失败也保留，便于下次原样重试）。
/// 返回是否成功起播；失败给统一提示而不抛出（直播失败可直接换台重试）。
Future<bool> _startLiveChannel(WidgetRef ref, List<Live> channels, int index,
    {bool Function()? isStale,
    bool keepSettingsOpen = false,
    int lineIndex = 0}) async {
  if (index < 0 ||
      index >= channels.length ||
      !ref.context.mounted ||
      (isStale?.call() ?? false)) {
    return false;
  }
  final sessionEpoch = ++_playbackSessionEpoch;
  _playPreparationEpoch++;
  ref.read(playbackSourceChangeProvider)?.cancelToken.cancel();
  ref.read(pendingPlayProvider.notifier).state = null;
  ref.read(playbackIntentProvider.notifier).state = null;
  final live = channels[index];
  final serial = ++_liveLaunchSerial;
  bool stale() =>
      !ref.context.mounted ||
      sessionEpoch != _playbackSessionEpoch ||
      serial != _liveLaunchSerial ||
      (isStale?.call() ?? false);
  ref.read(livePlaybackProbingProvider.notifier).state = false;
  final committed = ref.read(liveRuntimeProvider)?.committedPlayback;
  ref.read(liveRuntimeProvider.notifier).state = LivePlaybackRuntime(
    channels: List.unmodifiable(channels),
    index: index,
    sourceLocation: ref.read(liveRepositoryProvider).sourceHistory.active,
    committedPlayback: committed != null &&
            identical(committed.spec, ref.read(activePlaySpecProvider))
        ? committed
        : null,
  );
  unawaited(
      ref.read(settingsRepositoryProvider).recordLastEntry(StartupEntry.live));
  unawaited(ref
      .read(liveRepositoryProvider)
      .saveLastChannelKey(liveChannelBookmark(live)));
  try {
    final spec = await _resolveLivePlaySpec(ref, live, serial, lineIndex);
    if (spec == null || stale()) return false;
    await _launchPlayback(ref, spec,
        isStale: stale,
        liveCatalog: _LiveCatalogPlaybackSnapshot.forChannel(spec, live),
        keepSettingsOpen: keepSettingsOpen);
    return !stale();
  } catch (_) {
    if (stale()) return false;
    showAppMessage('直播播放失败，请检查地址或尝试其他频道', type: AppMessageType.error);
    return false;
  }
}

/// ⑤-3 切台：相对位移循环选择（← / → 与抽屉共用），成功后给轻提示。
Future<void> _switchLiveChannel(WidgetRef ref, int delta) async {
  if (!ref.context.mounted) return;
  final runtime = ref.read(liveRuntimeProvider);
  final playingIndex =
      _livePlayingIndex(ref.read(activePlaySpecProvider), runtime);
  if (runtime == null || playingIndex < 0 || delta == 0) return;
  final next = (playingIndex + delta) % runtime.channels.length;
  final name = runtime.channels[next].name;
  final started = await _startLiveChannel(ref, runtime.channels, next);
  if (started) {
    showAppMessage('已切换至 $name', type: AppMessageType.info);
  }
}

/// 频道 → 播放参数：按需先只读清单识别播放方式（见 [shouldProbeLiveChannel]）。
/// 识别期间又换了台时返回 null（旧结果作废）。
Future<MediaPlaySpec?> _resolveLivePlaySpec(
  WidgetRef ref,
  Live live,
  int serial,
  int lineIndex,
) async {
  final url = livePlaySpec(live, lineIndex: lineIndex).url;
  final choice = ref.read(livePlaybackChoicesProvider)[url];
  final settings = ref.read(settingsRepositoryProvider).playerSettings;
  final probe = shouldProbeLiveChannel(
        live: live.copyWith(url: url),
        choice: choice,
        isManualChannel: live.groupName == LiveRepository.manualSourceName,
        autoDetect: settings.autoDetectLiveDirectMode,
      ) &&
      (choice == LivePlaybackChoice.auto ||
          !_liveProbeFailedUrls.contains(url));
  if (!probe) return livePlaySpec(live, choice: choice, lineIndex: lineIndex);
  final probing = ref.read(livePlaybackProbingProvider.notifier);
  probing.state = true;
  try {
    final result = await sharedHlsPlaylistProbe.probe(
      url,
      headers: withBrowserHeaderFallbacks(
        live.headers.isEmpty ? null : live.headers,
        url,
        enabled: settings.browserHeaders,
      ),
    );
    if (serial != _liveLaunchSerial) return null;
    if (result.failed) {
      _liveProbeFailedUrls.add(url);
    } else {
      _liveProbeFailedUrls.remove(url);
    }
    return livePlaySpec(live,
        choice: choice, probe: result, lineIndex: lineIndex);
  } finally {
    if (serial == _liveLaunchSerial) probing.state = false;
  }
}

void _openLiveWorkspace(WidgetRef ref) => ref.read(homeSearchBridgeProvider).onLiveSources?.call();

Future<({MediaPlaySpec? spec, Object? error})> _resolveEpisodeSpec(
  WidgetRef ref, {
  required Site? site,
  required String sourceName,
  required String episodeUrl,
  required PlaybackResolutionBudget budget,
  Duration? attemptLimit,
}) async {
  try {
    final api = ref.read(siteApiProvider);
    var attempts = 0;
    Future<MediaPlaySpec> resolve() {
      final currentBudget = attempts++ == 0 ? budget : PlaybackResolutionBudget(
        budget.limit, isCurrent: budget.isCurrent, owner: budget.owner,
        background: budget.background);
      return currentBudget.resolve((request) => api.resolvePlayback(
        site, id: episodeUrl, flag: sourceName,
        preferredQualityName: ref.read(playbackQualityPreferencesProvider)[site?.key],
        parses: ref.read(configRepositoryProvider).currentVodConfig.parsesFor(site),
        parseEngine: ref.read(parseEngineProvider), request: request), attemptLimit: attemptLimit);
    }
    final resolved = site == null || budget.background ? await resolve()
        : await api.runForegroundJavaRequest(site, resolve, operation: '播放 ${site.name}',
            isCancelled: () => !ref.context.mounted || !(budget.isCurrent?.call() ?? true));
    if (resolved.url.trim().isEmpty) {
      return (
        spec: null,
        error: const PlaybackAddressMissing('站源未返回播放地址'),
      );
    }
    return (spec: resolved, error: null);
  } catch (error) {
    return (spec: null, error: error);
  }
}

HistoryResumeMatch? _episodeResumeMatch(
    WidgetRef ref, VodItem item, List<VodEpisode> episodes, int index) =>
    ref.read(configRepositoryProvider).findLatestResumeCandidate(
      vodId: item.id, vodName: item.name, episodeName: episodes[index].name,
      siteKey: item.siteKey ?? ref.read(configRepositoryProvider).selectedSite?.key,
      singleEpisode: episodes.length == 1 ||
          (episodes.isNotEmpty && episodes.every((e) => isMovieEpisodeName(e.name))),
    );

Duration _episodeStartAt(WidgetRef ref, String vodId, HistoryRecord? existing) {
  final opening = _openingStart(ref, vodId);
  final resume = existing?.resumePosition ?? Duration.zero;
  return opening != null && opening > resume ? opening : resume;
}

String? _episodeSubtitleGroupKey(VodItem item, Site? site) {
  if (item.id.trim().isEmpty) return null;
  return jsonEncode([
    site == null ? item.siteKey ?? '' : HomeSitePreference.requestIdentity(site),
    item.id,
  ]);
}

String? _episodeTrackPreferenceKey(
  VodItem item,
  String sourceName,
  Site? site,
) => trackPreferenceKey(
  siteIdentity: site == null
      ? item.siteKey ?? ''
      : HomeSitePreference.requestIdentity(site),
  vodId: item.id,
  sourceName: sourceName,);

TvBoxIntro? _cachedTvBoxIntro(TmdbRepository tmdb, TmdbPreferences prefs,
    VodItem item, Site? site, {_PlaybackTitleMatch? played, List<PlayFrom> sources = const []}) {
  if (site == null || isBuiltinSite(site) || historyPushShare(item.id) != null) {
    return null;
  }
  final displayed = _sameTitleMatch(played, item, site.key, prefs)
      ? played!.movie : null;
  return tmdb.cachedIntro(item, prefs, siteKey: site.key, displayed: displayed, sources: sources);
}

void _resolveTvBoxIntroAsync(
  WidgetRef ref, {
  required VodItem item,
  required Site? site,
  required List<PlayFrom> sources,
  required MediaPlaySpec launchedSpec,
  required int sessionEpoch,
}) {
  if (launchedSpec.isLive ||
      launchedSpec.introMedia != null ||
      site == null ||
      isBuiltinSite(site) ||
      historyPushShare(item.id) != null) {
    return;
  }
  final settingsRepo = ref.read(settingsRepositoryProvider);
  final tmdb = ref.read(tmdbRepositoryProvider);
  final tmdbPrefs = settingsRepo.appearancePreferences.tmdb;
  if (settingsRepo.playSkipReadFailed ||
      !settingsRepo.playSkipPreferences.introDbEnabled ||
      settingsRepo.historyReadFailed ||
      settingsRepo.historyPreferences.incognito ||
      !tmdb.hasApiKey(tmdbPrefs)) {
    return;
  }
  final engine = ref.read(playerEngineProvider);
  unawaited(() async {
    final resolvedIntro = await tmdb.resolveIntro(
      item,
      tmdbPrefs,
      siteKey: site.key,
      sources: sources,
    );
    if (resolvedIntro == null || sessionEpoch != _playbackSessionEpoch) return;
    final currentSession = ref.read(activePlaybackSessionProvider);
    if (currentSession == null ||
        currentSession.item.id != item.id ||
        currentSession.site?.key != site.key) {
      return;
    }
    ref.read(activePlaybackSessionProvider.notifier).state =
        currentSession.copyWith(tvBoxIntro: resolvedIntro);
    final ep = currentSession.episodes.elementAtOrNull(currentSession.index);
    if (ep == null || pushFile(ep.url) != null) return;
    final media = resolvedIntro.forEpisode(
      item.name,
      currentSession.sourceName,
      currentSession.episodes,
      ep,
    );
    if (media != null) {
      engine.attachIntroMedia(launchedSpec, media);
      if (identical(ref.read(activePlaySpecProvider), launchedSpec)) {
        ref.read(activePlaySpecProvider.notifier).state =
            launchedSpec.copyWith(introMedia: media);
      }
    }
  }());
}

/// 构建目标集播放参数并写入历史记录（切集与详情页选集共用同一字段与记录 ID 规则）。
({MediaPlaySpec spec, String? recordId, HistoryResumeMatch? resumeMatch})
    _prepareEpisodePlayback(
  WidgetRef ref, {
  required VodItem item,
  required String sourceName,
  required List<VodEpisode> episodes,
  required int index,
  required Site? site,
  required MediaPlaySpec resolved,
  required TvBoxIntro? intro,
  HistoryRecord? resumeRecord,
}) {
  final episode = episodes[index];
  if (resolved.isLive) {
    return (
      spec: resolved.copyWith(
        headers: resolved.headers ?? site?.header,
        title: '${item.name} - ${episode.name} ($sourceName)',
        startPosition: Duration.zero,
      ),
      recordId: null,
      resumeMatch: null,
    );
  }
  final repo = ref.read(configRepositoryProvider);
  final file = pushFile(episode.url);
  final configIdentity = repo.currentConfigIdentity;
  final siteKey = item.siteKey ?? site?.key;
  final recordId = HistoryRecord.scopedId(
    configIdentity, siteKey, item.id, file?.id ?? episode.name,
  );
  final resumeMatch = resumeRecord == null && file == null
      ? _episodeResumeMatch(ref, item, episodes, index) : null;
  final existing = resumeRecord ?? resumeMatch?.record ?? (file == null ? null : repo.findHistoryById(recordId));
  final startPosition = _episodeStartAt(ref, item.id, existing);

  final spec = resolved.copyWith(
    introMedia: file == null ? intro?.forEpisode(item.name, sourceName, episodes, episode) : null,
    headers: resolved.headers ?? site?.header,
    title: '${item.name} - ${episode.name} ($sourceName)',
    startPosition: startPosition,
    subtitleGroupKey: _episodeSubtitleGroupKey(item, site),
    trackPreferenceKey: _episodeTrackPreferenceKey(item, sourceName, site),
  );

  // 记录播放历史（沿用已有进度，避免置顶时把断点清零）
  unawaited(
    repo.addHistory(
      HistoryRecord(
        id: recordId,
        configIdentity: configIdentity,
        vodId: item.id,
        vodName: item.name,
        vodPic: item.pic,
        episodeName: episode.name,
        sourceName: sourceName,
        playUrl: file == null ? resolved.url : '',
        episodeUrl: file?.id ?? episode.url,
        siteKey: item.siteKey ?? site?.key,
        siteName: item.siteName ?? site?.name,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        positionMs: existing?.positionMs ?? 0,
        durationMs: existing?.durationMs ?? 0,
      ),
    ),
  );
  return (spec: spec, recordId: recordId, resumeMatch: resumeMatch);
}

/// 详情页选集播放：解析 → 记录 → 启动 → 建立播放会话。
///
/// 首轮自动换线（SET-12）：当前线路解析 / 启动失败时，按详情页顺序尝试
/// 同站同片同集的最多 2 条备用线路；全部失败才返回错误。
Future<({String? error, HistoryResumeMatch? resumeMatch, bool missingAddress})>
    _startEpisodePlayback(
  WidgetRef ref, {
  required VodItem item,
  required String sourceName,
  required List<VodEpisode> episodes,
  required int index,
  Site? targetSite,
  List<PlayFrom>? sources,
  int sourceIndex = 0,
  HistoryRecord? resumeRecord,
}) async {
  if (index < 0 || index >= episodes.length) {
    return (
      error: playResolveFailureText(null),
      resumeMatch: null,
      missingAddress: false,
    );
  }
  final site = targetSite ?? ref.read(configRepositoryProvider).selectedSite;
  final isStale = _playbackRequestStaleGuard(ref);
  final prefs = ref.read(settingsRepositoryProvider).playerSettings;
  if (Platform.isWindows && prefs.independentPlaybackWindow && prefs.multiplePlaybackWindows &&
      ref.read(detachedPlaybackClientProvider) == null &&
      await ref.read(detachedPlaybackCoordinatorProvider).focusMatching(
        ref.read(configRepositoryProvider).currentConfigIdentity, site?.key ?? item.siteKey, item.id)) {
    return (error: null, resumeMatch: null, missingAddress: false);
  }
  if (isStale()) return (error: null, resumeMatch: null, missingAddress: false);
  final allSources = (sources == null || sources.isEmpty)
      ? <PlayFrom>[PlayFrom(name: sourceName, episodes: episodes)]
      : sources;
  final selectedIndex =
      sourceIndex >= 0 && sourceIndex < allSources.length ? sourceIndex : 0;
  final currentSource = allSources[selectedIndex];
  final currentEpisode = episodes[index];
  final tried = <String>{lineSwitchKey(selectedIndex, currentSource.name)};
  const backupLimit = 2;
  final backups = planLineCandidates(
    sources: allSources,
    currentSourceIndex: selectedIndex,
    episodeIndex: index,
    currentEpisodeUrl: currentEpisode.url,
    tried: tried,
    // Detect a capped list without making another playback request.
    maxCandidates: backupLimit + 1,
  );

  final attempts = <LineCandidate>[
    LineCandidate(
      source: currentSource,
      episode: currentEpisode,
      sourceIndex: selectedIndex,
      episodeIndex: index,
    ),
    ...backups.take(backupLimit),
  ];

  final budget = PlaybackResolutionBudget(
    attempts.length > 1
        ? PlaybackResolutionBudget.multipleLines
        : PlaybackResolutionBudget.singleLine,
    isCurrent: () => !isStale(),
  );
  Object? primaryError;
  Object? lastError;
  Object? lastMissingAddress;
  var missingAddresses = 0;
  const obsolete = (error: null, resumeMatch: null, missingAddress: false);
  final failed = <String>{};
  for (final candidate in attempts) {
    if (isStale()) return obsolete;
    tried.add(candidate.key);
    final (spec: resolved, error: resolveError) = await _resolveEpisodeSpec(
      ref,
      site: site,
      sourceName: candidate.source.name,
      episodeUrl: candidate.episode.url,
      budget: budget,
      attemptLimit: identical(candidate, attempts.last)
          ? null
          : PlaybackResolutionBudget.fallbackAttempt,
    );
    if (isStale()) return obsolete;
    if (resolved == null) {
      failed.add(candidate.key);
      final isPrimary = identical(candidate, attempts.first);
      if (resolveError is PlaybackAddressMissing ||
          resolveError is SpiderCallException &&
              resolveError.method == 'playerContent' &&
              resolveError.stage == 'empty') {
        missingAddresses++;
        lastMissingAddress = resolveError;
        if (isPrimary) primaryError ??= resolveError;
      } else {
        if (isPrimary) primaryError ??= resolveError;
        lastError = resolveError;
      }
      if (budget.exhausted) break;
      continue;
    }

    final intro = resolved.isLive ||
            candidate.source.episodes.elementAtOrNull(candidate.episodeIndex) != candidate.episode
        ? null
        : _cachedTvBoxIntro(ref.read(tmdbRepositoryProvider),
            ref.read(settingsRepositoryProvider).appearancePreferences.tmdb,
            item, site, played: ref.read(_playbackTitleMatchProvider), sources: allSources);
    final prepared = _prepareEpisodePlayback(
      ref,
      intro: intro,
      item: item,
      sourceName: candidate.source.name,
      episodes: candidate.source.episodes,
      index: candidate.episodeIndex,
      site: site,
      resolved: resolved,
      resumeRecord: resumeRecord,
    );
    final session = PlaybackSession(
      item: item,
      tvBoxIntro: intro,
      sourceName: candidate.source.name,
      episodes: candidate.source.episodes,
      index: candidate.episodeIndex,
      site: site,
      sources: allSources,
      sourceIndex: candidate.sourceIndex,
      triedLines: Set.unmodifiable(tried),
      failedLines: Set.unmodifiable(failed),
    );
    try {
      await _launchPlayback(
        ref,
        prepared.spec,
        historyRecordId: prepared.recordId,
        detachedSession: session,
        isStale: isStale,
      );
    } catch (error) {
      if (identical(candidate, attempts.first)) primaryError ??= error;
      lastError = error;
      if (isStale()) return obsolete;
      failed.add(candidate.key);
      continue;
    }
    if (isStale()) return obsolete;

    // 建立播放会话（供播放器内切集 / 自动换线）；同时作废在途的旧切换结果
    _playbackSessionEpoch++;
    ref.read(activePlaybackSessionProvider.notifier).state = session;
    if (!prepared.spec.isLive && intro == null && pushFile(candidate.episode.url) == null) {
      _resolveTvBoxIntroAsync(
        ref,
        item: item,
        site: site,
        sources: allSources,
        launchedSpec: prepared.spec,
        sessionEpoch: _playbackSessionEpoch,
      );
    }
    ref.read(episodeBrowseSourceIndexProvider.notifier).state = null;
    if (!prepared.spec.isLive) {
      ref.read(autoLineSwitchProvider).arm(
            sources: allSources,
            currentSourceIndex: candidate.sourceIndex,
            currentSourceName: candidate.source.name,
            episodeIndex: candidate.episodeIndex,
            currentEpisodeUrl: candidate.episode.url,
            tried: tried,
            epoch: _playbackSessionEpoch,
            startPosition: prepared.spec.startPosition ?? Duration.zero,
          );
    }
    if (tried.length > 1) {
      final start = prepared.spec.startPosition ?? Duration.zero;
      ref.read(lineSwitchNoticeProvider.notifier).state =
          '已切换到线路「${candidate.source.name}」'
          '${start > Duration.zero ? '，从 ${_formatPlaybackPosition(start)} 继续播放' : ''}';
    }
    return (error: null, resumeMatch: prepared.resumeMatch, missingAddress: false);
  }

  return (
    error: playResolveFailureText(primaryError ?? lastError ?? lastMissingAddress,
        allLines: attempts.length > 1),
    resumeMatch: null,
    missingAddress: backups.length <= backupLimit &&
        missingAddresses == attempts.length,
  );
}

String _formatPlaybackPosition(Duration position) {
  final totalSeconds = position.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${two(minutes)}:${two(seconds)}'
      : '$minutes:${two(seconds)}';
}

/// 跨站续播提示（SET-11）：只在非精确 ID 命中时出现，并提供「从头播放」逃生口。
void _showResumeHint(WidgetRef ref, HistoryResumeMatch? match) {
  if (match == null || match.level == HistoryMatchLevel.exact) return;
  final resume = match.record.resumePosition;
  if (resume == null) return;
  final source = match.record.siteName?.trim().isNotEmpty == true
      ? match.record.siteName!.trim()
      : (match.record.sourceName.trim().isNotEmpty
          ? match.record.sourceName.trim()
          : '其他站点');
  showAppMessage(
    '已从「$source」的观看进度续播（${_formatPlaybackPosition(resume)}）',
    type: AppMessageType.info,
    action: AppMessageAction(
      label: '从头播放',
      onPressed: () => unawaited(_restartCurrentFromStart(ref)),
    ),
  );
}

/// 把当前记录进度清零并从 0 继续播放（只影响当前记录，不删除其他站点记录）。
Future<void> _restartCurrentFromStart(WidgetRef ref) async {
  final tracker = ref.read(playbackHistoryTrackerProvider);
  final engine = ref.read(playerEngineProvider);
  final recordId = tracker.activeRecordId;
  try {
    await engine.seek(Duration.zero);
    await engine.resume();
    if (recordId == null) return;
    tracker.track(recordId, flushPrevious: false);
    unawaited(ref.read(configRepositoryProvider).updateHistoryProgress(
          recordId,
          positionMs: 0,
          durationMs: engine.duration.inMilliseconds,
        ));
  } catch (_) {
    // 重播失败不影响当前播放；用户可再次点击。
  }
}

/// 记录 / 清除「线路确认失败」标记：只影响抽屉与线路面板的可点态，
/// 不参与自动换线的候选过滤（那套仍用 `triedLines`）。
void _markLineFailed(Ref ref, String key, {bool failed = true}) {
  final session = ref.read(activePlaybackSessionProvider);
  if (session == null) return;
  final next = {...session.failedLines};
  final changed = failed ? next.add(key) : next.remove(key);
  if (!changed) return;
  ref.read(activePlaybackSessionProvider.notifier).state =
      session.copyWith(failedLines: Set.unmodifiable(next));
}

/// 选集解析/启动失败时旧媒体仍在播放：只恢复会话闸门。
/// 原自动换线控制器没有被拆除，起播窗口与已尝试线路均保持原值。
void _restoreEpisodeSwitchSession(WidgetRef ref, PlaybackSession session) {
  ref.read(activePlaybackSessionProvider.notifier).state =
      session.copyWith(switching: false);
  ref.read(autoLineSwitchProvider).resumePendingAttempt();
}

/// 自动换线实际执行：解析候选线路 → 启动 → 保留位置与历史记录 → 更新会话。
///
/// 返回 true 表示已成功切换；false 表示该候选不可用 / 已作废。
Future<bool> _autoSwitchToLine(
  Ref ref,
  LineCandidate candidate,
  Duration position,
  int epoch,
) async {
  if (epoch != _playbackSessionEpoch) return false;
  final session = ref.read(activePlaybackSessionProvider);
  if (session == null ||
      session.switching ||
      ref.read(playerRefreshBusyProvider)) {
    return false;
  }
  final tracker = ref.read(playbackHistoryTrackerProvider);
  final engine = ref.read(playerEngineProvider);
  final recordId = tracker.activeRecordId;
  final snapshotOwner = tracker.snapshotOwner;

  final repository = ref.read(configRepositoryProvider);
  final config = repository.currentVodConfig;
  final siteKey = repository.selectedSite?.key;
  bool isCurrent() => epoch == _playbackSessionEpoch &&
      identical(config, repository.currentVodConfig) &&
      siteKey == repository.selectedSite?.key;

  try {
    final resolved = await PlaybackResolutionBudget(
      PlaybackResolutionBudget.fallbackAttempt, isCurrent: isCurrent,
    ).resolve((request) => ref.read(siteApiProvider).resolvePlayback(
      session.site,
      id: candidate.episode.url,
      flag: candidate.source.name,
      preferredQualityName:
          ref.read(playbackQualityPreferencesProvider)[session.site?.key],
      parses: config.parsesFor(session.site),
      parseEngine: ref.read(parseEngineProvider),
      request: request,
    ));
    if (!isCurrent()) return false;
    if (resolved.url.isEmpty) {
      _markLineFailed(ref, candidate.key);
      return false;
    }

    // 解析备用线时原片可能已经恢复。按交接时的播放位置续播，避免重复播放。
    if (engine.status == PlaybackStatus.playing ||
        engine.status == PlaybackStatus.buffering) {
      final latest = engine.position;
      if (latest > position) position = latest;
    }
    final spec = resolved.copyWith(
      introMedia: resolved.isLive ? null : session.tvBoxIntro?.forEpisode(
          session.item.name, candidate.source.name, candidate.source.episodes, candidate.episode),
      headers: resolved.headers ?? session.site?.header,
      title:
          '${session.item.name} - ${candidate.episode.name} (${candidate.source.name})',
      startPosition: position > Duration.zero ? position : null,
    );

    if (recordId != null) {
      tracker.track(recordId, waitForSnapshotCommit: true);
    } else {
      unawaited(tracker.stop());
    }
    // invariant: 同一集换线只换地址，用户当前倍速不能被引擎起播默认值覆盖。
    final savedRate = _inheritableRate(engine);
    try {
      await engine.play(spec);
    } catch (_) {
      tracker.track(recordId, flushPrevious: false);
      _markLineFailed(ref, candidate.key);
      return false;
    }
    if (epoch == _playbackSessionEpoch && !spec.isLive) {
      await engine.setRate(savedRate);
    }
    if (epoch != _playbackSessionEpoch) {
      if (ref.read(activePlaySpecProvider) == null) {
        await engine.stop();
        tracker.track(null, flushPrevious: false);
      }
      return false;
    }
    ref.read(activePlaySpecProvider.notifier).state = spec;
    if (!ref.read(settingsPageOpenProvider)) {
      ref.read(settingsPageOpenProvider.notifier).state = false;
    }

    // 恢复跟踪：以切换前位置为基线 / 下限，避免 seek 过渡期把断点改小。
    if (recordId != null) {
      tracker.track(
        recordId,
        flushPrevious: false,
        waitForSnapshotCommit: true,
        baseline: position,
        floor: position > Duration.zero ? position : null,
      );
      tracker.bindSnapshot(snapshotOwner, spec, spec);
      unawaited(ref.read(configRepositoryProvider).updateHistorySource(
            recordId,
            sourceName: candidate.source.name,
            playUrl: resolved.url,
            episodeUrl: candidate.episode.url,
            siteKey: session.item.siteKey ?? session.site?.key,
            siteName: session.item.siteName ?? session.site?.name,
          ));
    }

    final current = ref.read(activePlaybackSessionProvider);
    if (current != null && epoch == _playbackSessionEpoch) {
      ref.read(activePlaybackSessionProvider.notifier).state = current.copyWith(
        sourceName: candidate.source.name,
        sourceIndex: candidate.sourceIndex,
        episodes: candidate.source.episodes,
        index: candidate.episodeIndex,
        triedLines: {...current.triedLines, candidate.key},
        // 切换成功：该线路不再算失败（失败可能只是暂时性）。
        failedLines: {
          for (final key in current.failedLines)
            if (key != candidate.key) key,
        },
      );
    }
    ref.read(episodeBrowseSourceIndexProvider.notifier).state = null;
    ref.read(lineSwitchNoticeProvider.notifier).state =
        '已切换到线路「${candidate.source.name}」'
        '${position > Duration.zero ? '，从 ${_formatPlaybackPosition(position)} 继续播放' : ''}';
    return true;
  } catch (_) {
    return false;
  }
}

/// 播放内切集（上一集 / 下一集）：与详情页选集共用解析与记录链路。
///
/// 守卫：无会话 / 切换中 / 越界 / 原地切换 → 无任何副作用直接返回。
/// 迟到结果在会话已关闭或被替换时作废（不播放、不写历史、不更新 UI）。
/// 返回 null 表示成功或无事发生；否则为用户可展示的错误文案。
Future<({String? error, HistoryResumeMatch? resumeMatch})> _switchEpisode(
  WidgetRef ref,
  int targetIndex, {
  int? sourceIndex,
  PlaybackInteractionOrigin interactionOrigin =
      PlaybackInteractionOrigin.foreground,
}) async {
  return await ref.read(playbackActionGateProvider).run<
        ({String? error, HistoryResumeMatch? resumeMatch})
      >(() async {
        if (ref.read(playbackSourceChangeProvider) != null ||
            ref.read(playerRefreshBusyProvider) ||
            ref.read(playerAutoSwitchBusyProvider)) {
          return (error: null, resumeMatch: null); // 刷新 / 换线进行中：互斥
        }
        final session = ref.read(activePlaybackSessionProvider);
        if (session == null || session.switching) {
          return (error: null, resumeMatch: null);
        }
        final allSources = session.sources.isEmpty
            ? <PlayFrom>[
                PlayFrom(name: session.sourceName, episodes: session.episodes),
              ]
            : session.sources;
        final targetSourceIndex = sourceIndex ?? session.sourceIndex;
        if (targetSourceIndex < 0 || targetSourceIndex >= allSources.length) {
          return (error: null, resumeMatch: null);
        }
        final targetSource = allSources[targetSourceIndex];
        if (targetIndex < 0 || targetIndex >= targetSource.episodes.length) {
          return (error: null, resumeMatch: null);
        }
        if (targetSourceIndex == session.sourceIndex &&
            targetIndex == session.index) {
          return (error: null, resumeMatch: null);
        }

        beginPlaybackInteraction(ref, interactionOrigin);
        final embyId = ref.read(activePlaySpecProvider)?.embyId;
        if (embyId != null) {
          final error = await _switchEmbyEpisode(ref, session, embyId, targetIndex, interactionOrigin);
          return (error: error, resumeMatch: null);
        }
        final warm = ref
            .read(_episodePreloadProvider)
            .take(ref, session, targetSourceIndex, targetIndex);

        // 不 disarm 原自动换线：switching 已阻止并发；失败时保留原早期窗口，
        // 成功后下方会以目标集的新状态覆盖 arm。
        final epoch = ++_playbackSessionEpoch;
        ref.read(autoLineSwitchProvider).rebindEpoch(epoch);
        ref.read(activePlaybackSessionProvider.notifier).state = session
            .copyWith(switching: true);

        final isStale = _playbackRequestStaleGuard(ref);
        final (spec: resolved, error: resolveError) = warm != null
            ? (spec: warm.spec, error: null)
            : await _resolveEpisodeSpec(
                ref,
                site: session.site,
                sourceName: targetSource.name,
                episodeUrl: targetSource.episodes[targetIndex].url,
                budget: PlaybackResolutionBudget(
                  PlaybackResolutionBudget.singleLine,
                  isCurrent: () => !isStale(),
                ),
              );

        if (!ref.context.mounted || epoch != _playbackSessionEpoch) {
          return (error: null, resumeMatch: null);
        }
        if (isStale()) {
          final current = ref.read(activePlaybackSessionProvider);
          if (current != null) _restoreEpisodeSwitchSession(ref, current);
          return (error: null, resumeMatch: null);
        }
        final current = ref.read(activePlaybackSessionProvider);
        if (current == null) return (error: null, resumeMatch: null);
        if (resolved == null) {
          _restoreEpisodeSwitchSession(ref, current);
          return (
            error: playResolveFailureText(resolveError),
            resumeMatch: null,
          );
        }

        // 切换前快照：启动失败时用于把历史与跟踪对象恢复到「切换前」状态。
        final repo = ref.read(configRepositoryProvider);
        final previousRecordId =
            ref.read(playbackHistoryTrackerProvider).activeRecordId ??
            ref.read(_sourceRecoverySnapshotProvider)?.recordId;
        final previousRecord = previousRecordId == null
            ? null
            : repo.findHistoryById(previousRecordId);

        final prepared = _prepareEpisodePlayback(
          ref,
          intro: current.tvBoxIntro,
          item: current.item,
          sourceName: targetSource.name,
          episodes: targetSource.episodes,
          index: targetIndex,
          site: current.site,
          resolved: resolved,
        );

        // 历史回滚：恢复切换前快照（同源去重会顺带移除目标集记录）。
        Future<void> restoreHistory() async {
          if (previousRecord == null) return;
          try {
            await repo.addHistory(previousRecord);
          } catch (_) {
            // 历史回滚失败不应掩盖失败提示 / 影响返回主视图
          }
        }

        final resetTried = {lineSwitchKey(targetSourceIndex, targetSource.name)};
        PlaybackSession switched(PlaybackSession base) => base.copyWith(
          sourceName: targetSource.name,
          sourceIndex: targetSourceIndex,
          episodes: targetSource.episodes,
          index: targetIndex,
          switching: false,
          triedLines: resetTried,
          failedLines: const {},
        );

        try {
          await _launchPlayback(
            ref,
            prepared.spec,
            historyRecordId: prepared.recordId,
            detachedSession: switched(current),
            restoreRecordId: previousRecordId,
            preserveRate: true,
            preloaded: warm,
            interactionOrigin: interactionOrigin,
            keepSettingsOpen:
                interactionOrigin == PlaybackInteractionOrigin.background,
            isStale: () => epoch != _playbackSessionEpoch,
          );
        } catch (_) {
          // 启动失败：保持当前播放与索引，恢复闸门 / 历史 / 跟踪对象（与解析失败同口径）。
          if (epoch != _playbackSessionEpoch) {
            // 已作废的启动不放马后炮：不弹提示；仅当没有新播放接管时才回滚历史。
            if (ref.read(activePlaySpecProvider) == null) {
              await restoreHistory();
            }
            return (error: null, resumeMatch: null);
          }
          await restoreHistory();
          final failed = ref.read(activePlaybackSessionProvider);
          if (failed != null) {
            _restoreEpisodeSwitchSession(ref, failed);
          }
          return (error: '播放启动失败，请重试', resumeMatch: null);
        }

        if (epoch != _playbackSessionEpoch) {
          // 引擎启动窗口内返回主视图：目标集记录已在起播前写入（同源去重已删掉原集记录），
          // 需回滚到切换前状态，避免历史出现用户未观看的集数、当前集断点丢失。
          if (ref.read(activePlaySpecProvider) == null) await restoreHistory();
          return (error: null, resumeMatch: null);
        }

        final latest = ref.read(activePlaybackSessionProvider);
        if (latest != null) {
          ref.read(activePlaybackSessionProvider.notifier).state = switched(latest);
          ref.read(episodeBrowseSourceIndexProvider.notifier).state = null;
          if (!prepared.spec.isLive) {
            ref
                .read(autoLineSwitchProvider)
                .arm(
                  sources: allSources,
                  currentSourceIndex: targetSourceIndex,
                  currentSourceName: targetSource.name,
                  episodeIndex: targetIndex,
                  currentEpisodeUrl: targetSource.episodes[targetIndex].url,
                  tried: resetTried,
                  epoch: _playbackSessionEpoch,
                  startPosition: prepared.spec.startPosition ?? Duration.zero,
                );
          }
        }
        return (error: null, resumeMatch: prepared.resumeMatch);
      }) ??
      (error: null, resumeMatch: null);
}

// --- 片头 / 片尾跳过 ---


/// 当前影片生效的片头起点（未设置或总开关关闭时为 null）。
Duration? _openingStart(WidgetRef ref, String vodId) {
  final preferences = ref.read(settingsRepositoryProvider).playSkipPreferences;
  if (!preferences.enabled) return null;
  final entry = preferences.entryFor(vodId);
  if (entry == null || entry.openingMs <= 0) return null;
  return Duration(milliseconds: entry.openingMs);
}

/// 由播放会话装配片头 / 片尾视图模型；无会话返回 null（直播 / 推送 / 续播不显示）。
PlayerSkipNav? _buildSkipNav(WidgetRef ref, PlaybackSession? session,
    BuildContext playerContext, PlaySkipPreferences preferences) {
  if (session == null) return null;
  final entry = preferences.entryFor(session.item.id);
  final spec = ref.read(activePlaySpecProvider);
  final epoch = _playbackSessionEpoch;
  bool isCurrent() => playerContext.mounted &&
      epoch == _playbackSessionEpoch &&
      identical(ref.read(activePlaybackSessionProvider), session) &&
      identical(ref.read(activePlaySpecProvider), spec);
  return PlayerSkipNav(
    openingMs: entry?.openingMs ?? 0,
    endingMs: entry?.endingMs ?? 0,
    // 总开关关闭时，「跳过片头」胶囊不应出现（自动跳过已被 _openingStart 关闭）。
    enabled: preferences.enabled,
    onEnabledChanged: (enabled) async {
      final repo = ref.read(settingsRepositoryProvider);
      try {
        await repo.updatePlaySkipPreferences(repo.playSkipPreferences.copyWith(enabled: enabled));
      } catch (_) {
        if (playerContext.mounted) showAppMessage('跳过设置未保存', type: AppMessageType.error);
      }
    },
    onSetOpeningAt: (ms) =>
        unawaited(_editSkipMarker(playerContext, ref, ending: false, atMs: ms, isCurrent: isCurrent
      )),
    onSetEndingAt: (ms) =>
        unawaited(_editSkipMarker(playerContext, ref, ending: true, atMs: ms, isCurrent: isCurrent
      )),
    onClearOpening: () => unawaited(
        _editSkipMarker(playerContext, ref, ending: false, clear: true, isCurrent: isCurrent
      )),
    onClearEnding: () => unawaited(
        _editSkipMarker(playerContext, ref, ending: true, clear: true, isCurrent: isCurrent
      )),
  );
}

/// 写入片头 / 片尾标记（点击即记，不再弹窗）。
///
/// - [atMs] 为**绝对时间点**毫秒；缺省用当前播放位置；
/// - 片尾由宿主换算为「距片尾偏移」后落盘（沿用 `play_skip_preferences` 口径）；
/// - [clear] 清除该侧标记（保留另一侧，空条目自动移除）；
/// - 范围（min(时长/2, 10 分钟)）与重叠校验保留，反馈走顶部浮层消息。
Future<void> _editSkipMarker(BuildContext context, WidgetRef ref,
    {required bool ending, required bool Function() isCurrent,
    int? atMs, bool clear = false}) async {
  if (!isCurrent()) return;
  final session = ref.read(activePlaybackSessionProvider);
  final spec = ref.read(activePlaySpecProvider);
  if (session == null || spec == null || spec.isLive) return;
  // A point from the outgoing episode cannot be persisted during a transition.
  if (session.switching ||
      ref.read(playerRefreshBusyProvider) ||
      ref.read(playerAutoSwitchBusyProvider) ||
      ref.read(playbackIntentProvider) != null ||
      ref.read(playbackSourceChangeProvider) != null) {
    showAppMessage('正在切换或刷新，请稍后设置片头 / 片尾', type: AppMessageType.warning);
    return;
  }
  final label = ending ? '片尾' : '片头';
  final repository = ref.read(settingsRepositoryProvider);
  final preferences = repository.playSkipPreferences;
  final entry = preferences.entryFor(session.item.id);

  // updatedAt 单调递增：系统时钟回拨时不至于让自己刚写的条目成为「最旧」而被淘汰
  final now = DateTime.now().millisecondsSinceEpoch;
  final newest = preferences.items.values
      .fold<int>(0, (acc, item) => item.updatedAt > acc ? item.updatedAt : acc);
  final stamp = now > newest ? now : newest + 1;

  Future<bool> persist(PlaySkipEntry next) async {
    final updated = preferences.upsert(session.item.id, next);
    try {
      await repository.updatePlaySkipPreferences(updated);
      return true;
    } catch (_) {
      if (!context.mounted) return false;
      showAppMessage(
        '$label保存失败，请重试',
        type: AppMessageType.error,
        action: AppMessageAction(
          label: '重试',
          // 用仓库的失败重试（取当前内存快照），避免回放本次的旧快照覆盖后续修改
          onPressed: () => unawaited(repository.retryFailedSaves()),
        ),
      );
      return false;
    }
  }

  if (clear) {
    final currentMs = ending ? (entry?.endingMs ?? 0) : (entry?.openingMs ?? 0);
    if (entry == null || currentMs <= 0) return;
    final next = entry.copyWith(
        openingMs: ending ? null : 0,
        endingMs: ending ? 0 : null,
        updatedAt: stamp);
    if (await persist(next) && isCurrent()) {
      showAppMessage('$label已清除', type: AppMessageType.success);
    }
    return;
  }

  final engine = ref.read(playerEngineProvider);
  final decision = assessSkipMarker(
    positionMs: atMs ?? engine.position.inMilliseconds,
    durationMs: engine.duration.inMilliseconds,
    openingMs: entry?.openingMs ?? 0,
    endingMs: entry?.endingMs ?? 0,
    side: ending ? SkipMarkerSide.ending : SkipMarkerSide.opening,
  );
  if (!decision.allowed) {
    showAppMessage(decision.message, type: AppMessageType.warning);
    return;
  }
  final valueMs = decision.valueMs;

  final next = (entry ?? const PlaySkipEntry()).copyWith(
      openingMs: ending ? null : valueMs,
      endingMs: ending ? valueMs : null,
      updatedAt: stamp);
  if (await persist(next) && isCurrent()) {
    final point = formatSkipMarkerMs(valueMs);
    showAppMessage('$label已更新：${ending ? '距结束 ' : ''}$point', type: AppMessageType.success);
  }
}

/// 播放器切集入口：失败时以顶部浮层消息提示（与详情页选集失败口径一致）。
Future<void> _handleEpisodeSwitch(
    BuildContext context, WidgetRef ref, int targetIndex) async {
  final result = await _switchEpisode(ref, targetIndex);
  if (!context.mounted) return;
  if (result.error != null) {
    showAppMessage(result.error!, type: AppMessageType.error);
    return;
  }
  _showResumeHint(ref, result.resumeMatch);
}

Future<void> _handleEpisodeSwitchOnSource(BuildContext context, WidgetRef ref,
    int sourceIndex, int targetIndex) async {
  final result =
      await _switchEpisode(ref, targetIndex, sourceIndex: sourceIndex);
  if (!context.mounted) return;
  if (result.error != null) {
    showAppMessage(result.error!, type: AppMessageType.error);
    return;
  }
  _showResumeHint(ref, result.resumeMatch);
}

/// 本地代理失效 / 直链签名过期后的自动恢复：按当前剧集重新解析并从原位置续播。
///
/// 只处理点播剧集；直播、推送直链、无会话场景保持既有错误面板语义。
Future<void> _recoverCompanionProxyPlayback(WidgetRef ref) async {
  if (!ref.context.mounted) return;
  final spec = ref.read(activePlaySpecProvider);
  if (!identical(ref.read(playerEngineProvider).currentSpec, spec)) return;
  if (spec == null || spec.isLive) return;
  if (ref.read(activePlaybackSessionProvider) == null) return;
  if (ref.read(playerRefreshBusyProvider) ||
      ref.read(playbackSourceChangeProvider) != null) {
    return;
  }
  final resumeAt = ref.read(playerEngineProvider).failedPausedResumePosition;
  final result = await _refreshPlayback(ref, resumeAfterPauseAt: resumeAt);
  if (!ref.context.mounted) return;
  if (result.refreshed) {
    showAppMessage('播放中断，已自动重新解析并恢复');
  } else if (result.error != null) {
    showAppMessage(result.error!, type: AppMessageType.error);
  }
}

/// 刷新当前播放：可解析场景（点播剧集）重新解析，其余原样重载。
///
/// 保留刷新前位置、不新增历史记录、失败不打断当前播放；
/// 返回 `refreshed` 表示是否真的重载过，`error` 为用户可展示的错误文案。
Future<({String? error, bool refreshed})> _refreshPlayback(
    WidgetRef ref, {Duration? resumeAfterPauseAt}) async {
  final spec = ref.read(activePlaySpecProvider);
  if (spec == null) return (error: null, refreshed: false);
  if (ref.read(playbackSourceChangeProvider) != null ||
      ref.read(playerRefreshBusyProvider) ||
      ref.read(playerAutoSwitchBusyProvider)) {
    return (error: null, refreshed: false);
  }
  // 切集进行中互斥：否则会作废切集代际，使会话卡在 switching=true
  if (ref.read(activePlaybackSessionProvider)?.switching ?? false) {
    return (error: null, refreshed: false);
  }

  final epoch = ++_playbackSessionEpoch; // 作废在途的切集 / 刷新
  final isStale = _playbackRequestStaleGuard(ref);
  final liveCatalog =
      _LiveCatalogPlaybackSnapshot(spec, ref.read(liveRuntimeProvider));
  _refreshOwnerEpoch = epoch;
  ref.read(playerRefreshBusyProvider.notifier).state = true;
  ref.read(autoLineSwitchProvider).disarm();

  var refreshed = false;
  String? error;
  try {
    final tracker = ref.read(playbackHistoryTrackerProvider);
    final engine = ref.read(playerEngineProvider);
    final recovery = ref.read(_sourceRecoverySnapshotProvider);
    final snapshotOwner = tracker.snapshotOwner ?? recovery?.snapshotOwner;
    final previousOpen = engine.currentSpec;
    final recordId =
        spec.isLive ? null : tracker.activeRecordId ?? recovery?.recordId;
    final position = resumeAfterPauseAt ?? recovery?.position ?? engine.position;
    if (spec.embyId != null) {
      final at = engine.status == PlaybackStatus.completed ? Duration.zero : position;
      return await _refreshEmby(ref, spec.embyId!, at, isStale);
    }

    // 刷新期间不落盘：避免解析 / seek 过渡期的位置事件把断点改小
    tracker.track(null, flushPrevious: false);

    var target = spec;

    final session = ref.read(activePlaybackSessionProvider);
    final resetTried = session == null
        ? const <String>{}
        : <String>{lineSwitchKey(session.sourceIndex, session.sourceName)};
    if (session != null) {
      ref.read(activePlaybackSessionProvider.notifier).state =
          session.copyWith(triedLines: resetTried);
    }
    if (session != null) {
      // 点播剧集：重新解析当前集（与详情页选集 / 切集同一调用）
      final episode = session.episodes[session.index];
      var timedOut = false;
      Object? refreshError;
      MediaPlaySpec? resolved;
      try {
        resolved = await PlaybackResolutionBudget(
          const Duration(seconds: 20), isCurrent: () => !isStale(),
        ).resolve<MediaPlaySpec>((request) => ref.read(siteApiProvider).resolvePlayback(
          session.site,
          id: episode.url,
          flag: session.sourceName,
          preferredQualityName: (spec.isLive || resumeAfterPauseAt != null) &&
                  spec.qualityIndex >= 0 &&
                  spec.qualityIndex < spec.qualities.length
              ? spec.qualities[spec.qualityIndex].name
              : ref.read(playbackQualityPreferencesProvider)[session.site?.key],
          parses: ref.read(configRepositoryProvider).currentVodConfig.parsesFor(session.site),
          parseEngine: ref.read(parseEngineProvider),
          request: request,
        ));
        if (resolved.url.isEmpty) resolved = null;
      } on TimeoutException {
        timedOut = true;
      } catch (e) {
        refreshError = e;
        resolved = null;
      }
      if (isStale()) return (error: null, refreshed: false);
      if (resolved == null) {
        error = timedOut
            ? '刷新失败：解析超时，请稍后重试'
            : '刷新失败：${playResolveFailureText(refreshError)}';
      } else if (resumeAfterPauseAt != null && resolved.isLive) {
        error = '该集未返回可恢复的点播地址';
      } else {
        target = resolved.copyWith(
          introMedia: resolved.isLive ? null : spec.introMedia,
          headers: resolved.headers ?? session.site?.header,
          title: spec.title,
          startPosition: resolved.isLive ? Duration.zero : position,
        );
      }
    } else {
      // 直播 / 推送直链 / 历史续播等无剧集上下文：原样重载当前播放参数。
      // 必须带上 mode / modeSource / modeDetail：只复制 isLive 会把直链点播打回直播
      // （刷新后既丢进度条，又回到直播重连语义）。
      target = spec.copyWith(startPosition: position);
    }

    if (error == null && !isStale()) {
      try {
        if (resumeAfterPauseAt != null) {
          await PlaybackSourceLoader(engine: engine, open: engine.switchSource)
              .load(target, isCurrent: () => !isStale());
          if (!isStale()) ref.read(activePlaySpecProvider.notifier).state = target;
        } else {
          await _launchPlayback(ref, target,
              isStale: isStale, liveCatalog: liveCatalog, preserveRate: true);
        }
        refreshed = !isStale();
      } catch (_) {
        if (!isStale()) error = '刷新失败：播放启动失败，请重试';
      }
    }

    // 换源回滚失败时继续隔离位置事件，只有刷新成功才重接保存的历史。
    // 普通刷新仍保留原有失败回退语义，断点使用刷新前位置为下限和基线。
    if (!isStale() &&
        (recovery == null || refreshed || resumeAfterPauseAt != null) &&
        recordId != null &&
        ref.read(activePlaySpecProvider)?.isLive == false) {
      tracker.track(recordId,
          waitForSnapshotCommit: true,
          flushPrevious: false,
          baseline: position,
          floor: position > Duration.zero ? position : null);
      final shown = ref.read(activePlaySpecProvider);
      final opened = refreshed ? target : previousOpen;
      if (shown != null && opened != null && (recovery == null || refreshed)) {
        tracker.bindSnapshot(snapshotOwner, opened, shown);
      }
      if (error == null && position > Duration.zero) {
        unawaited(ref.read(configRepositoryProvider).updateHistoryProgress(
              recordId,
              positionMs: position.inMilliseconds,
              durationMs: engine.duration.inMilliseconds,
            ));
      }
      if (session != null && ref.read(activePlaySpecProvider) != null &&
          (resumeAfterPauseAt == null || refreshed)) {
        ref.read(autoLineSwitchProvider).arm(
              sources: session.sources,
              currentSourceIndex: session.sourceIndex,
              currentSourceName: session.sourceName,
              episodeIndex: session.index,
              currentEpisodeUrl: session.episodes[session.index].url,
              tried: resetTried,
              epoch: _playbackSessionEpoch,
              startPosition: position,
            );
      }
    }
  } finally {
    // 无论成功 / 失败 / 抛错 / 已被新播放接管，都由本次刷新的持有者复位忙碌态，
    // 避免永久灰显（新刷新会改写持有者，旧的一律不复位）。
    if (_refreshOwnerEpoch == epoch) {
      _refreshOwnerEpoch = null;
      if (ref.context.mounted) {
        ref.read(playerRefreshBusyProvider.notifier).state = false;
      }
    }
  }

  return (error: error, refreshed: refreshed);
}

/// 从头重播当前播放：只移动播放位置并继续播放，不重新解析、不重建播放器。
///
/// 位置归零后由既有 tracker 继续跟踪同一历史记录（不新增记录、不改记录 ID），
/// 并把断点显式清零——同时清掉刷新遗留的位置下限，避免回退事件被拦掉。
/// 返回 null 表示成功或无事发生；否则为用户可展示的错误文案。
Future<String?> _replayFromStart(WidgetRef ref, MpvPlayerEngine engine) async {
  // provider 级复核：组件按钮的 busy 只是构建期快照，切换 / 刷新可能刚刚开始
  if (ref.read(playbackSourceChangeProvider) != null ||
      ref.read(playerRefreshBusyProvider) ||
      (ref.read(activePlaybackSessionProvider)?.switching ?? false)) {
    return null;
  }
  if (ref.read(activePlaySpecProvider)?.embyId != null) {
    return (await _refreshPlayback(ref, resumeAfterPauseAt: Duration.zero)).error;
  }
  final epoch = _playbackSessionEpoch;
  final tracker = ref.read(playbackHistoryTrackerProvider);
  final recordId = tracker.activeRecordId;
  try {
    await engine.seek(Duration.zero);
    if (epoch != _playbackSessionEpoch) return null; // 期间已切集 / 开始新播放
    if (recordId != null) {
      // 在 resume 之前清零：清 floor / 基线并显式写 0，
      // 这样即使随后立刻返回主视图，也不会残留旧断点。
      tracker.track(recordId, flushPrevious: false);
      unawaited(ref.read(configRepositoryProvider).updateHistoryProgress(
            recordId,
            positionMs: 0,
            durationMs: engine.duration.inMilliseconds,
          ));
    }
    if (epoch != _playbackSessionEpoch) return null;
    await engine.resume();
  } catch (_) {
    return '重播失败，请稍后再试';
  }
  return null;
}

/// 重播入口：失败时以顶部浮层消息提示（与刷新失败同口径）。
Future<void> _handleReplayRequested(
    BuildContext context, WidgetRef ref, MpvPlayerEngine engine) async {
  final error = await _replayFromStart(ref, engine);
  if (error != null && context.mounted) {
    showAppMessage(error, type: AppMessageType.error);
  }
}

/// 播放器刷新入口：失败或成功均给出明确反馈。
Future<void> _handleRefreshPlayback(BuildContext context, WidgetRef ref) async {
  final result = await _refreshPlayback(ref);
  if (!context.mounted) return;
  final message = result.error ?? (result.refreshed ? '已刷新' : null);
  if (message != null) {
    showAppMessage(
      message,
      type:
          result.error != null ? AppMessageType.error : AppMessageType.success,
    );
  }
}

/// 由播放会话装配切集视图模型；无会话或单集（≤1 集）返回 null（按钮整对隐藏）。
/// [refreshBusy] 为真（刷新进行中）时两个切集按钮一并禁用，避免两条启动链路竞争。
PlayerEpisodeNav? _buildEpisodeNav(
    WidgetRef ref, PlaybackSession? session, BuildContext playerContext,
    {bool refreshBusy = false}) {
  if (session == null || session.episodes.length <= 1) return null;
  return PlayerEpisodeNav(
    canPrev: session.hasPrev && !session.switching && !refreshBusy,
    canNext: session.hasNext && !session.switching && !refreshBusy,
    switching: session.switching,
    onPrevEpisode: () =>
        _handleEpisodeSwitch(playerContext, ref, session.index - 1),
    onNextEpisode: () =>
        _handleEpisodeSwitch(playerContext, ref, session.index + 1),
  );
}

/// §20 播放页右侧选集抽屉：由播放会话装配（集列表 + 线路胶囊）。
///
/// 只在多集会话里出现；线路切换沿用 SET-12 的手动换线（保留当前集与位置），
/// 抽屉不关闭、列表随会话更新。
PlayerEpisodeListNav? _buildEpisodeListNav(
    WidgetRef ref, PlaybackSession? session, BuildContext playerContext,
    {bool busy = false}) {
  if (session == null) return null;
  final sources = session.sources.isEmpty
      ? <PlayFrom>[
          PlayFrom(name: session.sourceName, episodes: session.episodes),
        ]
      : session.sources;
  final hasChoices = session.episodes.length > 1 || sources.length > 1;
  if (!hasChoices) return null;
  final requestedBrowse = ref.watch(episodeBrowseSourceIndexProvider);
  final browseSourceIndex = requestedBrowse != null &&
          requestedBrowse >= 0 &&
          requestedBrowse < sources.length
      ? requestedBrowse
      : session.sourceIndex.clamp(0, sources.length - 1);
  final browseSource = sources[browseSourceIndex];
  final browsingPlayingLine = browseSourceIndex == session.sourceIndex;
  final episodes = <PlayerEpisodeOption>[
    for (var i = 0; i < browseSource.episodes.length; i++)
      PlayerEpisodeOption(
        index: i,
        name: browseSource.episodes[i].name,
        current: browsingPlayingLine && i == session.index,
      ),
  ];
  final lines = <PlayerLineChoice>[
    if (sources.length > 1)
      for (var i = 0; i < sources.length; i++)
        PlayerLineChoice(
          index: i,
          name: sources[i].name,
          current: i == session.sourceIndex,
          browsing: i == browseSourceIndex,
          unavailable:
              session.failedLines.contains(lineSwitchKey(i, sources[i].name)),
        ),
  ];
  return PlayerEpisodeListNav(
    episodes: episodes,
    lines: lines,
    lineName: browseSource.name,
    browsingPlayingLine: browsingPlayingLine,
    switching: session.switching || busy,
    onSelectEpisode: (index) => unawaited(
      browsingPlayingLine
          ? _handleEpisodeSwitch(playerContext, ref, index)
          : _handleEpisodeSwitchOnSource(
              playerContext, ref, browseSourceIndex, index),
    ),
    onSelectLine: (index) =>
        unawaited(ref.read(manualLineSwitchProvider)(session, index)),
  );
}

/// 播放器内线路视图模型（SET-12 重做）：只列「本片这一集确实存在」的线路。
///
/// 当前线路打勾、已失败灰显、缺集线路不出现；只剩当前线路时不显示整个分组。
PlayerLineNav? _buildLineNav(WidgetRef ref, PlaybackSession? session,
    {bool busy = false}) {
  if (session == null || session.sources.length <= 1) return null;
  final options = <PlayerLineOption>[];
  for (var i = 0; i < session.sources.length; i++) {
    final source = session.sources[i];
    if (matchEpisodeOnLine(source, session.index) == null) continue;
    options.add(PlayerLineOption(
      index: i,
      name: source.name,
      current: i == session.sourceIndex,
      unavailable: session.failedLines.contains(lineSwitchKey(i, source.name)
        ),
      ));
  }
  if (options.length <= 1) return null;
  return PlayerLineNav(
    options: options,
    busy: busy || session.switching,
    onSelect: (index) =>
        unawaited(ref.read(manualLineSwitchProvider)(session, index)),
  );
}

/// 播放器内手动换线（SET-12 重做）：与自动换线共用 `_autoSwitchToLine`，
/// 保证位置保持、历史回写、提示口径完全一致。
Future<void> _manualSwitchToLine(
    Ref ref, PlaybackSession session, int sourceIndex) async {
  final current = ref.read(activePlaybackSessionProvider);
  if (current == null) return;
  if (sourceIndex < 0 || sourceIndex >= current.sources.length) return;
  if (sourceIndex == current.sourceIndex) {
    ref.read(episodeBrowseSourceIndexProvider.notifier).state = null;
    return;
  }
  if (ref.read(playbackSourceChangeProvider) != null ||
      ref.read(playerRefreshBusyProvider) ||
      ref.read(playerAutoSwitchBusyProvider) ||
      current.switching) {
    ref.read(lineSwitchNoticeProvider.notifier).state = '正在切换，请稍候…';
    return;
  }
  final target = current.sources[sourceIndex];
  final match = matchEpisodeOnLine(target, current.index);
  if (match == null) {
    // 只切选集目录，不改变实际播放会话、历史或播放代际。
    ref.read(episodeBrowseSourceIndexProvider.notifier).state = sourceIndex;
    ref.read(lineSwitchNoticeProvider.notifier).state =
        '线路「${target.name}」没有第 ${current.index + 1} 项选集，已显示该线路选集；当前播放未中断';
    return;
  }
  ref.read(episodeBrowseSourceIndexProvider.notifier).state = null;

  // 作废在途的自动换线 / 切集结果，并关闭自动换线（新线路由用户选定）。
  final epoch = ++_playbackSessionEpoch;
  ref.read(autoLineSwitchProvider).disarm();
  final position = ref.read(playerEngineProvider).position;
  final candidate = LineCandidate(
    source: target,
    episode: target.episodes[match.episodeIndex],
    sourceIndex: sourceIndex,
    episodeIndex: match.episodeIndex,
    matchedBy: match.matchedBy,
  );

  ref.read(playerAutoSwitchBusyProvider.notifier).state = true;
  try {
    final switched = await _autoSwitchToLine(ref, candidate, position, epoch);
    if (!switched && epoch == _playbackSessionEpoch) {
      ref.read(lineSwitchNoticeProvider.notifier).state =
          '切换到线路「${target.name}」失败，请稍后重试';
    }
  } finally {
    ref.read(playerAutoSwitchBusyProvider.notifier).state = false;
  }
}

/// 显示配置输入弹窗
void showConfigDialog(BuildContext context, WidgetRef ref) {
  final repo = ref.read(configRepositoryProvider);
  showAppDialog<void>(
    context: context,
    builder: (_) => ConfigDialog(
      repository: repo,
      liveRepository: ref.read(liveRepositoryProvider),
    ),
  );
}

/// 打开设置中心
void openSettingsPage(WidgetRef ref, {SettingsSection section = SettingsSection.configSources}) {
  final client = ref.read(detachedPlaybackClientProvider);
  if (client != null) {
    unawaited(client.request('main.settings', {}).then<void>((_) {}));
    return;
  }
  final navigation = ref.read(_settingsNavigationProvider.notifier);
  final current = navigation.state;
  navigation.state = (
    section: section,
    aboutRequestId: section == SettingsSection.about
        ? current.aboutRequestId + 1
        : current.aboutRequestId,
    openRequestId: current.openRequestId + 1,
  );
  ref.read(_settingsMountedProvider.notifier).state = true;
  ref.read(settingsPageOpenProvider.notifier).state = true;
}

void _closeSettingsPage(WidgetRef ref) {
  ref.read(settingsPageOpenProvider.notifier).state = false;
  ref.read(autoLineSwitchProvider).resumePendingAttempt();
}

final _pushShareDraftProvider = StateProvider<String>((ref) => '');

void _showPushStreamDialog(BuildContext context, WidgetRef ref) {
  showAppDialog<void>(
    context: context,
    builder: (_) => PushStreamDialog(
      initialShare: ref.read(_pushShareDraftProvider),
      shareSites: () => ref.read(configRepositoryProvider).currentVodConfig.sites,
      shareStaleGuard: () => _playbackRequestStaleGuard(ref),
      fetchShareFolder: (site, id, page, cancelToken) => ref.read(siteApiProvider)
          .fetchCategory(site, categoryId: id, page: page, cancelToken: cancelToken),
      fetchShareDetail: (site, id, cancelled) {
        final api = ref.read(siteApiProvider);
        return api.runForegroundJavaRequest(site, () => api.fetchDetail(site, vodId: id),
            operation: '读取网盘分享', isCancelled: cancelled);
      },
      onPlayShare: (site, item, selection) {
        ref.read(_pushShareDraftProvider.notifier).state = historyPushShare(item.id)!.url;
        unawaited(startEpisodePlaybackWithIntent(ref, item, selection, targetSite: site
          ));
      },
      onPlayPush: (spec) {
        _playbackSessionEpoch++;
        _playPreparationEpoch++;
        ref.read(playbackSourceChangeProvider)?.cancelToken.cancel();
        ref.read(pendingPlayProvider.notifier).state = null;
        ref.read(playbackIntentProvider.notifier).state = null;
        return _launchPlayback(ref, spec);
      },
    ),
  );
}

Future<ConfigSwitchResult> _switchDesktopConfig(
  BuildContext context,
  WidgetRef ref,
  ConfigSourceEntry entry, {
  required DepotNavigator navigateDepot,
  required bool Function() tryBeginCommit,
  required CancelToken cancelToken,
}) async {
  bool canSwitch() =>
      context.mounted &&
      ref.read(activePlaySpecProvider) == null &&
      !ref.read(liveEntryLoadingProvider) &&
      ref.read(playbackIntentProvider) == null &&
      !ref.read(settingsPageOpenProvider);
  if (!canSwitch()) return const ConfigSwitchResult(ignored: true);
  final busy = ref.read(_desktopConfigSwitchBusyProvider.notifier);
  if (busy.state) return const ConfigSwitchResult(ignored: true);
  busy.state = true;
  try {
    final result = await ConfigSourceSwitcher(
      configRepository: ref.read(configRepositoryProvider),
      liveRepository: ref.read(liveRepositoryProvider),
      onRuntimeUpdated: (_, __) {},
      onStartChannel: (_, __) async => false,
      onStopPlayback: () async {},
    ).switchTo(
      entry: entry,
      previousRuntime: null,
      navigateDepot: navigateDepot,
      tryBeginCommit: () => canSwitch() && tryBeginCommit(),
      cancelToken: cancelToken,
    );
    if (context.mounted && result.configChanged) {
      showAppMessage('已切换主配置', type: AppMessageType.success);
    }
    return result;
  } finally {
    if (busy.mounted) busy.state = false;
  }
}

/// 标题栏源菜单只切换直播，不改主配置或点播站。
/// 选项：跟随主配置源 + 带直播的其它配置源 + 直播源历史（按地址去重）。
LiveSourceNav _buildLiveSourceNav(WidgetRef ref) {
  final history = ref.watch(_liveSourceHistoryProvider).valueOrNull ??
      ref.read(liveRepositoryProvider).sourceHistory;
  final summary = ref.watch(configSourceSummaryProvider);
  final entries = ref.watch(configSourcesProvider).valueOrNull ??
      ref.read(settingsRepositoryProvider).configSources;
  final active = history.active;
  final options = <LiveSourceOption>[
    LiveSourceOption(
      name: '跟随主配置源',
      subtitle: '主配置：${summary.displayName}',
      current: active == null,
    ),
  ];
  final listed = <String>{};
  for (final entry in entries) {
    if (entry.location == summary.location || entry.liveCount <= 0) continue;
    final location = _configSourceLiveLocation(entry);
    if (location == null || !listed.add(location)) continue;
    options.add(LiveSourceOption(
      location: location,
      name: entry.displayName,
      subtitle: _configSourceSubtitle(entry),
      current: active == location,
    ));
  }
  for (final entry in history.entries) {
    if (!listed.add(entry.location)) continue;
    options.add(LiveSourceOption(
      location: entry.location,
      name: entry.displayName,
      subtitle: _liveSourceEntrySubtitle(entry),
      current: active == entry.location,
    ));
  }
  return LiveSourceNav(
    label: history.activeEntry?.displayName ?? '跟随主配置源',
    options: options,
    onSelect: (option) => _selectLiveSource(ref, option),
    onManage: () => openSettingsPage(ref, section: SettingsSection.liveSources),
  );
}

/// 配置源历史 → 独立直播源地址：本地文件转 file:// URI，远程只收 http(s)。
String? _configSourceLiveLocation(ConfigSourceEntry entry) {
  final location = entry.location.trim();
  if (entry.kind == ConfigSourceKind.file) {
    try {
      return Uri.file(location).toString();
    } catch (_) {
      return null;
    }
  }
  final uri = Uri.tryParse(location);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  return location;
}

/// 切直播源成功后 sourceChanges → [_LiveSourceWatcher] 重载频道列表；
/// 失败时直播源保持不变。
Future<void> _selectLiveSource(WidgetRef ref, LiveSourceOption option) async {
  final repository = ref.read(liveRepositoryProvider);
  final location = option.location;
  try {
    if (location == null) {
      await repository.clearActiveSource();
      showAppMessage('直播已改用主配置源', type: AppMessageType.success);
      return;
    }
    final used = await repository.useSourceEntry(location);
    showAppMessage('已切换直播源：${used.displayName}（${used.channelCount} 个频道）',
        type: AppMessageType.success);
  } catch (error) {
    final text = error is FormatException
        ? error.message
        : error.toString().replaceFirst('Exception: ', '');
    showAppMessage('切换失败：$text（当前直播源未改变）', type: AppMessageType.error);
  }
}

String _liveSourceEntrySubtitle(LiveSourceEntry entry) {
  final parts = <String>[
    entry.kind == LiveSourceKind.config ? '配置里的直播' : '频道清单',
    if (entry.channelCount > 0) '${entry.channelCount} 个频道',
  ];
  final relative = _relativeConfigSourceTime(entry.lastUsedAt);
  if (relative != null) parts.add(relative);
  return parts.join(' · ');
}

/// 直播页左上角「播放方式」：本次运行内按频道地址记住选择，选完按新方式重播当前频道。
/// 推送的直播流等不在频道列表里的播放不显示。
PlaybackModeNav? _buildPlaybackModeNav(WidgetRef ref) {
  final spec = ref.watch(activePlaySpecProvider);
  final runtime = ref.watch(liveRuntimeProvider);
  if (spec == null || _livePlayingIndex(spec, runtime) < 0) return null;
  final override = ref.watch(livePlaybackChoicesProvider)[spec.url];
  return PlaybackModeNav(
    mode: spec.mode,
    source: spec.modeSource,
    detail: spec.modeDetail,
    checked: checkedLivePlaybackChoice(spec, override: override),
    busy: ref.watch(livePlaybackProbingProvider),
    onSelect: (choice) => unawaited(_applyLivePlaybackChoice(ref, choice)),
  );
}

Future<void> _applyLivePlaybackChoice(
  WidgetRef ref,
  LivePlaybackChoice choice,
) async {
  final spec = ref.read(activePlaySpecProvider);
  final runtime = ref.read(liveRuntimeProvider);
  final index = _livePlayingIndex(spec, runtime);
  if (spec == null || runtime == null || index < 0) return;
  final restartUrl =
      livePlaySpec(runtime.channels[index], lineIndex: spec.qualityIndex).url;
  final choices = ref.read(livePlaybackChoicesProvider.notifier);
  choices.state = {...choices.state, spec.url: choice, restartUrl: choice};
  // 选的方式和正在用的一致时不重播，免得画面中断；「自动识别」总是重新识别。
  final unchanged = (choice == LivePlaybackChoice.live && spec.isLive) ||
      (choice == LivePlaybackChoice.vod && !spec.isLive);
  if (unchanged) return;
  final started = await _startLiveChannel(ref, runtime.channels, index,
      lineIndex: spec.qualityIndex);
  final now = ref.read(activePlaySpecProvider);
  if (!started || now == null) return;
  showAppMessage(now.isLive ? '已按直播播放' : '已按点播播放，可以拖动进度',
      type: AppMessageType.info);
}

/// 正在播的频道在运行态列表里的位置；不在列表里（推送的直播流等）返回 -1。
int _livePlayingIndex(MediaPlaySpec? spec, LivePlaybackRuntime? runtime) {
  if (spec == null || runtime == null) return -1;
  final committed = runtime.committedPlayback;
  if (committed != null) {
    if (!identical(committed.spec, spec)) return -1;
    final reconciled = reconcileLiveAfterConfigSwitch(
        catalog: LiveCatalog(channels: runtime.channels),
        current: committed.channel,
        previousScopeId: null);
    return reconciled.found ? reconciled.index : -1;
  }
  final channels = runtime.channels;
  final index = runtime.index;
  bool matches(Live live) =>
      live.url == spec.url || live.lines.any((line) => line.url == spec.url);
  if (index >= 0 &&
      index < channels.length &&
      (runtime.retainedPlaybackUrl == spec.url || matches(channels[index]))) {
    return index;
  }
  return channels.indexWhere(matches);
}

bool _liveChannelLinesChanged(Live? previous, Live current) =>
    previous == null ||
    previous.url != current.url ||
    !mapEquals(previous.headers, current.headers) ||
    previous.lines.length != current.lines.length ||
    previous.lines.asMap().entries.any((entry) =>
        entry.value.name != current.lines[entry.key].name ||
        entry.value.url != current.lines[entry.key].url);

MediaPlaySpec _withLiveCatalogLines(MediaPlaySpec playing, Live channel) {
  final lines = channel.lines.isEmpty
      ? [LiveLine(name: '线路1', url: channel.url)]
      : channel.lines;
  final qualities = [
    for (final line in lines)
      PlaybackQuality(name: line.name, url: line.url, headers: channel.headers),
  ];
  var selected = qualities.indexWhere((line) => line.url == playing.url);
  if (selected < 0) {
    // invariant: 保留旧流的真实选中项，新目录线路的索引保持不变。
    selected = qualities.length;
    qualities.add(PlaybackQuality(
      name: '当前线路（旧地址）',
      url: playing.url,
      headers: playing.headers ?? const {},
    ));
  }
  final normalized =
      qualities.length < 2 ? const <PlaybackQuality>[] : qualities;
  if (playing.qualityIndex == selected &&
      playing.qualities.length == normalized.length &&
      normalized.asMap().entries.every((entry) {
        final current = playing.qualities[entry.key];
        final next = entry.value;
        return current.name == next.name &&
            current.url == next.url &&
            mapEquals(current.headers, next.headers) &&
            current.needsParse == next.needsParse;
      })) {
    return playing;
  }
  return playing.copyWith(
    qualities: List<PlaybackQuality>.unmodifiable(normalized),
    qualityIndex: selected,
  );
}

/// 在途播放只可合入其捕获频道的目录变化，不能把独立来源接入电视目录。
class _LiveCatalogPlaybackSnapshot {
  factory _LiveCatalogPlaybackSnapshot(
      MediaPlaySpec? playing, LivePlaybackRuntime? runtime) {
    final index = _livePlayingIndex(playing, runtime);
    return _LiveCatalogPlaybackSnapshot.forChannel(
        playing, index < 0 ? null : runtime!.channels[index]);
  }

  const _LiveCatalogPlaybackSnapshot.forChannel(this.playing, this.anchor);

  final MediaPlaySpec? playing;
  final Live? anchor;

  ({MediaPlaySpec spec, LivePlaybackRuntime? runtime}) rebase(
      MediaPlaySpec target, LivePlaybackRuntime? latest) {
    final previous = playing;
    final originalChannel = anchor;
    if (previous == null || originalChannel == null || latest == null) {
      return (spec: target, runtime: latest);
    }
    if (target.url != previous.url &&
        target.url != originalChannel.url &&
        !originalChannel.lines.any((line) => line.url == target.url)) {
      return (spec: target, runtime: latest);
    }
    final reconciled = reconcileLiveAfterConfigSwitch(
        catalog: LiveCatalog(channels: latest.channels),
        current: originalChannel,
        previousScopeId: null);
    if (!reconciled.found) return (spec: target, runtime: latest);
    final currentIndex = reconciled.index;
    final channel = latest.channels[currentIndex];
    final retainedUrl = channel.url == target.url ||
            channel.lines.any((line) => line.url == target.url)
        ? null
        : target.url;
    final committedSpec = _withLiveCatalogLines(target, channel);
    return (
      spec: committedSpec,
      runtime: latest.index == currentIndex &&
              latest.retainedPlaybackUrl == retainedUrl &&
              identical(latest.committedPlayback?.spec, committedSpec) &&
              identical(latest.committedPlayback?.channel, channel)
          ? latest
          : LivePlaybackRuntime(
              channels: latest.channels,
              index: currentIndex,
              sourceLocation: latest.sourceLocation,
              retainedPlaybackUrl: retainedUrl,
              committedPlayback: (spec: committedSpec, channel: channel),
            ),
    );
  }
}

/// 直播页：按直播起播的，或按点播起播的直播频道（地址仍在当前频道列表里）。
bool _isLivePage(MediaPlaySpec? spec, LivePlaybackRuntime? runtime) =>
    spec != null && (spec.isLive || _livePlayingIndex(spec, runtime) >= 0);

String _configSourceKindLabel(ConfigSourceKind? kind) =>
    kind == ConfigSourceKind.file ? '本地文件' : '远程订阅';

String _configSourceSubtitle(ConfigSourceEntry entry) {
  final parts = <String>[
    _configSourceKindLabel(entry.kind),
    '${entry.liveCount} 个直播源',
  ];
  final relative = _relativeConfigSourceTime(entry.lastUsedAt);
  if (relative != null) parts.add(relative);
  return parts.join(' · ');
}

String? _relativeConfigSourceTime(int milliseconds) {
  if (milliseconds <= 0) return null;
  final usedAt = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  final diff = DateTime.now().difference(usedAt);
  if (diff.isNegative || diff.inMinutes < 1) return '刚刚';
  if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
  if (diff.inDays < 1) return '${diff.inHours} 小时前';
  if (diff.inDays < 30) return '${diff.inDays} 天前';
  return '${(diff.inDays / 30).floor()} 个月前';
}

/// 目录操作只归属于当前目录中的频道，游戏直播等独立来源保留直播样式。
bool _isLiveCatalogPlaybackActive(WidgetRef ref) {
  try {
    return _livePlayingIndex(
            ref.read(activePlaySpecProvider), ref.read(liveRuntimeProvider)) >=
        0;
  } catch (_) {
    // 播放器页面可能已被销毁，WidgetRef 不再可用。
    return false;
  }
}

/// 对账独立直播源变更。刷新同源保留播放，换源时跟随新目录的实际地址。
class _LiveSourceWatcher extends ConsumerStatefulWidget {
  const _LiveSourceWatcher();

  @override
  ConsumerState<_LiveSourceWatcher> createState() => _LiveSourceWatcherState();
}

class _LiveSourceWatcherState extends ConsumerState<_LiveSourceWatcher> {
  StreamSubscription<void>? _subscription;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _subscription = ref
        .read(liveRepositoryProvider)
        .sourceChanges
        .listen((_) => unawaited(_reconcile()));
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  bool _stale(int generation, int sessionEpoch) =>
      !mounted ||
      generation != _generation ||
      sessionEpoch != _playbackSessionEpoch ||
      !_isLiveCatalogPlaybackActive(ref);

  Future<void> _reconcile() async {
    final generation = ++_generation;
    if (!_isLiveCatalogPlaybackActive(ref)) return;
    final sessionEpoch = _playbackSessionEpoch;
    final liveRepository = ref.read(liveRepositoryProvider);
    final nextSource = liveRepository.sourceHistory.active;
    final LiveCatalog catalog;
    try {
      final sourceUrl =
          ref.read(configRepositoryProvider).currentWindowConfig.lastConfigUrl;
      catalog = await liveRepository.load(
            ref.read(vodConfigProvider).lives,
            baseUri: sourceUrl == null ? null : Uri.tryParse(sourceUrl),
          );
    } catch (error) {
      if (!_stale(generation, sessionEpoch)) {
        showAppMessage('直播频道加载失败：${liveErrorMessage(error)}',
            type: AppMessageType.error);
      }
      return;
    }
    if (_stale(generation, sessionEpoch) ||
        liveRepository.sourceHistory.active != nextSource) return;
    // invariant: 同代际切线可能已提交，目录结果只能合入当前播放的地址。
    final runtime = ref.read(liveRuntimeProvider);
    final playing = ref.read(activePlaySpecProvider);
    final selectedLineName = playing != null &&
            playing.qualityIndex >= 0 &&
            playing.qualityIndex < playing.qualities.length
        ? playing.qualities[playing.qualityIndex].name
        : null;
    final playingIndex = _livePlayingIndex(playing, runtime);
    final current = playingIndex < 0 ? null : runtime!.channels[playingIndex];
    final reconciled = reconcileLiveAfterConfigSwitch(
        catalog: catalog, current: current, previousScopeId: null,
        restartOnStreamChange: runtime?.sourceLocation != nextSource);
    if (reconciled.found && !reconciled.requiresRestart) {
      final channel = reconciled.channels[reconciled.index];
      // invariant: 重复目录通知不替换播放参数；新菜单参数必须同时更新频道绑定。
      final committedSpec =
          playing != null && _liveChannelLinesChanged(current, channel)
              ? _withLiveCatalogLines(playing, channel)
              : playing;
      ref.read(liveRuntimeProvider.notifier).state = LivePlaybackRuntime(
        channels: reconciled.channels,
        index: reconciled.index,
        sourceLocation: nextSource,
        retainedPlaybackUrl: committedSpec?.url,
        committedPlayback: committedSpec == null
            ? null
            : (spec: committedSpec, channel: channel),
      );
      if (!identical(committedSpec, playing)) {
        ref.read(activePlaySpecProvider.notifier).state = committedSpec;
      }
      return;
    }
    if (reconciled.channels.isNotEmpty) {
      final lines = reconciled.channels[reconciled.index].lines;
      final selectedLine = reconciled.found && selectedLineName != null
          ? lines.indexWhere((line) => line.name == selectedLineName)
          : -1;
      final started = await _startLiveChannel(
          ref, reconciled.channels, reconciled.index,
          isStale: () => !mounted || generation != _generation ||
              liveRepository.sourceHistory.active != nextSource,
          keepSettingsOpen: true,
          lineIndex: selectedLine < 0 ? 0 : selectedLine);
      if (started && !reconciled.found) {
        showAppMessage(
            '直播源已更换，正在播放「${reconciled.channels[reconciled.index].name}」');
      }
      return;
    }
    try {
      await ref.read(playerEngineProvider).stop();
    } catch (_) {
      // 停止失败不影响清空直播态。
    }
    if (_stale(generation, sessionEpoch)) return;
    ref.read(playbackHistoryTrackerProvider).stop();
    ref.read(activePlaySpecProvider.notifier).state = null;
    ref.read(liveRuntimeProvider.notifier).state = null;
    showAppMessage('新的直播源没有可播放的频道，已停止播放', type: AppMessageType.warning);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// 显示站点切换弹窗
void showSiteSelectorDialog(BuildContext context, WidgetRef ref, {bool anchored = false}) {
  final repo = ref.read(configRepositoryProvider);
  final config = repo.currentVodConfig;
  final currentSite = repo.selectedSite;

  if (config.sites.isEmpty) {
    showConfigDialog(context, ref);
    return;
  }

  final box = anchored ? context.findRenderObject() : null;
  final overlay = Navigator.of(context, rootNavigator: true).overlay?.context.findRenderObject();
  final anchor = box is RenderBox && overlay is RenderBox && box.hasSize
      ? box.localToGlobal(Offset.zero, ancestor: overlay) & box.size
      : null;
  showAppDialog<void>(
    context: context,
    barrierColor: anchor == null ? null : Colors.transparent,
    builder: (_) => SiteSelectorDialog(
      anchor: anchor,
      sites: config.sites.where((site) => !isBuiltinSite(site)).toList(),
      currentSite: currentSite,
      onSiteSelected: (site) {
        repo.selectSite(site);
      },
    ),
  );
}

/// 配置源设置弹窗：支持 URL、JSON/Base64、本地配置文件与本地包。
class ConfigDialog extends StatefulWidget {
  final ConfigRepository repository;
  final LiveRepository? liveRepository;

  /// 本地配置文件选择器（可注入以便测试；缺省弹出系统文件对话框）
  final Future<String?> Function()? pickConfigFile;

  const ConfigDialog({
    super.key,
    required this.repository,
    this.liveRepository,
    this.pickConfigFile,
  });

  @override
  State<ConfigDialog> createState() => _ConfigDialogState();
}

class _ConfigDialogState extends State<ConfigDialog> {
  final _controller = TextEditingController();
  final _noteController = TextEditingController();
  bool _isLoading = false;
  bool _isPickingFile = false;
  bool _isHandingOff = false;
  String? _errorMessage;

  bool get _busy => _isLoading || _isPickingFile || _isHandingOff;

  @override
  void dispose() {
    _controller.dispose();
    _noteController.dispose();
    super.dispose();
  }
  /// 多仓选择回调（URL / 粘贴 / 本地文件三条路径共用同一选择弹窗）
  Future<int?> _selectDepot(List<DepotEntry> entries) => showAppDialog<int>(
        context: context,
        barrierDismissible: false,
        builder: (_) => DepotSelectionDialog(entries: entries),
      );

  Future<void> _load() async {
    if (_busy) return;
    final input = _controller.text.trim();
    if (input.isEmpty) {
      setState(() => _errorMessage = '请输入配置 URL，或直接粘贴 JSON/Base64 配置内容');
      return;
    }

    final note = _noteController.text;
    await _runLoad(
      () => widget.liveRepository == null
          ? widget.repository.loadFromInput(input, selectDepot: _selectDepot, note: note)
          : widget.repository.loadInputOrHandoff(input, selectDepot: _selectDepot, note: note),
      host: _inputHost(input),
    );
  }

  /// 配置文件直接加载；本地包校验后加载包内配置。
  Future<void> _importFromFile() async {
    if (_busy) return;
    final picker = widget.pickConfigFile ?? _pickConfigFile;
    setState(() => _isPickingFile = true);

    String? path;
    try {
      path = await picker();
      if (!mounted || path == null || path.isEmpty) return;
      if (LocalPythonConfigImporter.isScriptPath(path) &&
          !await _confirmLocalPython(path)) {
        return;
      }
    } catch (error) {
      if (mounted) setState(() => _errorMessage = _formatError(error));
      return;
    } finally {
      if (mounted) setState(() => _isPickingFile = false);
    }
    if (!mounted) return;

    final selectedPath = path;
    await _runLoad(() async {
      var configPath = selectedPath;
      if (p.extension(selectedPath).toLowerCase() == '.zip') {
        final importer = CatLocalPackageImporter(
          selectEntry: (paths) async {
            if (!mounted) throw const DepotSelectionCancelled();
            final index = await showAppDialog<int>(
              context: context,
              barrierDismissible: false,
              builder: (_) => DepotSelectionDialog(
                localPackage: true,
                entries: [
                  for (final path in paths)
                    DepotEntry(name: p.posix.basename(path), url: path),
                ],
              ),
            );
            if (!mounted || index == null) throw const DepotSelectionCancelled();
            return index;
          },
          confirmPartial: (message) async {
            if (!mounted) throw const DepotSelectionCancelled();
            final confirmed = await confirmCurtainAction(
              context: context,
              title: '跳过缺失项继续导入？',
              message: message,
              confirmLabel: '继续导入',
              destructive: false,
            );
            if (!mounted || !confirmed) throw const DepotSelectionCancelled();
          },
          confirmScripts: (count, {required startsService}) async {
            if (!mounted) throw const DepotSelectionCancelled();
            final confirmed = await confirmCurtainAction(
              context: context,
              title: startsService ? '启动本地猫源服务？' : '导入本地脚本包？',
              message: startsService
                  ? '将运行包内的 JavaScript 并启动本机 Node 服务读取站点。请确认来源可信。'
                  : '包内包含 $count 个脚本入口。加载站点时会运行脚本并可能访问网络，请确认来源可信。',
              confirmLabel: '确认导入',
              destructive: false,
            );
            if (!mounted || !confirmed) throw const DepotSelectionCancelled();
          },
        );
        configPath = (await importer.import(selectedPath)).configPath;
        if (!mounted) return;
      }
      final note = _noteController.text;
      if (widget.liveRepository != null && configPath == selectedPath) {
        await widget.repository.loadFileOrHandoff(configPath, selectDepot: _selectDepot, note: note);
      } else {
        await widget.repository.loadFromFile(configPath, selectDepot: _selectDepot, note: note);
      }
    });
  }

  Future<bool> _confirmLocalPython(String path) => confirmCurtainAction(
    context: context,
    title: '导入 Python 脚本？',
    message: '仅导入你信任的脚本。脚本可用当前用户权限运行。\n\n$path',
    confirmLabel: '确认导入',
  );

  /// 系统文件选择对话框（配置 / 订阅文件）
  Future<String?> _pickConfigFile() async {
    const typeGroup = XTypeGroup(
      label: '配置文件、本地包或 Python 脚本',
      extensions: ['json', 'txt', 'm3u', 'm3u8', 'conf', 'zip', 'py'],
    );
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    return file?.path;
  }

  /// 统一的加载执行与错误处理：成功后关闭弹窗；取消多仓选择时静默复位。
  ///
  /// 需要认证时先弹账号密码框，记住凭据后重试一次：与 Fongmi 壳子一致，
  /// 用户始终只有「填地址 → 加载」这一条路径。
  /// [host] 是本次输入指向的主机（本地文件 / 粘贴内容时为 null）。
  Future<void> _runLoad(
    Future<void> Function() task, {
    String? host,
  }) async {
    if (!mounted || _busy) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await _runWithCredentials(task, host: host);
      if (mounted) Navigator.of(context).pop();
    } on LivePlaylistHandoff catch (handoff) {
      final live = widget.liveRepository;
      if (!mounted || live == null) return;
      setState(() {
        _isLoading = false;
        _isHandingOff = true;
      });
      final initialNote = _noteController.text.trim();
      final imported = await showAppDialog<LiveSource>(
        context: context,
        builder: (_) => LiveImportDialog(
          repository: live,
          initialInput: handoff.input,
          initialFilePath: handoff.filePath,
          initialRemoteDocument: handoff.remoteDocument,
          initialNote: initialNote.isEmpty ? null : initialNote,
        ),
      );
      if (!mounted) return;
      if (imported == null) {
        setState(() => _isHandingOff = false);
      } else {
        Navigator.of(context).pop();
        showAppMessage('已导入直播：${imported.name}', type: AppMessageType.success);
      }
    } on DepotSelectionCancelled {
      if (!mounted) return;
      setState(() => _isLoading = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = _formatError(error);
      });
    }
  }

  /// 两种触发方式，都用同一张框：
  /// 1. 输入地址的主机存过凭据 —— **每次加载都先问一次**，并回填上次输入；
  /// 2. 这次请求真的拿到 401 —— 新源或密码已失效，弹框让人补。
  Future<void> _runWithCredentials(
    Future<void> Function() task, {
    String? host,
  }) async {
    if (host != null &&
        host.isNotEmpty &&
        widget.repository.credentialsForHost(host) != null) {
      final confirmed =
          await _promptCredentials(host: host, rejected: false);
      if (confirmed == null) {
        throw const FormatException('已取消输入账号密码');
      }
      await widget.repository.rememberCredentials(confirmed);
    }

    try {
      await task();
    } on ConfigAuthRequired catch (required) {
      if (!mounted) rethrow;
      final credentials = await _promptCredentials(
        host: required.host,
        rejected: required.rejected,
      );
      if (credentials == null) {
        throw const FormatException('已取消输入账号密码');
      }
      await widget.repository.rememberCredentials(credentials);
      await task();
    }
  }

  /// 弹账号密码框，回填该主机上次成功用过的凭据。
  Future<ConfigCredentials?> _promptCredentials({
    required String host,
    required bool rejected,
  }) {
    final known = widget.repository.credentialsForHost(host);
    return showAppDialog<ConfigCredentials>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ConfigAuthDialog(
        host: host,
        rejected: rejected,
        initialUsername: known?.username,
        initialPassword: known?.password,
      ),
    );
  }

  /// 输入只可能是 http(s) 地址、本地文件、粘贴内容三种：仅地址有主机。
  static String? _inputHost(String input) {
    final uri = Uri.tryParse(input);
    if (uri == null) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    return uri.host.isEmpty ? null : uri.host;
  }

  String _formatError(Object error) {
    if (error is ConfigAuthRequired) return error.message;
    if (error is FormatException) return error.message.toString();
    if (error is FileSystemException) {
      return error.path != null
          ? '${error.message}：${error.path}'
          : error.message;
    }
    return error.toString().replaceFirst('Exception: ', '');
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      canPop: !_busy,
      child: CurtainDialog(
        title: '配置源设置',
        width: 480,
        onClose: _busy ? null : () => Navigator.of(context).pop(),
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.md,
          children: [
            CurtainDialogField(
              label: '配置地址或内容',
              controller: _controller,
              enabled: !_busy,
              maxLines: 6,
              icon: Icons.link_rounded,
              hint: 'https://example.com/tv.json',
              helper: '支持地址、JSON / Base64 与直播清单',
            ),
            CurtainDialogField(
              key: const ValueKey('config-source-note-input'),
              label: '备注（可选）',
              controller: _noteController,
              enabled: !_busy,
              icon: Icons.edit_note_rounded,
              hint: '例如：主力源、4K 备用',
              helper: '用于区分用途或提示；留空时保留同地址已有备注',
            ),
            AggregateImportSwitch(repository: widget.repository, enabled: !_busy),
            LayoutBuilder(builder: (context, size) {
              final picker = CurtainButton(
                label: '导入本地文件…',
                icon: Icons.folder_open_rounded,
                variant: CurtainButtonVariant.secondary,
                onPressed: _busy ? null : _importFromFile,
              );
              final note = Text(
                '支持 TVBox 配置、多仓清单、CMS 清单及本地包（ZIP，可仅含 .py 或 .js）',
                style: TextStyle(color: context.palette.t3, fontSize: AppType.caption, height: 1.5),
              );
              return size.maxWidth < 320
                  ? Column(crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: AppSpacing.sm, children: [picker, note])
                  : Row(spacing: AppSpacing.md, children: [picker, Expanded(child: note)]
                      );
              }),
            if (_errorMessage != null) ...[
              const SizedBox(height: AppSpacing.sm),
              CurtainNotice(message: _errorMessage!, kind: CurtainNoticeKind.error),
            ],
          ],
        ),
        actions: [
          CurtainButton(
            label: '取消', variant: CurtainButtonVariant.secondary,
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
          ),
          CurtainButton(label: '加载配置', loading: _isLoading,
            onPressed: _busy ? null : _load),
        ],
      ),
    );
  }
}

/// 点播连播：自然结束与越过片尾点共用一次切集机会。
class _EpisodeAdvanceWatcher extends ConsumerStatefulWidget {
  final MpvPlayerEngine engine;
  final Widget child;

  const _EpisodeAdvanceWatcher({required this.engine, required this.child});

  @override
  ConsumerState<_EpisodeAdvanceWatcher> createState() =>
      _EpisodeAdvanceWatcherState();
}

class _EpisodeAdvanceWatcherState extends ConsumerState<_EpisodeAdvanceWatcher> {
  StreamSubscription<Duration>? _subscription;
  StreamSubscription<PlaybackStatus>? _statusSubscription;
  StreamSubscription<PlayerSettings>? _settingsSubscription;
  late final _EpisodePreloadCoordinator _preload;

  /// 单订阅流（部分测试替身）已被播放器内部消费时的回退时钟。
  Timer? _timer;
  MediaPlaySpec? _startedSpec;
  Timer? _endingTimer;
  MediaPlaySpec? _endingSpec;

  void _cancelEnding() {
    _endingTimer?.cancel();
    _endingTimer = null;
    _endingSpec = null;
  }
  MediaPlaySpec? _triggeredSpec;

  @override
  void initState() {
    super.initState();
    _preload = ref.read(_episodePreloadProvider);
    _settingsSubscription = ref.read(settingsRepositoryProvider)
        .playerSettingsStream.listen((settings) {
      if (!settings.autoPlayNextEpisode) _cancelEnding();
      _preload.cancelIfObsolete();
    });
    if (widget.engine.status == PlaybackStatus.playing) {
      _startedSpec = widget.engine.currentSpec;
    }
    _statusSubscription = widget.engine.statusStream.listen(_onStatus);
    try {
      _subscription = widget.engine.positionStream.listen(_onPosition);
    } on StateError {
      // 该引擎的位置流是单订阅且已被播放器消费：退回 500ms 轮询（真机引擎为广播流，走上面分支）。
      _timer = Timer.periodic(const Duration(milliseconds: 500),
          (_) => _onPosition(widget.engine.position));
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    unawaited(_statusSubscription?.cancel());
    unawaited(_settingsSubscription?.cancel());
    _preload.cancel();
    _timer?.cancel();
    _cancelEnding();
    super.dispose();
  }

  bool _isAutoNextSuppressed() {
    try {
      return widget.engine.suppressAutoNextEpisode;
    } on UnimplementedError {
      return false;
    }
  }

  PlaybackSession? _eligibleSession(MediaPlaySpec spec) {
    final session = ref.read(activePlaybackSessionProvider);
    if (session == null ||
        !session.hasNext ||
        session.switching ||
        _isAutoNextSuppressed() ||
        !identical(ref.read(activePlaySpecProvider), spec) ||
        ref.read(settingsPageOpenProvider) ||
        ref.read(playbackIntentProvider) != null ||
        ref.read(playerRefreshBusyProvider) ||
        ref.read(playerAutoSwitchBusyProvider) ||
        ref.read(playbackSourceChangeProvider) != null) {
      return null;
    }
    return session;
  }

  void _onStatus(PlaybackStatus status) {
    if (!mounted) return;
    if (status != PlaybackStatus.playing) _cancelEnding();
    if (status == PlaybackStatus.error || status == PlaybackStatus.idle) {
      _preload.cancel();
    } else {
      _preload.cancelIfObsolete();
    }
    final spec = widget.engine.currentSpec;
    if (spec == null || spec.isLive) return;
    if (status == PlaybackStatus.playing) {
      _startedSpec = spec;
    } else if (status == PlaybackStatus.error || status == PlaybackStatus.idle) {
      _startedSpec = null;
    } else if (status == PlaybackStatus.completed &&
        identical(_startedSpec, spec)) {
      final session = _eligibleSession(spec);
      if (session != null) _advance(spec, session);
    }
  }

  void _onPosition(Duration position) {
    if (!mounted) return;
    _preload.cancelIfObsolete();
    final spec = widget.engine.currentSpec;
    if (!identical(spec, _endingSpec) && _endingTimer != null) _cancelEnding();
    if (spec == null || spec.isLive) return;
    final session = _eligibleSession(spec);
    if (session == null) return _cancelEnding();
    if (position > Duration.zero &&
        widget.engine.status == PlaybackStatus.playing) {
      _startedSpec = spec;
      if (spec.embyId == null) _preload.onProgress(ref, widget.engine, spec, session, position);
    }
    if (!_inEnding(session, position)) return _cancelEnding();
    if (_endingTimer != null || identical(spec, _triggeredSpec)) return;
    _endingSpec = spec;
    _endingTimer = Timer(const Duration(seconds: 2), () {
      _cancelEnding();
      if (!mounted || !identical(widget.engine.currentSpec, spec)) return;
      final latest = _eligibleSession(spec);
      if (latest != null && latest.index == session.index &&
          _inEnding(latest, widget.engine.position)) {
        _advance(spec, latest);
      }
    });
  }

  bool _inEnding(PlaybackSession session, Duration position) {
    final repo = ref.read(settingsRepositoryProvider);
    final skip = repo.playSkipPreferences;
    if (!skip.enabled || !repo.playerSettings.autoPlayNextEpisode ||
        widget.engine.status != PlaybackStatus.playing) return false;
    final tail = skip.entryFor(session.item.id)?.endingMs ?? 0;
    final start = widget.engine.duration - Duration(milliseconds: tail);
    return tail > 0 && start > Duration.zero && position > start;
  }

  void _advance(MediaPlaySpec spec, PlaybackSession session) {
    // 解析下一集期间，旧媒体可能继续上报片尾位置或 EOF，即使切集失败也不循环重试。
    if (identical(_triggeredSpec, spec) ||
        !ref.read(settingsRepositoryProvider).playerSettings.autoPlayNextEpisode) {
      return;
    }
    _triggeredSpec = spec;
    unawaited(_handleEpisodeSwitch(context, ref, session.index + 1));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(activePlaySpecProvider, (_, _) {
      _cancelEnding();
      _preload.cancelIfObsolete();
    });
    ref.listen(playSkipPreferencesProvider, (_, _) => _cancelEnding());
    ref.listen(activePlaybackSessionProvider, (_, _) => _preload.cancelIfObsolete());
    ref.listen(playbackSourceChangeProvider, (_, _) => _preload.cancelIfObsolete());
    ref.listen(playerRefreshBusyProvider, (_, _) => _preload.cancelIfObsolete());
    ref.listen(playerAutoSwitchBusyProvider, (_, _) => _preload.cancelIfObsolete());
    ref.listen(playbackIntentProvider, (_, _) => _preload.cancelIfObsolete());
    ref.listen(vodConfigProvider, (_, _) => _preload.cancelIfObsolete());
    ref.listen(currentSiteProvider, (_, _) => _preload.cancelIfObsolete());
    ref.listen(settingsPageOpenProvider, (_, _) => _preload.cancelIfObsolete());
    ref.listen(playbackQualityPreferencesProvider, (_, _) => _preload.cancelIfObsolete());
    return widget.child;
  }
}

/// 画面比例选择：复用 SET-04 的 `PlayerSettings.scale`（持久化 + 实时重排）。
Future<void> _handleScaleChanged(WidgetRef ref, String scale) async {
  await applyPlayerScale(ref.read(settingsRepositoryProvider), scale);
}

/// 重置播放器数据：当前影片片头 / 片尾 + 播放器设置（含画面比例）+ 即时应用。
Future<void> _handleResetPlayerData(
    WidgetRef ref, MpvPlayerEngine engine) async {
  final session = ref.read(activePlaybackSessionProvider);
  await resetPlayerData(
    settings: ref.read(settingsRepositoryProvider),
    engine: engine,
    vodId: session?.item.id,
  );
}


/// §43 把播放会话同步给弹幕加载器：
/// 站点 + 影片 + 当前集变化 → load（同片同集不重复拉；换线不变）；
/// 无会话 / 直播 / 关闭弹幕 → clear（取消在途请求）。
class _DanmakuSessionSync extends StatefulWidget {
  const _DanmakuSessionSync({
    required this.session,
    required this.enabled,
    required this.controller,
    required this.child,
  });

  final PlaybackSession? session;
  final bool enabled;
  final DanmakuController controller;
  final Widget child;

  @override
  State<_DanmakuSessionSync> createState() => _DanmakuSessionSyncState();
}

class _DanmakuSessionSyncState extends State<_DanmakuSessionSync> {
  static Object? _identityOf(PlaybackSession? session) {
    if (session == null || session.episodes.isEmpty) return null;
    final index = session.index.clamp(0, session.episodes.length - 1);
    return (
      session.site?.key ?? '',
      session.item.id,
      session.item.name,
      session.item.year,
      session.episodes.length,
      index,
      session.episodes[index].name,
    );
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_DanmakuSessionSync old) {
    super.didUpdateWidget(old);
    if (old.enabled != widget.enabled ||
        !identical(old.controller, widget.controller) ||
        _identityOf(old.session) != _identityOf(widget.session)) {
      _sync();
    }
  }

  void _sync() {
    final session = widget.session;
    if (!widget.enabled || session == null || session.episodes.isEmpty) {
      if (widget.controller.value.phase != DanmakuLoadPhase.idle) {
        widget.controller.clear();
      }
      return;
    }
    final index = session.index.clamp(0, session.episodes.length - 1);
    // 集号 / 总集数参与本地校验（多集认不出集号不匹配、单集按电影匹配），
    // 站点 + 影片 id 区分播放会话：同名不同片不复用上一部的弹幕
    unawaited(widget.controller.load(
      name: session.item.name,
      episode: session.episodes[index].name,
      episodeIndex: index,
      episodeCount: session.episodes.length,
      yearHint: session.item.year,
      scope: '${session.site?.key ?? ''}|${session.item.id}',
    ));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 订阅播放器设置，并只在实际播放点播会话、开关开启时获取片名标识。
class _PlayerPrefsBinding extends StatefulWidget {
  final SettingsRepository repository;
  final PlaybackSession? logoSession;
  final Widget Function(
      BuildContext context,
      String scale,
      bool hideWindowTitleBar,
      bool danmakuEnabled,
      DanmakuSettings danmakuSettings,
      bool showMiniProgress,
      bool showHlsAdTimeline,
      bool showResolution,
      CornerOsdSettings cornerOsd,
      ImageProvider? playbackTitleLogo,
      double holdRate,
      bool autoHideCursor,
      bool autoPlayNext,
      bool autoFullScreenOnPlay,
      bool backgroundPlayback,
      AutoPipMode autoPipMode,
      PlayerShortcutBindings shortcuts) builder;

  const _PlayerPrefsBinding({
    required this.repository,
    required this.logoSession,
    required this.builder,
  });

  @override
  State<_PlayerPrefsBinding> createState() => _PlayerPrefsBindingState();
}

class _PlayerPrefsBindingState extends State<_PlayerPrefsBinding> {
  static bool _sameBindingFields(PlayerSettings a, PlayerSettings b) =>
      a.scale == b.scale &&
      a.hideWindowTitleBar == b.hideWindowTitleBar &&
      a.danmakuEnabled == b.danmakuEnabled &&
      a.danmaku == b.danmaku &&
      a.showMiniProgress == b.showMiniProgress &&
      a.showHlsAdTimeline == b.showHlsAdTimeline &&
      a.showResolution == b.showResolution &&
      a.cornerOsd == b.cornerOsd &&
      a.showPlaybackTitleLogo == b.showPlaybackTitleLogo &&
      a.holdRate == b.holdRate &&
      a.autoHideCursor == b.autoHideCursor &&
      a.autoPlayNextEpisode == b.autoPlayNextEpisode &&
      a.autoFullScreenOnPlay == b.autoFullScreenOnPlay &&
      a.backgroundPlayback == b.backgroundPlayback &&
      a.autoPipMode == b.autoPipMode &&
      a.shortcuts == b.shortcuts;

  late final Stream<PlayerSettings> _stream =
      widget.repository.playerSettingsStream.distinct(_sameBindingFields);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<PlayerSettings>(
      stream: _stream,
      initialData: widget.repository.playerSettings,
      builder: (context, snapshot) {
        final settings = snapshot.data ?? PlayerSettings.defaults;
        return Consumer(builder: (context, ref, _) {
          final session = widget.logoSession;
          final logo = AppAppearance.of(context).isClassic ||
                  !settings.showPlaybackTitleLogo || session == null
              ? null
              : ref.watch(_playbackTitleLogoProvider((
                  item: session.item,
                  siteKey: session.site?.key,
                  sources: session.sources,
                ))).asData?.value;
          return widget.builder(
              context,
              settings.scale,
              settings.hideWindowTitleBar,
              settings.danmakuEnabled,
              settings.danmaku,
              settings.showMiniProgress,
              settings.showHlsAdTimeline,
              settings.showResolution,
              settings.cornerOsd,
              logo,
              settings.holdRate,
              settings.autoHideCursor,
              settings.autoPlayNextEpisode,
              settings.autoFullScreenOnPlay,
              settings.backgroundPlayback,
              settings.autoPipMode,
              settings.shortcuts
            );
          });
      },
    );
  }
}

/// 更新对话框的宿主：把 Riverpod 状态接到纯展示的 [UpdateDialog] 上。
class _UpdateDialogHost extends ConsumerWidget {
  const _UpdateDialogHost();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateControllerProvider);
    final prefs = ref.watch(updatePreferencesProvider);
    final controller = ref.read(updateControllerProvider.notifier);
    final tag = state.result?.manifest?.tag;
    return UpdateDialog(
      state: state,
      currentVersion: appVersionLabel ?? '未知版本',
      isPortable: controller.isPortable,
      skipped: tag != null && prefs.isSkipped(tag),
      onDownload: () => unawaited(controller.downloadAndInstall()),
      onCancelDownload: controller.cancelDownload,
      onInstall: () => unawaited(controller.install()),
      onSkip: () => unawaited(controller.skipCurrentVersion()),
      onClearSkip: () => unawaited(controller.clearSkipped()),
      onRetry: () => unawaited(controller.check()),
      onClose: () => Navigator.of(context).pop(),
      onOpenReleasePage: () => unawaited(controller.openReleasePage()),
      onOpenFolder: () => unawaited(controller.openDownloadFolder()),
    );
  }
}

/// 关于页的更新行：把状态与动作接到纯展示的 [AboutUpdateSection]。
class AboutUpdateSectionHost extends ConsumerWidget {
  const AboutUpdateSectionHost({super.key, this.between});

  /// 插在「当前版本」与「自动检查」之间（关于页的构建信息）
  final Widget? between;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(updatePreferencesProvider);
    final state = ref.watch(updateControllerProvider);
    final controller = ref.read(updateControllerProvider.notifier);
    return AboutUpdateSection(
      preferences: prefs,
      state: state,
      currentVersion: appVersionLabel ?? '未知版本',
      onCheck: () {
        unawaited(controller.check());
        unawaited(showUpdateDialog(context));
      },
      onAutoCheckChanged: (value) async {
        try {
          await ref.read(updatePreferencesProvider.notifier).setAutoCheck(value);
        } on DataRestorePendingRestartException catch (error) {
          showAppMessage(error.message, type: AppMessageType.warning);
        } catch (_) {
          showAppMessage('自动检查设置保存失败，请重试', type: AppMessageType.error);
        }
      },
      onOpenResult: () => unawaited(showUpdateDialog(context)),
      onMirrorSettings: state.busy
          ? null
          : () async {
              await showAppDialog<({bool enabled, String url})>(
                context: context,
                builder: (_) => MirrorSettingsDialog(
                  preferences: prefs,
                  onSave: (enabled, url) => ref
                      .read(updatePreferencesProvider.notifier)
                      .setMirrorSettings(enabled: enabled, url: url),
                ),
              );
            },
      between: between,
    );
  }
}

final restartApplicationProvider = Provider<Future<void> Function()>((ref) {
  final window = ref.watch(windowManagerProvider);
  Future<void>? pending;
  Future<void> restart() async {
    await Process.start(Platform.resolvedExecutable, const [],
        mode: ProcessStartMode.detached);
    await window.close();
  }
  return () => pending ??= restart().whenComplete(() => pending = null);
});

/// 关于页「重置所有设置」= **全部清空**（2026-10-27 用户口径）：设置、历史、收藏、配置源、
/// 直播源、片头片尾、弹幕 / 片段缓存、壁纸、备份……数据目录里的一切，回到刚安装的状态。
///
/// 安排清空（写标记、冻结本次会话落盘）→ 拉起新进程 → 走正常关闭链；
/// 新进程启动时、创建任何存储之前真正删除（见 [AppDataReset]）。
Future<void> _resetAllSettingsAndRestart(WidgetRef ref) async {
  await AppDataReset.schedule();
  try {
    await Process.start(Platform.resolvedExecutable, const [],
        mode: ProcessStartMode.detached);
  } catch (_) {
    showAppMessage('已重置，请手动重新打开应用', type: AppMessageType.success);
    return;
  }
  await ref.read(windowManagerProvider).close();
}

/// 启动后检查一次更新。
///
/// 用户口径（2026-10-19）：只在打开软件后执行一次，默认开启，可在关于页关闭。
/// 播放中或已有弹窗时不打断，改为底部提示条。
class UpdateCheckHost extends ConsumerStatefulWidget {
  final Widget child;
  final Duration delay;

  const UpdateCheckHost({
    super.key,
    required this.child,
    this.delay = const Duration(seconds: 8),
  });

  @override
  ConsumerState<UpdateCheckHost> createState() => _UpdateCheckHostState();
}

class _UpdateCheckHostState extends ConsumerState<UpdateCheckHost> {
  Timer? _timer;
  bool _ran = false;

  @override
  void initState() {
    super.initState();
    // 独立播放进程只持有临时资料，启动检查由主窗口负责。
    if (ref.read(detachedPlaybackClientProvider) == null) {
      _timer = Timer(widget.delay, _run);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _run() async {
    if (_ran || !mounted) return;
    _ran = true;
    final prefs = ref.read(updatePreferencesProvider.notifier);
    final revision = await prefs.beginAutoCheck();
    if (!mounted || revision == null) return;

    final controller = ref.read(updateControllerProvider.notifier);
    final result = await controller.check(autoCheckRevision: revision);
    if (!mounted || result == null || !prefs.allowsAutoCheck(revision)) return;
    if (result.status != UpdateCheckStatus.available || result.skipped) return;

    final playing = ref.read(activePlaySpecProvider) != null;
    final settingsOpen = ref.read(settingsPageOpenProvider);
    final unobstructed = ModalRoute.of(context)?.isCurrent ?? false;
    if (playing || settingsOpen || !unobstructed) {
      showAppMessage(
        '发现新版本 ${result.manifest?.tag ?? ''}',
        type: AppMessageType.warning,
        action: AppMessageAction(
          label: '查看',
          onPressed: () {
            if (mounted) unawaited(showUpdateDialog(context));
          },
        ),
      );
      return;
    }
    unawaited(showUpdateDialog(context));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Windows 桌面应用程序顶层组件
/// 顶部「站点资源准备」提示条：准备中转圈，失败给「重试」，成功自动隐藏。
///
/// 延迟 1.5 秒再出现：热启动（缓存已就绪）往往 1~2 秒就完成，
/// 立刻弹会让人误以为「每次打开都要等」。失败则立即出现。
class PrewarmBanner extends ConsumerWidget {
  const PrewarmBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(siteApiProvider);
    return ValueListenableBuilder<PrewarmStatus>(
      valueListenable: api.prewarm,
      builder: (context, status, _) => _PrewarmBannerBody(
        status: status,
        onRetry: () => unawaited(api.prewarmCompanionJars(
            ref.read(configRepositoryProvider).currentVodConfig.sites,
            force: true
          )),
      ),
    );
  }
}

class _PrewarmBannerBody extends StatefulWidget {
  const _PrewarmBannerBody({required this.status, required this.onRetry});

  final PrewarmStatus status;
  final VoidCallback onRetry;

  @override
  State<_PrewarmBannerBody> createState() => _PrewarmBannerBodyState();
}

class _PrewarmBannerBodyState extends State<_PrewarmBannerBody> {
  static const Duration _delayBeforeShow = Duration(milliseconds: 1500);
  Timer? _delay;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _PrewarmBannerBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status != widget.status) _sync();
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  void _sync() {
    final status = widget.status;
    if (status.failed) {
      _delay?.cancel();
      _delay = null;
      if (!_visible) setState(() => _visible = true);
      return;
    }
    if (!status.running) {
      _delay?.cancel();
      _delay = null;
      if (_visible) setState(() => _visible = false);
      return;
    }
    if (_visible || _delay != null) return;
    _delay = Timer(_delayBeforeShow, () {
      _delay = null;
      if (mounted && widget.status.running) setState(() => _visible = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    if (!_visible) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(AppRadii.pill),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (status.running)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(Icons.wifi_off_rounded,
                  size: 16, color: theme.colorScheme.error),
            const SizedBox(width: 10),
            Text(status.message, style: theme.textTheme.bodyMedium),
            if (status.failed) ...[
              const SizedBox(width: 4),
              TextButton(
                onPressed: widget.onRetry,
                child: const Text('重试'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

final homeSiteIconProvider =
    StateProvider<({String identity, String? icon})?>((ref) => null);

Object? _browserPlaybackIdentity(PlaybackSession? session) {
  if (session == null) return null;
  return (
    site: session.site == null
        ? null
        : HomeSitePreference.requestIdentity(session.site!),
    vodId: session.item.id,
    source: session.sourceName,
    index: session.index,
    episode: session.index >= 0 && session.index < session.episodes.length
        ? session.episodes[session.index].url
        : null,
  );
}

class BrowserVerificationHost extends ConsumerWidget {
  const BrowserVerificationHost({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(siteApiProvider).companionSpiderApi;
    final controller = api.browserVerification;
    final current = ref.watch(currentSiteProvider);
    final pending = ref.watch(pendingPlayProvider);
    final session = ref.watch(activePlaybackSessionProvider);
    final catalogSiteKey = ref.watch(homeSearchBridgeProvider.select(
      (bridge) => bridge.verificationSiteKey,));
    final preparationEpoch = _playPreparationEpoch;
    final playbackEpoch = _playbackSessionEpoch;
    ref.listen<Site?>(currentSiteProvider, (previous, next) {
      if (previous == null ||
          (next != null &&
              HomeSitePreference.requestIdentity(previous) ==
                  HomeSitePreference.requestIdentity(next))) {
        return;
      }
      unawaited(controller.cancelAll());
    });
    ref.listen(pendingPlayProvider, (previous, next) {
      if (previous != next) unawaited(controller.cancelAll());
    });
    ref.listen(activePlaybackSessionProvider, (previous, next) {
      if (_browserPlaybackIdentity(previous) !=
          _browserPlaybackIdentity(next)) {
        unawaited(controller.cancelAll());
      }
    });
    return ValueListenableBuilder<Map<String, BrowserVerificationRequest>>(
      valueListenable: controller,
      builder: (context, requests, _) {
        final playSite = pending?.site ?? session?.site;
        final request = requests[playSite?.key] ??
            requests[catalogSiteKey ?? current?.key];
        if (request == null) return const SizedBox.shrink();
        return Positioned(
          top: 70,
          left: 24,
          right: 24,
          child: Center(
            child: BrowserVerificationBanner(
              key: ValueKey(
                  'browser-verification:${request.site.key}:${request.id}'),
              request: request,
              command: (operation) => controller.command(request, operation),
              onCancel: () => controller.cancel(request),
              onVerified: () async {
                if (!controller.isCurrent(request) ||
                    preparationEpoch != _playPreparationEpoch ||
                    playbackEpoch != _playbackSessionEpoch) {
                  return;
                }
                controller.dismiss(request);
                final activePending = ref.read(pendingPlayProvider);
                if (pending != null &&
                    pending == activePending &&
                    (pending.site ?? current)?.key == request.site.key &&
                    ref.read(playbackIntentProvider)?.isFailed == true) {
                  await retryPlayPreparation(ref);
                } else if (pending == null &&
                    request.method == 'playerContent' &&
                    _browserPlaybackIdentity(session) ==
                        _browserPlaybackIdentity(
                            ref.read(activePlaybackSessionProvider)) &&
                    session?.site?.key == request.site.key &&
                    ref.read(activePlaySpecProvider) != null) {
                  await _refreshPlayback(ref);
                } else {
                  final bridge = ref.read(homeSearchBridgeProvider);
                  final visibleSiteKey = bridge.verificationSiteKey ??
                      ref.read(currentSiteProvider)?.key;
                  if (visibleSiteKey == request.site.key &&
                      request.method == 'searchContent' &&
                      bridge.isSearching && bridge.onRetryVerifiedSearch != null) {
                    bridge.onRetryVerifiedSearch!();
                  } else if (visibleSiteKey == request.site.key &&
                      !bridge.isSearching &&
                      (request.method == 'homeContent' || request.method == 'categoryContent')) {
                    bridge.onRefresh?.call();
                  } else {
                    showAppMessage('验证已完成，请重试刚才的操作');
                  }
                }
              },
            ),
          ),
        );
      },
    );
  }
}

class XiugouTvApp extends ConsumerWidget {
  const XiugouTvApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.read(detachedPlaybackClientProvider)?.viewRef = ref;
    final windowMgr = ref.watch(windowManagerProvider);
    final currentSite = ref.watch(currentSiteProvider);
    final activeSiteName = currentSite?.name;
    final iconRepository = ref.watch(configRepositoryProvider);
    final iconIdentity = currentSite == null
        ? null
        : '${iconRepository.currentConfigIdentity}:'
            '${HomeSitePreference.requestIdentity(currentSite)}';
    final returnedIcon = ref.watch(homeSiteIconProvider);
    final activeSiteIcon = currentSite?.iconUrl ??
        (returnedIcon?.identity == iconIdentity ? returnedIcon?.icon : null);
    final playbackConfig = ref.watch(vodConfigProvider);
    final embyConnected = ref.watch(_embyConnectedProvider);
    final activePlaySpec = ref.watch(activePlaySpecProvider);
    final liveEntryLoading = ref.watch(liveEntryLoadingProvider);
    final prepareIntent = ref.watch(playbackIntentProvider);
    final activeSession = ref.watch(activePlaybackSessionProvider);
    ref.watch(episodeBrowseSourceIndexProvider);
    // §43 弹幕：加载器 + 本次播放的开关覆盖
    final danmakuController = ref.watch(danmakuControllerProvider);
    final danmakuOverride = ref.watch(danmakuSessionOverrideProvider);
    // ⑤-2/⑤-3 直播运行态：仅直播播放时下发给抽屉层与切台快捷键
    final liveRuntime = ref.watch(liveRuntimeProvider);
    // 按点播播放的直播频道也算直播页：抽屉、切台、播放方式照常可用；
    // 弹幕、片段两个入口只属于点播剧集，直播页（含按点播播放）一律不挂。
    final livePage = _isLivePage(activePlaySpec, liveRuntime);
    final livePlayingIndex = _livePlayingIndex(activePlaySpec, liveRuntime);
    final liveChannels =
        livePlayingIndex >= 0 ? liveRuntime!.channels : const <Live>[];
    // §34：抽屉「收藏频道」置顶分类用的收藏键（与频道弹窗同一份数据）。
    final liveFavoriteKeys =
        ref.watch(liveFavoritesProvider).map((e) => e.key).toSet();
    final playerEngine = ref.watch(playerEngineProvider);
    final showSettings = ref.watch(settingsPageOpenProvider);
    final inlineLive = ref.watch(_livePreviewProvider) && livePage;
    final showPlayer = (!inlineLive && activePlaySpec != null) || liveEntryLoading || prepareIntent != null;
    final sourceChange = ref.watch(playbackSourceChangeProvider);
    final detailSiteChange = ref.watch(playbackDetailSiteChangeProvider);
    final refreshBusy =
        ref.watch(playerRefreshBusyProvider) || sourceChange != null;
    final autoSwitchBusy = ref.watch(playerAutoSwitchBusyProvider);
    final pending = prepareIntent?.isFailed == true
        ? ref.watch(pendingPlayProvider)
        : null;
    final sourceSearchReady = prepareIntent != null
        ? pending != null && (pending.site ?? currentSite) != null
        : !livePage && activeSession?.site != null;
    final playSkipPreferences =
        ref.watch(playSkipPreferencesProvider).valueOrNull ??
            ref.read(settingsRepositoryProvider).playSkipPreferences;
    final isRealMpvEngine = playerEngine.runtimeType == MpvPlayerEngine;
    final trackNavs =
        isRealMpvEngine ? buildPlayerTrackNavs(playerEngine) : null;
    final profile = ref.watch(settingsRepositoryProvider).activeAppearanceProfile;
    final activeTheme = ref.watch(activeThemePreferencesProvider).valueOrNull ??
        ref.read(settingsRepositoryProvider).activeThemePreferences;
    final themeStyle = resolveThemeStyle(activeTheme, profile: profile);
    final classic = profile == AppearanceProfile.classic;
    final sidebarCollapsed = classic && ref.watch(_classicSidebarCollapsedProvider);

    return MaterialApp(
      navigatorKey: desktopCloseNavigatorKey,
      title: '修狗TV',
      debugShowCheckedModeBanner: false,
      themeAnimationDuration: Duration.zero,
      theme: buildAppTheme(
        brightness: Brightness.light, palette: AppPalette.light, profile: profile,
        style: themeStyle,
      ),
      darkTheme: buildAppTheme(
        brightness: Brightness.dark, palette: AppPalette.dark, profile: profile,
        style: themeStyle,
      ),
      themeMode: switch (ref.watch(themeModeProvider)) {
        AppThemeMode.dark => ThemeMode.dark,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.system => ThemeMode.system,
      },
      navigatorObservers: [ref.watch(_dialogObserverProvider)],
      // Global hosts sit above modal routes; keep the Mac menu scoped to its platform.
      builder: (context, child) {
        final observer = ref.watch(_dialogObserverProvider);
        final shell = Stack(
          children: [
            child ?? const SizedBox.shrink(),
            if (Platform.isWindows) const _DesktopPlaybackControlsHost(),
            const _LiveSourceWatcher(),
            const BrowserVerificationHost(),
            AppMessageHost(key: appMessageKey),
            Positioned(
              top: desktopTitleBarHeightOf(context) + AppSpacing.md,
              left: 0,
              right: 0,
              child: const Center(child: PrewarmBanner()),
            ),
            if (!Platform.isMacOS)
              DialogDragStrip(windowManager: windowMgr, observer: observer),
            AggregateImportHost(repository: iconRepository),
          ],
        );
        if (windowMgr.cornerRadius > 0) {
          return WindowCornerMask(windowManager: windowMgr, child: shell);
        }
        if (!Platform.isMacOS) return shell;
        return Consumer(
          child: shell,
          builder: (context, menuRef, child) {
            final search = menuRef.watch(homeSearchBridgeProvider.select((bridge) {
              final welcome = playbackConfig.sites.isEmpty &&
                  playbackConfig.lives.isEmpty &&
                  !embyConnected && !bridge.isSearching &&
                  bridge.destination != CurtainDestination.library &&
                  bridge.destination != CurtainDestination.live;
              return bridge.visible && !welcome ? bridge.searchFocusNode : null;
            }));
            return MacDesktopMenu(
              modalOpen: observer.modalOpen,
              onSettings: showPlayer ? null : () => openSettingsPage(ref),
              onAbout: showPlayer
                  ? null
                  : () => openSettingsPage(ref, section: SettingsSection.about),
              onSearch: showPlayer || showSettings ? null : search?.requestFocus,
              child: child!,
            );
          },
        );
      },
      home: Builder(
        builder: (innerContext) => UpdateCheckHost(
          child: SpiderDialogHost(
            channel: ref.read(companionUiChannelProvider),
            openUrl: ref.read(installerLauncherProvider).openUrl,
            child: Builder(
              builder: (ctx) {
                final searchBridge = ref.watch(homeSearchBridgeProvider);
                final welcome = playbackConfig.sites.isEmpty &&
                    playbackConfig.lives.isEmpty &&
                    !embyConnected &&
                    !searchBridge.isSearching &&
                    searchBridge.destination != CurtainDestination.library &&
                    searchBridge.destination != CurtainDestination.live &&
                    !showSettings &&
                    !showPlayer;
                final mainVisible = !welcome && !showPlayer && !showSettings;
                final settingsMounted = showSettings || ref.watch(_settingsMountedProvider);
                final settingsNavigation = settingsMounted
                    ? ref.watch(_settingsNavigationProvider)
                    : null;
                return DesktopWindowFrame(
                  windowManager: windowMgr,
                  onDetailBack: showSettings || showPlayer ? null : searchBridge.onDetailBack,
                  welcome: welcome,
                  onSettingsBack: showSettings ? () => _closeSettingsPage(ref) : null,
                  navigation: !classic && mainVisible && searchBridge.onNavigate != null
                      ? CurtainNavigation(current: searchBridge.destination, onSelect: searchBridge.onNavigate!) : null,
                  sidebarCollapsed: sidebarCollapsed,
                  onSidebarToggle: classic && mainVisible ? () {
                    final sidebar = ref.read(_classicSidebarCollapsedProvider.notifier);
                    sidebar.state = !sidebar.state;
                  } : null,
                  onFocusSearch: searchBridge.searchFocusNode?.requestFocus,
                  onClassicCatalog: classic && mainVisible && searchBridge.onNavigate != null
                      ? () => searchBridge.onNavigate!(CurtainDestination.catalog)
                      : null,
                  onSiteSelectorPressed: classic && mainVisible
                      ? () => showSiteSelectorDialog(innerContext, ref)
                      : null,
                  onRefresh: classic && mainVisible ? searchBridge.onRefresh : null,
                  refreshBusy: classic && searchBridge.refreshBusy,
                  onPush: mainVisible ? () => _showPushStreamDialog(ctx, ref) : null,
                  underlay: !classic && mainVisible && searchBridge.underlay,
                  overArtwork: !classic && mainVisible && searchBridge.overArtwork,
                  artworkRegions: !classic && mainVisible
                      ? searchBridge.artworkRegions
                      : null,
                  detailArtworkRegions: !classic && mainVisible
                      ? searchBridge.detailArtworkRegions
                      : null,
                  activeSiteName: activeSiteName,
                  activeSiteIcon: activeSiteIcon,
                  activeSiteHeaders: currentSite?.header,
                  configSourceMenu: showSettings
                      ? null
                      : DesktopConfigSourceMenu(
                          overArtwork: !classic && mainVisible && searchBridge.overArtwork,
                          key: const ValueKey('desktop-config-source-menu'),
                          summary: ref.watch(configSourceSummaryProvider),
                          entries: ref.watch(configSourcesProvider).valueOrNull ??
                              ref.read(settingsRepositoryProvider).configSources,
                          busy: ref.watch(_desktopConfigSwitchBusyProvider),
                          playbackActive: showPlayer || inlineLive,
                          siteName: activeSiteName ?? '选择站源',
                          siteIcon: activeSiteIcon,
                          siteHeaders: currentSite?.header,
                          onSelectSite: () => showSiteSelectorDialog(innerContext, ref),
                          liveSourceNav: mainVisible ? _buildLiveSourceNav(ref) : null,
                          embySourceNav: mainVisible ? _buildEmbySourceNav(ref) : null,
                          onDefaultHome: searchBridge.onDefaultHome,
                          onRefreshContent: searchBridge.refreshBusy ? null : searchBridge.onRefresh,
                          onSelect: (entry, {required navigateDepot, required tryBeginCommit, required cancelToken}) =>
                              _switchDesktopConfig(
                                ctx, ref, entry,
                                navigateDepot: navigateDepot,
                                tryBeginCommit: tryBeginCommit,
                                cancelToken: cancelToken,
                              ),
                          onManage: () => openSettingsPage(ref),
                        ),
                  onSettingsPressed: () => openSettingsPage(ref),
                  themeMode: ref.watch(themeModeProvider),
                  onThemeChanged: (mode) => unawaited(_setTitleTheme(ref, mode)),
                  searchBar: HomeSearchBarHost(
                    key: const ValueKey('shared-title-search-host'),
                    adaptive: true,
                    searchResultsVisible: mainVisible,
                    page: (welcome, showSettings, showPlayer),
                    loadHotTitlePage: ref.read(doubanRepositoryProvider).fetchDomesticTitlePage,
                    loadSuggestions: (query, cancel) => ref.read(tmdbRepositoryProvider).suggestTitles(
                      query, ref.read(settingsRepositoryProvider).appearancePreferences.tmdb,
                      cancel: cancel,
                    ),
                  ),
                  child: DesktopShell(
                    showPlayer: showPlayer,
                    showSettings: showSettings,
                    settingsView: settingsNavigation != null
                        ? SettingsPage(
                            embyPanel: EmbySettingsPanel(
                              repository: ref.read(embyRepositoryProvider),
                              settingsRepository:
                                  ref.read(settingsRepositoryProvider),
                              onOpen: () {
                                _closeSettingsPage(ref);
                                ref.read(_embyOpenProvider.notifier).state++;
                              },
                            ),
                            initialSection: settingsNavigation.section,
                            aboutRequestId: settingsNavigation.aboutRequestId,
                            visible: showSettings,
                            openRequestId: settingsNavigation.openRequestId,
                            companionSpiderApi:
                                ref.read(siteApiProvider).companionSpiderApi,
                            cloudDriveRepository:
                                ref.read(cloudDriveRepositoryProvider),
                            liveRepository: ref.read(liveRepositoryProvider),
                            hasWindowBack: true,
                            playerSettingsApplication:
                                playerEngine.settingsApplication,
                            playerEngine: playerEngine,
                            configRepository:
                                ref.read(configRepositoryProvider),
                            settingsRepository:
                                ref.read(settingsRepositoryProvider),
                            desktopControls: ref.read(desktopControlsProvider),
                            cacheMaintenance:
                                ref.read(cacheMaintenanceProvider),
                            epgRepository: ref.read(epgRepositoryProvider),
                            dataBackupService:
                                ref.read(dataBackupServiceProvider),
                            wallpaperStore: ref.read(wallpaperStoreProvider),
                            isPlaybackActive: () =>
                                ref.read(activePlaySpecProvider) != null,
                            updateSection: (buildInfo) =>
                                AboutUpdateSectionHost(between: buildInfo),
                            onResetAll: () => _resetAllSettingsAndRestart(ref),
                            onRestart: ref.read(restartApplicationProvider),
                            mdblistApiKeyAccount: ref.read(mdblistApiKeyAccountProvider),
                            checkMdblistAuthorization: () => ref
                                .read(mdblistOAuthAccountProvider)
                                .isAuthorized(),
                            onMdblistAuthorize: () => ref
                                .read(mdblistOAuthAccountProvider)
                                .authorize(
                                  openUrl: ref
                                      .read(installerLauncherProvider)
                                      .openUrl,
                                ),
                            onMdblistDisconnect: () => ref
                                .read(mdblistOAuthAccountProvider)
                                .disconnect(),
                            onClose: () => _closeSettingsPage(ref),
                            onAddConfig: (pageContext) => showAppDialog<void>(
                              context: pageContext,
                              builder: (_) => ConfigDialog(
                                repository: ref.read(configRepositoryProvider),
                                liveRepository: ref.read(liveRepositoryProvider),
                              ),
                            ),
                          )
                        : null,
                    mainView: WallpaperBackdrop(
                      store: ref.read(wallpaperStoreProvider),
                      child: const DesktopMainView(),
                    ),
                    playerView: activePlaySpec == null &&
                            !liveEntryLoading &&
                            prepareIntent == null
                        ? null
                        : Stack(
                            fit: StackFit.expand,
                            children: [
                              _LineSwitchNoticeHost(
                                child: _EpisodeAdvanceWatcher(
                                  engine: playerEngine,
                                  child: _PlayerPrefsBinding(
                                    repository:
                                        ref.read(settingsRepositoryProvider),
                                    logoSession: activePlaySpec != null && activePlaySpec.embyId == null &&
                                            !livePage && prepareIntent == null
                                        ? activeSession
                                        : null,
                                    builder: (playerContext,
                                            scale,
                                            hideWindowTitleBar,
                                            danmakuDefault,
                                            danmakuSettings,
                                            showMiniProgress,
                                            showHlsAdTimeline,
                                            showResolution,
                                            cornerOsd,
                                            playbackTitleLogo,
                                            holdRate,
                                            autoHideCursor,
                                            autoPlayNext,
                                            autoFullScreenOnPlay,
                                            backgroundPlayback,
                                            autoPipMode,
                                            shortcuts) =>
                                        _DanmakuSessionSync(
                                        session:
                                            livePage ? null : activeSession,
                                        // §43 弹幕可选：本次构建未配置弹幕服务且用户没填自定义地址时，不加载、不挂入口
                                        enabled: danmakuNavAvailable(danmakuSettings) &&
                                            !livePage &&
                                            (danmakuOverride ?? danmakuDefault),
                                        controller: danmakuController,
                                        child: LiveDanmakuBinding(
                                          client: ref
                                              .watch(liveDanmakuClientProvider),
                                          sourceUrl: activePlaySpec != null &&
                                                  activePlaySpec
                                                      .liveDanmakuSources
                                                      .isNotEmpty
                                              ? activePlaySpec
                                                  .liveDanmakuSources.first.url
                                              : null,
                                          contextKey: (
                                            playbackConfig,
                                            currentSite?.key
                                          ),
                                          enabled:
                                              danmakuOverride ?? danmakuDefault,
                                          settings: danmakuSettings,
                                          preparing: prepareIntent != null ||
                                              liveEntryLoading,
                                          onToggle: () => ref
                                                  .read(
                                                      danmakuSessionOverrideProvider
                                                          .notifier)
                                                  .state =
                                              !(danmakuOverride ??
                                                  danmakuDefault),
                                          onSettingsChanged: (next) {
                                            final repo = ref.read(
                                                settingsRepositoryProvider);
                                            unawaited(repo.updatePlayerSettings(
                                                repo.playerSettings
                                                    .copyWith(danmaku: next
                                                        )
                                                  ));
                                          },
                                          builder: (_, liveDanmakuNav) =>
                                              DesktopVideoPlayer(
                                            introSettings: livePage ? null : ref.read(settingsRepositoryProvider),
                                            onTogglePlayback: () => togglePlaybackFromUi(ref),
                                            onHoldBaseRateChanged: (rate) =>
                                                _holdBaseRate = rate,
                                            liveDanmakuNav: liveDanmakuNav,
                                            playbackSourceName: activeSession?.site?.name,
                                            playbackTitle: !livePage && activeSession != null && activeSession.index >= 0 && activeSession.index < activeSession.episodes.length
                                                ? '${activeSession.item.name} · ${activeSession.episodes[activeSession.index].name}'
                                                : null,
                                            playbackTitleLogo: playbackTitleLogo,
                                            autoPlayNextEpisode: livePage || activeSession == null ? null : autoPlayNext,
                                            onAutoPlayNextEpisodeChanged: livePage || activeSession == null ? null : (enabled) async {
                                              final repo = ref.read(settingsRepositoryProvider);
                                              try {
                                                await repo.updatePlayerSettings(repo.playerSettings.copyWith(autoPlayNextEpisode: enabled
                                                                ));
                                              } catch (_) {
                                                if (playerContext.mounted) showAppMessage('自动连播设置未保存', type: AppMessageType.error);
                                              }
                                            },
                                            shortcuts: shortcuts,
                                            seekRecovery: isRealMpvEngine
                                                ? playerEngine
                                                : null,
                                            qualityNav: activePlaySpec ==
                                                        null ||
                                                    (!livePage &&
                                                        activePlaySpec.embyId ==
                                                            null &&
                                                        activeSession ==
                                                            null) ||
                                                    activePlaySpec
                                                            .qualities.length <
                                                        2
                                                ? null
                                                : PlayerQualityNav(
                                                    names: activePlaySpec
                                                        .qualities
                                                        .map((q) => q.name)
                                                        .toList(),
                                                    selectedIndex:
                                                        activePlaySpec
                                                            .qualityIndex,
                                                    label: livePage
                                                        ? '线路'
                                                        : activePlaySpec
                                                                    .embyId !=
                                                                null
                                                            ? '版本'
                                                            : '清晰度',
                                                    busy: refreshBusy ||
                                                        autoSwitchBusy ||
                                                        sourceChange?.kind ==
                                                            PlaybackSourceChangeKind
                                                                .quality ||
                                                        (activeSession
                                                                ?.switching ??
                                                            false),
                                                    onSelect: (index) =>
                                                        unawaited(livePage
                                                            ? ref.read(
                                                                    switchLiveLineProvider)(
                                                                index)
                                                            : ref.read(
                                                                    switchPlaybackQualityProvider)(
                                                                index)),
                                                  ),
                                            externalNav: activePlaySpec == null ||
                                                    activePlaySpec.embyId != null ||
                                                    prepareIntent != null
                                                ? null
                                                : PlayerExternalNav(
                                                    busy: sourceChange?.kind ==
                                                        PlaybackSourceChangeKind
                                                            .external,
                                                    enabled: !refreshBusy &&
                                                        !autoSwitchBusy &&
                                                        !(activeSession
                                                                ?.switching ??
                                                            false),
                                                    statusText: sourceChange
                                                                ?.kind ==
                                                            PlaybackSourceChangeKind
                                                                .external
                                                        ? sourceChange
                                                            ?.statusText
                                                        : null,
                                                    onLaunch: () => unawaited(ref
                                                            .read(
                                                                launchExternalPlaybackProvider)(
                                                        (warnings) =>
                                                            _confirmExternalPlayback(
                                                                playerContext,
                                                                ref,
                                                                warnings
                                                                )
                                                          )),
                                                  ),
                                            sourceSwitchNav: sourceSearchReady
                                                ? PlayerSourceSwitchNav(
                                                    busy: detailSiteChange != null,
                                                    enabled: !refreshBusy &&
                                                        !autoSwitchBusy &&
                                                        !(activeSession
                                                                ?.switching ??
                                                            false),
                                                    statusText: detailSiteChange == null
                                                        ? '随机打开影片详情中的一个其他站点'
                                                        : '正在加载其他站点详情…',
                                                    onSearch: () => ref.read(
                                                        playbackDetailSiteRequestProvider.notifier).state++,
                                                    onCancel: detailSiteChange?.cancel,
                                                  )
                                                : null,
                                            onConfigureDanmaku: !livePage &&
                                                    danmakuNavAvailable(
                                                        danmakuSettings)
                                                ? () => openSettingsPage(ref, section: SettingsSection.player)
                                                : null,
                                            danmakuNav:
                                                !danmakuNavAvailable(
                                                            danmakuSettings) ||
                                                        activeSession == null ||
                                                        livePage
                                                    ? null
                                                    : PlayerDanmakuNav(
                                                        state:
                                                            danmakuController,
                                                        // 播放页「搜索弹幕」入口与自动匹配共用同一个控制器
                                                        searchController:
                                                            danmakuController,
                                                        settings:
                                                            danmakuSettings,
                                                        // §43 播放页「弹幕设置」抽屉：与设置中心同一份设置，改动落盘
                                                        onSettingsChanged:
                                                            (next) {
                                                          final repo = ref.read(
                                                              settingsRepositoryProvider);
                                                          unawaited(repo
                                                              .updatePlayerSettings(repo
                                                                  .playerSettings
                                                                  .copyWith(
                                                                      danmaku:
                                                                          next
                                                                  )
                                                            ));
                                                        },
                                                        enabled:
                                                            danmakuOverride ??
                                                                danmakuDefault,
                                                        onToggle: () => ref
                                                                .read(danmakuSessionOverrideProvider
                                                                    .notifier)
                                                                .state =
                                                            !(danmakuOverride ??
                                                                danmakuDefault),
                                                      ),
                                            playerEngine: playerEngine,
                                            embeddedPlayback: isRealMpvEngine && Platform.isWindows
                                                ? playerEngine.embeddedSession
                                                : null,
                                            windowManager: windowMgr,
                                            scale: scale,
                                            hideWindowTitleBar:
                                                hideWindowTitleBar,
                                            showMiniProgress: showMiniProgress,
                                            showHlsAdTimeline: showHlsAdTimeline,
                                            showResolution: showResolution,
                                            cornerOsd: cornerOsd,
                                            holdRate: holdRate,
                                            autoHideCursor: autoHideCursor,
                                            playerInfoLabel: 'MPV 播放器',
                                            episodeNav: _buildEpisodeNav(
                                                ref,
                                                livePage ? null : activeSession,
                                                playerContext,
                                                refreshBusy: refreshBusy ||
                                                    autoSwitchBusy),
                                            episodeListNav:
                                                _buildEpisodeListNav(
                                                    ref,
                                                    livePage
                                                        ? null
                                                        : activeSession,
                                                    playerContext,
                                                    busy: refreshBusy ||
                                                        autoSwitchBusy),
                                            lineNav: _buildLineNav(ref,
                                                livePage ? null : activeSession,
                                                busy: refreshBusy ||
                                                    autoSwitchBusy),
                                            playbackModeNav:
                                                _buildPlaybackModeNav(ref),
                                            liveSourceNav: livePage
                                                ? _buildLiveSourceNav(ref)
                                                : null,
                                            onLivePrev: liveChannels.isEmpty
                                                ? null
                                                : () => unawaited(
                                                    _switchLiveChannel(
                                                        ref, -1
                                                        )),
                                            onLiveNext: liveChannels.isEmpty
                                                ? null
                                                : () => unawaited(
                                                    _switchLiveChannel(ref, 1
                                                        )),
                                            liveChannels: liveChannels,
                                            liveCurrentIndex:
                                                livePlayingIndex < 0
                                                    ? 0
                                                    : livePlayingIndex,
                                            liveFavoriteKeys: liveFavoriteKeys,
                                            onLiveSelect: liveChannels.isEmpty
                                                ? null
                                                : (index) {
                                                    if (!_isLiveCatalogPlaybackActive(
                                                            ref) ||
                                                        !identical(
                                                            liveRuntime,
                                                            ref.read(
                                                                liveRuntimeProvider
                                                              ))) {
                                                      return;
                                                    }
                                                    unawaited(_startLiveChannel(
                                                        ref,
                                                        liveChannels,
                                                        index
                                                          ));
                                                  },
                                            onLiveManage: () => _openLiveWorkspace(ref),
                                            refreshNav: PlayerRefreshNav(
                                              busy: refreshBusy ||
                                                  autoSwitchBusy ||
                                                  (activeSession?.switching ??
                                                      false),
                                              onRefresh: () =>
                                                  _handleRefreshPlayback(
                                                      playerContext, ref),
                                            ),
                                            skipNav: _buildSkipNav(
                                                ref,
                                                livePage ? null : activeSession,
                                                playerContext,
                                                playSkipPreferences),
                                            // §16 起播准备态：解析期间页内骨架 / 失败可重试
                                            preparing: prepareIntent,
                                            onRetryPrepare: prepareIntent
                                                        ?.isFailed ==
                                                    true
                                                ? () => unawaited(
                                                    retryPlayPreparation(ref
                                                        ))
                                                : null,
                                            onCancelPrepare: prepareIntent ==
                                                    null
                                                ? null
                                                : () =>
                                                    _cancelPreparationFromPlayer(ref),
                                            onVolumeCommitted: (value) =>
                                                _commitPlaybackVolume(
                                                    ref, value),
                                            onRateCommitted: (value) =>
                                                _commitPlaybackRate(
                                                    ref, value),
                                            autoFullScreenOnPlay:
                                                autoFullScreenOnPlay,
                                            backgroundPlayback:
                                                backgroundPlayback,
                                            autoPipMode: autoPipMode,
                                            playerForegroundActive:
                                                !showSettings,
                                            onMutedPlaybackDetected: () =>
                                                _showMutedHintForSpec(ref),
                                            replayNav: PlayerReplayNav(
                                              busy: refreshBusy ||
                                                  autoSwitchBusy ||
                                                  (activeSession?.switching ??
                                                      false),
                                              onReplay: () => unawaited(
                                                  _handleReplayRequested(
                                                      playerContext,
                                                      ref,
                                                      playerEngine
                                                    )),
                                            ),
                                            videoTracksNav: trackNavs?.video,
                                            audioTracksNav: trackNavs?.audio,
                                            subtitleTracksNav:
                                                trackNavs?.subtitle,
                                            onScaleChanged: (value) =>
                                                _handleScaleChanged(ref, value),
                                            resetNav: PlayerResetNav(
                                              enabled: !refreshBusy &&
                                                  !autoSwitchBusy &&
                                                  !(activeSession?.switching ??
                                                      false),
                                              onReset: () =>
                                                  _handleResetPlayerData(
                                                      ref, playerEngine),
                                            ),
                                            onBack: () => unawaited(_returnFromPlayer(
                                                ref, () => _stopPlayerForNavigation(ref
                                                        )
                                                  )),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (liveEntryLoading)
                                const _LiveEntryLoadingOverlay(),
                            ],
                          ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// ⑤ 修复：直播入口「先进入播放页再加载」的过渡态。
///
/// 居中的加载指示 + 文案（skill `Loading States`：异步等待必须有可见反馈，
/// 不能冻结 UI）；`IgnorePointer` 保证底层控制条（返回 / 播放）仍可点，
/// Esc 也可直接退出。
class _LiveEntryLoadingOverlay extends StatelessWidget {
  const _LiveEntryLoadingOverlay();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return IgnorePointer(
      child: Center(
        child: Semantics(
          liveRegion: true,
          container: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 34,
                height: 34,
                child: CircularProgressIndicator(
                    strokeWidth: 3.5, color: palette.accentInk),
              ),
              const SizedBox(height: AppSpacing.md),
              Text('正在加载直播频道…',
                  style: TextStyle(
                      color: palette.playerText, fontSize: AppType.body
                )),
            ],
          ),
        ),
      ),
    );
  }
}

/// SET-12 换线「进行中」提示的展示时长（压短，避免把结果提示压在换台之后）。
const Duration _lineSwitchProgressDuration = Duration(milliseconds: 1200);

/// 换线提示类型：进度 = info、失败 = error、缺集 = warning、其余（已切换）= success。
AppMessageType _lineSwitchNoticeType(String message) {
  if (message.contains('正在尝试') || message.contains('正在切换')) {
    return AppMessageType.info;
  }
  if (message.contains('失败')) return AppMessageType.error;
  if (message.contains('请换一条') || message.contains('当前播放未中断')) {
    return AppMessageType.warning;
  }
  return AppMessageType.success;
}

/// 监听自动换线提示并显示顶部浮层消息（SET-12）。
class _LineSwitchNoticeHost extends ConsumerStatefulWidget {
  final Widget child;

  const _LineSwitchNoticeHost({required this.child});

  @override
  ConsumerState<_LineSwitchNoticeHost> createState() =>
      _LineSwitchNoticeHostState();
}

class _LineSwitchNoticeHostState extends ConsumerState<_LineSwitchNoticeHost> {
  String? _last;

  void _schedule(String message) {
    if (message == _last) return;
    _last = message;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 消息改为堆叠展示后，「换线提示会吞掉续播提示」的旧坑（评审 N7）已
      // 消失；「进行中」提示仍压到 1.2 秒，避免把结果提示压到用户已经换台
      // 之后才出现。
      final isProgress = message.contains('正在尝试') || message.contains('正在切换');
      showAppMessage(
        message,
        type: _lineSwitchNoticeType(message),
        duration: isProgress ? _lineSwitchProgressDuration : null,
      );
      ref.read(lineSwitchNoticeProvider.notifier).state = null;
      // 复位去重键：同一文案在后续会话/再次换线时仍需提示，只抑制同一帧内的重复。
      _last = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(lineSwitchNoticeProvider);
    if (current != null) _schedule(current);
    ref.listen<String?>(lineSwitchNoticeProvider, (previous, next) {
      if (next != null) _schedule(next);
    });
    return widget.child;
  }
}

/// 桌面主区域外壳：在「主视图 ⇄ 播放器 ⇄ 设置中心」之间切换。
///
/// 契约：播放或打开设置期间主视图必须保持挂载（仅隐藏，不销毁），
/// 返回时恢复此前的分类选择 / 搜索结果 / 列表数据，而不是重新加载回首页默认状态；
/// 设置中心覆盖在播放器之上时，播放器同样保持挂载。
/// 主视图壁纸背景（SET-08）。
///
/// 只包住主视图：播放器 / 设置页在 [DesktopShell] 的更高层，不受影响。未设置壁纸时
/// 与旧版视觉一致（只铺一层深色底，不额外压暗）；设置后固定叠一层 55% 黑遮罩，
/// 保证任何图片下左侧导航 / 分类栏 / 标题文字都有对比度。
class WallpaperBackdrop extends ConsumerStatefulWidget {
  final WallpaperStore store;
  final Widget child;

  const WallpaperBackdrop(
      {super.key, required this.store, required this.child});

  @override
  ConsumerState<WallpaperBackdrop> createState() => _WallpaperBackdropState();
}

class _WallpaperBackdropState extends ConsumerState<WallpaperBackdrop> {
  String? _fileName;
  Future<String?>? _resolved;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final preferences = ref.watch(appearancePreferencesProvider).valueOrNull ??
        AppearancePreferences.none;
    if (preferences.wallpaperFileName != _fileName) {
      _fileName = preferences.wallpaperFileName;
      _resolved = widget.store.resolvePath(_fileName);
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        if (context.isGlass)
          DecoratedBox(decoration: GlassTokens.backdrop(context))
        else
          ColoredBox(color: palette.background),
        FutureBuilder<String?>(
          future: _resolved,
          builder: (context, snapshot) {
            final path = snapshot.data;
            if (path == null) return const SizedBox.shrink();
            final physicalWidth = MediaQuery.sizeOf(context).width *
                MediaQuery.devicePixelRatioOf(context);
            // Use a bounded decode tier; the image layout still follows the window.
            final cacheWidth = physicalWidth <= 0
                ? null
                : ((physicalWidth / 512).ceil() * 512).clamp(512, 2560);
            final image = Image.file(
              File(path),
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              cacheWidth: cacheWidth,
              gaplessPlayback: true,
              excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            );
            if (context.isGlass && MediaQuery.highContrastOf(context)) {
              return const SizedBox.shrink();
            }
            return Stack(
              fit: StackFit.expand,
              children: [
                if (context.isGlass) GlassWallpaper(image: image) else image,
                ColoredBox(
                  color: context.isGlass
                      ? palette.bg.withValues(alpha: .76)
                      : palette.scrim,
                ),
              ],
            );
          },
        ),
        widget.child,
      ],
    );
  }
}

class DesktopShell extends StatelessWidget {
  final bool showPlayer;
  final Widget mainView;
  final Widget? playerView;
  final bool showSettings;
  final Widget? settingsView;

  const DesktopShell({
    super.key,
    required this.showPlayer,
    required this.mainView,
    this.playerView,
    this.showSettings = false,
    this.settingsView,
  });

  Widget _layer({required bool visible, required Widget child}) => Offstage(
    offstage: !visible,
    child: ExcludeFocus(
      excluding: !visible,
      child: TickerMode(
        enabled: visible,
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          child: Overlay.wrap(child: child),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final settingsVisible = showSettings && settingsView != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        // 隐藏层与其浮层必须共享语义生命周期，同时禁止隐藏层持有键盘焦点；
        // 独立语义边界与显式子节点可防止跨层及 OverlayPortal 向上合并后在关闭时破坏语义树。
        _layer(visible: !showPlayer && !settingsVisible, child: mainView),
        if (showPlayer && playerView != null)
          _layer(visible: !settingsVisible, child: playerView!),
        if (settingsView != null)
          _layer(
            visible: settingsVisible,
            child: _SettingsEntrance(
              visible: settingsVisible,
              child: settingsView!,
            ),
          ),
      ],
    );
  }
}

/// 轻量合成层进场过渡：仅在设置页从隐藏切入可见时播放一次短淡入与微幅上浮。
class _SettingsEntrance extends StatefulWidget {
  const _SettingsEntrance({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  State<_SettingsEntrance> createState() => _SettingsEntranceState();
}

class _SettingsEntranceState extends State<_SettingsEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.visible ? 1.0 : 0.0,
  );
  late final Animation<double> _opacity = CurvedAnimation(
    parent: _controller,
    curve: AppMotion.ease,
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, 0.012),
    end: Offset.zero,
  ).animate(_opacity);

  @override
  void didUpdateWidget(covariant _SettingsEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) {
      final duration = AppMotion.durationOf(context, AppMotion.fast);
      if (duration == Duration.zero) {
        _controller.value = 1.0;
      } else {
        _controller
          ..duration = duration
          ..forward(from: 0.0);
      }
    } else if (!widget.visible && oldWidget.visible) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _opacity,
        child: SlideTransition(position: _slide, child: widget.child),
      );
}

/// 桌面主体视图（左侧垂直导航面板 + 顶部搜索栏 + 站源动态分类滚动条 + 影视海报瀑布流）
class DesktopMainView extends ConsumerStatefulWidget {
  const DesktopMainView({super.key});

  @override
  ConsumerState<DesktopMainView> createState() => _DesktopMainViewState();
}

class _DesktopMainViewState extends ConsumerState<DesktopMainView> {
  final TextEditingController _searchController = TextEditingController();

  /// 搜索框焦点（聚焦时外框高亮；B3）
  final FocusNode _searchFocusNode = FocusNode();
  bool _libraryOpen = false;
  EmbyCatalog? _embyCatalog;
  ({EmbyVideo card, String owner, String selected, EmbyCatalogDetail? detail})? _embyOrigin;
  String? _embyAccountKey;
  final _searchEmbyVideos = <String, EmbyVideo>{};
  EmbyCatalog? _savedEmbyCatalog;
  bool _preferEmbyCatalog = false;
  bool? _embyContinueCollapsedOverride;
  bool _embyFiltersExpanded = false;
  final _embyViewStates = <String, VodDetailViewState>{};
  int _embyDetailGeneration = 0;

  WatchArtwork _watchArtwork(WidgetRef viewRef, EmbyActivitySnapshot activity) {
    final prefs = viewRef.watch(appearancePreferencesProvider.select(
        (value) => value.valueOrNull?.tmdb)) ??
        viewRef.read(settingsRepositoryProvider).appearancePreferences.tmdb;
    return WatchArtwork(
      store: viewRef.watch(watchSnapshotStoreProvider),
      configIdentity: viewRef.read(configRepositoryProvider).currentConfigIdentity,
      activity: activity,
      emby: viewRef.read(embyRepositoryProvider),
      backdropScope: prefs,
      loadBackdrop: (item) async {
        final url = await _homepageStill(item, item.siteKey == builtinDoubanSite.key, prefs);
        if (url == null || url.isEmpty) return null;
        return ResizeImage(tmdbArtworkImage(url), width: 512);
      },
    );
  }

  Future<void> _removeEmbyHistory(HistoryRecord record) async {
    final repo = ref.read(embyRepositoryProvider);
    final activity = ref.read(_embyActivityProvider);
    final item = activity.videos[record.vodId];
    if (!record.isEmby || item == null || record.siteKey != 'emby:${repo.current?.key}' ||
        repo.current?.key != activity.ownerKey || !activity.history.any((r) =>
            r.id == record.id && r.timestamp == record.timestamp && r.positionMs == record.positionMs)) {
      throw const EmbyException('历史已更新，请重新选择。');
    }
    await repo.removeHistory(item);
  }

  Future<void> _removeEmbyFavorite(VodItem item) async {
    final repo = ref.read(embyRepositoryProvider);
    if (item.sourceType != VodSourceType.emby || item.siteKey != 'emby:${repo.current?.key}') {
      throw const EmbyException('Emby 账号已切换，请刷新后重试。');
    }
    final video = ref.read(_embyActivityProvider).videos[item.id];
    if (video == null) throw const EmbyException('该条目已更新，请刷新后重试。');
    await repo.setUserFlag(video, isFavorite: true, enabled: false);
  }

  void _openEmby() {
    _leaveCatalogDetail();
    _leaveLiveWorkspace();
    _contentGeneration++;
    _cancelSearchStream();
    _cancelCategoryRequest();
    _searchReturnState = null;
    _searchController.clear();
    _searchFocusNode.unfocus();
    final previous = _embyCatalog ?? _savedEmbyCatalog;
    final catalog = previous ?? EmbyCatalog(ref.read(embyRepositoryProvider));
    _preferEmbyCatalog = true;
    _savedEmbyCatalog = null;
    if (_embyCatalog == null) catalog.addListener(_onEmbyCatalogChanged);
    setState(() {
      _libraryOpen = _siteHomeOpen = _homeCollectionOpen = _isSearching = false;
      _folderRoot = null;
      _embyCatalog = catalog;
      _embyAccountKey = catalog.repo.current?.key;
      _embyOrigin = null;
    });
    ref.read(_embyCatalogActiveProvider.notifier).state = true;
    if (previous == null) unawaited(catalog.refresh());
  }

  void _onEmbyCatalogChanged() {
    final catalog = _embyCatalog;
    if (!mounted || catalog == null) return;
    if (_embyAccountKey != catalog.repo.current?.key || !catalog.connected) {
      _embyAccountKey = catalog.repo.current?.key;
      _embyOrigin = null;
      if (!_isSearching) _searchController.clear();
      _leaveCatalogDetail();
    }
    setState(() {});
    if (_isSearching || !catalog.hasMore) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || catalog != _embyCatalog || !_gridScrollController.hasClients) return;
      if (_gridScrollController.position.extentAfter < 320) unawaited(catalog.more());
    });
  }

  void _leaveEmbyCatalog() {
    if (_embyCatalog == null) return;
    _embyCatalog!.removeListener(_onEmbyCatalogChanged);
    _savedEmbyCatalog = _embyCatalog;
    _embyCatalog = null;
    _embyAccountKey = null;
    _embyOrigin = null;
    _searchController.clear();
    _loadedSiteIdentity = null;
    ref.read(_embyCatalogActiveProvider.notifier).state = false;
  }

  void _backInEmby() {
    final catalog = _embyCatalog;
    if (catalog == null) return;
    unawaited(catalog.back());
    _searchController.text = catalog.query ?? '';
  }
  void _connectEmby() {
    if (ref.read(embyRepositoryProvider).current?.loggedIn == true) {
      _openEmby();
    } else {
      openSettingsPage(ref, section: SettingsSection.emby);
    }
  }
  bool _liveNavigationActive = false;
  bool _pastHero = false;
  bool _pastHeroUpdateScheduled = false;
  bool? _pendingPastHero;
  bool _detailArtwork = true;
  final _detailArtworkSample = ValueNotifier<ArtworkTitleBarSample?>(null);
  ArtworkTitleBarSample? _homeArtworkSample;
  double _homeArtworkScrollOffset = 0;
  late final _homeArtworkSampler = ArtworkTitleBarSampler((sample) {
    if (mounted && _homeArtworkSample != sample) setState(() => _homeArtworkSample = sample);
  });
  bool _catalogList = false;
  bool _siteHomeOpen = true;
  bool _homeCollectionOpen = false;
  SiteHomeFeed _siteHomeFeed = const SiteHomeFeed();
  VodPageResult? _homepageCatalog;
  final _homeScroll = ScrollController();
  late final _resumePosters = HomeResumePosters(ref.read(siteApiProvider));
  String? _homeFeedIdentity;
  bool _homeFeedReady = false;
  String? _homeFeedError;
  SearchCancelToken? _homeFeedRequest;
  final Map<String, SearchCancelToken> _homeRowRequests = {};
  StreamSubscription<void>? _homePreferenceSubscription;

  Site get _homepageSite {
    final repo = ref.read(configRepositoryProvider);
    return repo.defaultHomeSite ??
        repo.fallbackHomeSite ??
        repo.availableHomeSites.firstOrNull ??
        builtinDoubanSite;
  }

  String get _homepageIdentity {
    final repo = ref.read(configRepositoryProvider);
    return '${repo.currentConfigIdentity}:${HomeSitePreference.requestIdentity(_homepageSite)}';
  }

  bool get _home => _siteHomeOpen && !_isSearching && _folderRoot == null;
  bool get _classicAppearance =>
      ref.read(settingsRepositoryProvider).activeAppearanceProfile == AppearanceProfile.classic;
  bool get _homeUnderlay => _home && _destination == CurtainDestination.home;
  CurtainDestination get _destination => _liveNavigationActive ? CurtainDestination.live
      : _libraryOpen ? CurtainDestination.library
      : _home || (_homeCollectionOpen && !_isSearching)
          ? CurtainDestination.home : CurtainDestination.catalog;

  Widget? _embySourceControl(VodConfig config) {
    final repo = ref.watch(embyRepositoryProvider);
    if (_embyCatalog == null && repo.accounts.isEmpty) return null;
    return embySourceMenu(
      repo: repo, catalog: _embyCatalog, onOpen: _connectEmby,
      onManage: () => openSettingsPage(ref, section: SettingsSection.emby),
      onBack: _backInEmby, onRefresh: _reloadCurrentView,
      onSites: config.sites.isEmpty ? null : _returnToSiteCatalog,
    );
  }

  void _returnToSiteCatalog() {
    _preferEmbyCatalog = false;
    _leaveCatalogDetail();
    _leaveEmbyCatalog();
    unawaited(loadSiteData());
  }

  Future<void> _openEmbyCard(VodItem item, {bool fromFavorites = false}) async {
    final repo = ref.read(embyRepositoryProvider);
    if (repo.current?.loggedIn != true || item.siteKey != 'emby:${repo.current?.key}') return;
    final catalog = _embyCatalog;
    final video = (fromFavorites ? null : _isSearching ? _searchEmbyVideos[item.id] : catalog?.videoFor(item)) ??
        ref.read(_embyActivityProvider).videos[item.id];
    if (video == null) return;
    if (item.isFolder) {
      _searchController.clear();
      if (catalog == null || _isSearching || _libraryOpen) _openEmby();
      await _embyCatalog?.enter(item, folder: video);
    } else {
      if (fromFavorites) return _openEmbyActivity(video);
      await _showEmbyDetail(video);
    }
  }

  Future<void> _openEmbyActivity(EmbyVideo item) async {
    final repo = ref.read(embyRepositoryProvider);
    final owner = repo.current;
    final generation = ++_embyDetailGeneration;
    try {
      final root = await repo.activityRoot(item);
      if (!mounted || repo.current != owner || generation != _embyDetailGeneration) return;
      await _showEmbyDetail(root, selectedId: item.type == 'Episode' && item.hasProgress ? item.id : null);
    } catch (error) {
      if (mounted && repo.current == owner && generation == _embyDetailGeneration) {
        showAppMessage(embyMessage(error), type: AppMessageType.error);
      }
    }
  }

  Future<void> _showEmbyDetail(EmbyVideo card, {String? selectedId, EmbyCatalogDetail? cachedDetail}) async {
    final generation = ++_embyDetailGeneration;
    final owner = ref.read(embyRepositoryProvider).current;
    final trail = <EmbyVideo>[card];
    while (mounted && generation == _embyDetailGeneration && trail.isNotEmpty &&
        ref.read(embyRepositoryProvider).current == owner) {
      EmbyVideo? next;
      var playing = false;
      await _presentEmbyItem(trail.last, selectedId: trail.length == 1 ? selectedId : null,
          cachedDetail: trail.length == 1 ? cachedDetail : null,
          onPlay: () => playing = true, onSimilar: (item) {
        if (!mounted || next != null || generation != _embyDetailGeneration) return;
        next = item;
        Navigator.of(context, rootNavigator: true).pop();
      });
      if (playing) return;
      if (next == null) {
        trail.removeLast();
      } else {
        trail.add(next!);
      }
    }
  }

  Future<void> _presentEmbyItem(EmbyVideo card, {String? selectedId, EmbyCatalogDetail? cachedDetail,
      required VoidCallback onPlay, required ValueChanged<EmbyVideo> onSimilar}) async {
    final repo = ref.read(embyRepositoryProvider);
    final owner = repo.current;
    bool current() => mounted && repo.current == owner;
    if (!current() || owner == null || !owner.loggedIn) return;
    final generation = _embyDetailGeneration;
    try {
      final fallback = cachedDetail != null && !cachedDetail.video.offline ? cachedDetail : null;
      final cached = repo.details.read(card.id) ?? fallback;
      if (cached != null && identical(cached, fallback) && cached.complete) {
        repo.details.put(card.id, cached);
      }
      final data = cached ?? (await loadWithDialog<EmbyCatalogDetail>(context: context,
          label: '正在打开《${card.title}》…', useLoadingGif: true,
          load: () => loadEmbyDetail(repo, card))).value;
      if (!mounted || !current() || generation != _embyDetailGeneration || data == null) return;
      if (data.video.offline) {
        showAppMessage('Emby 离线，请检查服务器连接后重试。', type: AppMessageType.warning);
        return;
      }
      Future<void> play(EmbyVideo target, bool restart) async {
        if (!current()) return;
        onPlay();
        try {
          final result = await loadWithDialog<EmbyVideo>(context: context,
              label: '正在读取播放版本…', load: () => repo.detail(target.id));
          if (!mounted || !current()) return;
          final video = result.value;
          if (result.cancelled || video == null || video.offline) {
            if (video?.offline == true) showAppMessage('Emby 服务器已离线。', type: AppMessageType.warning);
            unawaited(_showEmbyDetail(card, selectedId: target.id));
            return;
          }
          EmbySource? source = video.sources.singleOrNull;
          if (video.sources.length > 1) {
            final remembered = ref.read(_embySelectedVersionsProvider)[video.id];
            source =
                video.sources.where((s) => s.id == remembered).firstOrNull ??
                video.sources.first;
          }
          if (source != null && video.sources.length > 1) {
            _rememberEmbyVersion(ref.read, video.id, source.id);
          }
          _playbackOriginDetail = null;
          _playbackOriginSite = null;
          _playbackOriginTmdbScope = null;
          _embyOrigin = (card: card, owner: owner.key, selected: video.id, detail: data);
          await _playEmby(ref, video, source, restart, data.playbackQueue(target));
          if (current() && ref.read(activePlaySpecProvider) == null &&
              ref.read(playbackIntentProvider) == null) {
            _embyOrigin = null;
          }
        } catch (error) {
          if (current()) showAppMessage(embyMessage(error), type: AppMessageType.error);
        }
      }
      final view = _embyViewStates.remove(card.id) ?? VodDetailViewState();
      _embyViewStates[card.id] = view;
      if (_embyViewStates.length > 32) _embyViewStates.remove(_embyViewStates.keys.first);
      final binding = EmbyDetailBinding(data, repo, play, selectedId: selectedId, state: view,
          selectedVersions: ref.read(_embySelectedVersionsProvider),
          onSimilar: (i) { if (current()) onSimilar(data.similar[i]); });
      await _showDetailDialogWithCurrentEpisode(data.vod, null, binding.presentation.currentEpisode, emby: binding);
    } catch (error) {
      if (current()) showAppMessage(embyMessage(error), type: AppMessageType.error);
    }
  }

  void _navigate(CurtainDestination target) {
    _embyDetailGeneration++;
    if (_isSearching) _exitSearchToCatalog();
    if (target != CurtainDestination.catalog) _leaveEmbyCatalog();
    _leaveCatalogDetail();
    if (target != CurtainDestination.live) _leaveLiveWorkspace();
    switch (target) {
      case CurtainDestination.home:
        // The active site is independent of the top-level destination.
        _returnHome();
      case CurtainDestination.catalog:
        if (_embyCatalog != null) return;
        if ((_preferEmbyCatalog || ref.read(vodConfigProvider).sites.isEmpty) &&
            ref.read(embyRepositoryProvider).current?.loggedIn == true) {
          _openEmby();
          return;
        }
        final reload = _home || _homeCollectionOpen || _isSearching || _loadedSiteIdentity == null;
        setState(() {
          _libraryOpen = false;
          _siteHomeOpen = false;
          _homeCollectionOpen = false;
        });
        if (reload) _clearSearchToHome();
      case CurtainDestination.library:
        setState(() => _libraryOpen = true);
      case CurtainDestination.live:
        _showLiveWorkspace();
    }
  }

  void _openClassicLibrary({required bool favorites}) {
    unawaited(showAppDialog<void>(
      context: context,
      builder: (_) => Consumer(
        builder: (_, modalRef, _) => _buildLibrary(modalRef, classicModalFavorites: favorites),
      ),
    ));
  }

  Widget _buildLibrary(WidgetRef viewRef, {bool? classicModalFavorites}) {
    final activity = viewRef.watch(_embyActivityProvider);
    final history = activity.withHistory(viewRef.watch(historyProvider));
    final config = viewRef.watch(vodConfigProvider);
    final identity = viewRef.read(configRepositoryProvider).currentConfigIdentity;
    return CurtainLibraryPage(
        repository: viewRef.watch(configRepositoryProvider),
        settings: viewRef.watch(settingsRepositoryProvider),
        history: history,
        favorites: [...viewRef.watch(favoritesProvider), ...activity.favorites],
        artwork: _watchArtwork(viewRef, activity),
        favoriteImageFor: (item) {
          if (item.sourceType != VodSourceType.emby ||
              item.siteKey != 'emby:${activity.ownerKey}') {
            return null;
          }
          final emby = viewRef.read(embyRepositoryProvider);
          if (emby.current?.key != activity.ownerKey || emby.current?.loggedIn != true) return null;
          return embyArtwork(emby, activity.videos[item.id]?.rootCard, allowUntaggedPoster: true);
        },
        onRemoveEmbyFavorite: _removeEmbyFavorite,
        onRemoveEmbyHistory: _removeEmbyHistory,
        liveFavorites: viewRef.watch(liveFavoritesProvider),
        embyEntry: _EmbyEntry(compact: classicModalFavorites != null, onOpen: () {
          if (classicModalFavorites != null) Navigator.pop(viewRef.context);
          _connectEmby();
        }),
        classicModalFavorites: classicModalFavorites,
        onResume: _resumeHistoryRecord,
        needsHistorySearch: (record) => needsHistorySearch(record, identity, config),
        onOpenFavorite: (item) => _onItemClicked(item, fromFavorites: true),
        onPlayLive: _playLiveFavorite,
      );
  }
  final ScrollController _categoryScrollController = ScrollController();

  /// 海报网格的滚动控制器：豆瓣首页据此判断「内容有没有撑满一屏」（§19）
  final ScrollController _gridScrollController = ScrollController();
  final _searchScrollController = ScrollController();
  _CatalogReturnState? _searchReturnState;
  final _detailSiteChoices = <(String?, String), _DetailSiteCandidates>{};
  Widget? _retainedDestination;

  List<VodItem> _items = [];
  List<VodCategory> _categories = [];
  VodCategory? _selectedCategory;
  bool _isLoading = false;
  bool _siteSwitchLoading = false;
  String? _errorMessage;
  bool _isSearching = false;
  ({Site site, VodItem item, Map<String, String> extend})? _folderRoot;
  final _folderBrowserKey = GlobalKey<CatalogFolderBrowserState>();
  double _folderReturnOffset = 0;

  /// 搜索态下按站点筛选的分组键；null 表示「全部」
  String? _searchSiteGroupKey;

  /// 搜索相关提示（如当前站源不支持搜索）；为空时按加载 / 搜索状态显示默认文案
  String? _searchNotice;

  /// 聚合搜索进行中：结果边到边显示，结束前不显示「未找到」
  bool _searchPending = false;
  bool _searchLoadingMore = false;
  bool _searchStopped = false;
  // 按分组键保存下一次请求；失败保留原页码，末页移除。Emby 自行取完所有页。
  final _searchNextPages = <String, ({Site site, int page, int received})>{};
  bool _searchIsAggregate = true;
  bool _searchForceAggregate = false;
  StreamSubscription<SearchBatch>? _searchSub;

  /// 本次聚合搜索的取消令牌：点叉 / 换站 / 发起新搜索 / 销毁时取消，
  /// 把「取消」一直传到站源请求，真正停掉在途 HTTP（§18）。
  SearchCancelToken? _searchCancelToken;
  List<SearchSiteGroup>? _searchHitGroups;
  final _searchFirstHits = <String, int>{};
  int _searchCompleted = 0;
  int _searchTotal = 0;
  int _searchFailed = 0;
  String? _firstSearchFailure;
  String _submittedSearch = '';
  final _searchResponded = <String, SearchSiteGroup>{};
  final _failedSearchSites = <String, ({Site site, Object error})>{};
  Site? _embySearchTarget;

  String? _loadedSiteIdentity;
  int _contentGeneration = 0;
  Timer? _prewarmTimer;

  /// 本地 companion 代理播放中断后的有界自恢复（见 `_recoverCompanionProxyPlayback`）。
  CompanionProxyRecovery? _proxyRecovery;

  /// 豆瓣首页每页条数（24 ≈ 宽窗口 3 行，滚动时再续）
  static const int _doubanPageSize = 24;

  /// 「评分盲开」每次抓取的豆瓣条数（两页 ≈ 80 部，够随机也够快）
  static const int _ratingPickPageSize = 40;

  /// 「评分盲开」拉候选的总时限：超过就用手上已有的候选，别让用户干等。
  static const Duration _ratingPickBudget = Duration(seconds: 12);

  /// 「评分盲开」的去重窗口与随机源：跨多次点击记住「最近挑过哪几部」。
  final RatingPicker _ratingPicker = RatingPicker();

  /// 豆瓣首页分页游标（§19 无限滚动）
  int _doubanNextStart = 0;
  bool _doubanHasMore = false;
  bool _doubanLoadingMore = false;

  /// 当前正在翻页的豆瓣集合 id：换分类后旧页结果按它丢弃
  String? _doubanCollection;

  /// 普通站源分类页的翻页状态（§30）。豆瓣首页那条无限滚动线不覆盖普通站源，
  /// 分类标签永远停在 `pg=1` 一页（上游 CMS 默认 20 条），这就是「每标签只显示 20 部」的根因。
  /// 这里独立一套游标，不与豆瓣链路共用状态；靠接口分页信号与去重零新增收敛，不设人工页数上限。
  int _categoryPage = 1;
  bool _categoryHasMore = false;
  bool _categoryLoadingMore = false;

  /// 当前翻页绑定的「站源 + 分类」；换分类 / 换站源后在途的旧页结果按它丢弃。
  String? _categoryPageKey;

  /// 已展示条目的去重键。站源常见「忽略 pg、每页返回同一批」的假分页，
  /// 靠它识别「这一页零新增 = 到底」，否则会无限空转。
  final Set<String> _categorySeenKeys = <String>{};

  /// 当前站源首页声明的分类筛选（分类 id → 筛选组，待办第 20 条）。
  /// 只在拉首页时更新；切分类直接按分类 id 查表，换站 / 豆瓣 / 无站时清空。
  Map<String, List<VodFilter>> _siteFilters = const {};

  /// 用户的筛选选择，键 = 站源身份 + 分类 id。只记在内存：切分类再切回保留，
  /// 换配置或重启清空（不落盘：站源改了选项后旧值会变成看不见的隐性过滤）。
  final Map<String, Map<String, String>> _filterSelections = {};

  /// [_filterSelections] 所属的配置身份；配置一换就整表清空。
  String? _filterSelectionConfig;

  /// 页面上手动展开 / 收起筛选条的结果，本次运行内全局记住；null 表示没动过，
  /// 跟随设置「分类页筛选条默认展开」。设置变更后立即应用新的默认值。
  bool? _filterBarExpandedOverride;

  /// 分类请求（首屏 / 翻页）的取消令牌：改筛选、切分类、换站、搜索、销毁时取消，
  /// 真正中止在途请求。结果是否采纳仍由 generation + 翻页键判定，令牌只负责释放资源。
  SearchCancelToken? _categoryCancelToken;


  bool _startupLiveEntryPending = false;
  int _liveWorkspaceGeneration = 0;
  int _liveFavoriteGeneration = 0;

  /// 从「详情/选集弹窗」起播时记住来源：退出播放器后要回到这个弹窗，而不是首页。
  VodDetail? _playbackOriginDetail;
  Site? _playbackOriginSite;
  TmdbRouteScope? _playbackOriginTmdbScope;

  /// §15：最近一次播放会话的只读副本。
  ///
  /// 播放会话在 `onBack` 里会被清空（作废在途切换），而恢复详情弹窗要等下一帧、
  /// 用户也可能从首页重新打开同一部片——两条路径都要知道「上次播到第几集」。
  /// 副本只供详情弹窗判定当前集，不参与播放器逻辑。
  PlaybackSession? _lastPlayedSession;
  String? _lastPlayedConfig;

  PlaybackSession? _detailSession(PlaybackSession? active) {
    if (_lastPlayedConfig != ref.read(configRepositoryProvider).currentConfigIdentity) {
      return null;
    }
    return active ?? _lastPlayedSession;
  }
  bool _restoringDetailDialog = false;
  WidgetBuilder? _cinematicPage;
  LocalHistoryEntry? _detailHistory;
  TmdbCardPreview? _cardPreview;

  String? _currentSiteIdentity() {
    final repository = ref.read(configRepositoryProvider);
    final site = repository.selectedSite;
    return site == null
        ? null
        : '${repository.currentConfigIdentity}:${HomeSitePreference.requestIdentity(site)}';
  }

  bool _acceptContent(int generation, String? identity) =>
      mounted &&
      generation == _contentGeneration &&
      identity == _currentSiteIdentity();

  /// 取消在途的增量搜索：停止接收后续批次，并**取消站源请求**（否则用户点叉
  /// 之后几十个站源仍会在后台跑完，纯属浪费——§18）。
  void _cancelSearchStream() {
    if (!_isSearching) _searchEmbyVideos.clear();
    _searchSub?.cancel();
    _searchSub = null;
    _searchCancelToken?.cancel();
    _searchCancelToken = null;
    _searchPending = false;
    _searchLoadingMore = false;
  }

  void _clearSearchToHome({bool switchingSite = false, bool keepDetail = false}) {
    if (!keepDetail || _cinematicPage == null) {
      _cardPreview?.cancel();
      _leaveCatalogDetail();
    }
    _searchController.clear();
    if (_siteHomeOpen && !_libraryOpen && !_liveNavigationActive) {
      if (_isSearching) {
        _contentGeneration++;
        _cancelSearchStream();
        _loadedSiteIdentity = null;
      }
      setState(() {
        _isSearching = false;
        _folderRoot = null;
        _searchNotice = null;
      });
      unawaited(_loadHomepage());
    } else {
      unawaited(loadSiteData(switchingSite: switchingSite));
    }
  }

  void _clearSearchInput() {
    if (_isSearching) {
      _exitSearchToCatalog(keepDetail: true);
    } else {
      _searchController.clear();
    }
  }

  void _exitSearchToCatalog({bool keepDetail = false}) {
    _searchFocusNode.unfocus();
    final origin = _searchReturnState;
    _searchReturnState = null;
    if (origin != null && origin.matches(this)) {
      if (!keepDetail) _leaveCatalogDetail();
      _contentGeneration++;
      _cancelSearchStream();
      _searchController.clear();
      setState(() {
        origin.restore(this);
        _isSearching = false;
        _searchSiteGroupKey = null;
        _searchNotice = null;
      });
      if (_embyCatalog == null && origin.loading && origin.items.isEmpty && !origin.siteHome) {
        unawaited(loadSiteData(category: origin.category, preserveCategories: true));
      }
      return;
    }
    setState(() {
      _siteHomeOpen = false;
      _homeCollectionOpen = false;
      _libraryOpen = false;
    });
    _clearSearchToHome(keepDetail: keepDetail);
  }

  void _returnHome({bool defaultSite = false}) {
    _leaveEmbyCatalog();
    _leaveLiveWorkspace();
    final repository = ref.read(configRepositoryProvider);
    final home = _homepageSite;
    setState(() {
      _siteHomeOpen = true;
      _homeCollectionOpen = false;
      _libraryOpen = false;
      _folderRoot = null;
    });
    _searchFocusNode.unfocus();
    if (defaultSite && !isBuiltinSite(home) && repository.selectedSite != home) {
      repository.selectSite(home);
    }
    _clearSearchToHome();
  }

  void _leaveCatalogDetail() => _detailHistory?.remove();

  Future<void> _presentCatalogDetail(WidgetBuilder page) {
    _leaveCatalogDetail();
    final closed = Completer<void>();
    final entry = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        if (_detailHistory != null && mounted) {
          setState(() {
            _cinematicPage = null;
            _detailHistory = null;
            _detailArtworkSample.value = null;
          });
          _syncSearchBridge(immediate: true);
        }
        closed.complete();
      },
    );
    ModalRoute.of(context)!.addLocalHistoryEntry(entry);
    setState(() {
      _detailHistory = entry;
      _cinematicPage = page;
      _detailArtwork = true;
      _detailArtworkSample.value = null;
    });
    _syncSearchBridge(immediate: true);
    return closed.future;
  }

  void _synchronizeSite() {
    if (!mounted) return;
    if (_embyCatalog != null) return;
    if (_homeCollectionOpen && !_isDoubanHome) {
      _returnHome();
      return;
    }
    if (_destination == CurtainDestination.home) {
      _syncHomepage();
      return;
    }
    if (_loadedSiteIdentity == _currentSiteIdentity()) return;
    _searchReturnState = null;
    _clearSearchToHome(switchingSite: _loadedSiteIdentity != null);
  }

  /// 搜索进行中（聚合增量或非聚合整块等待）——搜索按钮据此禁用并显示转圈（B3）。
  bool get _searchBusy => _isSearching && (_searchPending || _isLoading);

  /// 搜索框聚焦变化：刷新外框高亮（B3）。
  void _onSearchFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    final config = ref.read(configRepositoryProvider);
    _homePreferenceSubscription = config.homeSitePreferencesStream.listen((_) {
      if (mounted) _syncHomepage();
    });
    // 冷启动直播入口：推迟主视图初始加载，首帧后打开直播入口；其余入口保持原有加载行为
    _startupLiveEntryPending =
        ref.read(startupEntryProvider) == StartupEntry.live;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncAggregateSearchSites();
      if (_startupLiveEntryPending) {
        _showLiveWorkspace();
      } else {
        if (_home) {
          unawaited(_loadHomepage());
        } else {
          unawaited(loadSiteData());
        }
      }
    });
    // 搜索框聚焦时高亮外框（B3）
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _syncSearchBridge();
  }

  void _syncAggregateSearchSites() {
    final config = ref.read(configRepositoryProvider);
    unawaited(ref.read(settingsRepositoryProvider).reconcileSearchSites(
      config.currentConfigIdentity,
      config.currentVodConfig.searchableSites.map((site) => site.key),
    ));
  }

  List<Site> _aggregateSearchTargets({String? excludingSiteKey}) {
    final config = ref.read(configRepositoryProvider);
    final preferences = ref.read(settingsRepositoryProvider).searchPreferences;
    final selected = preferences.aggregate
        ? preferences.aggregateSitesFor(config.currentConfigIdentity) : null;
    return [
      for (final site in config.currentVodConfig.searchableSites)
        if (site.key != excludingSiteKey &&
            (selected == null || selected.contains(site.key)))
          site,
    ];
  }

  /// 懒建网盘代理自恢复：只在真正起播时读引擎（测试与首页路径可能未注入播放器）。
  void _ensureProxyRecovery() {
    if (_proxyRecovery != null) return;
    final engine = ref.read(playerEngineProvider);
    _proxyRecovery = CompanionProxyRecovery(
      statusStream: engine.statusStream,
      currentError: () => engine.currentError,
      mediaOwner: () => engine.currentSpec,
      shouldRefreshAfterResume: () =>
          engine.failedPausedResumePosition != null &&
          identical(engine.currentSpec, ref.read(activePlaySpecProvider)) &&
          ref.read(activePlaybackSessionProvider) != null,
      isProxySpec: () =>
          isLoopbackPlaybackUrl(ref.read(activePlaySpecProvider)?.url),
      proxyAlive: () {
        final url = ref.read(activePlaySpecProvider)?.url;
        if (!isLoopbackPlaybackUrl(url)) return true;
        final port = Uri.tryParse(url!)?.port;
        final manager = CompanionProcessManager();
        return manager.isRunning && manager.port == port;
      },
      recover: () => _recoverCompanionProxyPlayback(ref),
    );
  }

  void _onHomeHeroArtworkFrame(ImageInfo? frame, Size viewport, Alignment alignment, List<Gradient> masks) {
    _homeArtworkSampler.update(frame?.image, viewport: viewport, alignment: alignment, masks: masks);
  }

  void _syncSearchBridge({bool immediate = false}) {
    void apply() {
      if (!mounted) return;
      final emby = _isSearching ? null : _embyCatalog;
      final searchPrefs = ref.read(searchPreferencesProvider).valueOrNull ??
          const SearchPreferences();
      ref.read(homeSearchBridgeProvider.notifier).state = HomeSearchBridge(
        searchController: _searchController,
        searchFocusNode: _searchFocusNode,
        searchHistory: ref.read(searchHistoryRepositoryProvider),
        searchOwner: ref.read(configRepositoryProvider).currentConfigIdentity,
        onSelectSearchSites: () {
          final client = ref.read(detachedPlaybackClientProvider);
          if (client != null) {
            unawaited(client.request('search.sites', {}));
          } else {
            unawaited(chooseAggregateSearchSites(context: context,
              configRepository: ref.read(configRepositoryProvider),
              settingsRepository: ref.read(settingsRepositoryProvider)
              ));
          }
        },
        searchSitesUnavailableReason: ref.read(detachedPlaybackClientProvider) != null
            ? ref.read(detachedPlaybackClientProvider)!.mainSearchSitesUnavailableReason
            : aggregateSearchSitesUnavailableReason(
                ref.read(configRepositoryProvider), ref.read(settingsRepositoryProvider)),
        isSearching: _isSearching && _cinematicPage == null && !_libraryOpen && !_liveNavigationActive,
        searchBusy: _searchBusy,
        isAggregate: searchPrefs.aggregate || ref.read(_embyConnectedProvider),
        onSearch: (text) async {
          final client = ref.read(detachedPlaybackClientProvider);
          if (client != null) {
            await client.request('search.submit', {'text': text});
            return;
          }
          if (ref.read(settingsPageOpenProvider)) _closeSettingsPage(ref);
          if (ref.read(activePlaySpecProvider) != null) {
            await _returnFromPlayer(ref, () => _stopPlayerForNavigation(ref));
          }
          if (mounted) await _handleSearch(text);
        },
        onClear: () {
          _clearSearchInput();
          final client = ref.read(detachedPlaybackClientProvider);
          if (client != null) {
            unawaited(client.request('search.clear', {}));
          } else {
            unawaited(ref.read(detachedPlaybackCoordinatorProvider).synchronizeSearch().catchError((Object _) {}));
          }
        },
        verificationSiteKey: _home ? _homepageSite.key
            : ref.read(configRepositoryProvider).selectedSite?.key,
        onRetryVerifiedSearch: _retryFailedSearch,
        onSearchBack: _isSearching && _cinematicPage == null && !_libraryOpen && !_liveNavigationActive
            ? _exitSearchToCatalog : null,
        onRefresh: _reloadCurrentView,
        refreshBusy: emby?.loading ?? (_homeUnderlay ? _homeFeedRequest != null : _isLoading),
        visible: true,
        destination: _destination,
        onNavigate: _navigate,
        onLiveSources: _showLiveWorkspace,
        onDefaultHome: () => _returnHome(defaultSite: true),
        underlay: _homeUnderlay,
        overArtwork: _cinematicPage != null
            ? _detailArtwork
            : _homeUnderlay && !_pastHero && _siteHomeFeed.hasFeature,
        detailArtworkRegions: _cinematicPage != null && _detailArtwork
            ? _detailArtworkSample
            : null,
        artworkRegions: _cinematicPage == null && _homeUnderlay && !_pastHero && _siteHomeFeed.hasFeature
            ? _homeArtworkSample?.scrolled(_homeArtworkScrollOffset)
            : null,
        onDetailBack: _cinematicPage == null ? null : _leaveCatalogDetail,
      );
    }
    if (immediate &&
        SchedulerBinding.instance.schedulerPhase !=
            SchedulerPhase.persistentCallbacks) {
      apply();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => apply());
  }

  @override
  void dispose() {
    _detailArtworkSample.dispose();
    // 刻意不在 dispose 里复位 homeSearchBridgeProvider：主视图在整个应用
    // 生命周期内只会随 ProviderScope 一起销毁（播放页 / 设置页都是 Offstage，
    // 不卸载它），那一刻标题栏也不在了；而在 dispose 之后再碰 ref 会抛
    // `Cannot use "ref" after the widget was disposed`（旧实现用 post-frame
    // 复位正好踩中）。新实例挂载时 initState → _syncSearchBridge 会覆盖旧值。
    final entry = _detailHistory;
    _detailHistory = null;
    entry?.remove();
    _cardPreview?.cancel();
    _prewarmTimer?.cancel();
    _homeArtworkSampler.dispose();
    _proxyRecovery?.dispose();
    _cancelSearchStream();
    _cancelCategoryRequest();
    _homeFeedRequest?.cancel();
    _cancelHomeRowRequests();
    unawaited(_homePreferenceSubscription?.cancel());
    _homeScroll.dispose();
    _embyCatalog?.dispose();
    _savedEmbyCatalog?.dispose();
    _searchController.dispose();
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    _categoryScrollController.dispose();
    _gridScrollController.dispose();
    _searchScrollController.dispose();
    super.dispose();
  }

  /// 当前片库站点是豆瓣时，分类和翻页使用豆瓣接口。
  bool get _isDoubanHome {
    final site = ref.read(configRepositoryProvider).selectedSite;
    return site != null && isBuiltinSite(site);
  }

  void _syncHomepage() {
    if (_destination != CurtainDestination.home ||
        _homeFeedIdentity == _homepageIdentity) return;
    _contentGeneration++;
    _cardPreview?.cancel();
    _leaveCatalogDetail();
    unawaited(_loadHomepage());
  }

  Future<void> _loadHomepage({bool forceRefresh = false}) async {
    if (!mounted || _startupLiveEntryPending) return;
    final config = ref.read(configRepositoryProvider).currentVodConfig;
    if (config.sites.isEmpty && config.lives.isEmpty) {
      _homeFeedRequest?.cancel();
      _cancelHomeRowRequests();
      setState(() {
        _homeFeedIdentity = null;
        _homeFeedRequest = null;
        _homeFeedReady = false;
        _homeFeedError = null;
        _siteHomeFeed = const SiteHomeFeed();
        _homepageCatalog = null;
      });
      return;
    }
    final site = _homepageSite;
    final identity = _homepageIdentity;
    final changed = _homeFeedIdentity != identity;
    if (!forceRefresh && !changed &&
        (_homeFeedReady || _homeFeedRequest != null)) return;
    _homeFeedRequest?.cancel();
    _cancelHomeRowRequests();
    final request = SearchCancelToken();
    setState(() {
      _homeFeedIdentity = identity;
      _homeFeedRequest = request;
      _homeFeedError = null;
      if (changed) {
        _homeFeedReady = false;
        _siteHomeFeed = const SiteHomeFeed();
        _homepageCatalog = null;
        _pastHero = false;
        _homeArtworkSampler.update(null, viewport: Size.zero);
        _homeArtworkScrollOffset = 0;
        _homeArtworkSample = null;
      }
    });
    if (changed && _homeScroll.hasClients) _homeScroll.jumpTo(0);

    bool accepts() => mounted && identical(_homeFeedRequest, request) &&
        !request.isCancelled && _homepageIdentity == identity;
    void publish(SiteHomeFeed feed) {
      if (accepts()) setState(() => _siteHomeFeed = feed);
    }

    try {
      if (isBuiltinSite(site)) {
        final douban = ref.read(doubanRepositoryProvider);
        final categories = [for (final category in doubanCategories)
          VodCategory(id: category.id, name: category.name)];
        final rows = <String, List<VodItem>>{};
        final pagination = <String, HomeCategoryPageState>{};
        List<VodItem>? billboard;
        Object? failure;
        void update() => publish(SiteHomeFeed(
          categories: categories,
          rows: Map.unmodifiable(rows),
          recommendations: billboard ?? const [],
          pagination: Map.unmodifiable(pagination),
        ));
        await Future.wait<void>([
          () async {
            try {
              final movies = await douban.fetchCategory(
                doubanCinemaMovieCollection, count: 10,
                forceRefresh: forceRefresh,
              );
              billboard = [for (final movie in movies.take(10)) movie.toVodItem()];
              update();
            } catch (error) {
              failure ??= error;
            }
          }(),
          for (final category in categories) () async {
            try {
              final page = await douban.fetchPage(category.id, start: 0,
                count: _doubanPageSize, forceRefresh: forceRefresh);
              rows[category.id] = [for (final movie in page.items) movie.toVodItem()];
              pagination[category.id] = HomeCategoryPageState(
                nextCursor: page.nextStart,
                hasMore: page.hasMore,
              );
              update();
            } catch (error) {
              failure ??= error;
            }
          }(),
        ]);
        if (failure != null && rows.isEmpty && billboard == null) throw failure!;
      } else {
        final api = ref.read(siteApiProvider);
        final home = await api.runForegroundJavaRequest(site, () => api.fetchHome(site),
          operation: '加载 ${site.name}', isCancelled: () => !accepts());
        if (!accepts()) return;
        _homepageCatalog = home;
        await SiteHomeFeed.collect(site: site, api: api, home: home,
          cancellation: request, publish: publish);
      }
      if (accepts()) setState(() => _homeFeedReady = true);
    } catch (error) {
      if (accepts()) setState(() => _homeFeedError = '首页加载失败：$error');
    } finally {
      if (mounted && identical(_homeFeedRequest, request)) {
        setState(() => _homeFeedRequest = null);
      }
    }
  }

  void _cancelHomeRowRequests() {
    for (final token in _homeRowRequests.values) {
      token.cancel();
    }
    _homeRowRequests.clear();
  }

  /// 首页各分类横向轨道分页续载：支持豆瓣 5 类与普通站源分类轨道，不设条数/页数硬上限。
  Future<void> _loadMoreHomeCategory(VodCategory category) async {
    if (!mounted || category.id.isEmpty) return;
    final identity = _homeFeedIdentity;
    if (identity == null || identity != _homepageIdentity) return;
    final current = _siteHomeFeed.pagination[category.id];
    if (current == null || !current.hasMore || current.loadingMore) return;

    final site = _homepageSite;
    final douban = isBuiltinSite(site);
    final token = SearchCancelToken();
    _homeRowRequests.remove(category.id)?.cancel();
    _homeRowRequests[category.id] = token;

    bool accepts() =>
        mounted &&
        identical(_homeRowRequests[category.id], token) &&
        !token.isCancelled &&
        _homeFeedIdentity == identity &&
        _homepageIdentity == identity;

    void updateRow({
      List<VodItem>? items,
      required HomeCategoryPageState pageState,
    }) {
      final feed = _siteHomeFeed;
      final nextRows = items == null
          ? feed.rows
          : Map<String, List<VodItem>>.unmodifiable({
              ...feed.rows,
              category.id: items,
            });
      final nextPagination = Map<String, HomeCategoryPageState>.unmodifiable({
        ...feed.pagination,
        category.id: pageState,
      });
      setState(() {
        _siteHomeFeed = feed.copyWith(
          rows: nextRows,
          pagination: nextPagination,
        );
      });
    }

    updateRow(pageState: current.copyWith(loadingMore: true));

    try {
      if (douban) {
        final page = await ref.read(doubanRepositoryProvider).fetchPage(
          category.id,
          start: current.nextCursor,
          count: _doubanPageSize,
        );
        if (!accepts()) return;
        final existing = _siteHomeFeed.rows[category.id] ?? const <VodItem>[];
        final known = <String>{for (final item in existing) item.id};
        final fresh = <VodItem>[
          for (final item in page.items)
            if (known.add(item.id)) item.toVodItem(),
        ];
        updateRow(
          items: fresh.isEmpty ? existing : [...existing, ...fresh],
          pageState: HomeCategoryPageState(
            nextCursor: page.nextStart,
            hasMore: page.hasMore && fresh.isNotEmpty,
            loadingMore: false,
          ),
        );
      } else {
        final result = await ref.read(siteApiProvider).fetchCategory(
          site,
          categoryId: category.id,
          page: current.nextCursor,
          cancelToken: token,
        );
        if (!accepts()) return;
        final existing = _siteHomeFeed.rows[category.id] ?? const <VodItem>[];
        final seen = <String>{for (final item in existing) searchItemKey(item)};
        final appended = <VodItem>[];
        appendUniqueSearchItems(
          appended,
          seen,
          [
            for (final item in result.list)
              item.copyWith(siteKey: site.key, siteName: site.name),
          ],
        );
        final updated = appended.isEmpty ? existing : [...existing, ...appended];
        updateRow(
          items: updated,
          pageState: HomeCategoryPageState(
            nextCursor: current.nextCursor + 1,
            hasMore: appended.isNotEmpty &&
                SiteHomeFeed.declaresMorePages(result, updated.length),
            loadingMore: false,
          ),
        );
      }
    } catch (error) {
      if (!accepts()) return;
      updateRow(pageState: current.copyWith(loadingMore: false));
      showAppMessage('「${category.name}」加载更多失败：$error',
          type: AppMessageType.error);
    } finally {
      if (identical(_homeRowRequests[category.id], token)) {
        _homeRowRequests.remove(category.id);
      }
    }
  }

  Future<List<String>> _homepageStills(
      VodItem item, bool douban, TmdbPreferences prefs) async {
    var tmdbTransientFailure = false;
    if (prefs.cinematic) {
      try {
        final movie = await ref
            .read(tmdbRepositoryProvider)
            .lookup(item, prefs, throwOnTransientError: true);
        final stills = movie?.preferredHeroBackdrops ?? const <String>[];
        if (stills.isNotEmpty) return stills;
      } on TmdbTransientException {
        tmdbTransientFailure = true;
      } catch (_) {
        // The current source remains usable without TMDB artwork.
      }
    }
    if (douban && mounted) {
      final doubanStill =
          (await ref.read(doubanRepositoryProvider).stillUrlFor(item.id))
              ?.trim() ??
          '';
      if (doubanStill.isNotEmpty) return [doubanStill];
    }
    if (tmdbTransientFailure) {
      throw const TmdbTransientException('TMDB 剧照暂不可用，等待退避重试');
    }
    return const [];
  }

  Future<String?> _homepageStill(
      VodItem item, bool douban, TmdbPreferences prefs) async {
    try {
      final stills = await _homepageStills(item, douban, prefs);
      return stills.firstOrNull;
    } on TmdbTransientException {
      return null;
    }
  }

  /// 豆瓣片库的分类首屏；首页数据不参与此处翻页。
  Future<void> _loadDouban({
    required int generation,
    required String? identity,
    VodCategory? category,
    bool forceRefresh = false,
  }) async {
    final repository = ref.read(doubanRepositoryProvider);
    final categories = <VodCategory>[
      for (final entry in doubanCategories)
        VodCategory(id: entry.id, name: entry.name),
    ];
    final target = category ?? categories.first;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _isSearching = false;
      _searchSiteGroupKey = null;
      _searchNotice = null;
      _categories = categories;
      _selectedCategory = target;
      // 换分类 = 重新从第 0 条开始（§19 无限滚动的游标）
      _doubanCollection = target.id;
      _doubanNextStart = 0;
      _doubanHasMore = false;
      _doubanLoadingMore = false;
    });

    try {
      final page = await repository.fetchPage(target.id,
          start: 0, count: _doubanPageSize, forceRefresh: forceRefresh);
      if (!_acceptContent(generation, identity) || !mounted) return;
      if (_doubanCollection != target.id) return;
      setState(() {
        _items = [for (final item in page.items) item.toVodItem()];
        _doubanNextStart = page.nextStart;
        _doubanHasMore = page.hasMore;
        _isLoading = false;
      });
      _maybeFillDoubanPage();
    } on DoubanException catch (error) {
      if (!_acceptContent(generation, identity) || !mounted) return;
      setState(() {
        _items = [];
        _errorMessage = '豆瓣数据加载失败：${error.message}';
        _isLoading = false;
      });
    } catch (error) {
      if (!_acceptContent(generation, identity) || !mounted) return;
      setState(() {
        _items = [];
        _errorMessage = '豆瓣数据加载失败：$error';
        _isLoading = false;
      });
    }
  }

  /// 豆瓣首页触底续页（§19 无限滚动）。
  ///
  /// 只在「豆瓣首页 + 非搜索态 + 没有正在加载」时追加；按 `nextStart` 继续，
  /// 已加载条目按 id 去重（翻页期间豆瓣榜单可能轻微换位），到底后不再请求。
  Future<void> _loadMoreDouban() async {
    if (!_isDoubanHome || _isSearching || _isLoading) return;
    if (_doubanLoadingMore || !_doubanHasMore) return;
    final collection = _doubanCollection;
    if (collection == null) return;

    final generation = _contentGeneration;
    final identity = _currentSiteIdentity();
    setState(() => _doubanLoadingMore = true);

    try {
      final page = await ref.read(doubanRepositoryProvider).fetchPage(
          collection,
          start: _doubanNextStart,
          count: _doubanPageSize);
      if (!_acceptContent(generation, identity) || !mounted) return;
      if (_doubanCollection != collection) return; // 期间换了分类：丢弃
      final known = <String>{for (final item in _items) item.id};
      final fresh = <VodItem>[
        for (final item in page.items)
          if (known.add(item.id)) item.toVodItem(),
      ];
      setState(() {
        _items = [..._items, ...fresh];
        _doubanNextStart = page.nextStart;
        _doubanHasMore = page.hasMore;
        _doubanLoadingMore = false;
      });
      _maybeFillDoubanPage();
    } on DoubanException catch (error) {
      if (!_acceptContent(generation, identity) || !mounted) return;
      setState(() => _doubanLoadingMore = false);
      showAppMessage('加载更多失败：${error.message}', type: AppMessageType.error);
    } catch (error) {
      if (!_acceptContent(generation, identity) || !mounted) return;
      setState(() => _doubanLoadingMore = false);
      showAppMessage('加载更多失败：$error', type: AppMessageType.error);
    }
  }

  /// 内容没撑满一屏（宽窗口 + 每页 24 条很常见）时自动续一页，
  /// 否则用户连"滚到底"的机会都没有，无限滚动形同不存在。
  void _maybeFillDoubanPage() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isDoubanHome || !_doubanHasMore || _doubanLoadingMore) {
        return;
      }
      if (!_gridScrollController.hasClients) return;
      final position = _gridScrollController.position;
      if (position.maxScrollExtent <= position.viewportDimension * 0.15) {
        unawaited(_loadMoreDouban());
      }
    });
  }

  void _schedulePastHeroUpdate(bool past) {
    _pendingPastHero = past;
    if (_pastHeroUpdateScheduled) return;
    _pastHeroUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pastHeroUpdateScheduled = false;
      if (!mounted) {
        _pendingPastHero = null;
        return;
      }
      final pending = _pendingPastHero;
      _pendingPastHero = null;
      if (pending != null && _pastHero != pending) {
        setState(() => _pastHero = pending);
      }
    });
  }

  /// 网格滚动到接近底部时续页；通知从内部 GridView 冒泡上来。
  /// 首页只更新标题栏的背景状态；搜索与片库分别维护游标。
  bool _onGridScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (_home) {
      if (notification.depth == 0) {
        final height = NetflixHomeView.heroExtentOf(context,
            viewportHeight: notification.metrics.viewportDimension);
        final past = notification.metrics.pixels >=
            height - desktopTitleBarHeightOf(context);
        if ((_homeArtworkScrollOffset - notification.metrics.pixels).abs() >= 4) {
          _homeArtworkScrollOffset = notification.metrics.pixels;
          _syncSearchBridge();
        }
        _schedulePastHeroUpdate(past);
      }
      return false;
    }
    if (_isSearching) {
      if (notification.depth == 0 && notification.metrics.extentAfter < 320 &&
          (notification is ScrollUpdateNotification && (notification.scrollDelta ?? 0) > 0 ||
           notification is OverscrollNotification && notification.overscroll > 0)) {
        _loadMoreSearch();
      }
      return false;
    }
    // 剩余可滚高度不足两屏时提前取，滚动不会「顿一下」
    if (notification.metrics.extentAfter >= 600) return false;
    if (_isDoubanHome) {
      unawaited(_loadMoreDouban());
    } else {
      unawaited(_loadMoreCategory());
    }
    return false;
  }

  /// 分类页翻页键：站源身份 + 分类。换站源、换分类都会让它变化，
  /// 在途的旧页结果据此丢弃（§30 记的「防串台」依赖项）。
  ///
  /// 末尾追加筛选条件指纹：改了条件，在途的旧条件翻页同样按键丢弃。
  String? _categoryPageKeyFor(VodCategory? category) {
    final identity = _currentSiteIdentity();
    if (identity == null) return null;
    final fingerprint = filterSelectionFingerprint(_filterExtendFor(category));
    return '$identity|${category?.id ?? ''}|${category?.name ?? ''}|$fingerprint';
  }

  /// 分类当前的筛选组；无 id 的分类、未声明筛选的分类返回空表。
  List<VodFilter> _filtersFor(VodCategory? category) {
    final id = category?.id ?? '';
    if (id.isEmpty) return const [];
    return _siteFilters[id] ?? const [];
  }

  String? _filterSelectionKey(VodCategory? category) {
    final identity = _currentSiteIdentity();
    final id = category?.id ?? '';
    if (identity == null || id.isEmpty) return null;
    return '$identity|$id';
  }

  /// 分类请求要下发的 extend：只含当前筛选组里仍存在的 key，未选为空表。
  Map<String, String> _filterExtendFor(VodCategory? category) {
    final key = _filterSelectionKey(category);
    final selection = key == null ? null : _filterSelections[key];
    if (selection == null || selection.isEmpty) return const {};
    return sanitizeFilterSelection(selection, _filtersFor(category));
  }

  /// 配置换了就清空筛选记忆（拍板项②：只按站源 + 分类记在内存）。
  void _syncFilterSelectionScope() {
    final config = ref.read(configRepositoryProvider).currentConfigIdentity;
    if (config == _filterSelectionConfig) return;
    _filterSelectionConfig = config;
    _filterSelections.clear();
  }

  /// 取消在途分类请求并发一张新令牌（首屏与翻页共用）。
  SearchCancelToken _renewCategoryCancelToken() {
    _categoryCancelToken?.cancel();
    return _categoryCancelToken = SearchCancelToken();
  }

  void _cancelCategoryRequest() {
    _categoryCancelToken?.cancel();
    _categoryCancelToken = null;
  }

  /// 用户改了筛选：记下选择，回到顶部并以新条件从第 1 页重拉。
  ///
  /// 走 `loadSiteData` 这条已有路径：它负责递增 generation、取消旧请求、
  /// 重置分页游标与去重集合，不另写一套。
  void _onFilterChanged(Map<String, String> selection) {
    final category = _selectedCategory;
    final key = _filterSelectionKey(category);
    if (key == null) return;
    setState(() {
      if (selection.isEmpty) {
        _filterSelections.remove(key);
      } else {
        _filterSelections[key] = Map.unmodifiable(selection);
      }
    });
    if (_gridScrollController.hasClients) _gridScrollController.jumpTo(0);
    loadSiteData(category: category, preserveCategories: true);
  }

  /// 站源是否声明了下一页。
  ///
  /// 只认站源自己给出的信号：`pagecount > 当前页`，或声明了 `total`
  /// 且已展示条数还没到 `total`。两者都没声明就判到底 —— 宁可不翻，
  /// 也不要对着不支持 `pg` 的站源无限空转。
  static bool _declaresMorePages(VodPageResult page, int shown) =>
      SiteHomeFeed.declaresMorePages(page, shown);

  /// 首屏落地后重置分类页翻页状态。
  ///
  /// 首页推荐（`fetchHome` 没有 `page` 入参）与没有 id 的分类都不可翻页，
  /// 这里一并把状态收干净，避免残留上一个分类的游标。
  void _resetCategoryPagination({
    VodPageResult? page,
    VodCategory? category,
    required List<VodItem> items,
  }) {
    _categoryPageKey = _categoryPageKeyFor(category);
    _categoryLoadingMore = false;
    _categorySeenKeys
      ..clear()
      ..addAll(items.map(searchItemKey));
    if (page == null || category == null || category.id.isEmpty) {
      _categoryPage = 1;
      _categoryHasMore = false;
      return;
    }
    _categoryPage = page.page < 1 ? 1 : page.page;
    _categoryHasMore = _declaresMorePages(page, items.length);
  }

  /// 分类页取下一页并增量追加。
  Future<void> _loadMoreCategory() async {
    if (_isSearching || _isLoading || _categoryLoadingMore) return;
    if (!_categoryHasMore) return;
    final site = ref.read(configRepositoryProvider).selectedSite;
    if (site == null || isBuiltinSite(site)) return;
    final category = _selectedCategory;
    if (category == null || category.id.isEmpty) return;
    final pageKey = _categoryPageKey;
    if (pageKey == null || pageKey != _categoryPageKeyFor(category)) return;

    final generation = _contentGeneration;
    final identity = _currentSiteIdentity();
    final requested = _categoryPage + 1;
    final cancelToken = _renewCategoryCancelToken();
    setState(() => _categoryLoadingMore = true);
    try {
      final result = await ref.read(siteApiProvider).fetchCategory(site,
          categoryId: category.id,
          page: requested,
          extend: _filterExtendFor(category),
          cancelToken: cancelToken);
      if (!_acceptContent(generation, identity) || !mounted) return;
      // 等的时候用户可能已经切了分类：键不匹配就整批丢弃。
      if (pageKey != _categoryPageKeyFor(_selectedCategory)) return;

      final appended = <VodItem>[];
      appendUniqueSearchItems(appended, _categorySeenKeys, result.list);
      if (appended.isEmpty) {
        // 站源忽略了 pg（每页返回同一批）或确实没有下一页：就此收口，
        // 不再重试，否则每次触底都会白发一次请求。
        setState(() {
          _categoryPage = requested;
          _categoryLoadingMore = false;
          _categoryHasMore = false;
        });
        return;
      }
      final shown = _items.length + appended.length;
      setState(() {
        _items = [..._items, ...appended];
        _categoryPage = requested;
        _categoryLoadingMore = false;
        _categoryHasMore = _declaresMorePages(result, shown);
      });
      // 一次翻页可能还是撑不满一屏，继续补。
      _maybeFillCategoryPage();
    } catch (_) {
      if (!_acceptContent(generation, identity) || !mounted) return;
      // 翻页失败不打断已看到的内容，只停掉这条翻页线。
      setState(() {
        _categoryLoadingMore = false;
        _categoryHasMore = false;
      });
    }
  }

  /// 分类页首屏没撑满一屏时自动续一页，否则用户连「滚到底」的机会都没有。
  void _maybeFillCategoryPage() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isDoubanHome || _isSearching) return;
      if (!_categoryHasMore || _categoryLoadingMore) return;
      if (!_gridScrollController.hasClients) return;
      final position = _gridScrollController.position;
      if (position.maxScrollExtent <= position.viewportDimension * 0.15) {
        unawaited(_loadMoreCategory());
      }
    });
  }

  /// 加载当前站源数据：
  /// - 当 category 为 null 时：拉取该站源的首页信息动态填充分类滚动条，并默认选中第一个分类，展示该分类下的视频数据；
  /// - 当指定 category 时：拉取对应分类的视频数据并刷新瀑布流。
  Future<void> loadSiteData(
      {VodCategory? category,
      SiteHomeFeed? visibleFeed,
      bool preserveCategories = false,
      bool forceRefresh = false,
      bool switchingSite = false}) async {
    // 冷启动直播入口期间推迟主视图加载，避免因页面偏好发起站源请求
    if (_startupLiveEntryPending) return;
    if (!mounted) return;
    _searchReturnState = null;
    _folderRoot = null;
    _searchNotice = null;
    // 首次进入主视图时预热：这里能确保配置里的站点已经加载好
    //（provider 创建时配置可能还没进来，那时站点列表为空，预热会被整条跳过）。
    // 延后 3 秒再开始：低配机上 JVM 启动要 10~20 秒，别让它和首屏抢磁盘/CPU。
    _prewarmTimer?.cancel();
    _prewarmTimer = Timer(const Duration(seconds: 3), () {
      _prewarmTimer = null;
      if (!mounted) return;
      unawaited(ref.read(siteApiProvider).prewarmCompanionJars(
          ref.read(configRepositoryProvider).currentVodConfig.sites
            ));
    });
    final repository = ref.read(configRepositoryProvider);
    var site = repository.selectedSite;
    if (!_homeCollectionOpen && (site == null || isBuiltinSite(site))) {
      final catalogSites = repository.currentVodConfig.sites.where((candidate) => !isBuiltinSite(candidate));
      site = catalogSites.where(HomeSitePreference.canSelect).firstOrNull ?? catalogSites.firstOrNull;
      if (site != null) repository.selectSite(site);
    }
    final identity = _currentSiteIdentity();
    final changed = identity != _loadedSiteIdentity;
    _siteSwitchLoading = changed && switchingSite;
    _loadedSiteIdentity = identity;
    final generation = ++_contentGeneration;
    _cancelSearchStream();
    _syncFilterSelectionScope();
    final cancelToken = _renewCategoryCancelToken();
    if (site == null) {
      setState(() {
        _items = [];
        _categories = [];
        _siteFilters = const {};
        _selectedCategory = null;
        _isLoading = false;
        _isSearching = false;
        _searchSiteGroupKey = null;
        _errorMessage = null;
      });
      return;
    }
    if (changed) {
      _items = [];
      if (!preserveCategories || category == null) _siteFilters = const {};
    }

    // 内置「豆瓣热播」：走独立数据源，不碰 SiteApi（§17）
    if (isBuiltinSite(site)) {
      _siteFilters = const {};
      await _loadDouban(
          generation: generation,
          identity: identity,
          category: category,
          forceRefresh: forceRefresh);
      return;
    }

    // 格式化输出切换/加载站源的清晰调试信息
    // ignore: avoid_print
    print('\n================ [xiugou-tv 站源调试] ================');
    // ignore: avoid_print
    print(
        '[站源信息]: ${site.name} (Key: ${site.key}, Type: ${site.type}, Api: ${site.api})');
    // ignore: avoid_print
    print(
        '[当前操作]: ${category == null ? "获取站源首页推荐与动态分类" : "切换到分类: ${category.name} (ID: ${category.id})"}');
    // ignore: avoid_print
    print('===========================================================');

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _isSearching = false;
      _searchSiteGroupKey = null;
      if (!preserveCategories && category == null) {
        _categories = [];
        _selectedCategory = null;
        _siteFilters = const {};
      }
    });

    final requestedSite = site;
    try {
      final siteApi = ref.read(siteApiProvider);

      if (category == null) {
        // 请求站源首页，动态拉取该站源专属的分类列表
        final homeRes = await siteApi.runForegroundJavaRequest(requestedSite, () => siteApi.fetchHome(requestedSite),
          operation: '加载 ${requestedSite.name}', isCancelled: () => !_acceptContent(generation, identity));
        if (!_acceptContent(generation, identity)) return;
        if (identity != null) {
          ref.read(homeSiteIconProvider.notifier).state =
              (identity: identity, icon: homeRes.siteIcon);
        }
        final fetchedCats = homeRes.categories;

        // ignore: avoid_print
        print(
            '--> [站源返回分类数]: ${fetchedCats.length} 个 -> [ ${fetchedCats.map((c) => "${c.name}(${c.id})").join(", ")} ]');

        if (fetchedCats.isNotEmpty) {
          final firstCat = fetchedCats.first;
          if (mounted) {
            setState(() {
              _categories = fetchedCats;
              _selectedCategory = firstCat;
              _siteFilters = homeRes.filters;
            });
          }

          // 默认加载站源第 1 个分类的数据
          if (firstCat.id.isNotEmpty) {
            // ignore: avoid_print
            print('--> 默认拉取第 1 个分类: ${firstCat.name} (ID: ${firstCat.id})');
            final extend = _filterExtendFor(firstCat);
            VodPageResult catRes;
            try {
              catRes = await siteApi.fetchCategory(site,
                  categoryId: firstCat.id,
                  extend: extend,
                  cancelToken: cancelToken);
            } catch (error) {
              // Home already succeeded: a failing first category must not wipe its recommendations.
              if (homeRes.list.isEmpty) rethrow;
              if (!_acceptContent(generation, identity)) return;
              showAppMessage('「${firstCat.name}」加载失败：$error',
                  type: AppMessageType.warning);
              catRes = const VodPageResult.empty();
            }
            if (!_acceptContent(generation, identity)) return;
            // ignore: avoid_print
            print('--> [第 1 分类视频数]: ${catRes.list.length} 部');
            // 空结果回退首页推荐只在无筛选时生效：带筛选的空结果是真空，要如实显示。
            final showCategory = catRes.list.isNotEmpty || extend.isNotEmpty;
            final itemsToShow = showCategory ? catRes.list : homeRes.list;
            if (mounted) {
              setState(() {
                _items = itemsToShow;
                _isLoading = false;
              });
            }
            // catRes 为空时 itemsToShow 实际是首页推荐，不是这个分类的数据；
            // 此时不能挂上分类游标，否则第 2 页会把分类结果接到首页推荐后面。
            _resetCategoryPagination(
                page: showCategory ? catRes : null,
                category: firstCat,
                items: itemsToShow);
            _maybeFillCategoryPage();
          } else {
            // ignore: avoid_print
            print('--> [首页推荐视频数]: ${homeRes.list.length} 部');
            if (mounted) {
              setState(() {
                _items = homeRes.list;
                _isLoading = false;
              });
            }
            _resetCategoryPagination(
                page: homeRes, category: firstCat, items: homeRes.list);
          }
        } else {
          // 站源未返回分类结构，展示首页推荐数据
          // ignore: avoid_print
          print('--> [首页推荐视频数]: ${homeRes.list.length} 部 (站源未声明独立分类)');
          if (mounted) {
            setState(() {
              _categories = [];
              _selectedCategory = null;
              _siteFilters = homeRes.filters;
              _items = homeRes.list;
              _isLoading = false;
            });
            _resetCategoryPagination(page: homeRes, items: homeRes.list);
          }
        }
      } else {
        // 用户手动切换点击某一分类
        setState(() {
          _selectedCategory = category;
        });

        VodPageResult catRes;
        final home = _homepageCatalog;
        if (category.id.isNotEmpty) {
          catRes = await siteApi.fetchCategory(site,
              categoryId: category.id,
              extend: _filterExtendFor(category),
              cancelToken: cancelToken);
        } else if (!forceRefresh && identical(visibleFeed, _siteHomeFeed) &&
            identity != null && identity == _homeFeedIdentity &&
            _homeFeedReady && _homeFeedRequest == null && _homeFeedError == null &&
            home != null && home.list.isNotEmpty) {
          // 仅从当前推荐行进入「查看全部」时沿用屏幕上的这一页。
          catRes = home;
        } else {
          catRes = await siteApi.runForegroundJavaRequest(requestedSite, () => siteApi.fetchHome(requestedSite),
            operation: '重试 ${requestedSite.name}', isCancelled: () => !_acceptContent(generation, identity));
        }
        if (!_acceptContent(generation, identity)) return;
        if (category.id.isEmpty && identity != null) {
          ref.read(homeSiteIconProvider.notifier).state =
              (identity: identity, icon: catRes.siteIcon);
        }
        // ignore: avoid_print
        print(
            '--> [分类切换成功]: ${category.name} (ID: ${category.id})，返回视频数: ${catRes.list.length} 部');

        if (mounted) {
          setState(() {
            _items = catRes.list;
            _isLoading = false;
          });
        }
        _resetCategoryPagination(
            page: catRes, category: category, items: catRes.list);
        _maybeFillCategoryPage();
      }
    } catch (e) {
      if (!_acceptContent(generation, identity)) return;
      final errorMsg = e is UnsupportedError
          ? (e.message?.toString() ?? e.toString())
          : '加载站点内容失败: $e';
      // ignore: avoid_print
      print('--> [站源数据加载失败]: '
          '${e is SpiderCallException ? '加载站点内容失败: ${e.diagnostic}' : errorMsg}');
      _categoryHasMore = false;
      _categoryLoadingMore = false;
      if (mounted) {
        setState(() {
          _errorMessage = errorMsg;
          _isLoading = false;
        });
      }
    }
  }

  /// TVBox 站点范围沿用搜索偏好，已登录的 Emby 并行参与同一轮搜索。
  Future<void> _handleSearch(String keyword,
      {bool forceAggregate = false, String? excludingSiteKey}) async {
    final query = keyword.trim();
    if (query.isNotEmpty) _embyDetailGeneration++;
    unawaited(ref.read(detachedPlaybackCoordinatorProvider).synchronizeSearch().catchError((_) {}));
    if (query.isEmpty) {
      _clearSearchInput();
      return;
    }
    if (!_isSearching) _searchReturnState = _CatalogReturnState(this);
    _cardPreview?.cancel();
    _leaveLiveWorkspace();
    _leaveCatalogDetail();

    final settings = ref.read(settingsRepositoryProvider);
    final config = ref.read(configRepositoryProvider);
    _folderRoot = null;
    final generation = ++_contentGeneration;
    final identity = _currentSiteIdentity();
    // 豆瓣首页本身不可检索：点片拿到的片名必须在已启用站源里聚合一圈（§17）
    _searchForceAggregate = forceAggregate || _isDoubanHome;
    final isAggregate = _searchForceAggregate || settings.searchPreferences.aggregate;
    _cancelSearchStream();
    final emby = _embySearchTarget = embySearchSite(ref.read(embyRepositoryProvider).current);
    _searchEmbyVideos.clear();
    _cancelCategoryRequest();
    _searchHitGroups = null;
    _searchNextPages.clear();
    _searchStopped = false;
    if (_searchScrollController.hasClients) _searchScrollController.jumpTo(0);
    _searchFirstHits.clear();
    _searchCompleted = 0;
    _searchTotal = 0;
    _searchFailed = 0;
    _firstSearchFailure = null;
    _submittedSearch = query;
    _searchResponded.clear();
    _failedSearchSites.clear();
    setState(() {
      _libraryOpen = false;
      // 聚合搜索不再整块转圈：结果区边到边显示，进度由站点栏尾部胶囊承担
      _isLoading = !isAggregate && emby == null;
      _errorMessage = null;
      _searchNotice = null;
      _selectedCategory = null;
      _searchSiteGroupKey = null;
      _isSearching = true;
      _searchPending = _searchIsAggregate = isAggregate || emby != null;
      _items = [];
    });

    try {
      final searchEngine = ref.read(searchEngineProvider);
      final site = config.selectedSite;
      if (isAggregate || emby != null) {
        final targets = isAggregate ? _aggregateSearchTargets(excludingSiteKey: excludingSiteKey)
            : [if (site != null && site.key != excludingSiteKey && searchEngine.supportsSearch(site)) site];
        final preferences = settings.searchPreferences;
        if (targets.isEmpty && emby == null &&
            preferences.aggregate &&
            preferences.aggregateSitesFor(config.currentConfigIdentity)?.isEmpty == true) {
          setState(() {
            _isLoading = false;
            _searchPending = false;
            _searchNotice = '未选择聚合搜索站点，可在设置 → 通用中选择';
          });
          return;
        }
        final cancelToken = SearchCancelToken(allowJavaFirewallRecovery: true);
        _searchCancelToken = cancelToken;
        _listenToSearch(
          searchWithEmby(engine: searchEngine, sites: targets, emby: emby,
              repo: ref.read(embyRepositoryProvider), query: query, cancel: cancelToken,
              videos: _searchEmbyVideos),
          generation: generation,
          identity: identity,
        );
        return;
      }

      if (site == null) {
        if (_acceptContent(generation, identity)) {
          setState(() {
            _items = [];
            _isLoading = false;
          });
        }
        return;
      }
      if (!searchEngine.supportsSearch(site)) {
        if (_acceptContent(generation, identity)) {
          setState(() {
            _items = [];
            _isLoading = false;
            _searchNotice = '当前站源不支持搜索，未发起检索';
          });
        }
        return;
      }
      final cancelToken = SearchCancelToken(allowJavaFirewallRecovery: true);
      _searchCancelToken = cancelToken;
      _listenToSearch(
        searchEngine
            .searchAllIncremental([site], query, cancelToken: cancelToken),
        generation: generation,
        identity: identity,
      );
    } catch (e) {
      if (_acceptContent(generation, identity)) {
        setState(() {
          _errorMessage = '聚合搜索失败: $e';
          _isLoading = false;
          _searchPending = false;
        });
      }
    }
  }

  // 用户可能在结果页修改聚合设置。只在原请求和当前允许的站点交集中续页/重试。
  List<Site> _searchSitesInScope(Iterable<Site> sites) {
    final aggregate = _searchForceAggregate ||
        ref.read(settingsRepositoryProvider).searchPreferences.aggregate;
    final allowed = aggregate
        ? _aggregateSearchTargets().toSet()
        : {ref.read(configRepositoryProvider).selectedSite};
    final selected = _searchSiteGroupKey;
    return [
      for (final site in sites)
        if ((selected == null || selected == searchGroupKeyForSite(site.key)) &&
            (identical(site, _embySearchTarget) || allowed.contains(site)))
          site,
    ];
  }

  void _loadMoreSearch() {
    if (!_isSearching || _searchStopped || _searchBusy ||
        _folderRoot != null || _cinematicPage != null || _searchNextPages.isEmpty) {
      return;
    }
    final targets = _searchSitesInScope(_searchNextPages.entries
        .where((entry) => !_failedSearchSites.containsKey(entry.key))
        .map((entry) => entry.value.site));
    if (targets.isNotEmpty) _continueSearch(targets);
  }

  // 首屏或切站后可能无法滚动；也覆盖上一轮尚未结束就已进入底部预取区的情况。
  void _maybeFillSearchPage() {
    if (_searchStopped || _searchBusy || _searchNextPages.isEmpty) return;
    final generation = _contentGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _contentGeneration || !_searchScrollController.hasClients) return;
      final position = _searchScrollController.position;
      if (position.hasContentDimensions && position.extentAfter < 320) _loadMoreSearch();
    });
    // 尺寸通知可能在帧结束后才送达，届时需要主动安排下一帧。
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  List<Site> _searchRetryTargets() =>
      _searchSitesInScope(_failedSearchSites.values.map((entry) => entry.site));

  void _retryFailedSearch() {
    if (_searchBusy || !_isSearching) return;
    if (_failedSearchSites.isEmpty && _searchSiteGroupKey == null && _errorMessage != null) {
      unawaited(_handleSearch(_submittedSearch));
      return;
    }
    final targets = _searchRetryTargets();
    if (targets.isNotEmpty) _continueSearch(targets);
  }

  void _continueSearch(List<Site> sites) {
    final emby = sites.where((site) => identical(site, _embySearchTarget)).firstOrNull;
    final targets = sites.where((site) => !identical(site, emby)).toList();
    final pages = {
      for (final site in targets) site.key: _searchNextPages[searchGroupKeyForSite(site.key)]?.page ?? 1,
    };
    _cancelSearchStream();
    final token = _searchCancelToken = SearchCancelToken(allowJavaFirewallRecovery: true);
    setState(() {
      _errorMessage = null;
      _searchNotice = null;
      _searchPending = true;
      _searchLoadingMore = pages.values.any((page) => page > 1);
      _searchCompleted = 0;
      _searchTotal = sites.length;
    });
    try {
      _listenToSearch(searchWithEmby(engine: ref.read(searchEngineProvider), sites: targets,
        pages: pages, emby: emby, repo: ref.read(embyRepositoryProvider), query: _submittedSearch,
        cancel: token, videos: _searchEmbyVideos), generation: _contentGeneration,
        identity: _currentSiteIdentity());
    } catch (error) {
      setState(() {
        _searchPending = false;
        _searchLoadingMore = false;
        _searchNotice = '搜索失败：$error';
      });
    }
  }

  void _stopSearch({bool pausePaging = true}) {
    setState(() {
      ++_contentGeneration;
      _cancelSearchStream();
      _searchStopped = pausePaging;
      _isLoading = false;
      _searchNotice = '搜索已停止，已返回 ${_items.length} 部';
    });
  }

  /// 只合并本轮检索的批次；失败站点重试时保留已有结果和去重键。
  void _listenToSearch(
    Stream<SearchBatch> stream, {
    required int generation,
    required String? identity,
  }) {
    // 首轮仍按相关度排序；续页和重试只追加，避免新命中把已浏览的卡片挤走。
    final ranked = _items.isEmpty ? RankedSearchResults(_submittedSearch) : null;
    final seen = _items.map(searchItemKey).toSet();
    _searchSub = stream.listen(
      (batch) {
        if (!_acceptContent(generation, identity)) return;
        final key = searchGroupKeyForSite(batch.site.key);
        final before = _items.length;
        if (ranked != null) {
          ranked.addAll(batch.items);
          _items = ranked.items;
        } else {
          final added = <VodItem>[];
          appendUniqueSearchItems(added, seen, batch.items);
          if (added.isNotEmpty) _items = [..._items, ...added];
        }
        final addedCount = _items.length - before;
        final shown = (_searchResponded[key]?.count ?? 0) + addedCount;
        if (addedCount > 0) {
          _searchHitGroups = null;
          final groupKey = searchSiteGroupKey(batch.items.first);
          _searchFirstHits.putIfAbsent(groupKey, () => _searchFirstHits.length);
        }
        setState(() {
          _searchCompleted = batch.completed;
          _searchTotal = batch.total;
          final error = batch.error;
          if (error == null) {
            _failedSearchSites.remove(key);
            final page = batch.page;
            final received = (_searchNextPages[key]?.received ?? 0) + batch.items.length;
            // 仅有 hasNext 时没有确定的终点，不能靠重复页一直推进。
            final repeatedPageCanAdvance = page != null && page.hasNext == null &&
                (page.pageCount <= 1 || page.returned == page.requested);
            if (batch.items.isNotEmpty && page != null && page.hasMore(received) &&
                (addedCount > 0 || repeatedPageCanAdvance)) {
              _searchNextPages[key] = (site: batch.site, page: page.requested + 1, received: received);
            } else {
              // 空页、末页或无法确认前进的重复页均停止续页。
              _searchNextPages.remove(key);
            }
            if (shown == 0 && _searchSiteGroupKey == key) _searchSiteGroupKey = null;
          } else {
            _failedSearchSites[key] = (site: batch.site, error: error);
          }
          _searchResponded[key] = SearchSiteGroup(key: key, name: batch.site.name,
              count: shown, unavailable: error == null ? null : '检索失败：$error');
          _searchFailed = _failedSearchSites.length;
          final first = _failedSearchSites.values.firstOrNull;
          _firstSearchFailure = first == null ? null : '${first.site.name}：${first.error}';
          _searchNotice = first == null ? null : '$_searchFailed 个站点搜索失败；$_firstSearchFailure';
        });
      },
      onError: (Object error) {
        if (!_acceptContent(generation, identity)) return;
        setState(() {
          if (_items.isEmpty) {
            _errorMessage = '聚合搜索失败: $error';
          } else {
            _searchNotice = '部分搜索失败: $error';
          }
          _searchPending = false;
          _searchLoadingMore = false;
          _isLoading = false;
        });
      },
      onDone: () {
        if (!_acceptContent(generation, identity)) return;
        setState(() {
          _searchPending = false;
          _searchLoadingMore = false;
          _isLoading = false;
          if (_items.isEmpty && _searchResponded.isNotEmpty &&
              _searchFailed == _searchResponded.length) {
            _errorMessage = '搜索失败：$_firstSearchFailure';
          } else if (_searchFailed > 0 && _items.isEmpty) {
            _searchNotice =
                '其余站点无匹配，$_searchFailed 个站点搜索失败；$_firstSearchFailure';
          }
        });
        _searchSub = null;
        _maybeFillSearchPage();
      },
    );
  }

  TmdbCardPreview? _preloadCard(VodItem item, Site? site) {
    _finishCardPreview(_cardPreview);
    if (_classicAppearance) return null;
    final prefs = ref.read(settingsRepositoryProvider).appearancePreferences.tmdb;
    if (!prefs.cinematic || localConfigCenterUrlOf(item.content) != null) {
      return null;
    }
    final preview = _cardPreview = ref
        .read(tmdbRepositoryProvider)
        .preloadCard(item, prefs, allowPosterOnly: site?.usesCompanion != true);
    final pending = preview?.movie;
    if (preview != null && pending != null) {
      unawaited(pending.then((movie) {
        if (!mounted || movie == null || preview.cancelled ||
            _cinematicPage != null || !identical(_cardPreview, preview)) {
          return;
        }
        for (final image in <ImageProvider>[
          if (movie.backdrop case final backdrop?) tmdbArtworkImage(backdrop),
          if (movie.logo case final logo?) tmdbTitleLogoImage(logo),
        ]) {
          unawaited(precacheImage(image, context, onError: (_, _) {}));
        }
      }));
    }
    return preview;
  }

  void _finishCardPreview(TmdbCardPreview? preview) {
    preview?.cancel();
    if (identical(_cardPreview, preview)) _cardPreview = null;
  }

  bool _hasVodPlaybackOrShare(VodDetail detail) =>
      detail.sources.any((source) =>
          source.episodes.any((episode) => episode.url.trim().isNotEmpty)) ||
      extractNetdiskShareLinks(detail).isNotEmpty;

  bool _isSiteInformation(VodDetail detail) =>
      detail.item.action != null ||
      localConfigCenterUrlOf(detail.item.content) != null;

  bool _opensAsFilm(VodDetail detail, Site site, {required bool keepMetadata}) =>
      _hasVodPlaybackOrShare(detail) ||
      (!detail.item.isFolder && !_isSiteInformation(detail) &&
          detail.item.name.trim().isNotEmpty &&
          (keepMetadata || siteDetailPageCandidates(site, detail.item.id).isNotEmpty));

  Future<void> _searchByVodTitle(String title, {String? excludingSiteKey}) async {
    final keyword = DoubanRepository.searchKeyword(title).trim();
    if (keyword.isEmpty) {
      showAppMessage('站源未返回详情，也没有可搜索的片名', type: AppMessageType.warning);
      return;
    }
    _searchController.text = keyword;
    FocusScope.of(context).unfocus();
    await _handleSearch(keyword,
        forceAggregate: true, excludingSiteKey: excludingSiteKey);
  }

  /// 仅供既有的空详情 / 资源失效分支使用，手动与推荐搜索仍走原入口。
  Future<void> _searchOnResourceFailure(String title) async {
    final settings = ref.read(settingsRepositoryProvider).playerSettings;
    if (!settings.autoSearchOnResourceFailure) {
      showAppMessage('资源已失效或暂无可用详情，可手动按片名搜索',
          type: AppMessageType.warning);
      return;
    }
    await _searchByVodTitle(title);
  }

  void _searchCatalogItem(VodItem item) {
    if (item.isFolder || item.action?.trim().isNotEmpty == true ||
        item.name.trim().isEmpty) return;
    unawaited(_searchByVodTitle(item.name));
  }

  Future<void> _onItemClicked(VodItem item, {bool fromFavorites = false}) async {
    if (_searchBusy) _stopSearch(pausePaging: false);
    if (_isSearching) _searchFocusNode.unfocus();
    if (item.sourceType == VodSourceType.emby) {
      await _openEmbyCard(item, fromFavorites: fromFavorites);
      return;
    }
    final hasFavoriteSite = fromFavorites && item.siteKey?.isNotEmpty == true;
    // 豆瓣首页是导航层：点片不进详情，直接拿片名去已启用站源全局搜索（§17）
    if ((_home ? isBuiltinSite(_homepageSite) : _isDoubanHome) &&
        !_isSearching && !hasFavoriteSite) {
      final keyword = DoubanRepository.searchKeyword(item.name);
      _searchController.text = keyword;
      FocusScope.of(context).unfocus();
      await _handleSearch(keyword, forceAggregate: true);
      return;
    }
    if (hasFavoriteSite && _siteOfVod(item) == null) {
      showAppMessage('当前配置没有该收藏的站点，请切换到原配置',
          type: AppMessageType.warning);
      return;
    }
    final repo = ref.read(configRepositoryProvider);
    // 优先使用条目自带的 siteKey (跨站聚合搜索条目)，其次回退为当前选定站源
    Site? targetSite;
    if (item.siteKey != null && item.siteKey!.isNotEmpty) {
      final matches =
          repo.currentVodConfig.sites.where((s) => s.key == item.siteKey);
      if (matches.isNotEmpty) {
        targetSite = matches.first;
      }
    }
    targetSite ??= _home && !fromFavorites ? _homepageSite : repo.selectedSite;
    if (targetSite == null) return;

    // FongMi 语义：带 action 的条目（配置中心的扫码 / 填 cookie 设置项）不进详情，
    // 由站源自己弹窗处理，窗口经 SpiderDialogHost 呈现。
    final action = item.action;
    if (action != null) {
      await _runSiteAction(targetSite, action);
      return;
    }
    if (item.isFolder) {
      _contentGeneration++;
      _cancelSearchStream();
      _cancelCategoryRequest();
      _categoryLoadingMore = false;
      _folderReturnOffset =
          _gridScrollController.hasClients ? _gridScrollController.offset : 0;
      setState(() => _folderRoot = (
            site: targetSite!,
            item: item,
            extend: Map.unmodifiable(_filterExtendFor(_selectedCategory))
        ));
      return;
    }

    if (targetSite.api == 'catnode' && item.id.startsWith('msearch:')) {
      final keyword = DoubanRepository.searchKeyword(item.name);
      _searchController.text = keyword;
      FocusScope.of(context).unfocus();
      await _handleSearch(keyword, forceAggregate: true);
      return;
    }

    final clickedAt = DateTime.now();
    final generation = _contentGeneration;
    final keepMetadata = fromFavorites || _destination == CurtainDestination.catalog;
    final preview = _preloadCard(item, targetSite);

    try {
      final siteApi = ref.read(siteApiProvider);
      final detailSite = targetSite;
      final loaded = await loadWithDialog<VodDetail>(
        context: context,
        useLoadingGif: true,
        load: () => siteApi.runForegroundJavaRequest(detailSite,
          () => siteApi.fetchCardDetail(detailSite, item),
          operation: '打开 ${item.name}', isCancelled: () => !mounted),
      );
      if (!mounted || loaded.cancelled || generation != _contentGeneration) {
        return;
      }
      final returned = loaded.value;
      // 无播放线路的返回值也可能带标题；源弹窗接管时不再用占位详情遮挡它。
      if (targetSite.usesCompanion &&
          (returned == null || returned.sources.isEmpty)) {
        switch (await _awaitSiteFeedbackSince(clickedAt)) {
          case _SiteFeedback.dialog:
            // 登录 / 填写类弹窗：用户处理完后刷新列表，备注才会变成最新状态（#11）
            unawaited(_refreshAfterSiteDialogs(generation));
            return;
          case _SiteFeedback.toast:
            // 设置类条目只回一条提示（如「已切换为Java多线程」）：提示已由
            // SpiderDialogHost 呈现，不再叠一个说明框，直接刷新显示新状态（#11）
            _refreshListAfterSiteChange(generation);
            return;
          case _SiteFeedback.none:
            break;
        }
      }
      if (!mounted || generation != _contentGeneration) return;
      final detail = returned?.withCardFallbacks(item);
      if (detail != null && _opensAsFilm(detail, targetSite, keepMetadata: keepMetadata)) {
        await _showDetailDialog(detail, targetSite, preview: preview);
        return;
      }
      if (targetSite.usesCompanion && detail != null && _isSiteInformation(detail)) {
        showAppDialog<void>(
            context: context,
            builder: (_) => SiteInformationDialog(
                  item: detail.item,
                  onOpenUrl: ref.read(installerLauncherProvider).openUrl,
                ));
        return;
      }
      await _searchOnResourceFailure(item.name);
    } catch (e) {
      if (!mounted || generation != _contentGeneration) return;
      if (e is SpiderCallException &&
          (e.stage == 'empty' || e.stage == 'interaction') &&
          await _awaitSiteDialogSince(clickedAt)) {
        unawaited(_refreshAfterSiteDialogs(generation));
        return;
      }
      if (!mounted || generation != _contentGeneration) return;
      if (e is VodDetailNotFound || (e is SpiderCallException && e.stage == 'empty')) {
        await _searchOnResourceFailure(item.name);
        return;
      }
      showAppMessage('获取详情失败: $e', type: AppMessageType.error);
    } finally {
      _finishCardPreview(preview);
    }
  }

  /// 片名归一化：去掉「第二季」/年份括号/空白与常见标点，用来判断「是不是同一部片」。
  String _ratingTitleKey(String title) {
    final normalized = DoubanRepository.searchKeyword(title).toLowerCase();
    return normalized.replaceAll(RegExp(r'[\s·：:，,。.、\-—_]+'), '');
  }

  /// 拉「评分盲开」的候选：豆瓣 Top250（不够再补热播电影）。
  ///
  /// 为什么用豆瓣榜单：它是全站唯一「每部片都带 10 分制评分」的候选池；站源首页的
  /// `vod_score` 时有时无，直接拿它当池子会出现「点了挑不出来」。豆瓣只当导航层
  /// （与点豆瓣卡片同一合规口径），真正打开的是站源条目。
  ///
  /// 整体只给 [budget] 这么久：点了按钮用户站在那儿等，超过这个时间宁可少挑几部，
  /// 也不能让人对着「正在挑片…」发呆。
  Future<List<VodItem>> _loadRatingCandidates() async {
    final douban = ref.read(doubanRepositoryProvider);
    final items = <VodItem>[];
    final deadline = DateTime.now().add(_ratingPickBudget);
    Object? failure;
    for (final collection in const <String>['movie_top250', 'movie_hot']) {
      try {
        for (var page = 0; page < 2; page++) {
          final remaining = deadline.difference(DateTime.now());
          if (remaining <= Duration.zero) break;
          final result = await douban
              .fetchPage(collection,
                  start: page * _ratingPickPageSize,
                  count: _ratingPickPageSize)
              .timeout(remaining);
          items.addAll(result.items.map((item) => item.toVodItem()));
          if (!result.hasMore) break;
        }
      } catch (e) {
        failure ??= e;
      }
      // Top250 已经拿到候选就不再打热播接口，省一次请求。
      if (items.isNotEmpty) break;
    }
    if (items.isNotEmpty) return items;
    throw RatingPickUnavailable(
        failure == null ? '豆瓣榜单没有返回内容' : '$failure');
  }

  /// 在已配置站源里按片名找同一部片：等第一个「归一化片名完全一致」的结果。
  ///
  /// 只等 [budget]：盲开是「点一下就去」的操作，不能让用户对着转圈等几十个站源全部
  /// 返回；超时当没找到，界面退回按片名检索。
  Future<VodItem?> _locateVodByTitle(String title,
      {Duration budget = const Duration(seconds: 8)}) async {
    final sites = _aggregateSearchTargets();
    final keyword = DoubanRepository.searchKeyword(title);
    if (sites.isEmpty || keyword.isEmpty) return null;
    final target = _ratingTitleKey(title);
    final token = SearchCancelToken();
    final found = Completer<VodItem?>();
    final sub = ref
        .read(searchEngineProvider)
        .searchAllIncremental(sites, keyword, cancelToken: token)
        .listen(
      (batch) {
        for (final item in batch.items) {
          if (!found.isCompleted && _ratingTitleKey(item.name) == target) {
            found.complete(item);
            return;
          }
        }
      },
      onError: (Object _) {},
      onDone: () {
        if (!found.isCompleted) found.complete(null);
      },
    );
    try {
      return await found.future.timeout(budget, onTimeout: () => null);
    } finally {
      token.cancel();
      await sub.cancel();
    }
  }

  /// 条目所属站源（跨站聚合搜索的条目自带 siteKey）；找不到返回 null。
  Site? _siteOfVod(VodItem item) {
    final siteKey = item.siteKey ?? '';
    if (siteKey.isEmpty) return null;
    for (final site
        in ref.read(configRepositoryProvider).currentVodConfig.sites) {
      if (site.key == siteKey) return site;
    }
    return null;
  }

  /// 打开站源条目的详情弹窗（评分盲开复用「点卡片 → 详情」的同一条链路）。
  Future<void> _openVodDetail(VodItem item, Site site) async {
    final generation = _contentGeneration;
    final preview = _preloadCard(item, site);
    try {
      final loaded = await loadWithDialog<VodDetail>(
        context: context,
        useLoadingGif: true,
        label: '正在打开《${item.name}》…',
        load: () => ref.read(siteApiProvider).runForegroundJavaRequest(site,
          () => ref.read(siteApiProvider).fetchCardDetail(site, item),
          operation: '打开 ${item.name}', isCancelled: () => !mounted),
      );
      if (!mounted || loaded.cancelled || generation != _contentGeneration) {
        return;
      }
      final detail = loaded.value?.withCardFallbacks(item);
      if (detail == null || !_opensAsFilm(detail, site, keepMetadata: true)) {
        await _searchOnResourceFailure(item.name);
        return;
      }
      await _showDetailDialog(detail, site, preview: preview);
    } catch (e) {
      if (!mounted || generation != _contentGeneration) return;
      if (e is VodDetailNotFound || (e is SpiderCallException && e.stage == 'empty')) {
        await _searchOnResourceFailure(item.name);
        return;
      }
      showAppMessage('评分盲开失败：$e', type: AppMessageType.error);
    } finally {
      _finishCardPreview(preview);
    }
  }

  /// 评分盲开：把挑中的条目落到站源上打开详情。
  ///
  /// 豆瓣条目没有 siteKey、不能直接取详情，所以先按片名在站源里找同名条目；
  /// 真找不到就退回既有的「按片名检索」界面，让用户从同名 / 近似结果里挑一条。
  Future<void> _openRatingPick(VodItem picked) async {
    final sites = ref.read(configRepositoryProvider).currentVodConfig.sites;
    if (sites.isEmpty) {
      showAppMessage('评分盲开：还没有配置影视源，先添加站源再试',
          type: AppMessageType.warning);
      return;
    }
    final ownSite = _siteOfVod(picked);
    if (ownSite != null && !isBuiltinSite(ownSite)) {
      await _openVodDetail(picked, ownSite);
      return;
    }
    final match = await _locateVodByTitle(picked.name);
    if (!mounted) return;
    final matchSite = match == null ? null : _siteOfVod(match);
    if (match != null && matchSite != null) {
      await _openVodDetail(match, matchSite);
      return;
    }
    final keyword = DoubanRepository.searchKeyword(picked.name);
    showAppMessage(
        '评分盲开：选中的《${picked.name}》没有同名站源条目，已按片名检索',
        type: AppMessageType.warning);
    _searchController.text = keyword;
    FocusScope.of(context).unfocus();
    await _handleSearch(keyword);
  }

  /// 触发站源动作；载荷返回带 msg 的结果时直接提示（弹窗类结果由 SpiderDialogHost 呈现）。
  Future<void> _runSiteAction(Site site, String action) async {
    final startedAt = DateTime.now();
    final generation = _contentGeneration;
    final feedback = SpiderDialogHost.beginAction(context);
    try {
      final raw = await ref.read(siteApiProvider).performAction(site, action);
      if (!mounted || generation != _contentGeneration) return;
      final webUrl = _actionWebUrl(raw);
      if (webUrl != null) {
        feedback?.complete(hasResult: true);
        await showAppDialog<void>(
          context: context,
          builder: (_) => SiteInformationDialog(
            item: VodItem(
                id: action,
                name: '${site.name} · 网页配置',
                pic: '',
                content: '在本机浏览器中打开设置。保存后返回并关闭此窗口，即可刷新站点。\n\n$webUrl'),
            webUrl: webUrl,
            onOpenUrl: ref.read(installerLauncherProvider).openUrl,
          ),
        );
        _refreshListAfterSiteChange(generation);
        return;
      }
      final msg = _actionMessage(raw);
      feedback?.complete(hasResult: msg != null);
      if (mounted && msg != null) showAppMessage(msg);
    } catch (e) {
      feedback?.complete(hasResult: true);
      if (mounted && generation == _contentGeneration) {
        showAppMessage('站源操作失败: $e', type: AppMessageType.error);
      }
      return;
    } finally {
      feedback?.abandon();
    }
    if (!mounted) return;
    // 动作改了站源状态（登录 / 设置）：弹窗类等用户关掉后再刷新，其余立刻刷新
    if (site.usesCompanion &&
        await _awaitSiteFeedbackSince(startedAt) == _SiteFeedback.dialog) {
      unawaited(_refreshAfterSiteDialogs(generation));
    } else {
      _refreshListAfterSiteChange(generation);
    }
  }

  /// 等本轮载荷弹窗全部关闭后刷新当前列表；期间用户切走（generation 变化）则不刷新。
  Future<void> _refreshAfterSiteDialogs(int generation) async {
    final channel = ref.read(companionUiChannelProvider);
    if (channel.openDialogCount > 0) {
      try {
        await channel.events.firstWhere((_) => channel.openDialogCount == 0);
      } on StateError {
        return; // 通道已释放
      }
    }
    _refreshListAfterSiteChange(generation);
  }

  void _refreshListAfterSiteChange(int generation) {
    if (!mounted || generation != _contentGeneration || _isSearching) return;
    _reloadCurrentView();
  }

  /// 原地刷新当前视图：文件夹浏览中刷新该层，否则重拉当前分类。
  void _reloadCurrentView() {
    if (_isSearching && _embyCatalog != null) _exitSearchToCatalog();
    if (_home || _libraryOpen) ref.read(embyRepositoryProvider).refreshed();
    if (_libraryOpen) return;
    if (_embyCatalog case final catalog?) {
      catalog.repo.clearMediaCache();
      catalog.repo.refreshed();
      unawaited(catalog.refresh(keepRows: true));
      return;
    }
    _cardPreview?.cancel();
    _leaveCatalogDetail();
    final folder = _folderBrowserKey.currentState;
    if (folder != null) {
      folder.refresh();
    } else if (_home) {
      unawaited(_loadHomepage(forceRefresh: true));
    } else {
      loadSiteData(
          category: _selectedCategory,
          preserveCategories: true,
          forceRefresh: true);
    }
  }

  static String? _actionWebUrl(String raw) {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (decoded is! Map || decoded['web'] == null) return null;
    final web = decoded['web'];
    final value = web is Map ? web['url'] : null;
    final uri = value is String ? Uri.tryParse(value.trim()) : null;
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('网页配置地址无效，仅支持 HTTP 或 HTTPS 地址');
    }
    return uri.toString();
  }

  static String? _actionMessage(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final msg = '${decoded['msg'] ?? decoded['toast'] ?? ''}'.trim();
        return msg.isEmpty ? null : msg;
      }
    } on FormatException {
      // 非 JSON 的纯文本结果按原样提示
      return raw.trim();
    }
    return null;
  }

  /// [since] 之后是否有载荷弹窗出现。
  Future<bool> _awaitSiteDialogSince(DateTime since) async =>
      await _awaitSiteFeedbackSince(since) == _SiteFeedback.dialog;

  /// [since] 之后载荷给了什么反馈：弹窗优先，其次 Toast。弹窗 / Toast 事件经合并与长轮询
  /// 才到达，可能晚于 RPC 响应，所以最多再等 [wait]；收到 Toast 后再等 [toastGrace]，
  /// 防止「先提示、后弹窗」时误判。
  Future<_SiteFeedback> _awaitSiteFeedbackSince(DateTime since,
      {Duration wait = const Duration(milliseconds: 800),
      Duration toastGrace = const Duration(milliseconds: 300)}) async {
    final channel = ref.read(companionUiChannelProvider);
    const step = Duration(milliseconds: 50);
    // 按轮次计时而非墙钟：生产环境等价，测试的 fake async 也能确定性地推进
    final maxTicks = wait.inMilliseconds ~/ step.inMilliseconds;
    final graceTicks = toastGrace.inMilliseconds ~/ step.inMilliseconds;
    int? toastTick;
    for (var tick = 0;; tick++) {
      final shownAt = channel.lastDialogShownAt;
      if (shownAt != null && !shownAt.isBefore(since)) {
        return _SiteFeedback.dialog;
      }
      final toastAt = channel.lastToastAt;
      if (toastAt != null && !toastAt.isBefore(since)) {
        toastTick ??= tick;
        if (tick - toastTick >= graceTicks) return _SiteFeedback.toast;
      }
      if (tick >= maxTicks) {
        return toastTick != null ? _SiteFeedback.toast : _SiteFeedback.none;
      }
      await Future<void>.delayed(step);
    }
  }

  /// 统一打开「详情 / 选集」弹窗。
  ///
  /// 同时记住起播来源：用户从选集里点某一集后，弹窗会先关闭、进入播放器；
  /// 退出播放器时应回到这个弹窗继续选集，而不是掉回首页。
  Future<void> _showDetailDialog(VodDetail detail, Site? site,
      {TmdbCardPreview? preview, _PlaybackTitleMatch? played, TmdbRouteScope? reuseScope}) {
    return _showDetailDialogWithCurrentEpisode(
      detail,
      site,
      currentEpisodeForDetail(
        // 关播后会话已清空：优先用保留副本，同站同片才命中。
        session: _detailSession(ref.read(activePlaybackSessionProvider)),
        vodId: detail.item.id,
        siteKey: site?.key,
      ),
      preview: preview,
      played: played,
      reuseScope: reuseScope,
    );
  }

  /// 打开弹窗并**显式**指定当前集：`null` 即零高亮，不再回落推断。
  Future<void> _showDetailDialogWithCurrentEpisode(
      VodDetail detail, Site? site, CurrentEpisode? currentEpisode,
      {TmdbCardPreview? preview, _PlaybackTitleMatch? played, TmdbRouteScope? reuseScope, EmbyDetailBinding? emby}) {
    final classic = _classicAppearance;
    final repo = ref.read(configRepositoryProvider);
    final favoriteItem = site == null
        ? detail.item
        : detail.item.copyWith(siteKey: site.key, siteName: site.name);
    final initialPrefs = ref.read(settingsRepositoryProvider)
        .appearancePreferences.tmdb;
    final initialMdblistPrefs = ref
        .read(settingsRepositoryProvider)
        .appearancePreferences
        .mdblist;
    var displayedPrefs = initialPrefs;
    final isMediaDetail = !detail.item.isFolder &&
        detail.item.action == null &&
        localConfigCenterUrlOf(detail.item.content) == null;
    final mediaDetails = isMediaDetail &&
        detail.sources.any((s) => s.episodes.isNotEmpty);
    final cinematicDetails = !classic && mediaDetails;
    final webPages = isMediaDetail && site != null && !_hasVodPlaybackOrShare(detail)
        ? siteDetailPageCandidates(site, detail.item.id)
        : const <Uri>[];
    final owner = repo.currentConfigIdentity;
    bool inCurrentConfig(HistoryRecord record) =>
        record.configIdentity == null || record.configIdentity == owner;
    final history = emby != null ? null : latestHistoryForDetail(
      repo.historyRecords.where(inCurrentConfig), vodId: detail.item.id, siteKey: site?.key,
    );
    final needsFilm = emby == null || emby.native.needsMetadata(detail.item, emby.backdrop);
    final needsEpisodes = emby == null || !classic && emby.data.missingEpisodes;
    final canSupplement = cinematicDetails || emby != null && isMediaDetail;
    final enrichTmdb = initialPrefs.cinematic && canSupplement && needsFilm;
    final initialTmdb = enrichTmdb ? ref.read(tmdbRepositoryProvider) : null;
    var detailScope = initialTmdb == null
        ? null
        : TmdbImageRouter.shared.openScope(reuse: preview?.route ?? reuseScope);
    TmdbMovie? displayedMatch = enrichTmdb &&
            _sameTitleMatch(played, detail.item, site?.key, initialPrefs)
        ? played!.movie
        : initialTmdb?.cachedForDetail(favoriteItem, initialPrefs,
            sources: detail.sources);
    var preloaded = enrichTmdb && displayedMatch == null &&
            (preview?.route == null || identical(preview?.route, detailScope))
        ? preview?.forDetail(favoriteItem, initialPrefs, sources: detail.sources)
        : null;
    if (preloaded == null) preview?.cancel();

    Future<TmdbMovie?> loadMetadata(
      TmdbRepository tmdb,
      TmdbPreferences prefs,
      CancelToken cancel,
      TmdbRouteScope? scope, {
      bool refresh = false,
    }) async {
      final TmdbMovie? matched;
      if (refresh) {
        matched = await tmdb.refresh(favoriteItem, prefs,
            sources: detail.sources, cancel: cancel, scope: scope);
      } else {
        final previewResult = await preloaded;
        if (cancel.isCancelled || displayedPrefs != prefs) return null;
        matched = previewResult ?? await tmdb.lookup(favoriteItem, prefs,
            sources: detail.sources, cancel: cancel, scope: scope);
      }
      if (!cancel.isCancelled && displayedPrefs == prefs && matched != null) {
        displayedMatch = matched;
      }
      return matched;
    }
    final sourceConfig = repo.currentVodConfig;
    final allowedSiteKeys = sourceConfig.searchableSites.map((site) => site.key).toSet();

    final detailSearch = site != null &&
            !isBuiltinSite(site) &&
            !detail.item.isFolder && detail.item.action == null &&
            localConfigCenterUrlOf(detail.item.content) == null &&
            sourceConfig.sites.any((source) => source.key == site.key) &&
            allowedSiteKeys.any((key) => key != site.key)
        ? CrossSiteSearchService(
            searchEngine: ref.read(searchEngineProvider),
            siteApi: ref.read(siteApiProvider),
          )
        : null;

    bool configStillMatches() =>
        mounted && identical(sourceConfig, repo.currentVodConfig);

    bool candidateStillAllowed(Site candidate) =>
        configStillMatches() && allowedSiteKeys.contains(candidate.key);

    Widget page(BuildContext _) => Consumer(builder: (context, detailRef, child) {
      final prefs = classic ? initialPrefs :
          detailRef.watch(appearancePreferencesProvider.select(
            (value) => value.valueOrNull?.tmdb,
          )) ??
          detailRef.read(settingsRepositoryProvider).appearancePreferences.tmdb;
      final mdblistPrefs = classic
            ? initialMdblistPrefs
            : detailRef.watch(
                    appearancePreferencesProvider.select(
                      (value) => value.valueOrNull?.mdblist,
                    ),
                  ) ??
                  detailRef
                      .read(settingsRepositoryProvider)
                      .appearancePreferences
                      .mdblist;
        final mdblist = mdblistPrefs.ratingsEnabled && cinematicDetails
            ? detailRef.read(mdblistRepositoryProvider)
            : null;
        final tmdb = prefs.cinematic && canSupplement && (needsFilm || needsEpisodes)
          ? detailRef.read(tmdbRepositoryProvider)
          : null;
      final scope = tmdb == null
          ? null
          : (detailScope ??= TmdbImageRouter.shared.openScope());
      final episodeCache = tmdb == null ? null : detailRef.read(_tmdbEpisodeCacheProvider);
      if (prefs != displayedPrefs) {
        displayedPrefs = prefs;
        preview?.cancel();
        preloaded = null;
        displayedMatch = null;
      }
      if (emby != null) {
        detailRef.watch(embyRepositoryProvider.select((r) => r.library.version));
        emby.sync();
        detailRef.listen(embyRepositoryProvider.select((repo) => repo.current), (_, account) {
          if (account == emby.owner || !context.mounted) return;
          if (classic) {
            Navigator.of(context).maybePop();
          } else {
            _leaveCatalogDetail();
          }
        });
      }
      final records = emby?.presentation.records ??
          detailRef.watch<List<HistoryRecord>>(historyProvider).where(inCurrentConfig);
      final playbackSession = emby != null ? null :
          _detailSession(detailRef.watch(activePlaybackSessionProvider));
      final latest = emby != null ? emby.presentation.historySelection?.resumeRecord
          : latestHistoryForDetail(records, vodId: detail.item.id, siteKey: site?.key) ?? history;
      final episode = emby != null ? currentEpisode : currentEpisodeForDetail(session: playbackSession,
          vodId: detail.item.id, siteKey: site?.key) ?? currentEpisode;
      return VodDetailDialog(
        // Keep the mounted detail and update its playback data when the player closes.
        // 原地换站时重建详情状态，不能沿用另一站的收藏、选集和分享链接。
        key: ValueKey(favoriteItem.favoriteIdentity),
        detail: detail,
        nativeDetail: emby?.native,
        siteDetailPages: webPages,
        sourceLabel: emby == null ? null : 'Emby',
        posterImage: emby?.poster,
        backdropImage: emby?.backdrop,
        extraActions: emby?.actions,
        isFavorite: emby?.favorite ?? repo.isFavorite(favoriteItem),
        currentEpisode: episode,
        lastWatched: latest,
        historySelection: emby != null ? emby.presentation.historySelection
            : latest == null ? null : _locateHistorySelection(detail, latest),
        episodeHistory: emby?.presentation.records ?? [for (final record in records)
          if (record.vodId == detail.item.id && record.siteKey == site?.key) record],
        failedLines: playbackSession != null && playbackSession.item.id == detail.item.id &&
            playbackSession.site?.key == site?.key ? playbackSession.failedLines : const {},
        onResumeHistory: emby == null ? _resumeHistoryRecord : emby.resume,
        cachedCinematicMetadata: displayedMatch ??= tmdb?.cachedForDetail(
            favoriteItem, prefs, sources: detail.sources),
        loadCinematicMetadata: tmdb == null || !needsFilm
            ? null
            : (cancel) => loadMetadata(tmdb, prefs, cancel, scope),
        reloadCinematicMetadata: tmdb == null || !needsFilm
            ? null
            : (cancel) => loadMetadata(tmdb, prefs, cancel, scope, refresh: true),
        loadCinematicSeason: tmdb == null || !needsEpisodes
            ? null
            : (id, season, cancel) =>
                tmdb.loadSeasonEpisodes(id, season, prefs, cancel: cancel, scope: scope),
        loadCinematicSeries: tmdb == null || !needsEpisodes
            ? null
            : (cancel, onMatched) {
              final series = emby?.data.video;
              if (series != null && series.type == 'Series' && series.tmdbId > 0) {
                return Future<TmdbSeriesIdentity?>.value((id: series.tmdbId,
                    seasonNumbers: emby!.native.seasonNumbers.values.toSet().toList()));
              }
              return tmdb.lookupEpisodeSeries(
                favoriteItem,
                prefs,
                sources: detail.sources,
                cancel: cancel,
                verified: displayedMatch,
                preview: preloaded == null ? null : preview,
                onMatched: (movie) {
                  if (displayedPrefs == prefs && displayedMatch == null &&
                      !cancel.isCancelled) {
                    displayedMatch = movie;
                    onMatched(movie);
                  }
                },
                scope: scope,
              );
            },
        cinematicEpisodeStill: episodeCache == null
            ? null
            : (url) => tmdbEpisodeStillImage(url, episodeCache, scope: scope),
        cinematicPreferences: tmdb == null ? null : prefs,
        tmdbScope: scope,
        loadDoubanMetadata: cinematicDetails && emby == null
            ? (cancel) => ref.read(doubanRepositoryProvider)
                .detailMetadataFor(detail.item, cancel: cancel)
            : null,
        loadDoubanBackdrops: cinematicDetails && emby == null
            ? (subject, cancel) => ref.read(doubanRepositoryProvider)
                .detailBackdropsFor(subject, cancel: cancel)
            : null,
        loadHotComments: cinematicDetails
            ? (cancel) => ref.read(doubanRepositoryProvider)
                .hotCommentsFor(detail.item, cancel: cancel)
            : null,
          loadMdblistRatings: mdblist == null
              ? null
              : (id, mediaType, cancel) => mdblist.ratingsFor(
                  tmdbId: id,
                  mediaType: mediaType,
                  cancel: cancel,
                ),
        onSearchRecommendation: mediaDetails ? (title) {
          _searchController.text = title;
          FocusScope.of(context).unfocus();
          unawaited(_handleSearch(title, forceAggregate: true));
        } : null,
        loadCrossSiteCandidates: detailSearch == null ? null : (target, token) async {
          if (!configStillMatches()) {
            return CrossSiteDetailSearchResult(status: CrossSiteSearchStatus.cancelled);
          }
          final cacheKey = (favoriteItem.siteKey, detail.item.id);
          final cached = _detailSiteChoices[cacheKey];
          if (cached != null &&
              identical(cached.configuration, sourceConfig) &&
              cached.allowedSiteKeys.length == allowedSiteKeys.length &&
              cached.allowedSiteKeys.containsAll(allowedSiteKeys) &&
              cached.result.status == CrossSiteSearchStatus.completed &&
              DateTime.now().difference(cached.cachedAt) < const Duration(minutes: 10)) {
            _detailSiteChoices.remove(cacheKey);
            _detailSiteChoices[cacheKey] = cached;
            return cached.result;
          }
          final result = await detailSearch.searchDetailCandidates(
            target: target.copyWith(siteKey: favoriteItem.siteKey),
            configuredSites: sourceConfig.sites,
            allowedSiteKeys: allowedSiteKeys,
            cancelToken: token,
            companionRunning: CompanionProcessManager().isRunning,
          );
          if (!configStillMatches()) {
            return CrossSiteDetailSearchResult(status: CrossSiteSearchStatus.cancelled);
          }
          if (!token.isCancelled && result.status != CrossSiteSearchStatus.cancelled) {
            _detailSiteChoices.removeWhere((_, entry) => !identical(entry.configuration, sourceConfig));
            _detailSiteChoices.remove(cacheKey);
            if (_detailSiteChoices.length >= 16) _detailSiteChoices.remove(_detailSiteChoices.keys.first);
            _detailSiteChoices[cacheKey] = _DetailSiteCandidates(
              sourceConfig,
              target.copyWith(siteKey: favoriteItem.siteKey),
              result,
              Set<String>.unmodifiable(allowedSiteKeys),
              DateTime.now(),
            );
          }
          return result;
        },
        loadCrossSiteCandidate: detailSearch == null ? null : (target, candidate, token) async {
          if (!candidateStillAllowed(candidate.site)) return null;
          final result = await detailSearch.loadDetailCandidate(
            target: target.copyWith(siteKey: favoriteItem.siteKey),
            candidate: candidate,
            cancelToken: token,
          );
          return candidateStillAllowed(candidate.site) ? result : null;
        },
        onOpenCrossSiteDetail: detailSearch == null ? null : (result, candidate) {
          if (candidateStillAllowed(candidate)) {
            unawaited(_showDetailDialogWithCurrentEpisode(result, candidate, null
                      ));
          }
        },
        onOpenUrl: ref.read(installerLauncherProvider).openUrl,
        onToggleFavorite: emby != null ? emby.toggleFavorite : () async {
          try {
            await repo.toggleFavorite(favoriteItem);
            return null;
          } on DataRestorePendingRestartException catch (error) {
            return error.message;
          } catch (_) {
            return '收藏保存失败，请稍后重试';
          }
        },
        onPlayEpisode: emby != null ? emby.select : (selection) {
          _playbackOriginDetail = detail;
          _playbackOriginSite = site;
          _playbackOriginTmdbScope = detailScope;
          final matched = displayedMatch;
          ref.read(_playbackTitleMatchProvider.notifier).state = matched == null
              ? null : (item: detail.item, siteKey: site?.key, settings: prefs,
                  movie: matched);
          unawaited(
              _startPlayEpisode(detail.item, selection, targetSite: site)
            );
          },
        );
      });
    return classic
        ? showAppDialog<void>(context: context, builder: page)
        : _presentCatalogDetail(page);
  }

  /// 播放器退出后恢复「选集弹窗」。只对「从详情弹窗起播」的会话生效；
  /// 从历史/直播等入口起播时来源为空，行为与以前一致（回主视图）。
  Future<void> _restorePlaybackOriginDetail() async {
    final origin = _embyOrigin;
    if (origin != null) {
      _embyOrigin = null;
      final pending = ref.read(_playbackDetailReturnPendingProvider.notifier);
      pending.state = true;
      try {
        await Future<void>.delayed(Duration.zero);
        if (mounted && ref.read(embyRepositoryProvider).current?.key == origin.owner &&
            ref.read(activePlaySpecProvider) == null &&
            ref.read(playbackIntentProvider) == null) {
          await _showEmbyDetail(origin.card, selectedId: origin.selected, cachedDetail: origin.detail);
        }
      } finally {
        if (pending.mounted) pending.state = false;
      }
      return;
    }
    final detail = _playbackOriginDetail;
    if (detail == null || _restoringDetailDialog) return;
    final site = _playbackOriginSite;
    final reuseScope = _playbackOriginTmdbScope;
    final played = ref.read(_playbackTitleMatchProvider);
    _playbackOriginDetail = null;
    _playbackOriginSite = null;
    _playbackOriginTmdbScope = null;
    ref.read(_playbackTitleMatchProvider.notifier).state = null;
    _restoringDetailDialog = true;
    final pending = ref.read(_playbackDetailReturnPendingProvider.notifier);
    pending.state = true;
    try {
      // 播放层先完成隐藏并恢复详情，交接期间不露出目录分类条。
      await Future<void>.delayed(Duration.zero);
      if (!mounted ||
          ref.read(activePlaySpecProvider) != null ||
          ref.read(playbackIntentProvider) != null ||
          _cinematicPage != null) {
        return;
      }
      await _showDetailDialog(detail, site, played: played, reuseScope: reuseScope);
    } finally {
      if (pending.mounted) pending.state = false;
      _restoringDetailDialog = false;
    }
  }

  /// 详情页选集播放（薄封装）：立意图 → 解析 → 启动，见 [startEpisodePlaybackWithIntent]。
  /// 管线与播放内切集共用（顶层 `_startEpisodePlayback` / `_switchEpisode`）。
  Future<void> _startPlayEpisode(VodItem item, EpisodeSelection selection,
          {Site? targetSite}) =>
      startEpisodePlaybackWithIntent(ref, item, selection,
          targetSite: targetSite);

  Future<({VodDetail? value, bool cancelled})> _loadDetailForHistory(
    HistoryRecord record,
    Site site, {
    required bool Function() isStale,
  }) async {
    final api = ref.read(siteApiProvider);
    // 只有需要重新解析的旧分集才必须先等 JAR；仅剩直链的记录保留原来的兜底。
    final needsJar = site.isJarSource && record.episodeUrl.isNotEmpty;
    var waiting = true;
    try {
      return await loadWithDialog<VodDetail>(
        context: context,
        useLoadingGif: true,
        label: '正在准备继续观看…',
        load: () async {
          if (needsJar) {
            await api.prepareHistorySite(site);
            if (!waiting || isStale() || record.vodId.isEmpty) {
              return null;
            }
          }
          try {
            final request = api.fetchDetail(site, vodId: record.vodId);
            // 已就绪的 JAR 详情请求遵循站源自身的 RPC 时限。
            return await (needsJar
                ? request
                : request.timeout(const Duration(seconds: 20)));
          } catch (_) {
            if (historyPushShare(record.vodId) != null) rethrow;
            // 详情不可用时仍可用该站点解析历史分集。
            return null;
          }
        },
      );
    } finally {
      waiting = false;
    }
  }

  /// 历史续播用：在详情里定位「记录里的那一条线路 + 那一集」。
  ///
  /// 优先按线路名匹配；线路改名了就找包含该集（直链优先、集名兜底）的线路；
  /// 都没有返回 null（调用方退回单集直链续播）。
  EpisodeSelection? _locateHistorySelection(
      VodDetail detail, HistoryRecord record) {
    if (detail.sources.isEmpty) return null;
    if (historyPushShare(record.vodId) != null) {
      final file = PushShareCatalog.locate(detail, record.episodeUrl, preferredLine: record.sourceName);
      if (file == null) return null;
      final line = detail.sources[file.line];
      return EpisodeSelection(episode: line.episodes[file.index], sourceName: line.name,
          episodes: line.episodes, index: file.index, sources: detail.sources,
          sourceIndex: file.line, resumeRecord: record);
    }
    var sourceIndex =
        detail.sources.indexWhere((s) => s.name == record.sourceName);
    if (sourceIndex < 0) {
      bool hasEpisode(PlayFrom source) => source.episodes.any((e) =>
          (record.episodeUrl.isNotEmpty && e.url == record.episodeUrl) ||
          e.name == record.episodeName);
      sourceIndex = detail.sources.indexWhere(hasEpisode);
    }
    if (sourceIndex < 0) return null;
    final source = detail.sources[sourceIndex];
    var episodeIndex = record.episodeUrl.isEmpty
        ? -1
        : source.episodes.indexWhere((e) => e.url == record.episodeUrl);
    if (episodeIndex < 0) {
      episodeIndex =
          source.episodes.indexWhere((e) => e.name == record.episodeName);
    }
    if (episodeIndex < 0) return null;
    return EpisodeSelection(
      episode: source.episodes[episodeIndex],
      sourceName: source.name,
      episodes: source.episodes,
      index: episodeIndex,
      sources: detail.sources,
      sourceIndex: sourceIndex,
      resumeRecord: record,
    );
  }

  Future<void> _searchHistoryInCurrentConfig(
    HistoryRecord record,
    ConfigRepository repo,
    bool Function() isStale,
  ) async {
    final config = repo.currentVodConfig;
    final target = VodItem(id: '', name: record.vodName, pic: '');
    final service = CrossSiteSearchService(
      searchEngine: ref.read(searchEngineProvider),
      siteApi: ref.read(siteApiProvider),
    );
    bool allowed(Site site) => !isStale() &&
        _aggregateSearchTargets().any((current) => identical(current, site));

    final choice = await showHistoryResumeDialog(
      context: context,
      repository: repo,
      record: record,
      search: (token) async {
        if (isStale()) {
          return CrossSiteDetailSearchResult(status: CrossSiteSearchStatus.cancelled);
        }
        final sites = _aggregateSearchTargets();
        final result = await service.searchDetailCandidates(
          target: target,
          configuredSites: config.sites,
          allowedSiteKeys: sites.map((site) => site.key).toSet(),
          excludeCurrentSiteKey: false,
          cancelToken: token,
          budget: sites.any((site) => site.usesCompanion)
              ? SearchEngine.companionSiteTimeout : SearchEngine.siteTimeout,
        );
        return isStale() ? CrossSiteDetailSearchResult(
          status: CrossSiteSearchStatus.cancelled,
        ) : result;
      },
      load: (candidate, token) async {
        if (!allowed(candidate.site)) return null;
        final detail = await service.loadDetailCandidate(
          target: target,
          candidate: candidate,
          excludeCurrentSiteKey: false,
          cancelToken: token,
        );
        return allowed(candidate.site) ? detail : null;
      },
    );
    if (choice == null || !allowed(choice.site)) return;
    ref.read(_playbackTitleMatchProvider.notifier).state = null;
    _playbackOriginDetail = choice.detail;
    _playbackOriginSite = choice.site;
    _playbackOriginTmdbScope = null;
    await startEpisodePlaybackWithIntent(
      ref, choice.detail.item, choice.selection, targetSite: choice.site,
    );
  }

  Future<void> _resumeHistoryRecord(HistoryRecord record) async {
    if (record.isEmby) {
      final activity = ref.read(_embyActivityProvider);
      if (record.siteKey != 'emby:${activity.ownerKey}') return;
      final video = activity.videos[record.vodId];
      if (video != null) await _openEmbyActivity(video);
      return;
    }
    final detached = ref.read(detachedPlaybackCoordinatorProvider);
    final repo = ref.read(configRepositoryProvider);
    final isPlaybackStale = _playbackRequestStaleGuard(ref);
    final generation = _contentGeneration;
    bool isStale() => generation != _contentGeneration || isPlaybackStale();
    if (needsHistorySearch(record, repo.currentConfigIdentity, repo.currentVodConfig)) {
      await _searchHistoryInCurrentConfig(record, repo, isStale);
      return;
    }
    if (await detached.focusMatching(
          record.configIdentity ?? repo.currentConfigIdentity, record.siteKey, record.vodId,
        ) || isStale()) {
      return;
    }
    ref.read(_playbackTitleMatchProvider.notifier).state = null;
    Site? site;
    if (record.siteKey != null && record.siteKey!.isNotEmpty) {
      final matches =
          repo.currentVodConfig.sites.where((s) => s.key == record.siteKey);
      if (matches.isNotEmpty) site = matches.first;
    }

    if (site == null &&
        record.episodeUrl.isNotEmpty &&
        !(Uri.tryParse(record.episodeUrl)?.hasScheme ?? false)) {
      showAppMessage('原站源已不可用，请重新导入配置后续播', type: AppMessageType.error);
      return;
    }

    // 先按「详情 + 选集」续播：历史记录只存了单集信息，走直链会没有播放会话——
    // 播放页没有上一集 / 下一集 / 选集抽屉，退出后也回不到详情页（2026-10-22 反馈）。
    // 详情拿不到（站源已删 / 只剩直链）时再退回下面的单集直链续播。
    if (site != null &&
        (record.vodId.isNotEmpty ||
            (site.isJarSource && record.episodeUrl.isNotEmpty))) {
      final ({VodDetail? value, bool cancelled}) loaded;
      try {
        loaded = await _loadDetailForHistory(record, site, isStale: isStale);
      } catch (error) {
        if (!isStale()) {
          showAppMessage(
            playResolveFailureText(error),
            type: AppMessageType.error,
          );
        }
        return;
      }
      if (loaded.cancelled || isStale()) return;
      final detail = loaded.value;
      if (detail != null) {
        final selection = _locateHistorySelection(detail, record);
        if (selection != null) {
          // 退出播放器后回到「选集详情」而不是首页。
          _playbackOriginDetail = detail;
          _playbackOriginSite = site;
          _playbackOriginTmdbScope = null;
          await startEpisodePlaybackWithIntent(
            ref,
            historyPushShare(record.vodId) == null ? detail.item : detail.item.copyWith(name: record.vodName),
            selection,
            targetSite: site,
          );
          return;
        }
      }
    }
    if (historyPushShare(record.vodId) != null) {
      showAppMessage('分享中已找不到原文件，请重新选择分享文件', type: AppMessageType.error);
      return;
    }
    _playbackOriginDetail = null;
    _playbackOriginSite = null;
    _playbackOriginTmdbScope = null;

    MediaPlaySpec? resolvedSpec;
    if (record.episodeUrl.isNotEmpty) {
      try {
        final resolved = await PlaybackResolutionBudget(
          PlaybackResolutionBudget.singleLine, isCurrent: () => !isStale(),
        ).resolve((request) => ref.read(siteApiProvider).resolvePlayback(
          site,
          id: record.episodeUrl,
          flag: record.sourceName,
          parses: repo.currentVodConfig.parsesFor(site),
          parseEngine: ref.read(parseEngineProvider),
          request: request,
        ));
        if (resolved.url.isNotEmpty) {
          resolvedSpec = resolved;
        }
      } catch (e) {
        if (isStale()) return;
        if (site?.usesCompanion ?? false) {
          if (mounted) {
            showAppMessage(playResolveFailureText(e),
                type: AppMessageType.error);
          }
          return;
        }
      }
    }
    if (isStale()) return;
    final playUrl = resolvedSpec?.url ?? record.playUrl;
    if (playUrl.isEmpty) {
      if (mounted) {
        showAppMessage('该记录缺少可用播放地址，无法续播', type: AppMessageType.error);
      }
      return;
    }

    final playSpec = MediaPlaySpec(
      url: playUrl,
      headers: resolvedSpec?.headers ?? site?.header,
      subtitles: resolvedSpec?.subtitles ?? const [],
      title: '${record.vodName} - ${record.episodeName} (${record.sourceName})',
      trackPreferenceKey: trackPreferenceKey(
        siteIdentity: site == null
            ? record.siteKey ?? ''
            : HomeSitePreference.requestIdentity(site),
        vodId: record.vodId,
        sourceName: record.sourceName,
      ),
      startPosition: record.resumePosition,
    );

    // 置顶并刷新最近观看时间与最新直链，进度原样保留
    unawaited(
      repo.addHistory(
        record.copyWith(
          playUrl: playUrl,
          timestamp: DateTime.now().millisecondsSinceEpoch,
        ),
      ),
    );

    // 历史续播不建立剧集会话；作废旧会话与自动换线状态，避免旧候选抢播放。
    _playbackSessionEpoch++;
    ref.read(activePlaybackSessionProvider.notifier).state = null;
    ref.read(autoLineSwitchProvider).disarm();
    await _launchPlayback(ref, playSpec, historyRecordId: record.id);
  }

  void _recordStartupEntry(StartupEntry entry) {
    unawaited(ref.read(settingsRepositoryProvider).recordLastEntry(entry));
  }

  Future<void> _showLiveWorkspace() async {
    _leaveEmbyCatalog();
    _searchFocusNode.unfocus();
    _leaveCatalogDetail();
    _liveFavoriteGeneration++;
    final spec = ref.read(activePlaySpecProvider);
    if (_livePlayingIndex(spec, ref.read(liveRuntimeProvider)) >= 0) {
      if (!await _restorePlayerWindow(ref) || !mounted ||
          !identical(spec, ref.read(activePlaySpecProvider))) return;
      if (_autoLivePreview(ref)) {
        ref.read(_livePreviewProvider.notifier).state = true;
      } else {
        ++_liveLaunchSerial;
        ref.read(_livePreviewProvider.notifier).state = false;
        unawaited(ref.read(playerEngineProvider).stop());
        ref.read(activePlaySpecProvider.notifier).state = null;
      }
    }
    setState(() => _liveNavigationActive = true);
    _recordStartupEntry(StartupEntry.live);
  }

  void _leaveLiveWorkspace() {
    if (!_liveNavigationActive) return;
    _liveWorkspaceGeneration++;
    setState(() => _liveNavigationActive = false);
    final preview = ref.read(_livePreviewProvider.notifier);
    if (preview.state) {
      if (ref.read(activePlaySpecProvider) != null) {
        _liveLaunchSerial++;
        unawaited(ref.read(playerEngineProvider).stop());
        ref.read(activePlaySpecProvider.notifier).state = null;
      }
      preview.state = false;
    }
    ref.read(liveEntryLoadingProvider.notifier).state = false;
    _recordStartupEntry(StartupEntry.vod);
    if (_startupLiveEntryPending) {
      _startupLiveEntryPending = false;
      unawaited(_home ? _loadHomepage() : loadSiteData());
    }
  }

  Future<void> _playWorkspaceChannel(Live live, {bool preview = false, bool fullscreen = false}) async {
    final generation = ++_liveWorkspaceGeneration;
    final active = ref.read(activePlaySpecProvider);
    final runtime = ref.read(liveRuntimeProvider);
    final activeIndex = _livePlayingIndex(active, runtime);
    final liveRepository = ref.read(liveRepositoryProvider);
    final source = liveRepository.sourceHistory.active;
    final config = ref.read(configRepositoryProvider).currentVodConfig;
    final inline = ref.read(_livePreviewProvider.notifier);
    final loading = ref.read(liveEntryLoadingProvider.notifier);
    final blocking = !preview && active == null;
    loading.state = blocking;
    bool stale() => !mounted || !_liveNavigationActive ||
        generation != _liveWorkspaceGeneration || (blocking && !loading.state) ||
        liveRepository.sourceHistory.active != source ||
        !identical(ref.read(configRepositoryProvider).currentVodConfig, config);
    if (activeIndex >= 0 && runtime!.sourceLocation == source &&
        runtime.channels[activeIndex].key == live.key &&
        live.playbackMode == null) {
      inline.state = preview;
      if (fullscreen) _makeLiveFullscreen();
      return;
    }
    if (live.playbackMode != null) {
      final choices = ref.read(livePlaybackChoicesProvider.notifier);
      choices.state = {...choices.state}..remove(live.url);
    }
    try {
      List<Live> channels;
      final repo = ref.read(configRepositoryProvider);
      final sourceUrl = repo.currentWindowConfig.lastConfigUrl;
      try {
        channels = [...(await liveRepository.load(
          config.lives, baseUri: sourceUrl == null ? null : Uri.tryParse(sourceUrl),
        )).channels];
      } catch (_) {
        channels = runtime?.sourceLocation == source
            ? [...?runtime?.channels]
            : [];
      }
      if (stale()) return;
      var index = channels.indexWhere((entry) => entry.key == live.key);
      if (index < 0) {
        // Explicit direct playback is not necessarily part of the catalog.
        if (preview || fullscreen || live.playbackMode == null) return;
        index = channels.length;
        channels.add(live);
      } else {
        channels[index] = live;
      }
      if (preview) inline.state = true;
      if (await _startLiveChannel(ref, channels, index, isStale: stale,
          keepSettingsOpen: preview) && !stale()) {
        inline.state = preview;
        if (fullscreen) _makeLiveFullscreen();
      }
    } finally {
      if (mounted && generation == _liveWorkspaceGeneration) loading.state = false;
    }
  }

  void _makeLiveFullscreen() {
    final window = ref.read(windowManagerProvider);
    if (!window.isFullScreenNotifier.value) unawaited(window.toggleFullScreen());
  }

  double? _liveUnmutedVolume;

  void _toggleLivePreviewMute(MpvPlayerEngine engine) {
    final volume = engine.volume;
    if (volume > 0) _liveUnmutedVolume = volume;
    final restore = _liveUnmutedVolume ??
        ref.read(settingsRepositoryProvider).playerSettings.defaultVolume;
    unawaited(engine.setVolume(volume > 0 ? 0 : (restore > 0 ? restore : 100)));
  }

  Future<void> _openLivePreviewPip(MediaPlaySpec spec) async {
    final inline = ref.read(_livePreviewProvider.notifier);
    bool isSameSession() => mounted && _liveNavigationActive &&
        identical(ref.read(activePlaySpecProvider), spec);
    if (!inline.state || !isSameSession()) return;
    inline.state = false;
    try {
      await ref.read(windowManagerProvider).enterPip();
    } catch (_) {
      if (isSameSession()) {
        inline.state = true;
        showAppMessage('暂时无法进入画中画', type: AppMessageType.error);
      }
    }
  }

  Widget _buildLiveWorkspace(VodConfig config) {
    final fav = _liveFavoriteActions(ref);
    final engine = ref.watch(playerEngineProvider);
    final spec = ref.watch(activePlaySpecProvider);
    final runtime = ref.watch(liveRuntimeProvider);
    final index = _livePlayingIndex(spec, runtime);
    final showPreview = ref.watch(_livePreviewProvider) && index >= 0;
    final autoPreview = ref.watch(_autoLivePreviewProvider).valueOrNull ?? _autoLivePreview(ref);
    final previewRequest = ref.watch(_livePreviewReturnProvider);
    final sourceUrl = ref.read(configRepositoryProvider).currentWindowConfig.lastConfigUrl;
    final settings = ref.read(settingsRepositoryProvider).playerSettings;
    final liveRepository = ref.watch(liveRepositoryProvider);
    final epgRepository = ref.watch(epgRepositoryProvider);
    final preview = showPreview && engine.runtimeType == MpvPlayerEngine
        ? ValueListenableBuilder(
            valueListenable: engine.embeddedSession,
            builder: (context, session, _) => session == null
                ? Video(controller: engine.videoController, controls: NoVideoControls)
                : Texture(textureId: session.textureId),
          )
        : null;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _leaveLiveWorkspace},
      child: Focus(
        autofocus: true,
        child: StreamBuilder<PlaybackStatus>(
          stream: showPreview ? engine.statusStream : null,
          builder: (context, _) => StreamBuilder<double>(
            stream: showPreview ? engine.volumeStream : null,
            builder: (context, _) => LiveChannelsDialog.page(
              key: const ValueKey('desktop-live-workspace'),
              autoPreview: autoPreview,
              previewRequest: previewRequest,
              lives: config.lives,
              repository: liveRepository,
              epgRepository: epgRepository,
              baseUri: sourceUrl == null ? null : Uri.tryParse(sourceUrl),
              favoritedKeys: fav.keys,
              onToggleFavorite: fav.toggle,
              autoDetectDirectMode: settings.autoDetectLiveDirectMode,
              browserHeaderFallbacks: settings.browserHeaders,
              onManage: () => openSettingsPage(ref, section: SettingsSection.liveSources),
              onPlayLive: (live) => unawaited(_playWorkspaceChannel(live)),
              onPreview: (live) => unawaited(_playWorkspaceChannel(live, preview: true)),
              onFullscreen: (live) => unawaited(_playWorkspaceChannel(live, fullscreen: true)),
              previewChannel: showPreview ? runtime!.channels[index] : null,
              preview: preview,
              previewControls: showPreview ? LiveWorkspacePreviewControls(
                playing: engine.status == PlaybackStatus.playing,
                muted: engine.volume <= 0,
                onTogglePlayback: () => unawaited(
                  engine.status == PlaybackStatus.playing ? engine.pause() : engine.resume(),
                ),
                onToggleMute: () => _toggleLivePreviewMute(engine),
                onPictureInPicture: () => unawaited(_openLivePreviewPip(spec!)),
              ) : null,
            ),
          ),
        ),
      ),
    );
  }

  void _showPushDialog() => _showPushStreamDialog(context, ref);

  Future<void> _playLiveFavorite(Live favorite) async {
    if (!mounted) return;
    final generation = ++_liveFavoriteGeneration;
    final epoch = _playbackSessionEpoch;
    final repo = ref.read(configRepositoryProvider);
    final config = repo.currentVodConfig;
    final siteKey = repo.selectedSite?.key;
    bool staleContext() =>
        !mounted ||
        generation != _liveFavoriteGeneration ||
        !identical(config, repo.currentVodConfig) ||
        siteKey != repo.selectedSite?.key;

    // 本机服务收藏的旧 URL 必须先经过当前服务校验，不能作为换台备用快照。
    final favorites = repo.liveFavorites
        .where((channel) => !LiveSource.isServiceChannel(channel))
        .toList(growable: false);
    var channels = favorites;
    var index = favorites.indexWhere((channel) => channel.key == favorite.key);
    var lineIndex = 0;
    if (index < 0) {
      channels = [favorite];
      index = 0;
    }
    if (LiveSource.isServiceChannel(favorite)) {
      try {
        final current = await ref
            .read(liveRepositoryProvider)
            .resolveServiceFavorite(favorite);
        channels = [current];
        index = 0;
        final line = current.lines.indexWhere((line) => line.url == favorite.url);
        lineIndex = line < 0 ? 0 : line;
      } catch (error) {
        if (!staleContext()) {
          showAppMessage(liveErrorMessage(error), type: AppMessageType.warning);
        }
        return;
      }
    } else if (!favorite.isScripted && (favorite.scriptKey?.isEmpty ?? true)) {
      try {
        final sourceUrl = repo.currentWindowConfig.lastConfigUrl;
        final catalog = await ref.read(liveRepositoryProvider).load(
              config.lives,
              baseUri: sourceUrl == null ? null : Uri.tryParse(sourceUrl),
            );
        final match = catalog.channels.indexWhere((channel) =>
            !channel.isScripted &&
            (channel.scriptKey?.isEmpty ?? true) &&
            channel.matchesKey(favorite.key));
        if (match >= 0) {
          channels = catalog.channels;
          index = match;
          final line = channels[index]
              .lines
              .indexWhere((line) => line.url == favorite.url);
          lineIndex = line < 0 ? 0 : line;
        }
      } catch (_) {
        // invariant: 当前目录不可用时，收藏快照仍可独立播放。
      }
    }
    if (staleContext() || epoch != _playbackSessionEpoch) return;
    await _startLiveChannel(ref, channels, index,
        lineIndex: lineIndex, isStale: staleContext);
  }

  @override
  Widget build(BuildContext context) {
    final page = _cinematicPage;
    final detailReturnPending = ref.watch(_playbackDetailReturnPendingProvider);
    return IndexedStack(
      sizing: StackFit.expand,
      index: page == null ? 0 : 1,
      children: [
        Offstage(
          offstage: detailReturnPending,
          child: ExcludeFocus(
            excluding: detailReturnPending,
            child: TickerMode(
              enabled: !detailReturnPending,
              child: Padding(
                padding: EdgeInsets.only(top: DesktopWindowFrame.detailOriginInsetOf(context)),
                child: _buildCatalog(context),
              ),
            ),
          ),
        ),
        if (page != null)
          NotificationListener<DetailArtworkPaletteChanged>(
            onNotification: (event) {
              if (identical(_cinematicPage, page)) {
                _detailArtworkSample.value = event.regions;
              }
              return true;
            },
            child: NotificationListener<DetailArtworkChanged>(
              onNotification: (event) {
                if (identical(_cinematicPage, page) &&
                    _detailArtwork != event.visible) {
                  _detailArtwork = event.visible;
                  _syncSearchBridge(immediate: true);
                  WidgetsBinding.instance.ensureVisualUpdate();
                }
                return true;
              },
              child: Focus(autofocus: true, child: Builder(builder: page)),
            ),
          ),
      ],
    );
  }

  Widget _buildCatalog(BuildContext context) {
    ref.listen<int>(playbackDetailSiteRequestProvider, (_, __) {
      unawaited(_openRandomPlaybackSite());
    });
    ref.listen<Site?>(currentSiteProvider, (before, after) {
      if (_embyCatalog != null && before?.key != after?.key && after != null) {
        _returnToSiteCatalog();
      } else {
        _synchronizeSite();
      }
    });
    ref.listen<VodConfig>(vodConfigProvider, (_, __) {
      _synchronizeSite();
      _syncHomepage();
      _syncAggregateSearchSites();
    });
    // §15：保留最近一次播放会话，供关播后 / 重新打开详情时判定当前集。
    ref.listen<PlaybackSession?>(activePlaybackSessionProvider, (_, next) {
      if (next == null) return;
      if (next.item.sourceType != VodSourceType.emby) {
        _lastPlayedSession = next;
        _lastPlayedConfig = ref.read(configRepositoryProvider).currentConfigIdentity;
      } else if (!next.switching && _embyOrigin != null) {
        final origin = _embyOrigin!;
        final selected = Uri.decodeComponent(next.episodes[next.index].url.substring('emby:'.length));
        _embyOrigin = (card: origin.card, owner: origin.owner, selected: selected, detail: origin.detail);
      }
    });
    // 设置「分类页筛选条默认展开」一改，丢掉页面上的临时展开 / 收起，按新默认显示。
    ref.listen<AsyncValue<SearchPreferences>>(searchPreferencesProvider,
        (previous, next) {
      final before = previous?.valueOrNull?.filterBarExpanded;
      final after = next.valueOrNull?.filterBarExpanded;
      if (before != null && after != null && before != after) {
        setState(() => _filterBarExpandedOverride = null);
      }
    });
    ref.listen<AsyncValue<AppearancePreferences>>(appearancePreferencesProvider,
        (previous, next) {
      final before = previous?.valueOrNull?.embyContinueExpanded;
      final after = next.valueOrNull?.embyContinueExpanded;
      if (before != null && after != null && before != after) {
        setState(() => _embyContinueCollapsedOverride = null);
      }
    });
    ref.listen<PlaybackIntent?>(playbackIntentProvider, (previous, next) {
      if (previous != null && next == null && !_liveNavigationActive &&
          ref.read(_returningPlayerProvider) &&
          ref.read(activePlaySpecProvider) == null) {
        unawaited(_restorePlaybackOriginDetail());
      }
    });
    ref.listen<MediaPlaySpec?>(activePlaySpecProvider, (previous, next) {
      // 播放器关闭（返回主视图）：「上次入口」回到点播
      if (previous != null && next == null) {
        if (!_liveNavigationActive) {
          _recordStartupEntry(StartupEntry.vod);
          _restorePlaybackOriginDetail();
        }
      }
    });
    // 起播时才建网盘代理自恢复：此前没有播放器实例，首页路径也不注入引擎。
    ref.listen<MediaPlaySpec?>(activePlaySpecProvider, (_, next) {
      if (next != null) _ensureProxyRecovery();
    });

    ref.listen(_embyOpenProvider, (_, _) => _openEmby());
    ref.listen(_tvBoxCatalogOpenProvider, (_, _) => _returnToSiteCatalog());
    ref.listen(embyRepositoryProvider.select((repo) => repo.current), (before, after) {
      _embyOrigin = null;
      _searchEmbyVideos.clear();
      _embyDetailGeneration++;
      _embyViewStates.clear();
      ref.read(_embySelectedVersionsProvider.notifier).state = const {};
      _savedEmbyCatalog?.dispose();
      _savedEmbyCatalog = null;
      if (after?.loggedIn != true) _preferEmbyCatalog = false;
      if (_isSearching) _exitSearchToCatalog();
    });
    ref.listen(settingsPageOpenProvider, (_, _) => _syncSearchBridge());
    final config = ref.watch(vodConfigProvider);
    _syncSearchBridge();
    final destination = _buildDesktopDestination(context, config);
    if (!_isSearching) _retainedDestination = destination;
    final child = IndexedStack(
      sizing: StackFit.expand,
      index: _isSearching ? 1 : 0,
      children: [
        TickerMode(enabled: !_isSearching, child: ExcludeFocus(
          excluding: _isSearching,
          child: _retainedDestination ?? const SizedBox.shrink(),
        )),
        if (_isSearching) destination,
      ],
    );
    final welcome = !_liveNavigationActive && !_libraryOpen && !_isSearching &&
        _embyCatalog == null && !ref.watch(_embyConnectedProvider) &&
        config.sites.isEmpty && config.lives.isEmpty;
    if (!_classicAppearance || welcome) return child;
    return ClassicDesktopLayout(
      collapsed: ref.watch(_classicSidebarCollapsedProvider),
      onHome: () => _navigate(CurtainDestination.home),
      onCatalog: () => _navigate(CurtainDestination.catalog),
      onHistory: () => _openClassicLibrary(favorites: false),
      onFavorites: () => _openClassicLibrary(favorites: true),
      onLive: _showLiveWorkspace,
      onPush: _showPushDialog,
      onSettings: () => openSettingsPage(ref),
      child: child,
    );
  }

  Widget _buildDesktopDestination(BuildContext context, VodConfig config) {
    final site = ref.watch(currentSiteProvider);
    if (_liveNavigationActive) return _buildLiveWorkspace(config);
    final searchPrefs = ref.watch(searchPreferencesProvider).valueOrNull ??
        const SearchPreferences();

    // 搜索态：由结果本地派生站点分组与筛选；非搜索态保持原分类内容。
    final hitGroups = _isSearching
        ? (_searchHitGroups ??= groupSearchResultsBySite(_items, firstHitOrder: _searchFirstHits))
        : const <SearchSiteGroup>[];
    final hitKeys = hitGroups.map((group) => group.key).toSet();
    final searchSiteGroups = [
      ...hitGroups,
      if (_isSearching) for (final group in _searchResponded.values)
        if (!hitKeys.contains(group.key) && group.unavailable != null) SearchSiteGroup(key: group.key, name: group.name,
          count: 0, unavailable: group.unavailable),
    ];
    final activeSearchSiteKey = _isSearching &&
            _searchSiteGroupKey != null &&
            searchSiteGroups.any((group) => group.key == _searchSiteGroupKey)
        ? _searchSiteGroupKey
        : null;
    final filtered = _isSearching ? filterSearchResultsBySite(_items, activeSearchSiteKey) : _items;
    final visibleItems = !_isSearching || _searchEmbyVideos.isEmpty ? filtered : [
      for (final item in filtered)
        if (item.sourceType == VodSourceType.emby && _searchEmbyVideos.containsKey(item.id))
          embyCatalogCard(ref.read(embyRepositoryProvider).library.apply(_searchEmbyVideos[item.id]!),
              item.siteKey!.substring(5))
        else item,
    ];
    // 分类筛选（待办第 20 条）：搜索态与豆瓣首页不显示。
    final currentFilters = _isSearching || _isDoubanHome
        ? const <VodFilter>[]
        : _filtersFor(_selectedCategory);
    final currentFilterSelection = currentFilters.isEmpty
        ? const <String, String>{}
        : _filterExtendFor(_selectedCategory);
    // 未设置时默认展开；手动展开或收起在当前运行中保留。
    final filterBarExpanded =
        _filterBarExpandedOverride ?? searchPrefs.filterBarExpanded;

    final emby = _isSearching ? null : _embyCatalog;
    final activity = ref.watch(_embyActivityProvider);
    if (emby == null && !_isSearching && !_libraryOpen && config.sites.isEmpty &&
        config.lives.isEmpty && activity.history.isEmpty) {
      final hasLibrary = ref.watch(historyProvider).isNotEmpty || ref.watch(favoritesProvider).isNotEmpty ||
          ref.watch(liveFavoritesProvider).isNotEmpty || activity.favorites.isNotEmpty;
      return CurtainWelcome(onConfigure: () => showConfigDialog(context, ref),
          onEmby: _connectEmby,
          embyConnected: ref.watch(embyRepositoryProvider.select((r) => r.current?.loggedIn == true)),
          onLive: _showLiveWorkspace, onPush: _showPushDialog, onLibrary: hasLibrary ? () => _navigate(CurtainDestination.library) : null);
    }
    if (_libraryOpen) {
      return _buildLibrary(ref);
    }
    if (_home) {
      final site = _homepageSite;
      final douban = isBuiltinSite(site);
      final feed = _siteHomeFeed;
      final localHistory = ref.watch(historyProvider);
      final history = activity.withHistory(localHistory);
      final tmdbPrefs = ref.watch(appearancePreferencesProvider.select(
            (value) => value.valueOrNull?.tmdb,
          )) ?? ref.read(settingsRepositoryProvider).appearancePreferences.tmdb;

      final home = NetflixHomeView(
        key: PageStorageKey(_homepageIdentity),
        categoryItemsMap: feed.rows,
        categories: feed.categories,
        billboardItems: feed.recommendations,
        categoryHasMore: {
          for (final entry in feed.pagination.entries)
            entry.key: entry.value.hasMore,
        },
        categoryLoadingMore: {
          for (final entry in feed.pagination.entries)
            if (entry.value.loadingMore) entry.key,
        },
        onLoadMoreCategory: _loadMoreHomeCategory,
        siteName: site.name,
        history: history,
        configIdentity: ref.read(configRepositoryProvider).currentConfigIdentity,
        watchArtwork: history.isEmpty ? null : _watchArtwork(ref, activity),
        loadResumePoster: (siteKey, vodId) =>
            _resumePosters.load(config, siteKey, vodId),
        onResume: _resumeHistoryRecord,
        onViewHistory: _classicAppearance
            ? () => _openClassicLibrary(favorites: false)
            : () => _navigate(CurtainDestination.library),
        isLoading: _homeFeedRequest != null,
        error: _homeFeedError,
        onRetry: _reloadCurrentView,
        onBrowse: () => _navigate(CurtainDestination.catalog),
        onItemTap: _onItemClicked,
        onCategoryTap: (category) {
          setState(() {
            _siteHomeOpen = false;
            _homeCollectionOpen = douban;
            _categories = [
              if (category.id.isEmpty) category,
              ...(_homepageCatalog?.categories ?? feed.categories)
                  .where((c) => c.id.isNotEmpty),
            ];
            _siteFilters = _homepageCatalog?.filters ?? const {};
          });
          final repo = ref.read(configRepositoryProvider);
          if (repo.selectedSite != site) repo.selectSite(site);
          unawaited(loadSiteData(category: category, preserveCategories: true,
            visibleFeed: feed));
        },
        stillUrlsFor: (item) => _homepageStills(item, douban, tmdbPrefs),
        stillScope: tmdbPrefs,
        synopsisFor: douban ? (item) => ref.read(doubanRepositoryProvider).introFor(item.id) : null,
        imageProviderFor: douban ? _doubanPosterFor : null,
        onTitleBarArtwork: _onHomeHeroArtworkFrame,
        scrollController: _homeScroll,
        onScrollNotification: _onGridScroll,
      );
      return KeyedSubtree(
        key: const ValueKey('main-catalog-content'),
        child: home,
      );
    }

    final folder = _folderRoot;
    final ratingPick = RatingPickButton(picker: _ratingPicker,
        loadCandidates: _loadRatingCandidates, onOpen: _openRatingPick);
    final filtersActive = currentFilterSelection.isNotEmpty;
    final selectedFailure = _failedSearchSites[activeSearchSiteKey];
    final canRetrySearch = _isSearching && !_searchBusy && _failedSearchSites.isNotEmpty &&
        _searchRetryTargets().isNotEmpty;
    final searchNotice = selectedFailure != null
        ? '${selectedFailure.site.name}：${selectedFailure.error}'
        : (activeSearchSiteKey == null || _failedSearchSites.isEmpty) ? _searchNotice : null;
    final results = emby != null ? CurtainCatalogResults(
      items: emby.items, onItem: _onItemClicked,
      imageProviderFor: (item) => embyArtwork(emby.repo, emby.videoFor(item)),
      loading: emby.loading, loadingMore: emby.loadingMore, error: emby.error,
      list: _catalogList, onListChanged: (value) => setState(() => _catalogList = value),
      emptyTitle: !emby.connected ? '请登录 Emby' : emby.query != null ? '没有找到相关影片' : emby.hasActiveFilters ? '当前筛选条件下暂无内容' : '此分类暂无内容',
      emptyIcon: Icons.video_library_outlined,
      emptyAction: !emby.connected ? '管理账号' : emby.query != null ? '清空搜索' : emby.hasActiveFilters ? '清除筛选' : '刷新',
      onEmptyAction: !emby.connected ? _connectEmby : emby.query != null ? _backInEmby : emby.hasActiveFilters ? () => unawaited(emby.resetFilters()) : _reloadCurrentView,
      onRetry: _reloadCurrentView, scrollController: _gridScrollController,
      onScroll: (event) {
        if (event.metrics.axis == Axis.vertical && event.metrics.extentAfter < 320) {
          unawaited(emby.more());
        }
        return false;
      },
    ) : CurtainCatalogResults(
      items: visibleItems,
      imageProviderFor: !_isSearching ? null : (item) {
        if (item.sourceType != VodSourceType.emby) return null;
        final repo = ref.read(embyRepositoryProvider);
        if (item.siteKey != 'emby:${repo.current?.key}') return null;
        return embyArtwork(repo, _searchEmbyVideos[item.id]);
      },
      onItem: _onItemClicked,
      onItemSearch: _searchCatalogItem,
      loading: _isLoading,
      switchingSite: _siteSwitchLoading,
      // 全部失败后若已取消这些站点，回到可清空的空态，避免「重试」无响应。
      error: _isSearching && _failedSearchSites.isNotEmpty && !canRetrySearch
          ? null : _errorMessage,
      search: _isSearching,
      list: _isSearching ? searchPrefs.display == SearchDisplay.list : _catalogList,
      onListChanged: (value) => setState(() => _catalogList = value),
      loadingMore: _isSearching ? _searchLoadingMore : _doubanLoadingMore || _categoryLoadingMore,
      emptyTitle: _isSearching ? (searchNotice ?? (_searchPending
        ? (activeSearchSiteKey == null ? '正在搜索…（已返回 0 条）' : '正在搜索…（该站点暂无结果）')
        : _searchIsAggregate ? '未找到相关聚合搜索结果' : '未找到相关搜索结果'))
        : filtersActive ? '当前筛选条件下暂无内容' : '当前分类下暂无内容',
      emptyBody: _isSearching && !_searchPending && searchNotice == null ? '可尝试更换关键词，或切换站源' : null,
      emptyIcon: _isSearching ? Icons.search_off_rounded : Icons.inbox_outlined,
      emptyAction: canRetrySearch ? '重试' : _isSearching ? '清空搜索'
          : filtersActive ? (filterBarExpanded ? null : '清除筛选') : '刷新',
      onEmptyAction: canRetrySearch ? _retryFailedSearch : _isSearching ? _clearSearchInput : filtersActive
          ? () => _onFilterChanged(const {}) : _reloadCurrentView,
      onRetry: _isSearching ? _retryFailedSearch : _reloadCurrentView,
      scrollController: _isSearching ? _searchScrollController : _gridScrollController,
      onScroll: _onGridScroll,
    );
    final Widget content;
    if (folder != null) {
      content = CatalogFolderBrowser(
        key: _folderBrowserKey, site: folder.site, root: folder.item,
        api: ref.read(siteApiProvider), extend: folder.extend,
        onItemTap: (item) => _onItemClicked(item.copyWith(siteKey: folder.site.key, siteName: folder.site.name)),
        onItemSearch: _searchCatalogItem,
        onClose: () {
          _contentGeneration++;
          setState(() => _folderRoot = null);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _gridScrollController.hasClients) {
              _gridScrollController.jumpTo(_folderReturnOffset.clamp(0, _gridScrollController.position.maxScrollExtent
                ));
            }
          });
        },
      );
    } else if (_isSearching) {
      final searchPage = CurtainSearchPage(
        query: _submittedSearch, totalResults: _items.length,
        groups: searchSiteGroups, selectedSite: activeSearchSiteKey,
        onSite: (key) {
          setState(() => _searchSiteGroupKey = key);
          _maybeFillSearchPage();
        },
        generation: _contentGeneration, aggregate: _searchIsAggregate, results: results,
        completed: _searchPending ? _searchCompleted : null, total: _searchTotal,
        onStop: _searchBusy ? _stopSearch : null,
        notice: searchNotice,
        onRetry: canRetrySearch ? _retryFailedSearch : null,
      );
      content = NotificationListener<ScrollMetricsNotification>(
        onNotification: (event) {
          if (event.depth == 0 && event.metrics.axis == Axis.vertical &&
              event.metrics.extentAfter <= 0) {
            _maybeFillSearchPage();
          }
          return false;
        },
        child: searchPage,
      );
    } else {
      final embyContinue = emby != null &&
              emby.connected &&
              !emby.inSubfolder &&
              emby.query == null
          ? activity.continueWatching
          : const <HistoryRecord>[];
      final embyContinueExpandedDefault = ref.watch(
            appearancePreferencesProvider
                .select((value) => value.valueOrNull?.embyContinueExpanded),
          ) ??
          ref
              .read(settingsRepositoryProvider)
              .appearancePreferences
              .embyContinueExpanded;
      final embyContinueCollapsed =
          _embyContinueCollapsedOverride ?? !embyContinueExpandedDefault;
      final Widget? embyBeforeCategories =
          emby != null && emby.connected && embyContinue.isNotEmpty
          ? EmbyContinueStrip(
              repo: emby.repo,
              records: embyContinue,
              videos: activity.videos,
              collapsed: embyContinueCollapsed,
              onToggle: () => setState(
                () => _embyContinueCollapsedOverride = !embyContinueCollapsed,
              ),
              onResume: _resumeHistoryRecord,
            )
          : null;
      final Widget? embyBeforeResults = emby != null && emby.connected
          ? EmbyBreadcrumbBar(
              catalog: emby,
              onBack: _backInEmby,
              onRoot: () => unawaited(emby.clearFolders()),
              onCrumb: (index) => unawaited(emby.popToBreadcrumb(index)),
              onResetFilters: () => unawaited(emby.resetFilters()),
            )
          : null;
      content = CurtainBrowsePage(
        key: emby == null ? null : PageStorageKey((_embyAccountKey, emby.location)),
        sourceName: emby != null ? null : _homeCollectionOpen || site == null || !isBuiltinSite(site)
            ? site?.name : null,
        sourceControl: _homeCollectionOpen ? null : _embySourceControl(config),
        beforeCategories: embyBeforeCategories,
        beforeResults: embyBeforeResults,
        categories: emby?.categories ?? _categories,
        categoryId: emby == null ? _selectedCategory?.id : emby.activeCategoryId,
        categoryScroll: _categoryScrollController,
        onCategory: (category) {
          _searchController.clear();
          if (emby != null) {
            unawaited(emby.selectCategory(category.id));
            return;
          }
          unawaited(loadSiteData(category: category, preserveCategories: true));
        },
        filters: emby == null ? currentFilters : emby.filterDefinitions,
        selection: emby == null ? currentFilterSelection : emby.filterSelection,
        filtersExpanded: emby == null ? filterBarExpanded : _embyFiltersExpanded,
        onToggleFilters: () => setState(() {
          if (emby != null) {
            _embyFiltersExpanded = !_embyFiltersExpanded;
          } else {
            _filterBarExpandedOverride = !filterBarExpanded;
          }
        }),
        onFilters: emby == null ? _onFilterChanged : (next) => unawaited(emby.setFilters(next)),
        results: results,
        ratingPick: emby == null ? ratingPick : const SizedBox.shrink(),
        onRefresh: _reloadCurrentView,
        onBackToRecommendations: _classicAppearance && _homeCollectionOpen ? _returnHome : null,
        onSource: _homeCollectionOpen ? null
            : (anchor) => showSiteSelectorDialog(anchor, ref, anchored: true),
      );
    }
    return KeyedSubtree(key: const ValueKey('main-catalog-content'), child: content);
  }
}

ImageProvider? _doubanPosterFor(VodItem item, PosterSpec spec) {
  final still = spec.urlOverride;
  if (still != null) {
    return DoubanRepository.isDoubanPoster(still)
        ? DoubanPosterImage(still, targetWidth: spec.targetWidth)
        : null;
  }
  final pic = PosterSource.parse(item.pic).url;
  if (!DoubanRepository.isDoubanPoster(pic)) return null;
  final url = spec.highRes
      ? pic.replaceFirst(RegExp(r'/view/photo/[sm]_ratio_poster/public/'),
          '/view/photo/l_ratio_poster/public/')
      : pic;
  return DoubanPosterImage(url, fallbackUrl: spec.highRes ? pic : null,
      targetWidth: spec.targetWidth);
}

/// 点击设置 / 登录类条目后载荷给出的反馈。
enum _SiteFeedback { dialog, toast, none }
