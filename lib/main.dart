import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app.dart';
import 'core/app_info.dart';
import 'core/companion/companion_playback_lease.dart';
import 'core/companion/companion_process_manager.dart';
import 'core/config/config_repository.dart';
import 'core/config/models/builtin_sites.dart';
import 'core/diagnostics/error_log.dart';
import 'core/history/search_history_repository.dart';
import 'core/net/http_client_factory.dart';
import 'core/net/windows_manual_proxy.dart';
import 'core/danmaku/danmaku_api.dart';
import 'core/player/mpv_player_engine.dart';
import 'core/player/track_selection_preference_store.dart';
import 'core/settings/models/appearance_preferences.dart';
import 'core/settings/models/network_preferences.dart';
import 'core/settings/settings_repository.dart';
import 'core/storage/app_data_reset.dart';
import 'core/storage/data_directory_manager.dart';
import 'ui/desktop/dialogs/desktop_close_choice_dialog.dart';
import 'ui/desktop/widgets/app_message.dart';
import 'ui/desktop/window/desktop_controls_controller.dart';
import 'ui/desktop/window/desktop_integration.dart';
import 'ui/desktop/window/desktop_window_manager.dart';
import 'ui/theme/app_icon_assets.dart';
import 'ui/theme/app_palette.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.firstOrNull == '--xiugou-playback') {
    await runDetachedPlaybackProcess(arguments);
    return;
  }
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    // ⑥ 内存批：海报 / 台标等网络图解码缓存默认上限 100MB，收紧到 48MB；
    // 超出按 LRU 淘汰、重复浏览会再解码，换取常驻内存下降。
    PaintingBinding.instance.imageCache.maximumSizeBytes = 48 << 20;
    await loadAppVersionLabel();
    // §43：可选服务是否启用（只打印是否配置，不打印地址 / 令牌）
    debugPrint('[xiugou-tv] 弹幕服务：${danmakuServiceConfigured ? '已配置' : '未配置（config/app.env）'}');

    // 先解析数据目录并执行待定迁移，再创建任何存储（避免运行中双目录写入）。
    // 便携版默认目录是 exe 旁的 user_data，重置标记也放在默认目录，所以必须先解析。
    try {
      await DataDirectoryManager.initialize();
    } catch (error) {
      debugPrint('[xiugou-tv] data directory init failed: $error');
    }

    // 关于页「重置所有设置」：上次会话安排的全部清空，在创建任何存储之前执行
    try {
      if (await AppDataReset.applyPendingAtStartup()) {
        debugPrint('[xiugou-tv] 已按上次的「重置所有设置」清空数据目录');
      }
    } catch (error) {
      debugPrint('[xiugou-tv] reset failed: $error');
    }

    // 关于页「错误日志」：本次运行期间的未捕获异常、框架错误、播放器报错，只放内存（关闭即清空）
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      ErrorLog.instance.record('界面', details.exception, details.stack);
      previousOnError?.call(details);
    };

    final searchHistoryRepository = SearchHistoryRepository();
    final configRepository = ConfigRepository(fallbackHomeSite: builtinDoubanSite);
    await configRepository.initialize(refreshSubscription: false);

    final settingsRepository = SettingsRepository();
    await settingsRepository.initialize(
      legacyHwdec: configRepository.currentWindowConfig.hardwareDecoding,
      legacyConfigUrl: configRepository.currentWindowConfig.lastConfigUrl,
    );
    // 应用生命周期内常驻：成功加载的 URL / 本地文件记入配置源历史
    settingsRepository.bindConfigRepository(configRepository);

    // SET-05：播放历史保留上限从设置同步一次（trim: false——启动不静默裁剪，见方案 §2.2）
    await configRepository.setHistoryLimit(
        settingsRepository.historyPreferences.limit,
        trim: false);
    // §14 无痕浏览：跟随历史偏好（流先给当前值，再推送设置页 / 重新读取后的变更）
    configRepository.setHistoryIncognito(settingsRepository.historyPreferences.incognito);
    settingsRepository.historyPreferencesStream.listen(
        (preferences) => configRepository.setHistoryIncognito(preferences.incognito));
    final companionManager = CompanionProcessManager()
      ..fallbackProxy = DanmakuApi.systemProxy;
    NetworkPreferences? appliedNetworkPreferences;
    var networkApplyRevision = 0;
    Future<void> applyNetworkPreferences(NetworkPreferences preferences) async {
      final revision = ++networkApplyRevision;
      final previous = appliedNetworkPreferences;
      final needsSystemSnapshot =
          (previous == null || previous.proxyMode != preferences.proxyMode) &&
          (preferences.proxyMode == OutboundProxyMode.legacy ||
              preferences.proxyMode == OutboundProxyMode.system);
      if (needsSystemSnapshot) await WindowsManualProxy.refreshServer();
      if (revision != networkApplyRevision ||
          settingsRepository.networkPreferences != preferences) {
        return;
      }
      HttpClientFactory.configureOutboundProxy(preferences);
      HttpClientFactory.configureDoh(preferences.endpoint);
      appliedNetworkPreferences = preferences;
      if (companionManager.isRunning) {
        unawaited(companionManager.synchronizeOutboundProxy());
      }
    }

    HttpClientFactory.installGlobalOverrides();
    await applyNetworkPreferences(settingsRepository.networkPreferences);
    settingsRepository.networkPreferencesStream.listen(
      (preferences) => unawaited(applyNetworkPreferences(preferences)),
    );
    unawaited(configRepository.refreshSavedSubscription());

    // 首次请求由 JVM 启动参数选线；正在运行的进程通过 ACK 更新。
    // 播放器先于窗口管理器创建：退出钩子要先停播放（窗口已隐藏，声音不能再继续）
    final trackPreferences = FileTrackSelectionPreferenceStore();
    final playerEngine = MpvPlayerEngine(
      trackPreferenceStore: trackPreferences,
    );
    // 播放期间持有 companion 租约：网盘直链由本地代理持续传流，没有 RPC 可计时，
    // 旧实现约 30 分钟后把代理进程当空闲停掉，播放中段即断流。
    final playbackLease = CompanionPlaybackLease(
      statusStream: playerEngine.statusStream,
      manager: companionManager,
    );
    ProviderContainer? appScope;
    var localServicesStarted = false;
    final windowManager = DesktopWindowManager(
      configRepository: configRepository,
      chooseClose: showDesktopCloseChoiceDialog,
      dismissCloseChoice: dismissDesktopCloseChoiceDialog,
      showCloseError: (message) =>
          showAppMessage(message, type: AppMessageType.error),
      beforeClose: () async {
        await settingsRepository.flushPendingWrites();
        final scope = appScope;
        if (scope != null) {
          await scope.read(detachedPlaybackCoordinatorProvider).shutdown();
          if (scope.exists(embyObserverProvider)) await scope.read(embyObserverProvider).stop();
          if (scope.exists(embyPlaybackProvider)) await scope.read(embyPlaybackProvider).shutdown();
        }
        final spec = scope?.read(activePlaySpecProvider);
        Future<void>? writeProgress;
        if (scope != null && spec != null && !spec.isLive) {
          final history = scope.read(playbackHistoryTrackerProvider);
          // EmbyObserver captures before its session and relay are retired.
          if (spec.embyId == null) await history.captureExitSnapshot(spec);
          writeProgress = history.stop();
        }
        try {
          await playerEngine.stop().timeout(const Duration(milliseconds: 500));
        } catch (_) {
          // 停播失败 / 超时不阻断关闭：进程退出时 mpv 随之结束
        }
        await writeProgress?.timeout(const Duration(milliseconds: 500),
            onTimeout: () {});
        await searchHistoryRepository.flush();
        await trackPreferences.flush().catchError((Object _) {
          debugPrint('退出时未能保存轨道偏好');
        });
        await playbackLease.dispose();
        if (scope != null) {
          await scope.read(liveRepositoryProvider).shutdown();
        }
        await companionManager.shutdown();
      },
    );
    final DesktopIntegration desktopIntegration = Platform.isWindows
        ? MethodChannelDesktopIntegration()
        : WindowManagerDesktopIntegration();
    final desktopControls = DesktopControlsController(
      settings: settingsRepository,
      integration: desktopIntegration,
    );
    if (Platform.isWindows) windowManager.attachDesktopControls(desktopControls);
    // 首帧前按已保存主题给原生窗口底色，避免浅色主题启动时闪深色边
    final appearance = settingsRepository.appearancePreferences;
    final initialBrightness = switch (appearance.themeMode) {
      AppThemeMode.dark => Brightness.dark,
      AppThemeMode.light => Brightness.light,
      AppThemeMode.system =>
        WidgetsBinding.instance.platformDispatcher.platformBrightness,
    };
    final activeProfile = settingsRepository.activeAppearanceProfile;
    final initialPalette = AppPalette.forProfile(
      activeProfile,
      initialBrightness,
    );
    await windowManager.initialize(
      backgroundColor: initialPalette.background,
      iconPath: appIconFilePath(),
    );
    // Startup readiness owns the same queue. Do not await tray reconciliation
    // here: readiness can require the first frame mounted by runApp below.
    if (Platform.isWindows) {
      unawaited(desktopControls.initialize().catchError(
        (Object error, StackTrace stack) {
          debugPrint(
              '[xiugou-tv] desktop controls initialization failed: $error\n$stack');
        },
      ));
    }

    // 冷启动有效主入口：启动偏好 +「上次入口」解析（失败按点播首页）
    final startupEntry = settingsRepository.startupPreferences.effectiveEntry;

    // 初始化时捕获默认音量 / 倍速；之后只更新即时参数，不覆盖当前播放默认值
    unawaited(
        playerEngine.applyPlaybackSettings(settingsRepository.playerSettings));
    playerEngine.errorStream.listen((message) {
      if (message != null && message.trim().isNotEmpty) {
        ErrorLog.instance.record('播放器', message);
      }
    });
    settingsRepository.playerSettingsStream
        .skip(1)
        .listen(playerEngine.applyPlaybackSettings);

    runApp(
      ProviderScope(
        overrides: [
          configRepositoryProvider.overrideWithValue(configRepository),
          windowManagerProvider.overrideWithValue(windowManager),
          desktopControlsProvider.overrideWithValue(desktopControls),
          playerEngineProvider.overrideWithValue(playerEngine),
          trackPreferenceStoreProvider.overrideWithValue(trackPreferences),
          settingsRepositoryProvider.overrideWithValue(settingsRepository),
          searchHistoryRepositoryProvider.overrideWithValue(searchHistoryRepository),
          startupEntryProvider.overrideWithValue(startupEntry),
        ],
        child: Builder(builder: (context) {
          appScope = ProviderScope.containerOf(context, listen: false);
          if (!localServicesStarted) {
            localServicesStarted = true;
            unawaited(appScope!.read(embyRepositoryProvider).reload());
            unawaited(appScope!.read(liveRepositoryProvider)
                .restoreLocalServices().then<void>((_) {},
                    onError: (Object _, StackTrace __) {
              ErrorLog.instance.record('直播服务', '启动恢复失败，请在直播脚本服务中重试');
            }));
          }
          return const XiugouTvApp();
        }),
      ),
    );

    unawaited(playerEngine.initialize());
  }, (error, stack) {
    debugPrint('[xiugou-tv] startup error: $error\n$stack');
    ErrorLog.instance.record('未捕获异常', error, stack);
  });
}
