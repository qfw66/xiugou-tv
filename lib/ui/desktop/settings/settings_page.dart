import 'package:flutter/foundation.dart' show ValueListenable;
import 'dart:async';
import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show
        BoxHitTestResult,
        PaintingContext,
        RenderAbstractViewport,
        RenderBox,
        RenderProxyBox,
        RenderSliver;
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../../../core/cloud_drive/cloud_drive_auth_service.dart';
import '../../../core/cloud_drive/cloud_drive_models.dart';
import '../../../core/cloud_drive/cloud_drive_repository.dart';
import '../../../core/config/config_repository.dart';
import '../../../core/config/config_source_switcher.dart';
import 'package:dio/dio.dart' show DioException;
import '../../../core/companion/companion_process_manager.dart';
import '../../../core/companion/companion_spider_api.dart';
import '../../../core/config/models/vod_config.dart';
import '../../../core/build_info.dart';
import '../../../core/diagnostics/error_log.dart';
import '../../../core/danmaku/danmaku_api.dart';
import '../../../core/danmaku/danmaku_protocol.dart';
import '../../../core/danmaku/danmaku_settings.dart';
import '../../../core/danmaku/danmaku_source.dart';
import '../../../core/live/epg_repository.dart';
import '../../../core/live/live_repository.dart';
import '../../../core/live/live_source_history.dart';
import '../../../core/live/local_live_services.dart';
import '../../../core/player/models/player_settings.dart';
import '../../../core/settings/models/appearance_preferences.dart';
import '../../../core/player/external_player_launcher.dart';
import '../../../core/settings/models/external_player_settings.dart';
import '../../theme/app_icon_assets.dart';
import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import '../widgets/app_message.dart';
import '../widgets/qr_code_view.dart';
import '../dialogs/app_dialog.dart';
import '../widgets/focus_ring.dart';
import '../../theme/app_tokens.dart';
import '../../../core/settings/models/play_skip_preferences.dart';
import '../../../core/settings/wallpaper_store.dart';
import '../../../core/storage/cache_maintenance.dart';
import '../../../core/storage/data_backup_service.dart';
import '../../../core/storage/data_directory_manager.dart';
import '../../../core/storage/data_restore_guard.dart';
import '../../../core/storage/models/data_backup.dart';
import '../../../core/player/player_engine.dart';
import '../../../core/player/player_settings_application.dart';
import '../../../core/settings/models/config_source_entry.dart';
import '../../../core/settings/models/history_preferences.dart';
import '../../../core/settings/models/network_preferences.dart';
import '../../../core/settings/models/search_preferences.dart';
import '../../../core/settings/models/self_check_preferences.dart';
import '../../../core/settings/models/startup_preferences.dart';
import '../../../core/settings/settings_repository.dart';
import '../dialogs/depot_selection_dialog.dart';
import '../dialogs/search_site_selection_dialog.dart';
import '../dialogs/live_service_dialog.dart';
import '../wallpaper/wallpaper_size_probe.dart';
import 'about_easter_egg.dart';
import 'about_update_section.dart';
import 'error_log_dialog.dart';
import 'site_self_check_dialog.dart';
import 'source_category_controls.dart';
import 'source_history_table.dart';
import 'tmdb_settings_card.dart';
import '../../../core/api/mdblist_api_key.dart';
import 'mdblist_settings_card.dart';
import '../keyboard/player_shortcuts.dart';
import '../player/danmaku_blocklist_dialog.dart';
import '../player/danmaku_font_picker.dart';
import '../../../core/settings/models/desktop_controls_preferences.dart';
import '../window/desktop_controls_controller.dart';
import '../window/desktop_integration.dart';
import '../components/curtain_button.dart';
import '../components/curtain_panels.dart';
import '../components/curtain_selection.dart';
import 'settings_controls.dart';
import 'settings_dialog.dart';
import 'settings_glass.dart';
import 'settings_group.dart';
import 'settings_search.dart';
import 'custom_theme_settings_card.dart';

export 'settings_search.dart' show SettingsSection;

part 'player_shortcuts_panel.dart';
part 'external_player_panel.dart';
part 'outbound_proxy_settings_card.dart';
part 'settings_panel_layout.dart';
part 'config_sources_panel.dart';
part 'live_sources_panel.dart';
part 'cloud_accounts_panel.dart';
part 'source_settings_dialogs.dart';
part 'player_settings_panel.dart';
part 'danmaku_settings_rows.dart';
part 'general_settings_panel.dart';
part 'storage_settings_cards.dart';
part 'appearance_settings_panel.dart';
part 'about_settings_panel.dart';
part 'settings_document.dart';
part 'settings_feedback.dart';

typedef _SettingsSearchMatch = ({
  SettingsSection section,
  SettingsSearchEntry? entry,
});

/// 独立全屏设置中心：连续滚动的设置正文和独立的关于页。
class SettingsPage extends StatefulWidget {
  final ConfigRepository configRepository;
  final SettingsRepository settingsRepository;
  final DesktopControlsController desktopControls;
  final VoidCallback onClose;
  final bool hasWindowBack;

  /// 打开「添加 / 导入配置源」弹窗
  final Future<void> Function(BuildContext context) onAddConfig;

  /// 多仓选择（可注入以便测试；缺省弹出选仓弹窗）
  final DepotSelector? selectDepot;

  /// 导出保存位置选择（可注入以便测试；缺省弹出系统保存对话框）
  final Future<String?> Function(String suggestedName)? pickExportPath;

  /// Requested section on mount or when the host changes this value.
  /// Without a live repository, a request for live sources opens config sources.
  final SettingsSection initialSection;

  /// 宿主每次请求「关于」时递增，允许目标不变时重新打开。
  final int aboutRequestId;

  /// 设置页当前是否可见（保活隐藏时为 false）。
  final bool visible;

  /// 宿主每次打开设置页时递增，供保活复用时回到目标分区。
  final int openRequestId;
  /// Reports the active section as the user scrolls or chooses a section link,
  /// not host requests passed through [initialSection].
  final ValueChanged<SettingsSection>? onSectionChanged;
  final PlayerSettingsApplication? playerSettingsApplication;

  /// 保留旧宿主参数；关于页不再展示引擎信息。
  final PlayerEngine? playerEngine;

  /// 存储与缓存盘点 / 清理（SET-09；可注入以便测试）
  final CacheMaintenance? cacheMaintenance;

  /// 节目单仓库（SET-09 清理 EPG 内存缓存；可注入以便测试）
  final EpgRepository? epgRepository;

  /// 数据备份与恢复（SET-10；可注入以便测试）
  final DataBackupService? dataBackupService;

  /// 恢复前检查是否正在播放（SET-10；播放中拒绝恢复）
  final bool Function()? isPlaybackActive;

  /// 备份保存位置选择（可注入以便测试；缺省弹出系统保存对话框）
  final Future<String?> Function(String suggestedName)? pickBackupSavePath;

  /// 备份文件选择（可注入以便测试；缺省弹出系统打开对话框）
  final Future<String?> Function()? pickBackupOpenPath;

  /// 壁纸副本管理（SET-08；可注入以便测试）
  final WallpaperStore? wallpaperStore;

  /// 壁纸选择器（可注入以便测试；缺省弹出系统文件选择框）
  final Future<String?> Function()? pickWallpaperPath;

  /// 关于页的更新行（由宿主注入：参数是要插在「当前版本」与「自动检查」之间的构建信息）。
  /// 缺省只显示静态版本号，避免设置页依赖更新控制器。
  final Widget Function(Widget buildInfo)? updateSection;

  /// 关于页「重置所有设置」（宿主注入：重置偏好后重启应用）；缺省不显示该行。
  final Future<void> Function()? onResetAll;
  final Future<void> Function()? onRestart;
  final MdblistApiKeyAccount? mdblistApiKeyAccount;
  final Future<bool> Function()? checkMdblistAuthorization;
  final Future<void> Function()? onMdblistAuthorize;
  final Future<void> Function()? onMdblistDisconnect;

  /// §43 是否显示「弹幕」分组：缺省跟随本次构建是否配置了弹幕服务（可选功能，未配置就隐藏）
  final bool? danmakuAvailable;

  /// 全局伴随服务客户端（与 SiteApi 共用）。自检开关与站点体检必须用它：
  /// 自建实例会带一个孤立的进程管理器，`isRunning` 恒为 false，设置根本发不到运行中的服务。
  final CompanionSpiderApi? companionSpiderApi;

  /// 独立直播源（「直播源」分区）；缺省不显示该分区。
  final LiveRepository? liveRepository;
  final Widget? embyPanel;
  final CloudDriveRepository? cloudDriveRepository;

  const SettingsPage({
    super.key,
    required this.configRepository,
    required this.settingsRepository,
    required this.desktopControls,
    required this.onClose,
    this.hasWindowBack = false,
    required this.onAddConfig,
    this.selectDepot,
    this.pickExportPath,
    this.initialSection = SettingsSection.configSources,
    this.aboutRequestId = 0,
    this.visible = true,
    this.openRequestId = 0,
    this.onSectionChanged,
    this.playerSettingsApplication,
    this.playerEngine,
    this.cacheMaintenance,
    this.epgRepository,
    this.dataBackupService,
    this.isPlaybackActive,
    this.pickBackupSavePath,
    this.pickBackupOpenPath,
    this.wallpaperStore,
    this.pickWallpaperPath,
    this.updateSection,
    this.onResetAll,
    this.onRestart,
    this.mdblistApiKeyAccount,
    this.checkMdblistAuthorization,
    this.onMdblistAuthorize,
    this.onMdblistDisconnect,
    this.danmakuAvailable,
    this.companionSpiderApi,
    this.liveRepository,
    this.embyPanel,
    this.cloudDriveRepository,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final _active = ValueNotifier(
    _availableSection(
      _requestedDocumentSection ?? SettingsSection.configSources,
    ),
  );
  final _document = GlobalKey<_SettingsDocumentState>();
  final _aboutHeading = FocusNode(debugLabel: 'Settings: about');
  final _aboutEntry = FocusNode(debugLabel: 'Settings: about entry');
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'Settings: search');
  final _resultFocus = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _searchIndex = SettingsSearchIndex();
  late final _searchChanges = Listenable.merge([
    _searchController,
    _searchIndex,
  ]);
  int _aboutReveal = 0;
  FocusNode? _previousFocus;
  late bool _showAbout;
  late bool _aboutMounted;
  SettingsSection? get _requestedDocumentSection =>
      widget.initialSection == SettingsSection.about
      ? null
      : widget.initialSection;

  SettingsSection _availableSection(SettingsSection section) =>
      (section == SettingsSection.liveSources && widget.liveRepository == null) ||
          (section == SettingsSection.emby && widget.embyPanel == null) ||
          (section == SettingsSection.cloudAccounts &&
              widget.cloudDriveRepository == null)
      ? SettingsSection.configSources
      : section;

  List<SettingsSection> get _sections => [
    for (final section in SettingsSection.values)
      if (section != SettingsSection.about &&
          (section != SettingsSection.emby || widget.embyPanel != null) &&
          (section != SettingsSection.cloudAccounts ||
              widget.cloudDriveRepository != null) &&
          (section != SettingsSection.liveSources ||
              widget.liveRepository != null))
        section,
  ];

  @override
  void initState() {
    super.initState();
    if (widget.visible) {
      _previousFocus = FocusManager.instance.primaryFocus;
    }
    _showAbout = widget.initialSection == SettingsSection.about;
    _aboutMounted = _showAbout;
    _searchFocus.addListener(_onSearchInteraction);
    _searchController.addListener(_onSearchInteraction);
    if (widget.visible && _showAbout) _focusAbout();
  }

  void _onSearchInteraction() {
    if (_searchFocus.hasFocus || _searchController.text.isNotEmpty) {
      _ensureSearchTargetsMounted();
    }
  }

  void _ensureSearchTargetsMounted() {
    _document.currentState?.mountAllSections();
    if (!_aboutMounted && mounted) {
      setState(() => _aboutMounted = true);
    }
  }
  void _restorePreviousFocus() {
    final previous = _previousFocus;
    _previousFocus = null;
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final focus = FocusManager.instance.primaryFocus;
        if ((focus == null || focus is FocusScopeNode) &&
            previous.context?.mounted == true &&
            previous.canRequestFocus) {
          previous.requestFocus();
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) {
      _previousFocus = FocusManager.instance.primaryFocus;
    } else if (!widget.visible && oldWidget.visible) {
      _restorePreviousFocus();
    }
    final showAbout = widget.initialSection == SettingsSection.about;
    final reopened = widget.openRequestId != oldWidget.openRequestId ||
        (widget.visible && !oldWidget.visible);
    if (oldWidget.initialSection != widget.initialSection ||
        reopened ||
        (showAbout && oldWidget.aboutRequestId != widget.aboutRequestId)) {
      ++_aboutReveal;
      _showAbout = showAbout;
      if (_showAbout) {
        _aboutMounted = true;
        if (widget.visible) _focusAbout();
      }
    }
  }

  void _focusAbout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showAbout) _aboutHeading.requestFocus();
    });
  }

  void _selectCompactSection(SettingsSection section) {
    _searchController.clear();
    _selectSection(section);
  }

  void _selectSection(SettingsSection section, {SettingsSearchEntry? entry}) {
    ++_aboutReveal;
    if (section != SettingsSection.about) {
      if (!_showAbout) {
        _document.currentState?.open(section, entry: entry);
        return;
      }
      setState(() => _showAbout = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _showAbout) return;
        if (_active.value == section) widget.onSectionChanged?.call(section);
        _document.currentState?.open(section, entry: entry);
      });
      return;
    }
    if (!_showAbout) {
      setState(() {
        _aboutMounted = true;
        _showAbout = true;
      });
      if (entry == null) _focusAbout();
      widget.onSectionChanged?.call(SettingsSection.about);
    }
    if (entry != null) unawaited(_revealAboutEntry(entry));
  }

  Future<void> _revealAboutEntry(SettingsSearchEntry entry) async {
    final request = _aboutReveal;
    await WidgetsBinding.instance.endOfFrame;
    final anchor = entry.anchor;
    if (!mounted || !_showAbout || _aboutReveal != request || !anchor.mounted) {
      return;
    }
    final focusAtStart = FocusManager.instance.primaryFocus;
    await Scrollable.ensureVisible(
      anchor,
      alignment: 0.08,
      duration: AppMotion.durationOf(context, AppMotion.rowScroll),
      curve: AppMotion.ease,
    );
    if (mounted &&
        _showAbout &&
        _aboutReveal == request &&
        anchor.mounted &&
        FocusManager.instance.primaryFocus == focusAtStart) {
      entry.focusNode.requestFocus();
    }
  }

  bool _returnFromAbout() {
    if (!_showAbout) return false;
    ++_aboutReveal;
    setState(() => _showAbout = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_showAbout) {
        final node = _searchController.text.trim().isNotEmpty
            ? _searchFocus
            : _aboutEntry;
        node.requestFocus();
      }
    });
    widget.onSectionChanged?.call(_availableSection(_active.value));
    return true;
  }
  @override
  void dispose() {
    _searchFocus.removeListener(_onSearchInteraction);
    _searchController.removeListener(_onSearchInteraction);
    _aboutHeading.dispose();
    _aboutEntry.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    _resultFocus.dispose();
    _searchIndex.dispose();
    _active.dispose();
    _restorePreviousFocus();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if ((_searchFocus.hasFocus || _resultFocus.hasFocus) &&
            _searchController.text.isNotEmpty) {
          _searchController.clear();
          _searchFocus.requestFocus();
        } else if (!_returnFromAbout()) {
          widget.onClose();
        }
      },
    },
    child: FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: _SettingsControlsTheme(
        child: context.isGlass
            ? DecoratedBox(
                decoration: GlassTokens.backdrop(context),
                child: _buildLayout(),
              )
            : ColoredBox(color: context.palette.bg, child: _buildLayout()),
      ),
    ),
  );

  Widget _buildLayout() => LayoutBuilder(
    builder: (context, constraints) {
      final glass = context.isGlass;
      final compact = glass ? constraints.maxWidth <= 760 : constraints.maxWidth < 700;
      final sections = _sections;
      final layout = Flex(
        direction: compact ? Axis.vertical : Axis.horizontal,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FocusTraversalOrder(
            order: const NumericFocusOrder(0),
            child: FocusTraversalGroup(
              policy: WidgetOrderTraversalPolicy(),
              child: ValueListenableBuilder<SettingsSection>(
                valueListenable: _active,
                builder: (_, active, _) =>
                    _buildNavigation(compact, sections, active),
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Keep the scroll position and editors while showing About.
                      Offstage(
                        offstage: _showAbout,
                        child: ExcludeFocus(
                          excluding: _showAbout,
                          child: TickerMode(
                            enabled: widget.visible && !_showAbout,
                            child: _SettingsDocument(
                              key: _document,
                              compact: compact,
                              visible: widget.visible && !_showAbout,
                              initialSection: _requestedDocumentSection,
                              openRequestId: widget.openRequestId,
                              onAllSectionsMounted: () {
                                if (!_aboutMounted && mounted) {
                                  WidgetsBinding.instance.addPostFrameCallback((_) {
                                    if (!_aboutMounted && mounted) {
                                      setState(() => _aboutMounted = true);
                                    }
                                  });
                                }
                              },
                              sections: {
                                for (final section in sections)
                                  section: SettingsSearchScope(
                                    index: _searchIndex,
                                    section: section,
                                    child: _buildSection(context, section),
                                  ),
                              },
                              active: _active,
                              onSectionChanged: widget.onSectionChanged,
                            ),
                          ),
                        ),
                      ),
                      if (_aboutMounted)
                        Offstage(
                          offstage: !_showAbout,
                          child: ExcludeFocus(
                            excluding: !_showAbout,
                            child: TickerMode(
                              enabled: widget.visible && _showAbout,
                              child: SettingsSearchScope(
                                index: _searchIndex,
                                section: SettingsSection.about,
                                child: SettingsFormTheme(
                                  child: AboutPanel(
                                    key: const ValueKey('settings-about'),
                                    playerEngine: widget.playerEngine,
                                    updateSection: widget.updateSection,
                                    onResetAll: widget.onResetAll,
                                    headingFocusNode: _aboutHeading,
                                    visible: widget.visible && _showAbout,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (compact)
                        Positioned(
                          top: 0,
                          left: glass ? 10 : AppSpacing.lg,
                          right: glass ? 10 : AppSpacing.lg,
                          child: FocusTraversalOrder(
                            order: const NumericFocusOrder(1),
                            child: FocusTraversalGroup(
                              policy: WidgetOrderTraversalPolicy(),
                              child: _buildCompactResults(
                                sections,
                                constraints.maxHeight,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                _SettingsSaveStatus(
                  key: ObjectKey(widget.settingsRepository),
                  repository: widget.settingsRepository,
                  configRepository: widget.configRepository,
                ),
              ],
            ),
          ),
        ],
      );
      if (!glass) return layout;
      final insets = compact
          ? const EdgeInsets.symmetric(vertical: 5)
          : const EdgeInsets.fromLTRB(18, 10, 0, 14);
      return SettingsPane(
        width: constraints.maxWidth - insets.horizontal - (compact ? 0 : 206),
        child: Padding(padding: insets, child: layout),
      );
    },
  );

  Widget _buildSection(BuildContext context, SettingsSection section) =>
      switch (section) {
        SettingsSection.configSources => TextSelectionTheme(
          data: TextSelectionTheme.of(
            context,
          ).copyWith(selectionColor: context.palette.sourceInputSelection),
          child: ConfigSourcesPanel(
            key: const ValueKey('settings-config-sources'),
            configRepository: widget.configRepository,
            settingsRepository: widget.settingsRepository,
            onAddConfig: widget.onAddConfig,
            selectDepot: widget.selectDepot,
            pickExportPath: widget.pickExportPath,
            companionSpiderApi: widget.companionSpiderApi,
          ),
        ),
        SettingsSection.liveSources => switch (widget.liveRepository) {
          final liveRepository? => LiveSourcesPanel(
            key: const ValueKey('settings-live-sources'),
            activeSection: _active,
            liveRepository: liveRepository,
          ),
          null => const SizedBox.shrink(),
        },
        SettingsSection.emby => _PanelScaffold(
          title: 'Emby 媒体库',
          subtitle: '用服务器上的个人账号登录，跨设备继续观看。',
          sourceSection: true,
          children: [if (widget.embyPanel case final panel?) panel],
        ),
        SettingsSection.cloudAccounts => switch (widget.cloudDriveRepository) {
          final repo? => CloudAccountsPanel(
            key: const ValueKey('settings-cloud-accounts'),
            repository: repo,
          ),
          null => const SizedBox.shrink(),
        },
        SettingsSection.general => GeneralSettingsPanel(
          key: const ValueKey('settings-general'),
          desktopControls: widget.desktopControls,
          configRepository: widget.configRepository,
          settingsRepository: widget.settingsRepository,
          cacheMaintenance: widget.cacheMaintenance,
          epgRepository: widget.epgRepository,
          dataBackupService: widget.dataBackupService,
          isPlaybackActive: widget.isPlaybackActive,
          pickBackupSavePath: widget.pickBackupSavePath,
          pickBackupOpenPath: widget.pickBackupOpenPath,
          companionSpiderApi: widget.companionSpiderApi,
        ),
        SettingsSection.appearance => AppearancePanel(
          key: const ValueKey('settings-appearance'),
          settingsRepository: widget.settingsRepository,
          wallpaperStore:
              widget.wallpaperStore ??
              WallpaperStore(probeSize: probeWallpaperImageSize),
          pickWallpaperPath: widget.pickWallpaperPath,
          onRestart: widget.onRestart,
          mdblistApiKeyAccount: widget.mdblistApiKeyAccount,
          activeSection: _active,
          checkMdblistAuthorization: widget.checkMdblistAuthorization,
          onMdblistAuthorize: widget.onMdblistAuthorize,
          onMdblistDisconnect: widget.onMdblistDisconnect,
        ),
        SettingsSection.player => PlayerSettingsPanel(
          key: const ValueKey('settings-player'),
          settingsRepository: widget.settingsRepository,
          application: widget.playerSettingsApplication,
          danmakuAvailable: widget.danmakuAvailable,
        ),
        SettingsSection.shortcuts => PlayerShortcutsPanel(
          key: const ValueKey('settings-shortcuts'),
          desktopControls: widget.desktopControls,
          settingsRepository: widget.settingsRepository,
        ),
        SettingsSection.about => throw ArgumentError.value(section),
      };

  static const _sectionNames = {
    SettingsSection.configSources: '配置源管理',
    SettingsSection.liveSources: '直播源',
    SettingsSection.emby: 'Emby 媒体库',
    SettingsSection.cloudAccounts: '网盘登录',
    SettingsSection.general: '通用',
    SettingsSection.appearance: '外观',
    SettingsSection.player: '播放器与解码',
    SettingsSection.shortcuts: '快捷键',
    SettingsSection.about: '关于',
  };

  List<_SettingsSearchMatch> _searchResults(
    List<SettingsSection> sections,
    String input,
  ) {
    final query = SettingsSearchQuery(input);
    if (query.isEmpty) return [];
    final available = {...sections, SettingsSection.about};
    String title(_SettingsSearchMatch result) =>
        result.entry?.title ?? _sectionNames[result.section]!;
    return <_SettingsSearchMatch>[
      for (final section in available)
        if (query.matches([_sectionNames[section]!]))
          (section: section, entry: null),
      for (final entry in _searchIndex.entries)
        if (available.contains(entry.section) &&
            query.matches(entry.text) &&
            // A matching section link already opens its own heading.
            (entry.title != _sectionNames[entry.section] ||
                !query.matches([entry.title])))
          (section: entry.section, entry: entry),
    ]..sort((a, b) {
      final byRank = query.rank(title(a)).compareTo(query.rank(title(b)));
      if (byRank != 0) return byRank;
      final bySection = a.section.index.compareTo(b.section.index);
      return bySection != 0 ? bySection : title(a).compareTo(title(b));
    });
  }

  void _activateSearch(_SettingsSearchMatch result, {required bool compact}) {
    if (!compact) {
      _selectSection(result.section, entry: result.entry);
      return;
    }
    // A keyboard-activated result loses its focus node when the popup closes.
    _searchFocus.requestFocus();
    _searchController.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _selectSection(result.section, entry: result.entry);
    });
  }

  OutlineInputBorder _searchBorder(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(22),
    borderSide: BorderSide(color: color),
  );

  Widget _glassSaveHint(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 11, 4, 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.check_rounded, size: 14, color: context.palette.ink),
        const SizedBox(width: 6),
        Text(
          '修改后自动保存',
          style: TextStyle(fontSize: 12, color: context.palette.t3),
        ),
      ],
    ),
  );

  Widget _buildSearchField(
    List<SettingsSection> sections, {
    required bool compact,
  }) => TextField(
    style: context.isGlass
        ? TextStyle(fontSize: 13, height: 1.5, color: context.palette.t1)
        : null,
    key: const ValueKey('settings-search'),
    controller: _searchController,
    focusNode: _searchFocus,
    textInputAction: TextInputAction.search,
    onEditingComplete: () {},
    onSubmitted: (text) {
      final matches = _searchResults(sections, text);
      if (matches.length == 1) {
        _activateSearch(matches.single, compact: compact);
      }
    },
    decoration: InputDecoration(
      labelText: context.isGlass ? null : '搜索设置',
      hintText: context.isGlass ? '搜索设置' : null,
      hintStyle: context.isGlass ? TextStyle(color: context.palette.t3) : null,
      filled: context.isGlass ? true : null,
      fillColor: context.isGlass ? GlassTokens.wash(context) : null,
      enabledBorder: context.isGlass ? _searchBorder(context.palette.line) : null,
      focusedBorder: context.isGlass ? _searchBorder(context.palette.ink) : null,
      contentPadding: context.isGlass
          ? const EdgeInsets.symmetric(horizontal: 6, vertical: 6)
          : null,
      isDense: true,
      prefixIcon: const Icon(Icons.search_rounded, size: 18),
      prefixIconConstraints: BoxConstraints(
        minWidth: context.isGlass ? 38 : 34,
        minHeight: context.isGlass ? (compact ? 34 : 39) : 48,
      ),
      suffixIconConstraints: context.isGlass
          ? const BoxConstraints.tightFor(width: 32, height: 32)
          : null,
      suffixIcon: _searchController.text.isEmpty
          ? null
          : IconButton(
              tooltip: '清除搜索',
              icon: const Icon(Icons.close_rounded, size: 18),
              padding: context.isGlass ? EdgeInsets.zero : null,
              onPressed: () {
                _searchController.clear();
                _searchFocus.requestFocus();
              },
            ),
    ),
  );

  Widget _buildSearchResults(
    List<SettingsSection> sections, {
    required bool compact,
  }) {
    final matches = _searchResults(sections, _searchController.text);
    return Focus(
      focusNode: _resultFocus,
      includeSemantics: false,
      child: SingleChildScrollView(
        key: const ValueKey('settings-search-results'),
        primary: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (matches.isEmpty)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Text(
                    '没有匹配的设置',
                    style: TextStyle(
                      color: context.palette.t2,
                      fontSize: AppType.label,
                    ),
                  ),
                ),
              ),
            for (final result in matches)
              _SectionTab(
                key: result.entry == null
                    ? ValueKey('settings-search-section:${result.section.name}')
                    : ObjectKey(result.entry!.anchor),
                label: result.entry?.title ?? _sectionNames[result.section]!,
                detail: result.entry == null
                    ? null
                    : _sectionNames[result.section],
                icon: _sectionIcons[result.section]!,
                selected: false,
                onTap: () => _activateSearch(result, compact: compact),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactResults(
    List<SettingsSection> sections,
    double height,
  ) => ListenableBuilder(
    listenable: _searchChanges,
    builder: (context, _) {
      if (_searchController.text.trim().isEmpty) return const SizedBox.shrink();
      final p = context.palette;
      final glass = context.isGlass;
      return Material(
        color: p.pop,
        elevation: 4,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: p.line),
          borderRadius: BorderRadius.circular(glass ? 18 : AppRadii.sm),
        ),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (height * (glass ? .37 : .32)).clamp(0, 240),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xs),
            child: _buildSearchResults(sections, compact: true),
          ),
        ),
      );
    },
  );

  Map<SettingsSection, IconData> get _sectionIcons => {
    SettingsSection.configSources: context.isGlass ? Icons.folder_outlined : Icons.cloud_outlined,
    SettingsSection.liveSources: Icons.live_tv_rounded,
    SettingsSection.emby: Icons.video_library_outlined,
    SettingsSection.cloudAccounts: Icons.cloud_done_outlined,
    SettingsSection.general: Icons.tune_rounded,
    SettingsSection.appearance: context.isGlass ? Icons.nightlight_outlined : Icons.image_outlined,
    SettingsSection.player: context.isGlass ? Icons.play_arrow_rounded : Icons.memory_rounded,
    SettingsSection.shortcuts: Icons.keyboard_outlined,
    SettingsSection.about: Icons.info_outline_rounded,
  };

  Widget _buildNavigation(
    bool compact,
    List<SettingsSection> sections,
    SettingsSection active,
  ) {
    final back = FocusOutline(
      color: context.palette.focus,
      child: TextButton.icon(
        onPressed: widget.onClose,
        icon: const Icon(Icons.arrow_back_rounded, size: 18),
        label: const Text('返回'),
      ),
    );
    final glass = context.isGlass;
    if (compact) {
      final panel = Padding(
        padding: glass
            ? const EdgeInsets.all(8)
            : const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (!widget.hasWindowBack) back,
                Expanded(
                  child: SettingsSelect<SettingsSection>(
                    controlKey: const ValueKey('settings-section-picker'),
                    label: '设置分区',
                    value: _availableSection(active),
                    options: {
                      for (final section in sections)
                        section: _sectionNames[section]!,
                    },
                    onChanged: _selectCompactSection,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Semantics(
                  selected: _showAbout,
                  child: CurtainButton(
                    key: const ValueKey('settings-section:about'),
                    focusNode: _aboutEntry,
                    onPressed: () =>
                        _selectCompactSection(SettingsSection.about),
                    icon: Icons.info_outline_rounded,
                    label: '关于',
                    variant: CurtainButtonVariant.text,
                  ),
                ),
              ],
            ),
            SizedBox(height: glass ? 7 : AppSpacing.xs),
            ListenableBuilder(
              listenable: _searchController,
              builder: (_, _) => _buildSearchField(sections, compact: true),
            ),
          ],
        ),
      );
      if (!glass) return panel;
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
        child: LiquidGlass(radius: 19, child: panel),
      );
    }
    final short = glass && MediaQuery.sizeOf(context).height <= 410;
    return ListenableBuilder(
      listenable: _searchController,
      builder: (context, _) {
        final hasQuery = _searchController.text.trim().isNotEmpty;
        return Container(
          key: const ValueKey('settings-navigation'),
          width: glass ? 206 : 200,
          padding: glass
              ? EdgeInsets.fromLTRB(10, short ? 4 : 13, 10, short ? 4 : 9)
              : null,
          decoration: glass ? GlassTokens.decoration(context, radius: 25) : BoxDecoration(
            border: Border(right: BorderSide(color: context.palette.line)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.hasWindowBack)
                Padding(
                  padding: glass ? EdgeInsets.zero : const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.lg,
                    AppSpacing.md,
                    0,
                  ),
                  child: Align(alignment: Alignment.centerLeft, child: back),
                ),
              Padding(
                padding: glass ? EdgeInsets.zero : const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.md,
                  0,
                ),
                child: _buildSearchField(sections, compact: false),
              ),
              Expanded(
                child: Padding(
                  padding: glass ? EdgeInsets.symmetric(vertical: short ? 4 : 10) : const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.sm,
                    AppSpacing.md,
                    AppSpacing.xl,
                  ),
                  child: hasQuery
                      ? ListenableBuilder(
                          listenable: _searchIndex,
                          builder: (_, _) => _buildSearchResults(sections, compact: false),
                        )
                      : SingleChildScrollView(
                          key: const ValueKey('settings-section-scroll'),
                          primary: false,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final section in sections) ...[
                                if (section != sections.first)
                                  SizedBox(height: glass ? 5 : AppSpacing.xs),
                                _SectionTab(
                                  key: ValueKey(
                                    'settings-section:${section.name}',
                                  ),
                                  label: _sectionNames[section]!,
                                  icon: _sectionIcons[section]!,
                                  selected: !_showAbout && active == section,
                                  onTap: () => _selectSection(section),
                                ),
                              ],
                            ],
                          ),
                        ),
                ),
              ),
              if (!hasQuery)
                Padding(
                  padding: glass ? EdgeInsets.only(bottom: short ? 0 : 10) : const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.sm,
                    AppSpacing.md,
                    AppSpacing.lg,
                  ),
                  child: _SectionTab(
                    key: const ValueKey('settings-section:about'),
                    label: _sectionNames[SettingsSection.about]!,
                    icon: _sectionIcons[SettingsSection.about]!,
                    selected: _showAbout,
                    onTap: () => _selectSection(SettingsSection.about),
                    focusNode: _aboutEntry,
                  ),
                ),
              if (glass && !short)
                _glassSaveHint(context)
              else if (!glass)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 12, 24),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: context.palette.line),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 0, 0),
                    child: Text(
                      '修改后自动保存',
                      style: TextStyle(
                        fontSize: AppType.caption,
                        color: context.palette.t3,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SectionTab extends StatefulWidget {
  const _SectionTab({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.focusNode,
    this.detail,
  });

  final String label;
  final String? detail;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  @override
  State<_SectionTab> createState() => _SectionTabState();
}

class _SectionTabState extends State<_SectionTab> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final glass = context.isGlass;
    final radius = BorderRadius.circular(glass ? 16 : AppRadii.sm);
    final selected = glass && widget.selected;
    return Semantics(
      button: true,
      selected: widget.selected,
      child: FocusRing(
        focusNode: widget.focusNode,
        onTap: widget.onTap,
        color: p.focus,
        borderRadius: radius,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Material(
            animationDuration: Duration.zero,
            color: _hovered && !selected
                ? (glass ? GlassTokens.wash(context) : p.s2)
                : Colors.transparent,
            borderRadius: radius,
            child: InkWell(
              canRequestFocus: false,
              borderRadius: radius,
              hoverColor: Colors.transparent,
              splashFactory: NoSplash.splashFactory,
              onTap: widget.onTap,
              child: Stack(
                children: [
                  if (selected)
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: GlassTokens.decoration(context, radius: 16, selected: true),
                      ),
                    ),
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: glass ? 43 : 40),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.sm,
                        horizontal: AppSpacing.md,
                      ),
                      child: Row(
                        children: [
                          ExcludeSemantics(
                            child: Icon(
                              widget.icon,
                              size: glass ? 18 : 14,
                              color: widget.selected ? p.ink : p.t3,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.label,
                                  style: TextStyle(
                                    fontSize: AppType.body,
                                    color: selected
                                        ? p.ink
                                        : widget.selected || _hovered
                                        ? p.t1
                                        : p.t2,
                                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                                  ),
                                ),
                                if (widget.detail case final detail?)
                                  Text(
                                    detail,
                                    style: TextStyle(
                                      fontSize: AppType.caption,
                                      color: p.t3,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RowDivider extends StatelessWidget {
  const _RowDivider();

  @override
  Widget build(BuildContext context) =>
      Divider(height: 1, thickness: 1, color: context.palette.line);
}
