import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../../core/config/models/vod_config.dart';
import '../../../core/danmaku/danmaku_controller.dart';
import '../../../core/danmaku/danmaku_settings.dart';
import '../../../core/danmaku/live_danmaku_models.dart';
import '../../../core/player/embedded_playback.dart';
import '../../../core/player/models/player_settings.dart';
import '../../../core/player/models/player_state.dart';
import '../../../core/player/models/track_info.dart';
import '../../../core/player/mpv_player_engine.dart';
import '../../../core/player/playback_cache.dart';
import '../../../core/player/playback_intent.dart';
import '../../../core/player/playback_commands.dart';
import '../../../core/player/seek_recovery_controller.dart';
import '../../../core/player/timeline_thumbnail.dart';
import '../../../core/segments/intro_playback.dart';
import '../../../core/settings/models/play_skip_preferences.dart';
import '../../../core/settings/settings_repository.dart';
import '../../../core/segments/segment_models.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/app_theme.dart';
import '../../theme/liquid_glass.dart';
import '../widgets/app_select_menu.dart';
import 'player_glass.dart';
import '../keyboard/player_shortcuts.dart';
import '../settings/settings_controls.dart' show SettingsSelect;
import 'danmaku_blocklist_dialog.dart';
import 'danmaku_layer.dart';
import 'danmaku_search_dialog.dart';
import 'danmaku_settings_panel.dart';
import 'episode_drawer.dart';
import 'hls_ad_panel.dart';
import 'playback_preparing_overlay.dart';
import '../widgets/focus_ring.dart';
import '../widgets/horizontal_scroll_area.dart';
import '../widgets/app_message.dart';
import '../dialogs/app_dialog.dart';
import '../widgets/live_indicator.dart';
import '../window/desktop_controls_controller.dart';
import '../window/desktop_window_manager.dart';
import 'playback_behavior_controller.dart';
import 'live_channel_drawer.dart';
import 'live_danmaku_layer.dart';
import 'native_playback_choices.dart';
import 'player_focus_guard.dart';
import 'playback_error_panel.dart';
import 'playback_info_overlay.dart';
import 'player_osd_overlay.dart';
import 'player_corner_osd.dart';
import 'player_color_hdr_panel.dart';
import 'player_toolbox_panel.dart';
import 'player_video_brightness_control.dart';
import 'sleep_timer_controller.dart';
import 'live_source_picker.dart';
import 'playback_mode_badge.dart';
import 'segment_panel.dart';
import 'segment_runner.dart';
import 'playback_source_nav.dart';
import 'player_source_switch_actions.dart';
import 'local_subtitle_picker.dart';
import 'subtitle_scale_menu.dart';
import 'player_mini_progress.dart';
import 'skip_marker_action.dart';
import 'timeline_thumbnail_preview.dart';

export 'playback_source_nav.dart';

part 'player_chrome.dart';
part 'player_timeline_hover.dart';
part 'player_panel.dart';

// ---- 播放器控制层（顶部 / 底部）恒定深色 chrome ----
//
// 控制层遮罩与前景与主题解耦（视频播放器惯例：控制层恒深、前景恒浅）。
// 浅色主题下若沿用主题色，会出现「白色渐变盖住画面 + 深色文字压深底」的
// 错位观感（用户实机反馈）。固定值取深色主题的对应色。
// 刻意固定色：调整前先确认控制层遮罩仍为深色。
const Color _chromeScrim = AppOverlay.scrim;
const Color _chromeScrimFade = Colors.transparent;
const Color _chromeInk = AppOverlay.foreground;
const Color _chromeHighlight = AppOverlay.foreground;
const Color _chromeTrack = AppOverlay.track;

/// 控件在 44px 行内居中，点击盒与图标中心保持一致。
const double _controlHitSize = 40;

/// 画面缩放模式 → 视频纹理适配方式（比例强制由 mpv `video-aspect-override` 负责）。
BoxFit videoFitForScale(String scale) => switch (scale) {
  'fill' => BoxFit.fill,
  'crop' => BoxFit.cover,
  _ => BoxFit.contain,
};

/// §43 弹幕视图模型（由宿主装配：加载 / 缓存 / 取消都在宿主的 [DanmakuController]）。
class PlayerDanmakuNav {
  const PlayerDanmakuNav({
    required this.state,
    required this.enabled,
    required this.onToggle,
    this.settings = DanmakuSettings.defaults,
    this.onSettingsChanged,
    this.searchController,
  });

  /// 播放页「弹幕设置」抽屉里改了设置（宿主负责落盘）；为 null 时不显示该入口。
  final ValueChanged<DanmakuSettings>? onSettingsChanged;

  /// 外观与屏蔽（设置页「弹幕」分组，实时生效）
  final DanmakuSettings settings;

  /// 加载状态（含已解析的弹幕轨）
  final ValueListenable<DanmakuState> state;

  /// 当前播放是否显示弹幕
  final bool enabled;

  /// 「弹」按钮 / D 键
  final VoidCallback onToggle;

  /// 宿主传同一个控制器，播放页才有「搜索弹幕」入口（手动换源）；
  /// 为 null 时不显示该按钮（例如宿主还没接上手动搜索）。
  final DanmakuController? searchController;
}

/// 实时弹幕由宿主管理连接；消息流只承载聊天，状态通过 [state] 单独通知。
@immutable
class PlayerLiveDanmakuNav {
  const PlayerLiveDanmakuNav({
    required this.messages,
    required this.enabled,
    required this.settings,
    required this.onToggle,
    required this.onSettingsChanged,
    required this.state,
    required this.status,
    required this.error,
  });

  final Stream<List<LiveDanmakuMessage>> messages;
  final ValueListenable<bool> enabled;
  final ValueListenable<DanmakuSettings> settings;
  final VoidCallback onToggle;
  final ValueChanged<DanmakuSettings> onSettingsChanged;
  final Listenable state;
  final LiveDanmakuStatus Function() status;
  final String? Function() error;
}

/// 播放器内切集视图模型（由宿主装配；组件保持哑视图，切换逻辑不在组件内）。
class PlayerEpisodeNav {
  /// 是否可切到上一集（首集为 false → 按钮禁用）。
  final bool canPrev;

  /// 是否可切到下一集（末集为 false → 按钮禁用）。
  final bool canNext;

  /// 切换进行中：两个按钮一并禁用，防重复触发。
  final bool switching;

  final VoidCallback onPrevEpisode;
  final VoidCallback onNextEpisode;

  const PlayerEpisodeNav({
    required this.canPrev,
    required this.canNext,
    this.switching = false,
    required this.onPrevEpisode,
    required this.onNextEpisode,
  });
}

/// 播放器内刷新视图模型（由宿主装配；组件保持哑视图，刷新逻辑不在组件内）。
class PlayerRefreshNav {
  /// 刷新进行中：按钮禁用并吸收点击。
  final bool busy;

  final VoidCallback onRefresh;

  const PlayerRefreshNav({required this.busy, required this.onRefresh});
}

/// 播放器内片头 / 片尾视图模型（由宿主装配；0 表示未设置）。
///
/// 写入语义：`onSetOpeningAt` / `onSetEndingAt` 接收**绝对时间点**（毫秒），
/// 片尾的「距片尾偏移」换算、范围与重叠校验、持久化都在宿主完成；
/// 组件只负责触发，不落任何盘。
class PlayerSkipNav {
  final int openingMs;
  final int endingMs;

  /// 片头片尾总开关；关闭时「跳过片头」胶囊不应出现。
  final bool enabled;
  final ValueChanged<bool>? onEnabledChanged;

  /// 设为片头 / 片尾（参数为绝对时间点毫秒）。
  final ValueChanged<int> onSetOpeningAt;
  final ValueChanged<int> onSetEndingAt;

  /// 清除片头 / 片尾标记。
  final VoidCallback onClearOpening;
  final VoidCallback onClearEnding;

  const PlayerSkipNav({
    this.openingMs = 0,
    this.endingMs = 0,
    this.enabled = true,
    this.onEnabledChanged,
    required this.onSetOpeningAt,
    required this.onSetEndingAt,
    required this.onClearOpening,
    required this.onClearEnding,
  });
}

/// 播放器内重播视图模型（由宿主装配；为空时隐藏重播按钮）。
class PlayerReplayNav {
  /// 切换 / 刷新进行中：重播禁用，避免与启动链路竞争。
  final bool busy;
  final VoidCallback onReplay;

  const PlayerReplayNav({required this.busy, required this.onReplay});
}

/// 播放器内视频轨视图模型（由宿主装配；为空时不显示「视轨」）。
///
/// 通过可选能力接口从真实引擎装配，测试替身不提供该视图模型即自动隐藏入口。
class PlayerVideoTracksNav {
  final List<TrackInfo> tracks;
  final Stream<List<TrackInfo>> tracksStream;
  final Future<void> Function(TrackInfo track) onSelect;

  /// 当前是否处于「关闭视频」状态（mpv `vid=no`）。
  final bool isDisabled;

  const PlayerVideoTracksNav({
    required this.tracks,
    required this.tracksStream,
    required this.onSelect,
    this.isDisabled = false,
  });
}

/// 播放器内音轨视图模型（由宿主装配；为空时不显示「音轨」）。
class PlayerAudioTracksNav {
  final List<TrackInfo> Function() _readTracks;
  List<TrackInfo> get tracks => _readTracks();
  final Stream<List<TrackInfo>> tracksStream;
  final Future<void> Function(TrackInfo track) onSelect;

  const PlayerAudioTracksNav({
    required List<TrackInfo> Function() readTracks,
    required this.tracksStream,
    required this.onSelect,
  }) : _readTracks = readTracks;
}

/// 播放器内字幕视图模型（由宿主装配；为空时不显示「字幕」）。
class PlayerSubtitleTracksNav {
  final List<TrackInfo> Function() _readTracks;
  List<TrackInfo> get tracks => _readTracks();
  final Stream<List<TrackInfo>> tracksStream;
  final Future<void> Function(TrackInfo track) onSelect;

  /// 关闭字幕；为空时不显示「关闭字幕」项。
  final Future<void> Function()? onDisable;

  final int? Function()? readSession;
  final bool Function()? canScale;
  final double Function()? readScale;
  final Future<bool> Function(double factor)? onSetScale;
  final Future<bool> Function(String path, {required int session})? onLoadLocal;
  final SubtitleFilePicker? filePicker;

  const PlayerSubtitleTracksNav({
    required List<TrackInfo> Function() readTracks,
    required this.tracksStream,
    required this.onSelect,
    this.onDisable,
    this.readSession,
    this.canScale,
    this.readScale,
    this.onSetScale,
    this.onLoadLocal,
    this.filePicker,
  }) : _readTracks = readTracks;
}

/// 播放器内重置视图模型（由宿主装配；为空时不显示「重置」）。
class PlayerResetNav {
  /// 切换 / 刷新进行中：重置禁用，避免与启动链路竞争。
  final bool enabled;
  final Future<void> Function() onReset;

  const PlayerResetNav({this.enabled = true, required this.onReset});
}

/// 播放器内「线路」分组里的一条线路。
class PlayerLineOption {
  /// `session.sources` 的下标（选项可能因缺集而跳号，不能用列表位置代替）。
  final int index;
  final String name;

  /// 当前正在播放的线路（显示勾选、不可点）。
  final bool current;

  /// 本次会话里已尝试并失败的线路（灰显、不可点）。
  /// 确认失败（解析为空 / 启动抛错）；只是「用过」不算。
  final bool unavailable;

  const PlayerLineOption({
    required this.index,
    required this.name,
    this.current = false,
    this.unavailable = false,
  });
}

/// 播放器内线路视图模型（SET-12 重做；由宿主装配，组件保持哑视图）。
///
/// 只有一条线路时宿主应传 null，面板不显示「线路」分组。
class PlayerLineNav {
  final List<PlayerLineOption> options;

  /// 换线 / 刷新 / 切集进行中：全部线路不可点。
  final bool busy;

  /// `index` 是 `session.sources` 的下标（不是 options 的下标）。
  final void Function(int index) onSelect;

  const PlayerLineNav({
    required this.options,
    required this.busy,
    required this.onSelect,
  });
}

/// 从真实 mpv 引擎装配三个轨道视图模型（宿主使用；测试可用假引擎直接验证接线）。
({
  PlayerAudioTracksNav audio,
  PlayerSubtitleTracksNav subtitle,
  PlayerVideoTracksNav video,
})
buildPlayerTrackNavs(
  MpvPlayerEngine engine, {
  SubtitleFilePicker? filePicker,
}) => (
  audio: PlayerAudioTracksNav(
    readTracks: () => engine.audioTracks,
    tracksStream: engine.audioTracksStream,
    onSelect: engine.selectAudioTrack,
  ),
  subtitle: PlayerSubtitleTracksNav(
    readTracks: () => engine.subtitleTracks,
    tracksStream: engine.subtitleTracksStream,
    onSelect: engine.selectSubtitleTrack,
    onDisable: engine.disableSubtitle,
    readSession: () => engine.subtitleSession,
    canScale: () => engine.canScaleSubtitle,
    readScale: () => engine.subtitleScale,
    onSetScale: engine.setSubtitleScale,
    onLoadLocal: engine.loadLocalSubtitle,
    filePicker: filePicker,
  ),
  video: PlayerVideoTracksNav(
    tracks: engine.videoTracks,
    tracksStream: engine.videoTracksStream,
    onSelect: engine.selectVideoTrack,
    isDisabled: engine.isVideoDisabled,
  ),
);

/// Windows 桌面端高清视频渲染与交互控制播放器组件
class DesktopVideoPlayer extends ConsumerStatefulWidget {
  final MpvPlayerEngine playerEngine;
  final DesktopWindowManager windowManager;

  /// 画面缩放模式（`PlayerSettings.scale`）：决定视频纹理在窗口中的适配方式
  final String scale;
  final VoidCallback? onBack;
  final Future<PlaybackToggleResult?> Function()? onTogglePlayback;

  /// 可替换平台视频表面，控制栏与播放状态仍使用同一条真实渲染链路。
  /// 未提供时使用 MPV 视频纹理。
  final Widget? videoSurface;
  final ValueListenable<EmbeddedPlaybackSession?>? embeddedPlayback;

  /// 播放内切集视图模型；为空时不显示「上一集 / 下一集」（直播 / 推送 / 单集）。
  final PlayerEpisodeNav? episodeNav;

  /// 播放面板的点播目录及线路。
  final PlayerEpisodeListNav? episodeListNav;

  /// 当前自动连播偏好；未提供时不显示开关，设置读写仍由宿主处理。
  final bool? autoPlayNextEpisode;
  final ValueChanged<bool>? onAutoPlayNextEpisodeChanged;

  /// 当前站源 / 直播源的显示名（不是播放地址）。
  final String? playbackSourceName;

  /// Caption supplied by the active host session without altering media metadata.
  final String? playbackTitle;

  /// 宿主提供已匹配的片名标识；为 null 时不显示。
  final ImageProvider? playbackTitleLogo;

  /// 播放内刷新视图模型；为空时不显示「刷新」。
  final PlayerRefreshNav? refreshNav;

  /// 播放内片头 / 片尾视图模型；为空时不显示这两个入口（直播 / 推送 / 续播）。
  final PlayerSkipNav? skipNav;

  /// 播放内重播视图模型；为空时不显示「重播」。
  final PlayerReplayNav? replayNav;

  /// 当前播放引擎信息（如「MPV 播放器」）；为空时不显示。
  final String? playerInfoLabel;

  /// 画面比例选择回调（复用 `PlayerSettings.scaleOptions`）；为空时不显示比例入口。
  final Future<void> Function(String scale)? onScaleChanged;

  /// 视频轨视图模型；为空时不显示「视轨」。
  final PlayerVideoTracksNav? videoTracksNav;

  /// 音轨视图模型；为空时不显示「音轨」。
  final PlayerAudioTracksNav? audioTracksNav;

  /// 字幕视图模型；为空时不显示「字幕」。
  final PlayerSubtitleTracksNav? subtitleTracksNav;

  /// 重置视图模型；为空时不显示「重置」。
  final PlayerResetNav? resetNav;

  /// 线路视图模型；为空或只有一条线路时不显示「线路」分组。
  final PlayerLineNav? lineNav;

  final PlayerQualityNav? qualityNav;
  final PlayerSourceSwitchNav? sourceSwitchNav;

  /// 外部播放器入口；宿主取得播放地址并具备启动资格时提供。
  final PlayerExternalNav? externalNav;

  /// 兼容宿主传入的 seek 能力；恢复状态不参与提示或控制栏显隐。
  final SeekRecoveryCapable? seekRecovery;

  /// 直播页左上角「播放方式」胶囊；为空时不显示（点播 / 未进入直播）。
  final PlaybackModeNav? playbackModeNav;

  /// 兼容旧调用；播放页不再使用它，直播源切换由首页负责。
  final LiveSourceNav? liveSourceNav;

  /// ⑤-3 直播切台快捷键（← / →）：仅直播时由宿主传入；为空时保持快退 / 快进。
  final VoidCallback? onLivePrev;
  final VoidCallback? onLiveNext;

  /// 有频道时，播放面板的第一页显示频道列表及其左缘唤出入口。
  final List<Live>? liveChannels;

  /// 当前频道在 [liveChannels] 中的下标（抽屉高亮 / 滚动定位）。
  final int liveCurrentIndex;

  /// 已收藏频道的键集合（§34）：抽屉顶部置顶「收藏频道」小节用它过滤。
  final Set<String> liveFavoriteKeys;

  /// 抽屉选台回调；[liveChannels] 为空时不会触发。
  final ValueChanged<int>? onLiveSelect;

  /// 抽屉「管理频道」入口回调。
  final VoidCallback? onLiveManage;

  /// 播放页激活时是否隐藏窗口自绘标题栏（§38 沉浸播放）。
  ///
  /// 组件只把状态同步给窗口层（`DesktopWindowManager.setImmersive`），
  /// 标题栏的浮出 / 收回由窗口框架负责；`false` 时回到传统布局。
  final bool hideWindowTitleBar;

  /// §51 底栏隐藏后是否显示贴底细进度线（设置中心「播放页」开关，实时生效）。
  final bool showMiniProgress;

  /// 是否显示 HLS 广告识别区间及悬停标签，实时生效。
  final bool showHlsAdTimeline;

  /// 控制条显示时在左上角显示当前视频宽高。默认关闭。
  final bool showResolution;
  final CornerOsdSettings cornerOsd;

  /// 主快进键长按时的临时倍速（`PlayerSettings.holdRate`，实时生效）。
  final double holdRate;

  /// 长按临时加速开始时收到用户原倍速，结束时收到 null。
  final ValueChanged<double?>? onHoldBaseRateChanged;

  final PlayerShortcutBindings shortcuts;

  /// §55 播放中鼠标静止 5 秒后隐藏光标（`PlayerSettings.autoHideCursor`，实时生效）。
  final bool autoHideCursor;

  /// 起播准备态（§16）：非空时在画面上盖一层骨架/失败面板。
  ///
  /// 解析播放地址在弱网下要几秒；把播放页先亮出来、状态放页内，
  /// 用户点完立刻有反馈，且失败可原地重试。
  final PlaybackIntent? preparing;

  /// 准备失败时的「重试」回调。
  final VoidCallback? onRetryPrepare;

  /// 准备态的「返回」回调（退出准备态回到列表）。
  final VoidCallback? onCancelPrepare;

  /// 起播后检测到「正在播放但音量为 0」时回调一次（§36）。
  ///
  /// 用来提醒用户「不是没声音，是被静音了」。同一播放器实例只触发一次。
  final VoidCallback? onMutedPlaybackDetected;

  /// 用户把音量调到某个值（含静音 / 取消静音）后回调（§36）。
  ///
  /// 播放器只负责 UI 与 OSD；「记住这个音量」由宿主决定怎么落盘，
  /// 这样窗口层不用认识 SettingsRepository。
  final ValueChanged<double>? onVolumeCommitted;

  /// 用户在播放器中手动切换倍速（快捷键 / 倍速菜单）后回调；长按临时加速与直播不回调。
  final ValueChanged<double>? onRateCommitted;

  /// 开始播放时自动进入全屏（仅本次起播首次进入播放态触发一次）。
  final bool autoFullScreenOnPlay;

  /// 后台播放（窗口最小化或隐藏到托盘时继续播放）。默认关闭。
  final bool backgroundPlayback;

  /// 播放中自动进入画中画模式。
  final AutoPipMode autoPipMode;

  /// 播放页当前是否处于前景可见态（打开全屏设置页被 Offstage 遮挡时为 false）。
  final bool playerForegroundActive;
  /// 点播弹幕；实时弹幕来源存在时由 [liveDanmakuNav] 接管入口与绘制。
  final PlayerDanmakuNav? danmakuNav;

  /// 宿主提供的「配置弹幕服务」入口，仅在无弹幕来源的点播面板显示。
  final VoidCallback? onConfigureDanmaku;

  /// 实时弹幕来源；不依赖媒体类型或点播弹幕服务配置。
  final PlayerLiveDanmakuNav? liveDanmakuNav;

  final SettingsRepository? introSettings;
  const DesktopVideoPlayer({
    super.key,
    required this.playerEngine,
    required this.windowManager,
    this.hideWindowTitleBar = true,
    this.showMiniProgress = true,
    this.showHlsAdTimeline = true,
    this.showResolution = false,
    this.cornerOsd = CornerOsdSettings.defaults,
    this.holdRate = PlayerSettings.defaultHoldRate,
    this.onHoldBaseRateChanged,
    this.shortcuts = PlayerShortcutBindings.defaults,
    this.autoHideCursor = true,
    this.scale = 'fit',
    this.onBack,
    this.onTogglePlayback,
    this.videoSurface,
    this.embeddedPlayback,
    this.episodeNav,
    this.episodeListNav,
    this.autoPlayNextEpisode,
    this.onAutoPlayNextEpisodeChanged,
    this.playbackSourceName,
    this.playbackTitle,
    this.playbackTitleLogo,
    this.refreshNav,
    this.skipNav,
    this.replayNav,
    this.playerInfoLabel,
    this.onScaleChanged,
    this.videoTracksNav,
    this.audioTracksNav,
    this.subtitleTracksNav,
    this.resetNav,
    this.lineNav,
    this.qualityNav,
    this.sourceSwitchNav,
    this.externalNav,
    this.seekRecovery,
    this.playbackModeNav,
    this.liveSourceNav,
    this.onLivePrev,
    this.onLiveNext,
    this.liveChannels,
    this.liveCurrentIndex = 0,
    this.liveFavoriteKeys = const {},
    this.onLiveSelect,
    this.onLiveManage,
    this.preparing,
    this.onRetryPrepare,
    this.onCancelPrepare,
    this.onVolumeCommitted,
    this.onRateCommitted,
    this.autoFullScreenOnPlay = false,
    this.backgroundPlayback = false,
    this.autoPipMode = AutoPipMode.off,
    this.playerForegroundActive = true,
    this.onMutedPlaybackDetected,
    this.danmakuNav,
    this.onConfigureDanmaku,
    this.liveDanmakuNav,
    this.introSettings,
  });

  @override
  ConsumerState<DesktopVideoPlayer> createState() => _DesktopVideoPlayerState();
}

class _DesktopVideoPlayerState extends ConsumerState<DesktopVideoPlayer> {
  final FocusNode _focusNode = FocusNode();
  late PlayerFocusGuard _focusGuard;
  late DesktopControlsController _desktopControls;
  late PlaybackBehaviorController _behaviorController;
  late SleepTimerController _sleepTimer;
  late int _panelFocusRevision;
  final OsdController _osdController = OsdController();
  StreamSubscription<Duration>? _adNotices;

  void _listenForAdSkips() {
    unawaited(_adNotices?.cancel());
    try {
      _adNotices = widget.playerEngine.hlsAds.skipped.listen((length) {
        if (!mounted || widget.preparing != null) return;
        final seconds = (length.inMilliseconds / 1000).toStringAsFixed(2)
            .replaceFirst(RegExp(r'\.?0+$'), '');
        _osdController.show(Icons.fast_forward_rounded, '已跳过广告 · $seconds 秒',
            duration: const Duration(seconds: 3));
      });
    } on UnimplementedError {
      // A video-only test adapter may omit the HLS session.
    }
  }

  bool _showControls = true;
  bool _showPlaybackInfo = false;
  Timer? _hideControlsTimer;
  static const Duration _hideDelay = Duration(seconds: 3);

  /// §37：指针是否停在顶 / 底控制条热区内。
  ///
  /// 显隐判定从「鼠标在动」改成「指针在热区」—— 画面中部移动不再唤起控制条，
  /// 离开热区 [_chromeExitDelay] 后收起（比 3 秒的键盘兜底快，才符合「移走就隐藏」）。
  bool _pointerInChrome = false;

  /// §44 指针停在右下角片段 / 跳过片头胶囊上（视作控制区：不隐藏控制条）
  bool _pointerOnPill = false;
  static const double _topChromeZone = 62;
  static const double _bottomChromeZone = 110;
  static const double _desktopTimelineHeight = 24;
  static const double _skipIntroPillBottom = 112;
  static const double _skipIntroPillMinHeight = 36;
  static const Duration _chromeExitDelay = Duration(milliseconds: 150);

  /// §55 光标显隐独立于控制条：鼠标在播放器任意位置移动即显示，静止
  /// [PlayerSettings.cursorIdleDelay] 后（且正在播放）隐藏。
  ///
  /// 以前光标跟着 `_showControls` 走，§37 之后画面中部移动不再唤起控制条，
  /// 光标也就跟着「挪了也不出来」，只能把鼠标移出窗口。
  bool _cursorAwake = true;
  Timer? _cursorIdleTimer;
  DateTime? _lastPointerMoveAt;
  /// 沉浸播放（§38）：窗口自绘标题栏此时不渲染，窗口三键并进本顶栏。
  bool _immersive = false;

  final _panelState = _PanelStateNotifier();
  _PlayerPage? get _panelPage => _panelState.page;
  int? get _osdPreviewSize => _panelState.osdPreviewSize;

  void _previewOsdSize(int? value) => _panelState.setOsdPreviewSize(value);
  bool _focusEpisodePage = false;
  bool _episodesDescending = false;
  FocusNode? _beforePanelFocus;
  bool get _panelOpen => _panelPage != null;
  bool get _hasLiveChannels => widget.liveChannels?.isNotEmpty == true;

  /// 左上角「播放方式」菜单是否打开：打开期间顶栏常显、暂停自动隐藏。
  bool _lineMenuOpen = false;
  bool _liveSourceMenuOpen = false;
  bool _qualityMenuOpen = false;
  bool _speedMenuOpen = false;
  Timer? _channelWheelBurst;
  bool _channelWheelUp = false;
  final _surfaceMousePresses = <int>{};
  Timer? _surfaceClickWindow;
  bool _loadingLocalSubtitle = false;

  bool get _drawerOrPanelOpen =>
      _panelOpen ||
      _lineMenuOpen ||
      _liveSourceMenuOpen ||
      _qualityMenuOpen ||
      _speedMenuOpen;

  bool get _hasEditableFocus => playerShortcutHasEditableFocus();

  String _shortcutLabel(PlayerShortcutAction action) => widget.shortcuts
      .keysFor(action)
      .map((binding) => binding.label)
      .join(' / ');

  /// 正在识别播放方式 / 按新方式重新起播：顶栏常显。
  bool get _sourceBusy => widget.playbackModeNav?.busy == true;

  final GlobalKey _bottomBarLayoutKey = GlobalKey();

  // 换行后按实际高度保留热区；隐藏态仍参与布局，可从同一区域唤回。
  double get _bottomChromeHeight {
    final box = _bottomBarLayoutKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize
        ? box.size.height.clamp(_bottomChromeZone, double.infinity)
        : _bottomChromeZone;
  }

  final FocusNode _topBarFocusNode = FocusNode(
    debugLabel: 'PlayerTopBar',
    skipTraversal: true,
    canRequestFocus: false,
  );
  final FocusNode _bottomBarFocusNode = FocusNode(
    debugLabel: 'PlayerBottomBar',
    skipTraversal: true,
    canRequestFocus: false,
  );
  final FocusNode _pillFocusNode = FocusNode(
    debugLabel: 'PlayerSkipPrompts',
    skipTraversal: true,
    canRequestFocus: false,
  );
  bool _segmentUndoOpen = false;
  IntroPlayback? _intro;

  void _bindIntro() {
    final settings = widget.introSettings;
    if (settings != null && !_isLiveMode) {
      if (_intro?.settings == settings && _intro?.engine == widget.playerEngine) return;
      _intro?.dispose();
      _intro = IntroPlayback(widget.playerEngine, settings)..addListener(_introChanged);
    } else {
      _intro?.dispose();
      _intro = null;
    }
  }

  void _introChanged() {
    if (!mounted) return;
    setState(() {
      if (!_hasIntro) _segmentUndoOpen = false;
    });
  }

  bool get _hasIntro => _intro?.hasSegments == true && !_usingEmbedded;
  int get _localOpening => widget.skipNav?.enabled == true ? widget.skipNav!.openingMs : 0;
  int get _localEnding => widget.skipNav?.enabled == true ? widget.skipNav!.endingMs : 0;
  bool _chromeHasFocus = false;

  double _dragSeekPositionMs = -1.0;
  double _lastUnmutedVolume = 100.0;

  /// 进度条悬停态（B5：悬停加粗，200ms 过渡），局部监听避免整页重建。
  final _progressHovered = ValueNotifier<bool>(false);
  final _miniHover = ValueNotifier<double?>(null);

  /// 视轨菜单最近一次成功选择（`auto` / `no` / `video:<id>`），用于关闭态勾选。
  String? _videoSelectionOverride;

  /// 静音提醒只弹一次（同一播放器实例内）。
  bool _mutedHintSent = false;

  /// 静音起播检测用的引擎状态订阅（dispose 时取消）。
  StreamSubscription<PlaybackStatus>? _statusSubscription;

  // The application owns this notifier/controller across player mounts.
  late final ValueListenable<Set<PlayerKeyBinding>> _registeredBindings;

  void _onRegisteredBindingsChanged() {
    if (_registeredBindings.value.contains(
      widget.shortcuts.primarySeekForward,
    )) {
      _holdGesture.cancel();
    }
    if (mounted) setState(() {});
  }

  /// 主快进键临时倍速；进入长按前的倍速，松开 / 失焦时还原。
  late final HoldToSpeedGesture _holdGesture = HoldToSpeedGesture(
    getBinding: () => widget.shortcuts.primarySeekForward,
    getExcludedBindings: () => _registeredBindings.value,
    isEnabled: () =>
        !_isLiveMode &&
        !_usingEmbedded &&
        !_drawerOrPanelOpen &&
        !_hasEditableFocus,
    onTap: () => _handleSeek(const Duration(seconds: 10)),
    onHoldStart: _startHoldRate,
    onHoldEnd: _endHoldRate,
  );
  double? _rateBeforeHold;
  AppLifecycleListener? _lifecycleListener;

  /// 当前会话是否为直播（派生自 `MediaPlaySpec.mode`）。
  ///
  /// 直播：不渲染进度条（[D4] 隐藏而不是只禁用）、时间标签改为「直播 · 已播」、
  /// 常驻细进度线隐藏、所有 seek 入口兜底拒绝。点播保持现状。
  bool get _isLiveMode => widget.playerEngine.currentSpec?.isLive == true;
  bool get _usingEmbedded => widget.embeddedPlayback?.value != null;

  bool get _isDraggingSeek => _dragSeekPositionMs >= 0;
  bool get _hasPlaybackError =>
      widget.playerEngine.status == PlaybackStatus.error;
  bool get _canShowSourceActions =>
      !_isLiveMode &&
      !_hasLiveChannels &&
      !widget.windowManager.isPipNotifier.value;
  bool get _hasQualityChoices =>
      !widget.windowManager.isPipNotifier.value &&
      (widget.qualityNav?.names.length ?? 0) > 1;
  bool get _canShowExternalPlayer =>
      !_usingEmbedded &&
      widget.externalNav != null &&
      widget.preparing == null &&
      !widget.windowManager.isPipNotifier.value &&
      widget.playerEngine.currentSpec?.url.trim().isNotEmpty == true;

  /// 活跃操作和播放错误期间，控制区必须保持可用。
  bool get _chromeVisible =>
      _showControls ||
      widget.preparing != null ||
      _panelOpen ||
      _lineMenuOpen ||
      _liveSourceMenuOpen ||
      _qualityMenuOpen ||
      _speedMenuOpen ||
      _sourceBusy ||
      (_segmentUndoOpen && !widget.windowManager.isPipNotifier.value) ||
      _isDraggingSeek ||
      _hasPlaybackError;

  Future<void> _checkMutedPlayback() async {
    if (_mutedHintSent) return;
    final status = widget.playerEngine.status;
    if (status != PlaybackStatus.playing) return;
    if (widget.playerEngine.volume > 0) return;
    _mutedHintSent = true;
    widget.onMutedPlaybackDetected?.call();
  }

  @override
  void initState() {
    super.initState();
    _listenForAdSkips();
    _bindIntro();
    _desktopControls = ref.read(desktopControlsProvider);
    _focusGuard = _desktopControls.focusGuard;
    _panelFocusRevision = _focusGuard.revision;
    _registeredBindings = _desktopControls.registeredBindings;
    _registeredBindings.addListener(_onRegisteredBindingsChanged);
    _behaviorController = PlaybackBehaviorController(
      isPlaying: () =>
          mounted && widget.playerEngine.status == PlaybackStatus.playing,
      isPaused: () =>
          mounted && widget.playerEngine.status == PlaybackStatus.paused,
      isPip: () => widget.windowManager.isPipNotifier.value,
      isFullScreen: () => widget.windowManager.isFullScreenNotifier.value,
      isMinimized: () => widget.windowManager.isMinimizedNotifier.value,
      isFocused: () => widget.windowManager.isFocusedNotifier.value,
      isVisible: () => _desktopControls.windowState.value?.visible ?? true,
      canAutoPip: () =>
          mounted &&
          widget.playerForegroundActive &&
          widget.preparing == null &&
          !_drawerOrPanelOpen &&
          (ModalRoute.of(context)?.isCurrent ?? true),
      isForegroundVisible: () => mounted && widget.playerForegroundActive,
      pause: () => widget.playerEngine.pause(),
      resume: () => widget.playerEngine.resume(),
      enterFullScreen: () => widget.windowManager.enterFullScreen(),
      enterPip: () => widget.windowManager.enterPip(),
      autoFullScreenOnPlay: widget.autoFullScreenOnPlay,
      backgroundPlayback: widget.backgroundPlayback,
      autoPipMode: widget.autoPipMode,
    );
    _sleepTimer = SleepTimerController(onTriggered: _onSleepTimerTriggered);
    _sleepTimer.state.addListener(_onSleepTimerStateChanged);
    _desktopControls.setSuppressMinimizeToTray(
      () => _behaviorController.shouldSuppressMinimizeToTray,
    );
    widget.windowManager.isPipNotifier.addListener(_onPipChanged);
    widget.windowManager.isPipNotifier.addListener(_onBehaviorWindowChanged);
    widget.windowManager.isMinimizedNotifier.addListener(
      _onBehaviorWindowChanged,
    );
    widget.windowManager.isFocusedNotifier.addListener(
      _onBehaviorWindowChanged,
    );
    _desktopControls.windowState.addListener(_onBehaviorWindowChanged);
    widget.windowManager.isImmersiveNotifier.addListener(_onImmersiveChanged);
    widget.windowManager.isFullScreenNotifier.addListener(_onFullScreenChanged);
    _immersive = widget.windowManager.isImmersiveNotifier.value;
    _syncImmersive(widget.hideWindowTitleBar);
    _topBarFocusNode.addListener(_onChromeFocusChanged);
    _bottomBarFocusNode.addListener(_onChromeFocusChanged);
    _pillFocusNode.addListener(_onChromeFocusChanged);
    if (_hasLiveChannels &&
        widget.preparing == null &&
        !widget.windowManager.isPipNotifier.value) {
      _panelState.setPage(_PlayerPage.episodes, notify: false);
      _focusEpisodePage = true;
    }
    // 引擎是全应用单例（广播流）：订阅必须在 dispose 时取消，否则每进一次播放页
    // 就多挂一个监听，闭包还会拽住整个 State 无法回收（2026-10-28 发布前资源审查）。
    _statusSubscription = widget.playerEngine.statusStream.listen((status) {
      if (!mounted) return;
      _bindIntro();
      if (_isLiveMode) _segmentUndoOpen = false;
      if (status == PlaybackStatus.error) {
        _hideControlsTimer?.cancel();
        setState(() => _showControls = true);
      } else {
        // 错误退出后同步左缘热区资格，不能等下一次鼠标事件。
        setState(() {});
      }
      _behaviorController.onPlaybackStatusChanged(status);
      if (status == PlaybackStatus.completed) {
        _sleepTimer.onEpisodeCompleted();
      }
      if (status == PlaybackStatus.playing) {
        _checkMutedPlayback();
        // 暂停 / 缓冲期间光标不隐藏；恢复播放后重新计时。
        if (_cursorAwake && _cursorIdleTimer?.isActive != true) {
          _armCursorIdle();
        }
        // 自动收起只在「播放中」计时：起播缓冲、直播缓存回填都会让计时落空，
        // 回到播放后补上，否则鼠标不动时工具栏永远常显。
        if (_showControls && _hideControlsTimer?.isActive != true) {
          _startHideTimer();
        }
      }
    });
    _startHideTimer();
    _armCursorIdle();
    // 窗口失焦时收不到 → 的松开事件：主动结束长按，倍速不会卡在临时值。
    _focusNode.addListener(_onPlayerFocusChanged);
    FocusManager.instance.addListener(_onPlayerFocusChanged);
    _lifecycleListener = AppLifecycleListener(onInactive: _holdGesture.cancel);
    final focusRevision = _focusGuard.revision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_panelOpen) {
        unawaited(_requestPlayerFocus(revision: focusRevision));
      }
      _behaviorController.onPlaybackStatusChanged(widget.playerEngine.status);
    });
  }

  void _onBehaviorWindowChanged() {
    _behaviorController.onWindowStateChanged();
  }

  void _setSuppressAutoNextEpisode(bool suppress) {
    try {
      widget.playerEngine.suppressAutoNextEpisode = suppress;
    } on UnimplementedError {
      // A video-only test adapter may omit MpvPlayerEngine extensions.
    }
  }

  void _onSleepTimerStateChanged() {
    _setSuppressAutoNextEpisode(
      _sleepTimer.state.value.mode == SleepTimerMode.afterEpisode,
    );
  }

  void _onSleepTimerTriggered() {
    if (!mounted) return;
    unawaited(widget.playerEngine.pause());
    _osdController.show(Icons.bedtime_rounded, '定时关闭已暂停播放');
  }

  void _handleScreenshot() {
    if (_usingEmbedded) {
      _osdController.show(Icons.info_outline_rounded, '截图仅支持 mpv 播放器');
      return;
    }
    unawaited(
      widget.playerEngine.captureUserScreenshot().then((savedPath) {
        if (!mounted) return;
        if (savedPath == null) {
          _osdController.show(Icons.error_outline_rounded, '截图失败');
        } else {
          final name = savedPath.split(RegExp(r'[\\/]')).last;
          _osdController.show(
            Icons.camera_alt_rounded,
            '已保存截图',
            subText: name,
          );
        }
      }),
    );
  }

  void _handleFrameStep(bool back) {
    if (_isLiveMode || _usingEmbedded) return;
    unawaited(
      widget.playerEngine.frameStep(back: back).then((ok) {
        if (!mounted || !ok) return;
        _osdController.show(
          back ? Icons.skip_previous_rounded : Icons.skip_next_rounded,
          back ? '上一帧' : '下一帧',
        );
      }),
    );
  }

  void _onPlayerFocusChanged() {
    if (!_focusNode.hasFocus || _drawerOrPanelOpen || _hasEditableFocus) {
      _holdGesture.cancel();
    }
  }

  bool _isShortcutBound(PlayerKeyBinding binding) {
    for (final action in PlayerShortcutAction.values) {
      if (widget.shortcuts.keysFor(action).contains(binding)) return true;
    }
    return false;
  }

  KeyEventResult _handlePlayerKeyEvent(KeyEvent event) {
    if (_drawerOrPanelOpen || _hasEditableFocus) {
      _holdGesture.cancel();
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent &&
        !_isLiveMode &&
        !_usingEmbedded &&
        !HardwareKeyboard.instance.isControlPressed &&
        !HardwareKeyboard.instance.isAltPressed &&
        !HardwareKeyboard.instance.isMetaPressed &&
        !HardwareKeyboard.instance.isShiftPressed) {
      if (event.logicalKey == LogicalKeyboardKey.period &&
          !_isShortcutBound(const PlayerKeyBinding('period'))) {
        _handleFrameStep(false);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.comma &&
          !_isShortcutBound(const PlayerKeyBinding('comma'))) {
        _handleFrameStep(true);
        return KeyEventResult.handled;
      }
    }
    return _holdGesture.handleKeyEvent(event);
  }

  void _startHoldRate() {
    _rateBeforeHold = widget.playerEngine.rate;
    widget.onHoldBaseRateChanged?.call(_rateBeforeHold);
    final rate = widget.holdRate;
    widget.playerEngine.setRate(rate);
    _osdController.show(
      Icons.fast_forward_rounded,
      '${_rateLabel(rate)}x ▶▶',
      persistent: true,
    );
  }

  void _endHoldRate() {
    final restore = _rateBeforeHold;
    _rateBeforeHold = null;
    if (restore == null) return;
    widget.onHoldBaseRateChanged?.call(null);
    widget.playerEngine.setRate(restore);
    if (mounted) _osdController.dismiss();
  }

  static String _rateLabel(double rate) =>
      rate == rate.roundToDouble() ? rate.toInt().toString() : rate.toString();

  @override
  void didUpdateWidget(covariant DesktopVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playerEngine != widget.playerEngine) _listenForAdSkips();
    _bindIntro();
    if (oldWidget.shortcuts != widget.shortcuts) _holdGesture.cancel();
    if (widget.episodeNav?.switching == true &&
        oldWidget.episodeNav?.switching != true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _holdGesture.cancel();
      });
    }
    if (widget.preparing != null ||
        (oldWidget.liveChannels?.isNotEmpty == true && !_hasLiveChannels)) {
      if (_panelOpen) {
        _panelState.setPage(null, notify: false);
        _beforePanelFocus = null;
        _startHideTimer();
      }
    } else if (!widget.windowManager.isPipNotifier.value &&
        oldWidget.liveChannels?.isNotEmpty != true &&
        _hasLiveChannels) {
      _panelState.setPage(_PlayerPage.episodes, notify: false);
      _focusEpisodePage = true;
    }
    if (oldWidget.videoTracksNav != widget.videoTracksNav) {
      _videoSelectionOverride = null;
    }
    if (oldWidget.hideWindowTitleBar != widget.hideWindowTitleBar) {
      _syncImmersive(widget.hideWindowTitleBar);
    }
    if (oldWidget.autoFullScreenOnPlay != widget.autoFullScreenOnPlay ||
        oldWidget.backgroundPlayback != widget.backgroundPlayback ||
        oldWidget.autoPipMode != widget.autoPipMode) {
      _behaviorController.updateSettings(
        autoFullScreenOnPlay: widget.autoFullScreenOnPlay,
        backgroundPlayback: widget.backgroundPlayback,
        autoPipMode: widget.autoPipMode,
      );
    }
    if (oldWidget.playerForegroundActive != widget.playerForegroundActive) {
      _behaviorController.onWindowStateChanged();
    }
    final wasBusy = oldWidget.playbackModeNav?.busy ?? false;
    if (wasBusy != _sourceBusy) {
      if (_sourceBusy) {
        _hideControlsTimer?.cancel();
        _showControls = true;
      } else {
        _startHideTimer();
      }
    }
    if (widget.playbackModeNav == null && _lineMenuOpen) {
      _lineMenuOpen = false;
    }
    if (widget.liveSourceNav == null) _liveSourceMenuOpen = false;
    if (!_hasIntro ||
        _isLiveMode ||
        widget.playerEngine != oldWidget.playerEngine) {
      _segmentUndoOpen = false;
    }
  }

  /// 「播放方式」菜单开合：打开时顶栏常显并暂停自动隐藏；关闭后恢复计时。
  void _handleSourceMenuOpen(bool open) {
    if (_lineMenuOpen == open) return;
    if (open) _holdGesture.cancel();
    setState(() {
      _lineMenuOpen = open;
      if (open && _hasLiveChannels) {
        _panelState.setPage(null, notify: false);
        _beforePanelFocus = null;
      }
    });
    if (open) {
      _hideControlsTimer?.cancel();
      if (!_showControls) setState(() => _showControls = true);
    } else if (mounted) {
      _startHideTimer();
    }
  }

  void _handleLiveSourceMenuOpen(bool open) {
    if (!mounted || _liveSourceMenuOpen == open) return;
    if (open) _holdGesture.cancel();
    setState(() {
      _liveSourceMenuOpen = open;
      if (open) _showControls = true;
    });
    _startHideTimer();
  }

  @override
  void dispose() {
    unawaited(_adNotices?.cancel());
    _registeredBindings.removeListener(_onRegisteredBindingsChanged);
    _intro?.dispose();
    _holdGesture.dispose();
    _lifecycleListener?.dispose();
    _focusNode.removeListener(_onPlayerFocusChanged);
    FocusManager.instance.removeListener(_onPlayerFocusChanged);
    unawaited(_statusSubscription?.cancel());
    _hideControlsTimer?.cancel();
    _cursorIdleTimer?.cancel();
    _channelWheelBurst?.cancel();
    _surfaceClickWindow?.cancel();
    _syncImmersive(false);
    _desktopControls.setSuppressMinimizeToTray(null);
    _setSuppressAutoNextEpisode(false);
    _sleepTimer.state.removeListener(_onSleepTimerStateChanged);
    _sleepTimer.dispose();
    _behaviorController.dispose();
    widget.windowManager.isPipNotifier.removeListener(_onPipChanged);
    widget.windowManager.isPipNotifier.removeListener(_onBehaviorWindowChanged);
    widget.windowManager.isMinimizedNotifier.removeListener(
      _onBehaviorWindowChanged,
    );
    widget.windowManager.isFocusedNotifier.removeListener(
      _onBehaviorWindowChanged,
    );
    _desktopControls.windowState.removeListener(_onBehaviorWindowChanged);
    widget.windowManager.isFullScreenNotifier.removeListener(_onFullScreenChanged);
    widget.windowManager.isImmersiveNotifier.removeListener(
      _onImmersiveChanged,
    );
    _topBarFocusNode.removeListener(_onChromeFocusChanged);
    _topBarFocusNode.dispose();
    _bottomBarFocusNode.removeListener(_onChromeFocusChanged);
    _bottomBarFocusNode.dispose();
    _pillFocusNode.removeListener(_onChromeFocusChanged);
    _pillFocusNode.dispose();
    _panelState.dispose();
    _progressHovered.dispose();
    _miniHover.dispose();
    _focusNode.dispose();
    _osdController.dispose();
    super.dispose();
  }

  Future<void> _requestPlayerFocus({
    required int revision,
    FocusNode? target,
  }) async {
    final guard = _focusGuard;
    if (!mounted || !await guard.mayRequestFocus(revision: revision)) {
      return;
    }
    if (!mounted ||
        !identical(guard, _focusGuard) ||
        guard.revision != revision ||
        _drawerOrPanelOpen) {
      return;
    }
    final node = target ?? _focusNode;
    if (node.context != null && node.canRequestFocus) node.requestFocus();
  }

  void _onUserActivity({int? revision}) {
    // Callers can be asynchronous completions: only input handlers open epochs.
    if (!_focusNode.hasFocus) {
      unawaited(
        _requestPlayerFocus(revision: revision ?? _focusGuard.revision),
      );
    }
    if (!_showControls) {
      setState(() => _showControls = true);
    }
    _startHideTimer();
  }

  void _startHideTimer() => _scheduleHide(_hideDelay);

  void _scheduleHide(Duration delay) {
    _hideControlsTimer?.cancel();
    // 焦点在控制条内时不自动隐藏（WCAG 2.2 focus-not-obscured）；
    // §37：指针停在热区里时也不隐藏（「放上去就显示」）。
    if (_chromeHasFocus ||
        _pointerInChrome ||
        _lineMenuOpen ||
        _liveSourceMenuOpen ||
        _qualityMenuOpen ||
        _speedMenuOpen ||
        _panelOpen ||
        _isDraggingSeek ||
        _sourceBusy) {
      return;
    }
    if (widget.playerEngine.status == PlaybackStatus.playing) {
      _hideControlsTimer = Timer(delay, () {
        if (mounted &&
            widget.playerEngine.status == PlaybackStatus.playing &&
            !_pointerInChrome &&
            !_isDraggingSeek &&
            !_qualityMenuOpen &&
            !_speedMenuOpen &&
            !_panelOpen) {
          setState(() => _showControls = false);
        }
      });
    }
  }

  void _previewSeek(double value) {
    _hideControlsTimer?.cancel();
    setState(() {
      _dragSeekPositionMs = value;
      _showControls = true;
    });
  }

  void _commitSeek(double value) {
    if (!_isLiveMode) {
      unawaited(
        widget.playerEngine.seek(Duration(milliseconds: value.toInt())),
      );
    }
    setState(() => _dragSeekPositionMs = -1.0);
    _startHideTimer();
  }

  /// §55 鼠标移动：光标立即显示并重新开始静止计时（节流避免每像素重建 Timer）。
  void _onPointerMoved() {
    _lastPointerMoveAt = DateTime.now();
    if (!_cursorAwake) setState(() => _cursorAwake = true);
    if (_cursorIdleTimer?.isActive != true) _armCursorIdle();
  }

  void _armCursorIdle([Duration? delay]) {
    _cursorIdleTimer?.cancel();
    _cursorIdleTimer = Timer(delay ?? PlayerSettings.cursorIdleDelay, () {
      if (!mounted || !widget.autoHideCursor) return;
      // 暂停 / 缓冲 / 出错时保持可见（要点按钮）；恢复播放时由状态监听重新计时。
      if (widget.playerEngine.status != PlaybackStatus.playing) return;
      final lastMove = _lastPointerMoveAt;
      if (lastMove != null) {
        final elapsed = DateTime.now().difference(lastMove);
        if (elapsed < PlayerSettings.cursorIdleDelay) {
          _armCursorIdle(PlayerSettings.cursorIdleDelay - elapsed);
          return;
        }
      }
      if (_cursorAwake) setState(() => _cursorAwake = false);
    });
  }

  /// 光标是否可见：关闭自动隐藏、最近动过、或控制条正显示（指针可能停在按钮上）。
  bool get _cursorVisible =>
      !widget.autoHideCursor || _cursorAwake || _chromeVisible;

  /// §37：指针位置决定显隐 —— 只认顶 / 底热区，画面中部移动不再唤起。
  void _onChromeHover(Offset localPosition) {
    _onPointerMoved();
    final size = context.size;
    if (size == null) return;
    // Preserve the passive mini track's hover as the bottom controls slide in.
    _miniHover.value = widget.showMiniProgress &&
        (!_chromeVisible || _miniHover.value != null) &&
        localPosition.dy >= size.height - PlayerMiniProgressTrack.trackHeight && size.width > 0
        ? (localPosition.dx / size.width).clamp(0.0, 1.0)
        : null;
    // PiP 小窗保留旧口径：窗口只有 400×225，热区化会让整窗都是热区。
    if (widget.windowManager.isPipNotifier.value) {
      _onUserActivity();
      return;
    }
    final inZone =
        _pointerOnPill ||
        localPosition.dy <= _topChromeZone ||
        localPosition.dy >= size.height - _bottomChromeHeight;
    if (inZone) {
      _pointerInChrome = true;
      _hideControlsTimer?.cancel();
      if (!_showControls) setState(() => _showControls = true);
      return;
    }
    _pointerInChrome = false;
    // 已经排期过就不再反复重置（悬停事件非常密集）。
    if (_showControls && _hideControlsTimer?.isActive != true) {
      _scheduleHide(_chromeExitDelay);
    }
  }

  /// 指针离开播放器（例如移到窗口标题栏）时按「移走就隐藏」处理。
  void _onChromeExit() {
    _miniHover.value = null;
    if (widget.windowManager.isPipNotifier.value) return;
    _pointerInChrome = false;
    if (_showControls) _scheduleHide(_chromeExitDelay);
  }

  /// 把「沉浸播放」开关同步给窗口层。
  ///
  /// 必须挪出 build 相位：窗口框架用 `ValueListenableBuilder` 监听它，
  /// 在 initState / didUpdateWidget 里直接改通知器会触发
  /// 「setState() called during build」。微任务在当帧回调结束后执行，既安全又不闪。
  void _syncImmersive(bool value) {
    final manager = widget.windowManager;
    scheduleMicrotask(() {
      if (value && !mounted) return;
      manager.setImmersive(value);
    });
  }

  void _onFullScreenChanged() {
    if (!mounted || !widget.windowManager.isFullScreenNotifier.value ||
        widget.windowManager.isPipNotifier.value || !(_hasLiveChannels || _isLiveMode)) {
      return;
    }
    if (!_showControls) setState(() => _showControls = true);
    _startHideTimer();
  }

  void _onImmersiveChanged() {
    final immersive = widget.windowManager.isImmersiveNotifier.value;
    if (immersive == _immersive) return;
    if (mounted) setState(() => _immersive = immersive);
  }

  void _onChromeFocusChanged() {
    final hasFocus =
        _bottomBarFocusNode.hasFocus ||
        _topBarFocusNode.hasFocus ||
        _pillFocusNode.hasFocus;
    if (hasFocus == _chromeHasFocus) return;
    _chromeHasFocus = hasFocus;
    _hideControlsTimer?.cancel();
    if (hasFocus && !_showControls) {
      setState(() => _showControls = true);
    } else if (!hasFocus) {
      _startHideTimer();
    }
  }

  void _onSegmentUndoChanged(bool open) {
    if (!mounted || _segmentUndoOpen == open) return;
    setState(() => _segmentUndoOpen = open);
  }

  void _openPanel(_PlayerPage page) {
    if (widget.windowManager.isPipNotifier.value || widget.preparing != null) {
      return;
    }
    _panelFocusRevision = _focusGuard.revision;
    if (!_panelOpen) _beforePanelFocus = FocusManager.instance.primaryFocus;
    _holdGesture.cancel();
    _hideControlsTimer?.cancel();
    _focusEpisodePage = page == _PlayerPage.episodes;
    if (!_showControls) {
      setState(() {
        _showControls = true;
        _panelState.setPage(page, notify: false);
      });
    } else {
      _panelState.setPage(page);
    }
  }

  void _selectPanelPage(_PlayerPage page) {
    _panelFocusRevision = _focusGuard.revision;
    _focusEpisodePage = false;
    _panelState.setPage(page, clearOsdPreview: true);
  }

  void _toggleEpisodeOrder() {
    _episodesDescending = !_episodesDescending;
    _panelState.bump();
  }

  void _setPlaybackInfoVisible(bool show) =>
      setState(() => _showPlaybackInfo = show);

  void _closePanel({bool restoreFocus = false}) {
    if (!_panelOpen) return;
    final revision = _focusGuard.revision;
    final previous = _beforePanelFocus;
    _beforePanelFocus = null;
    if (!_showControls) {
      setState(() {
        _panelState.setPage(null, clearOsdPreview: true, notify: false);
      });
    } else {
      _panelState.setPage(null, clearOsdPreview: true);
    }
    if (restoreFocus &&
        previous != null &&
        previous.context != null &&
        previous.canRequestFocus &&
        previous.ancestors.contains(_focusNode)) {
      unawaited(_requestPlayerFocus(revision: revision, target: previous));
    } else {
      unawaited(_requestPlayerFocus(revision: revision));
    }
    _scheduleHide(_chromeExitDelay);
  }

  void _togglePanel() {
    if (_panelOpen) {
      _closePanel();
    } else {
      _openPanel(
        _hasLiveChannels ||
                _isLiveMode ||
                widget.episodeListNav != null ||
                widget.lineNav != null
            ? _PlayerPage.episodes
            : _PlayerPage.picture,
      );
    }
  }

  /// 画面单击：控制条收起时第一次单击只呼出控制条（issue #10-⑤），
  /// 已展开时才切换播放 / 暂停；键盘 / 控制条按钮仍直接切换。
  void _handleSurfaceTap() {
    if (_panelOpen) {
      _closePanel();
      return;
    }
    if (!_showControls) {
      _onUserActivity();
      return;
    }
    _togglePlayPause();
  }

  Future<void> _togglePlayPause() async {
    final focusRevision = _focusGuard.revision;
    final result =
        await (widget.onTogglePlayback?.call() ??
            togglePlayback(widget.playerEngine));
    if (!mounted || result == null) return;
    if (result == PlaybackToggleResult.paused) {
      _osdController.show(Icons.pause_rounded, '已暂停');
    } else {
      _osdController.show(Icons.play_arrow_rounded, '播放中');
    }
    _onUserActivity(revision: focusRevision);
  }

  void _handleSeek(Duration delta) {
    // 直播没有可 seek 的时间轴：UI 层先兜底拒绝（引擎侧还有一层，
    // 防止画中画 / 脚本等将来新增的入口把直播推进「seek → 流错误 → 重连」）。
    if (_isLiveMode) {
      _osdController.show(Icons.live_tv_rounded, '直播不支持拖动');
      _onUserActivity();
      return;
    }
    final curPos = widget.playerEngine.position;
    final dur = widget.playerEngine.duration;
    // 切换广告分片时可能暂报零时长或短片时长，不能把快进限幅成回跳。
    if (dur <= Duration.zero || (delta > Duration.zero && curPos > dur)) {
      _osdController.show(Icons.schedule_rounded, '时间轴暂不可用');
      _onUserActivity();
      return;
    }
    final targetMs = (curPos.inMilliseconds + delta.inMilliseconds).clamp(
      0,
      dur.inMilliseconds,
    );
    final targetDuration = Duration(milliseconds: targetMs);
    widget.playerEngine.seek(targetDuration);

    final isForward = delta > Duration.zero;
    _osdController.show(
      isForward ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded,
      '${isForward ? '+' : ''}${delta.inSeconds}s',
      subText: '${_formatDuration(targetDuration)} / ${_formatDuration(dur)}',
    );
    _onUserActivity();
  }

  double get _maxVolume {
    try {
      return widget.playerEngine.playbackSettings.maxVolume
          .toDouble()
          .clamp(100.0, 200.0);
    } on UnimplementedError {
      return 100.0;
    }
  }

  void _handleVolumeAdjust(double delta) {
    final currentVol = widget.playerEngine.volume;
    final targetVol = (currentVol + delta).clamp(0.0, _maxVolume);
    widget.playerEngine.setVolume(targetVol);
    if (targetVol > 0) _lastUnmutedVolume = targetVol;

    _osdController.show(
      targetVol == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      '音量: ${targetVol.toInt()}%',
    );
    _commitVolume(targetVol);
    _onUserActivity();
  }

  /// 把最新音量交给宿主记住（§36）。静音时上报 0 —— 宿主会跳过 0，
  /// 避免「静音一次，下次进来默认音量也变成 0」。
  void _commitVolume(double value) {
    widget.onVolumeCommitted?.call(value);
  }

  void _handleToggleMute() {
    final currentVol = widget.playerEngine.volume;
    if (currentVol > 0) {
      _lastUnmutedVolume = currentVol;
      widget.playerEngine.setVolume(0.0);
      _osdController.show(Icons.volume_off_rounded, '已静音');
      _commitVolume(0);
    } else {
      final restoreVol =
          (_lastUnmutedVolume > 0 ? _lastUnmutedVolume : 100.0)
              .clamp(0.0, _maxVolume)
              .toDouble();
      widget.playerEngine.setVolume(restoreVol);
      _osdController.show(
        Icons.volume_up_rounded,
        '音量: ${restoreVol.toInt()}%',
      );
      _commitVolume(restoreVol);
    }
    _onUserActivity();
  }

  void _handleRateAdjust(double delta, {bool reset = false}) {
    if (_isLiveMode || _usingEmbedded) return;
    _holdGesture.cancel();
    final currentRate = widget.playerEngine.rate;
    final targetRate = reset ? 1.0 : (currentRate + delta).clamp(0.25, 3.0);
    widget.playerEngine.setRate(targetRate);
    widget.onRateCommitted?.call(targetRate);

    _osdController.show(Icons.speed_rounded, '倍速: ${targetRate}x');
    _onUserActivity();
  }

  void _handlePrevEpisode() {
    final nav = widget.episodeNav;
    if (nav == null || nav.switching || !nav.canPrev) return;
    _holdGesture.cancel();
    _osdController.show(Icons.skip_previous_rounded, '上一集');
    nav.onPrevEpisode();
    _onUserActivity();
  }

  void _handleNextEpisode() {
    final nav = widget.episodeNav;
    if (nav == null || nav.switching || !nav.canNext) return;
    _holdGesture.cancel();
    _osdController.show(Icons.skip_next_rounded, '下一集');
    nav.onNextEpisode();
    _onUserActivity();
  }

  void _handleRefresh() {
    final nav = widget.refreshNav;
    if (nav == null || nav.busy) return;
    _osdController.show(Icons.refresh_rounded, '刷新中…');
    nav.onRefresh();
    _onUserActivity();
  }

  bool get _skipEditBusy =>
      widget.preparing != null ||
      _sourceBusy ||
      widget.episodeNav?.switching == true ||
      widget.refreshNav?.busy == true ||
      widget.sourceSwitchNav?.busy == true;

  SkipMarkerDecision _automaticSkipDecision() => assessSkipMarker(
    positionMs: widget.playerEngine.position.inMilliseconds,
    durationMs: widget.playerEngine.duration.inMilliseconds,
    openingMs: widget.skipNav?.openingMs ?? 0,
    endingMs: widget.skipNav?.endingMs ?? 0,
    hasSession:
        widget.skipNav != null && widget.playerEngine.currentSpec != null,
    isLive: _isLiveMode,
    busy: _skipEditBusy || _isDraggingSeek,
  );

  void _handleAutomaticSkip() {
    // Read again at click time: tooltip data can predate a seek or a switch.
    final decision = _automaticSkipDecision();
    _onUserActivity();
    if (!decision.allowed) {
      showAppMessage(decision.message, type: AppMessageType.warning);
      return;
    }
    final nav = widget.skipNav!;
    if (decision.side == SkipMarkerSide.ending) {
      nav.onSetEndingAt(decision.positionMs);
    } else {
      nav.onSetOpeningAt(decision.positionMs);
    }
  }

  Widget _buildAutomaticSkipButton() => _withDuration(
    (_) => StreamBuilder<Duration>(
      key: ObjectKey(widget.playerEngine),
      stream: widget.playerEngine.positionStream,
      initialData: widget.playerEngine.position,
      builder: (context, _) => _buildBottomControlTooltip(
        iconOnly: true,
        message: _automaticSkipDecision().message,
        child: _ControlButton(
          key: const ValueKey('player-bottom-skip'),
          icon: Icons.flag_outlined,
          onPressed: _handleAutomaticSkip,
        ),
      ),
    ),
  );

  void _handleOpeningSkip() {
    final nav = widget.skipNav;
    if (nav == null) return;
    nav.onSetOpeningAt(widget.playerEngine.position.inMilliseconds);
    _onUserActivity();
  }

  void _handleEndingSkip() {
    final nav = widget.skipNav;
    if (nav == null) return;
    nav.onSetEndingAt(widget.playerEngine.position.inMilliseconds);
    _onUserActivity();
  }

  void _handleClearOpeningSkip() {
    final nav = widget.skipNav;
    if (nav == null) return;
    nav.onClearOpening();
    _onUserActivity();
  }

  void _handleClearEndingSkip() {
    final nav = widget.skipNav;
    if (nav == null) return;
    nav.onClearEnding();
    _onUserActivity();
  }

  void _onSurfacePointerDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse) {
      _surfaceMousePresses.add(event.pointer);
    }
  }

  void _onSurfacePointerUp(PointerUpEvent event) {
    if (!_surfaceMousePresses.remove(event.pointer)) return;
    _surfaceClickWindow?.cancel();
    _surfaceClickWindow = Timer(
      kDoubleTapTimeout,
      () => _surfaceClickWindow = null,
    );
  }

  bool _canAdjustBrightnessWithWheel(PointerScrollEvent event, Size size) {
    final keyboard = HardwareKeyboard.instance;
    final position = event.localPosition;
    if (!keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed ||
        keyboard.isMetaPressed ||
        event.kind != PointerDeviceKind.mouse ||
        event.scrollDelta.dy.abs() <= event.scrollDelta.dx.abs() ||
        position.dy <= _topChromeZone ||
        position.dy >= size.height - _bottomChromeHeight ||
        !_focusNode.hasFocus ||
        _hasEditableFocus ||
        _drawerOrPanelOpen ||
        ModalRoute.isCurrentOf(context) == false ||
        _surfaceMousePresses.isNotEmpty ||
        _surfaceClickWindow != null ||
        _channelWheelBurst != null ||
        _isDraggingSeek ||
        _rateBeforeHold != null ||
        _sourceBusy ||
        widget.preparing != null ||
        _hasPlaybackError ||
        _usingEmbedded ||
        widget.windowManager.isPipNotifier.value) {
      return false;
    }
    final dimensions = widget.playerEngine.dimensions;
    if (dimensions.width <= 0 || dimensions.height <= 0) return false;
    final fitted = applyBoxFit(
      videoFitForScale(widget.scale),
      Size(dimensions.width.toDouble(), dimensions.height.toDouble()),
      size,
    );
    return Alignment.center
        .inscribe(fitted.destination, Offset.zero & size)
        .contains(position);
  }

  Future<void> _stepVideoBrightness(int delta) async {
    final engine = widget.playerEngine;
    final value = await engine.stepVideoBrightness(delta);
    if (!mounted ||
        engine != widget.playerEngine ||
        value == null ||
        _usingEmbedded ||
        _drawerOrPanelOpen ||
        _rateBeforeHold != null) {
      return;
    }
    _osdController.show(
      Icons.brightness_6_rounded,
      '视频亮度: ${videoBrightnessLabel(value)}',
    );
  }

  void _handleSurfacePointerSignal(PointerSignalEvent event, Size size) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    final position = event.localPosition;
    final mid = size.width / 2;
    final up = event.scrollDelta.dy < 0;
    final channelZone =
        (widget.liveChannels?.length ?? 0) > 1 &&
        !widget.windowManager.isPipNotifier.value &&
        position.dx >= size.width / 4 &&
        position.dx <= mid;
    if (!channelZone) {
      if (position.dx >= mid) {
        _handleVolumeAdjust(up ? 5.0 : -5.0);
      } else if (_canAdjustBrightnessWithWheel(event, size)) {
        GestureBinding.instance.pointerSignalResolver.register(event, (_) {
          unawaited(_stepVideoBrightness(up ? 5 : -5));
        });
      }
      return;
    }
    if (event.kind != PointerDeviceKind.mouse ||
        event.scrollDelta.dy.abs() <= event.scrollDelta.dx.abs() ||
        position.dy <= _topChromeZone ||
        position.dy >= size.height - _bottomChromeHeight ||
        _drawerOrPanelOpen ||
        _sourceBusy ||
        widget.preparing != null) {
      return;
    }
    final step = up ? widget.onLivePrev : widget.onLiveNext;
    if (step == null) return;
    // 飞轮的连续同向事件只开一次流；反向或停滚后可立即选另一台。
    final repeated = _channelWheelBurst != null && _channelWheelUp == up;
    _channelWheelBurst?.cancel();
    _channelWheelUp = up;
    _channelWheelBurst = Timer(
      const Duration(milliseconds: 220),
      () => _channelWheelBurst = null,
    );
    if (!repeated) step();
  }

  /// 时间轴右键菜单：在点击处设置片头 / 片尾，或清除已设标记。
  Future<void> _showTimelineMenu(
    BuildContext menuContext,
    TapUpDetails details,
    double fraction,
  ) async {
    final nav = widget.skipNav;
    if (nav == null || _skipEditBusy) return;
    final focusRevision = _focusGuard.revision;
    final durMs = widget.playerEngine.duration.inMilliseconds;
    final blocked = durMs <= 0;
    final clickedMs = (fraction * durMs).round();
    final at = _formatDuration(Duration(milliseconds: clickedMs));
    final choice = await showMenu<int>(
      context: menuContext,
      color: PlayerGlass.popupColor(menuContext),
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      menuPadding: PlayerGlass.popupPadding,
      shape: PlayerGlass.popupShape(menuContext),
      position: RelativeRect.fromLTRB(
        details.globalPosition.dx,
        details.globalPosition.dy,
        details.globalPosition.dx,
        details.globalPosition.dy,
      ),
      items: [
        PlayerActionMenuItem<int>(
          value: 0,
          enabled: !blocked,
          height: 36,
          child: _menuIconRow(Icons.skip_next_rounded, '设为片头（$at）'),
        ),
        PlayerActionMenuItem<int>(
          value: 1,
          enabled: !blocked,
          height: 36,
          child: _menuIconRow(Icons.skip_previous_rounded, '设为片尾（$at）'),
        ),
        const PopupMenuDivider(),
        PlayerActionMenuItem<int>(
          value: 2,
          enabled: nav.openingMs > 0,
          height: 36,
          child: _menuIconRow(Icons.close_rounded, '清除片头'),
        ),
        PlayerActionMenuItem<int>(
          value: 3,
          enabled: nav.endingMs > 0,
          height: 36,
          child: _menuIconRow(Icons.close_rounded, '清除片尾'),
        ),
      ],
    );
    if (!mounted || choice == null || _skipEditBusy) return;
    _onUserActivity(revision: focusRevision);
    if (choice == 0) {
      if (!blocked) nav.onSetOpeningAt(clickedMs);
    } else if (choice == 1) {
      if (!blocked) nav.onSetEndingAt(clickedMs);
    } else if (choice == 2) {
      nav.onClearOpening();
    } else if (choice == 3) {
      nav.onClearEnding();
    }
  }

  /// 重播：回到起点后继续播放（不重新解析、不重建播放器）。
  void _handleReplay() {
    final nav = widget.replayNav;
    if (nav == null || nav.busy) return;
    nav.onReplay();
    _osdController.show(Icons.replay_rounded, '从头重播');
    _onUserActivity();
  }

  void _handleExit() {
    // §39：准备态（解析中 / 失败）优先取消，Esc 与返回键随时可用。
    if (widget.preparing != null) {
      final cancel = widget.onCancelPrepare;
      if (cancel != null) {
        _osdController.show(Icons.close_rounded, '已取消播放准备');
        cancel();
        return;
      }
    }
    if (_panelOpen) {
      _closePanel(restoreFocus: true);
      return;
    }
    // 画中画优先还原：Esc 是小窗的标准退出路径（skill `escape-routes`）。
    if (widget.windowManager.isPipNotifier.value) {
      unawaited(widget.windowManager.exitPip());
      _osdController.show(Icons.open_in_full_rounded, '已还原窗口');
      return;
    }
    if (widget.windowManager.isFullScreenNotifier.value) {
      widget.windowManager.toggleFullScreen();
      _osdController.show(Icons.fullscreen_exit_rounded, '退出全屏');
    } else if (widget.onBack != null) {
      widget.onBack!();
    }
  }

  /// 画面双击：正常态 = 全屏（既有语义）；PiP 内 = 先还原再全屏，保持
  /// 「双击进全屏」的直觉且状态干净。
  void _handleSurfaceDoubleTap() {
    if (_panelOpen) {
      _closePanel();
      return;
    }
    final manager = widget.windowManager;
    if (manager.isPipNotifier.value) {
      unawaited(manager.exitPip().then((_) => manager.toggleFullScreen()));
      return;
    }
    manager.toggleFullScreen();
  }

  /// PiP 状态变化 → 重建（顶栏隐藏 / 底栏切换精简版）。
  void _onPipChanged() {
    if (!mounted) return;
    if (widget.windowManager.isPipNotifier.value && _panelOpen) {
      _closePanel();
    }
    setState(() {});
  }

  Widget _buildLiveHotzone(double viewWidth) => Positioned(
    key: const ValueKey('live-channel-hotzone'),
    left: 0,
    top: _PlayerTopBar.height,
    bottom: _bottomChromeHeight,
    width: LiveChannelLayer.hotzoneWidth(viewWidth),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openPanel(_PlayerPage.episodes),
    ),
  );

  Widget _buildPanelLayers() => ListenableBuilder(
    listenable: _panelState,
    builder: (context, _) {
      if (!_panelOpen && !_hasLiveChannels) return const SizedBox.shrink();
      return LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            if (!_panelOpen &&
                _hasLiveChannels &&
                !_drawerOrPanelOpen &&
                (!_chromeVisible || _hasPlaybackError))
              _buildLiveHotzone(constraints.maxWidth),
            if (_panelOpen && widget.preparing == null)
              Positioned(
                top: context.isGlass
                    ? (constraints.maxHeight <= 480 ? 6 : 68)
                    : 60,
                bottom: context.isGlass
                    ? (constraints.maxHeight <= 480
                          ? 6
                          : constraints.maxWidth <= 900
                          ? 148
                          : 94 + _glassEdge(constraints.maxWidth))
                    : 108,
                right: context.isGlass ? _glassEdge(constraints.maxWidth) : 12,
                width: (constraints.maxWidth - 24).clamp(
                  0.0,
                  context.isGlass ? 366.0 : 340.0,
                ),
                child: _PlayerPanel(
                  focusGuard: _focusGuard,
                  focusRevision: _panelFocusRevision,
                  page: _panelPage!,
                  live: _hasLiveChannels || _isLiveMode,
                  focusPageOnOpen:
                      _focusEpisodePage &&
                      (widget.episodeListNav != null || _hasLiveChannels),
                  onSelect: _selectPanelPage,
                  onClose: () => _closePanel(restoreFocus: true),
                  child: _buildPanelPage(this),
                ),
              ),
          ],
        ),
      );
    },
  );

  Widget _buildPlaybackStatus({required bool pip}) {
    final engine = widget.playerEngine;
    return Center(
      child: StreamBuilder<PlaybackStatus>(
        stream: engine.statusStream,
        initialData: engine.status,
        builder: (context, snapshot) {
          if (snapshot.data == PlaybackStatus.buffering) {
            return CircularProgressIndicator(
              color: context.palette.accentInk,
              strokeWidth: 3.5,
            );
          }
          if (snapshot.data != PlaybackStatus.error) {
            return const SizedBox.shrink();
          }
          final panel = PlaybackErrorPanel(
            rawError: engine.currentError,
            spec: engine.currentSpec,
            engineLogs: engine.recentPlayerLogs,
            externalNav: _canShowExternalPlayer ? widget.externalNav : null,
            sourceSwitchNav: _canShowSourceActions
                ? widget.sourceSwitchNav
                : null,
            onRetry: widget.refreshNav == null ? null : _handleRefresh,
            retryBusy: widget.refreshNav?.busy == true,
            onOpenEpisodeList:
                _canShowSourceActions &&
                    (widget.episodeListNav?.switching == false ||
                        widget.lineNav?.busy == false)
                ? () => _openPanel(_PlayerPage.episodes)
                : null,
            onOpenChannelList: !pip && _hasLiveChannels
                ? () => _openPanel(_PlayerPage.episodes)
                : null,
            onOpenLineList:
                !pip && _hasQualityChoices && widget.qualityNav?.label == '线路'
                ? () => _openPanel(_PlayerPage.picture)
                : null,
          );
          return ListenableBuilder(
            listenable: _panelState,
            child: panel,
            builder: (context, child) => GestureDetector(
              onTap: _panelOpen ? _closePanel : null,
              behavior: HitTestBehavior.opaque,
              child: IgnorePointer(ignoring: _panelOpen, child: child),
            ),
          );
        },
      ),
    );
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  Widget _buildResolutionBadge() {
    return StreamBuilder<VideoDimensions>(
      stream: widget.playerEngine.dimensionsStream,
      initialData: widget.playerEngine.dimensions,
      builder: (context, snapshot) {
        final dimensions = snapshot.data;
        if (dimensions == null ||
            dimensions.width <= 0 ||
            dimensions.height <= 0) {
          return const SizedBox.shrink();
        }
        return Semantics(
          label: '视频分辨率 ${dimensions.width} × ${dimensions.height}',
          excludeSemantics: true,
          child: Container(
            key: const ValueKey('player-resolution'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: context.isGlass
                ? PlayerGlass.lens(tint: const Color(0x850D1016), shadow: false)
                : BoxDecoration(
              color: Colors.black.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(AppRadii.xs),
            ),
            child: Text(
              '${dimensions.width} × ${dimensions.height}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: AppType.caption,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final sessions = widget.embeddedPlayback;
    if (sessions == null) return _buildPlayer(null);
    return ValueListenableBuilder<EmbeddedPlaybackSession?>(
      valueListenable: sessions,
      builder: (_, session, _) => _buildPlayer(session),
    );
  }

  Widget _buildPlayer(EmbeddedPlaybackSession? session) {
    final pip = widget.windowManager.isPipNotifier.value;
    final canCancelPrepare =
        widget.preparing != null && widget.onCancelPrepare != null;
    return PlayerShortcutScope(
      bindings: widget.shortcuts,
      excludedBindingsListenable: _registeredBindings,
      enabled: !_drawerOrPanelOpen,
      child: Actions(
        actions: {
          PlayPauseIntent: CallbackAction<PlayPauseIntent>(
            onInvoke: (_) => _togglePlayPause(),
          ),
          SeekIntent: CallbackAction<SeekIntent>(
            onInvoke: (i) {
              // ⑤-3 直播：←/→ 切台（点播仍为快退 / 快进）
              if (widget.playerEngine.currentSpec?.isLive == true) {
                final callback = i.delta.isNegative
                    ? widget.onLivePrev
                    : widget.onLiveNext;
                if (callback != null) {
                  callback();
                  return null;
                }
              }
              _handleSeek(i.delta);
              return null;
            },
          ),
          VolumeIntent: CallbackAction<VolumeIntent>(
            onInvoke: (i) => _handleVolumeAdjust(i.delta),
          ),
          ToggleMuteIntent: CallbackAction<ToggleMuteIntent>(
            onInvoke: (_) => _handleToggleMute(),
          ),
          ToggleFullscreenIntent: CallbackAction<ToggleFullscreenIntent>(
            onInvoke: (_) {
              final manager = widget.windowManager;
              if (manager.isPipNotifier.value) {
                // 小窗内 F / F11：先还原再全屏，避免「小窗全屏」怪状态。
                unawaited(
                  manager.exitPip().then((_) => manager.toggleFullScreen()),
                );
                _osdController.show(Icons.fullscreen_rounded, '还原并全屏');
                return null;
              }
              manager.toggleFullScreen();
              _osdController.show(Icons.fullscreen_rounded, '切换全屏');
              return null;
            },
          ),
          ExitFullscreenIntent: CallbackAction<ExitFullscreenIntent>(
            onInvoke: (_) => _handleExit(),
          ),
          RateAdjustIntent: CallbackAction<RateAdjustIntent>(
            onInvoke: (i) => _handleRateAdjust(i.delta, reset: i.reset),
          ),
          PrevEpisodeIntent: CallbackAction<PrevEpisodeIntent>(
            onInvoke: (_) => _handlePrevEpisode(),
          ),
          NextEpisodeIntent: CallbackAction<NextEpisodeIntent>(
            onInvoke: (_) => _handleNextEpisode(),
          ),
          ToggleDanmakuIntent: CallbackAction<ToggleDanmakuIntent>(
            onInvoke: (_) => _handleToggleDanmaku(),
          ),
        },
        child: Focus(
          focusNode: _focusNode,
          autofocus: false,
          onKeyEvent: (_, event) => _handlePlayerKeyEvent(event),
          child: MouseRegion(
            // §37：显隐判定改为「指针在不在顶/底热区」，不再按活动续命。
            onHover: (event) => _onChromeHover(event.localPosition),
            onExit: (_) => _onChromeExit(),
            cursor: _cursorVisible
                ? SystemMouseCursors.basic
                : SystemMouseCursors.none,
            child: Stack(
              children: [
                // 1. MPV 原生 Direct3D 11 视频渲染表面
                //    双击切全屏只挂在这一层：控制条不参与双击判定，连点按钮不会误切全屏。
                Positioned.fill(
                  // §43 层级（2026-10-27 验收反馈）：弹幕在视频之上、选集抽屉之下——
                  // 抽屉打开时盖住弹幕，而不是弹幕从抽屉上飘过去。
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      LayoutBuilder(
                        builder: (context, constraints) => Listener(
                          onPointerDown: _onSurfacePointerDown,
                          onPointerUp: _onSurfacePointerUp,
                          onPointerCancel: (event) =>
                              _surfaceMousePresses.remove(event.pointer),
                          onPointerSignal: (event) =>
                              _handleSurfacePointerSignal(
                                event,
                                constraints.biggest,
                              ),
                          child: ListenableBuilder(
                            listenable: _panelState,
                            child: RepaintBoundary(
                              child: session != null
                                  ? _embeddedVideo(session)
                                  : widget.videoSurface ??
                                        ValueListenableBuilder<int>(
                                          valueListenable:
                                              widget.playerEngine.videoRevision,
                                          builder: (context, _, _) {
                                            final controller = widget
                                                .playerEngine
                                                .videoController;
                                            return Video(
                                              key: ObjectKey(controller),
                                              controller: controller,
                                              controls: NoVideoControls,
                                              fit: videoFitForScale(
                                                widget.scale,
                                              ),
                                            );
                                          },
                                        ),
                            ),
                            builder: (context, videoChild) => GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: _handleSurfaceTap,
                              // PiP：按住画面拖动小窗（原生拖拽）；拖拽与点击由手势
                              // 竞技场区分，不影响单击播放/暂停。
                              onPanStart: pip
                                  ? (_) => unawaited(
                                      widget.windowManager.startDragging(),
                                    )
                                  : null,
                              onDoubleTap: _panelOpen
                                  ? null
                                  : _handleSurfaceDoubleTap,
                              child: videoChild,
                            ),
                          ),
                        ),
                      ),
                      if (!pip)
                        Positioned.fill(
                          child: _PlayerChromeShade(visible: _chromeVisible),
                        ),
                      if (_showPlaybackInfo && widget.preparing == null)
                        Positioned(
                          left: pip ? 12 : 16,
                          right: pip ? 12 : 16,
                          top: pip ? 8 : _topChromeZone,
                          bottom: _bottomChromeZone,
                          child: RepaintBoundary(
                            child: PlaybackInfoOverlay(
                              key: ValueKey((
                                widget.playerEngine,
                                widget.embeddedPlayback,
                              )),
                              engine: widget.playerEngine,
                              embeddedPlayback: widget.embeddedPlayback,
                            ),
                          ),
                        ),
                      if (_hasDanmaku)
                        Positioned.fill(
                          // Keep the running layer when chrome badges come and go.
                          key: const ValueKey('player-danmaku-overlay'),
                          child: _buildDanmakuLayer(pip: pip),
                        ),
                      if (widget.cornerOsd.enabled && widget.preparing == null)
                        ListenableBuilder(
                          listenable: _panelState,
                          builder: (context, _) => Positioned.fill(
                            key: const ValueKey('player-corner-osd'),
                            left: pip ? 6 : 12,
                            right: _panelOpen ? 364 : (pip ? 6 : 12),
                            top: !pip && _chromeVisible
                                ? _topChromeZone +
                                      (widget.showResolution ? 30 : 0)
                                : (pip ? 6 : 12),
                            bottom: _chromeVisible
                                ? _bottomChromeHeight
                                : (pip ? 12 : 36),
                            child: RepaintBoundary(
                              child: PlayerCornerOsd(
                                settings: _previewOsd,
                                engine: widget.playerEngine,
                                spec: widget.playerEngine.currentSpec,
                                title: widget.playbackTitle,
                                embedded: session != null,
                                formatDuration: _formatDuration,
                              ),
                            ),
                          ),
                        ),
                      if (widget.preparing == null)
                        _buildPlaybackStatus(pip: pip),
                    ],
                  ),
                ),

                // 3. 屏幕实时交互浮层提示 (OSD)
                Positioned.fill(
                  child: RepaintBoundary(
                    child: PlayerOsdOverlay(controller: _osdController),
                  ),
                ),

                // 4. 顶部半透明渐变控制条
                // §39：准备态期间顶栏常驻（否则返回按钮会随自动隐藏一起消失，
                // 而整屏准备浮层又挡住返回，用户就彻底没有出口了）。
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: RepaintBoundary(
                    child: AnimatedSlide(
                    offset: _chromeVisible && !pip
                        ? Offset.zero
                        : const Offset(0, -1),
                    duration: _chromeMotion(context, visible: _chromeVisible),
                    curve: _chromeVisible ? AppMotion.ease : Curves.easeInCubic,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: _PlayerTopBar.height,
                          child: Focus(
                            focusNode: _topBarFocusNode,
                            includeSemantics: false,
                            descendantsAreFocusable: !pip,
                            child: _PlayerTopBar(
                              key: const ValueKey('player-top-bar'),
                              title:
                                  widget.playbackTitle ??
                                  widget.playerEngine.currentSpec?.title ??
                                  '',
                              windowManager: _immersive
                                  ? widget.windowManager
                                  : null,
                              onTogglePin: _toggleWindowPin,
                              backKey: canCancelPrepare
                                  ? const ValueKey('player-back-cancel')
                                  : null,
                              backTooltip:
                                  '${canCancelPrepare ? '取消并返回' : '返回'} (${_shortcutLabel(PlayerShortcutAction.exitFullscreen)})',
                              onBack: canCancelPrepare
                                  ? widget.onCancelPrepare
                                  : widget.onBack,
                              mode: widget.playbackModeNav == null
                                  ? null
                                  : PlaybackModeBadge(
                                      nav: widget.playbackModeNav!,
                                      onMenuOpenChanged: _handleSourceMenuOpen,
                                    ),
                              liveSource: widget.liveSourceNav == null || pip
                                  ? null
                                  : _PlayerLiveSourceMenu(
                                      nav: widget.liveSourceNav!,
                                      onMenuOpenChanged:
                                          _handleLiveSourceMenuOpen,
                                    ),
                              facts: pip
                                  ? const SizedBox.shrink()
                                  : _buildHeaderPlaybackFacts(this),
                            ),
                          ),
                        ),
                        if (!pip &&
                            widget.showResolution &&
                            !_showPlaybackInfo &&
                            widget.preparing == null)
                          Padding(
                            padding: const EdgeInsets.only(
                              left: 16,
                              top: _topChromeZone - _PlayerTopBar.height,
                            ),
                            child: IgnorePointer(
                              child: _buildResolutionBadge(),
                            ),
                          ),
                      ],
                    ),
                  ),
                  ),
                ),

                // 6. 底部播放控制面板
                _buildBottomChrome(
                  pip: pip,
                  child: RepaintBoundary(
                    child: AnimatedSlide(
                    duration: _chromeMotion(context, visible: _chromeVisible),
                    curve: _chromeVisible ? AppMotion.ease : Curves.easeInCubic,
                    // 按自身高度完整出屏，兼容按钮换行和文字缩放。
                    offset: _chromeVisible ? Offset.zero : const Offset(0, 1),
                    child: Focus(
                      key: _bottomBarLayoutKey,
                      focusNode: _bottomBarFocusNode,
                      // 纯焦点信号监听，不进语义树（避免改变逐帧语义增量）。
                      includeSemantics: false,
                      child: pip
                          ? _buildPipCompactBar()
                          : Theme(
                              data: _playerTheme(context),
                              child: Container(
                                key: const ValueKey('player-bottom-bar'),
                                color: Colors.transparent,
                                child: _PlayerTransport(
                                  child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Overlay.wrap(
                                      alwaysSizeToContent: true,
                                      clipBehavior: Clip.none,
                                      child: SizedBox(
                                        height: _desktopTimelineHeight,
                                        child: _buildProgressBar(),
                                      ),
                                    ),
                                    // 空间不足时右侧组换行，所有按钮仍可直接点击。
                                    Overlay.wrap(
                                      alwaysSizeToContent: true,
                                      clipBehavior: Clip.none,
                                      child: OverflowBar(
                                        alignment:
                                            MainAxisAlignment.spaceBetween,
                                        overflowAlignment:
                                            OverflowBarAlignment.end,
                                        children: [
                                          _buildControlGroup([
                                            ?_buildPrevEpisodeButton(),
                                            _buildPlayPauseButton(),
                                            ?_buildNextEpisodeButton(),
                                            if (widget.refreshNav
                                                case final nav?)
                                              _buildEpisodeButton(
                                                enabled:
                                                    !nav.busy &&
                                                    widget.preparing == null,
                                                icon: Icons.refresh_rounded,
                                                tooltip: '刷新播放',
                                                onPressed: _handleRefresh,
                                              ),
                                            _buildVolumeControl(),
                                            _buildTimeLabel(),
                                          ]),
                                          _buildControlGroup([
                                            if (_hasDanmaku)
                                              _buildDanmakuButton(),
                                            if (_canSearchDanmaku)
                                              _buildBottomControlTooltip(
                                                iconOnly: true,
                                                message: _hasDanmakuSearch
                                                    ? '搜索弹幕'
                                                    : '开启弹幕后可搜索弹幕',
                                                child: _ControlButton(
                                                  key: const ValueKey(
                                                    'player-bottom-danmaku-search',
                                                  ),
                                                  icon: Icons
                                                      .manage_search_rounded,
                                                  onPressed: _hasDanmakuSearch
                                                      ? _openDanmakuSearch
                                                      : null,
                                                ),
                                              ),
                                            if (!_isLiveMode &&
                                                widget.skipNav != null)
                                              _buildAutomaticSkipButton(),
                                            if (!_isLiveMode && session == null)
                                              _buildSpeedSelector(),
                                            if (_hasQualityChoices)
                                              _buildQualitySelector(),
                                            _buildPipButton(),
                                            _buildFullscreenButton(),
                                            _buildPanelToggle(),
                                          ]),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                ),
                              ),
                            ),
                    ),
                  ),
                  ),
                ),
                // Passive mini rail and its hover label stay above sliding chrome.
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _buildMiniProgressLine(context),
                ),
                if (!_isLiveMode && (widget.skipNav != null || _hasIntro))
                  Positioned.fill(
                    child: Focus(
                      focusNode: _pillFocusNode,
                      includeSemantics: false,
                      child: Stack(
                        children: [
                          if (_hasIntro)
                            Positioned(
                              right: 24,
                              bottom: 96,
                              child: _keepChromeOnPill(
                                SegmentPlaybackRunner(
                                  intro: _intro,
                                  opening: _localOpening,
                                  ending: _localEnding,
                                  suspendIntro: pip || _skipEditBusy || _isDraggingSeek || _usingEmbedded,
                                  engine: widget.playerEngine,
                                  onNotice: _osdController.show,
                                  showPrompt: _chromeVisible && !pip,
                                  onUndoChanged: _onSegmentUndoChanged,
                                ),
                              ),
                            ),
                          if (_chromeVisible && !pip)
                            Positioned(
                              left: AppSpacing.xl,
                              bottom: _skipIntroPillBottom,
                              child: _keepChromeOnPill(_buildSkipIntroPill()),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (!pip && widget.preparing == null)
                  Positioned.fill(child: _buildPanelLayers()),

                // 8. 起播准备态（§16）：解析地址期间盖在最上层。
                //    没有它时，弱网下点选集要干等几秒才进播放页。
                if (widget.preparing != null)
                  PlaybackPreparingOverlay(
                    intent: widget.preparing!,
                    onRetry: widget.onRetryPrepare,
                    onCancel: widget.onCancelPrepare,
                    sourceSwitchNav: pip ? null : widget.sourceSwitchNav,
                    // 让出顶栏高度，返回按钮才点得到。
                    topInset: pip ? 0 : _PlayerTopBar.height,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomChrome({required bool pip, required Widget child}) {
    final logo = widget.playbackTitleLogo;
    const logoBottom =
        _skipIntroPillBottom + _skipIntroPillMinHeight + AppSpacing.sm;
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Stack(
        fit: StackFit.passthrough,
        clipBehavior: Clip.none,
        children: [
          child,
          if (logo != null)
            Positioned(
              // 底边固定在片头胶囊上方：竖标长高只向上延伸，
              // 不压时间轴、按钮行，也不会随按钮换行下移。
              bottom: logoBottom,
              left: AppSpacing.xl,
              right: AppSpacing.xl,
              child: Offstage(
                // 隐藏时不重挂图片，避免每次唤出控制条重新解析同一个 provider。
                offstage:
                    pip ||
                    !_chromeVisible ||
                    _isLiveMode ||
                    widget.preparing != null ||
                    _hasPlaybackError,
                child: IgnorePointer(
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    heightFactor: 1,
                    child: _PlaybackTitleLogo(image: logo),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomControlTooltip({
    required String message,
    required Widget child,
    bool iconOnly = false,
  }) {
    return Tooltip(
      message: message,
      excludeFromSemantics: iconOnly,
      positionDelegate: (position) {
        final aligned = positionDependentBox(
          size: position.overlaySize,
          childSize: position.tooltipSize,
          target: position.target,
          verticalOffset: position.verticalOffset,
          preferBelow: false,
        );
        // invariant: 浮层随按钮行隐藏，提示向视频内展开，不受按钮行高度挤压。
        return Offset(
          aligned.dx,
          position.target.dy -
              position.targetSize.height / 2 -
              position.tooltipSize.height -
              8,
        );
      },
      child: iconOnly
          ? MergeSemantics(
              child: Semantics(label: message, child: child),
            )
          : child,
    );
  }

  Widget? _buildPrevEpisodeButton() {
    final nav = widget.episodeNav;
    if (_hasLiveChannels || nav == null) return null;
    return _buildEpisodeButton(
      enabled: nav.canPrev && !nav.switching,
      icon: Icons.skip_previous_rounded,
      tooltip: '上一集 (${_shortcutLabel(PlayerShortcutAction.previousEpisode)})',
      onPressed: _handlePrevEpisode,
    );
  }

  Widget? _buildNextEpisodeButton() {
    final nav = widget.episodeNav;
    if (_hasLiveChannels || nav == null) return null;
    return _buildEpisodeButton(
      enabled: nav.canNext && !nav.switching,
      icon: Icons.skip_next_rounded,
      tooltip: '下一集 (${_shortcutLabel(PlayerShortcutAction.nextEpisode)})',
      onPressed: _handleNextEpisode,
    );
  }

  /// 控制条图标按钮（切集 / 重播 / 刷新）：禁用态灰显并吸收点击。
  Widget _buildEpisodeButton({
    required bool enabled,
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    final button = _buildBottomControlTooltip(
      iconOnly: true,
      message: tooltip,
      child: _ControlButton(icon: icon, onPressed: enabled ? onPressed : null),
    );
    if (enabled) return button;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: button,
    );
  }

  /// 控制条文本按钮（片头 / 片尾）：已设置显示时间，未设置显示名称。
  String _skipLabel(int ms, String fallback) =>
      ms > 0 ? _formatDuration(Duration(milliseconds: ms)) : fallback;

  Widget _withCachedRanges(Widget Function(List<PlaybackCacheRange>) builder) {
    if (_usingEmbedded ||
        _skipEditBusy ||
        widget.playerEngine.currentSpec == null) {
      return builder(const []);
    }
    final Object engine = widget.playerEngine;
    if (engine is! PlaybackCacheRanges) return builder(const []);
    try {
      return StreamBuilder<List<PlaybackCacheRange>>(
        key: ValueKey((engine, widget.playerEngine.currentSpec)),
        stream: engine.cachedRangesStream,
        initialData: engine.cachedRanges,
        // A seek can clear the synchronous evidence before the stream delivers
        // its next event. Draw the current snapshot, not a queued older one.
        builder: (_, snapshot) =>
            builder(snapshot.hasError ? const [] : engine.cachedRanges),
      );
    } on UnimplementedError {
      return builder(const []);
    }
  }

  Widget _withDuration(Widget Function(Duration) builder) {
    final engine = widget.playerEngine;
    final Stream<Duration> stream;
    try {
      stream = engine.durationStream;
    } on UnimplementedError {
      return builder(engine.duration);
    }
    return StreamBuilder<Duration>(
      key: ObjectKey(engine),
      stream: stream,
      initialData: engine.duration,
      builder: (_, snapshot) => builder(snapshot.data ?? Duration.zero),
    );
  }

  Widget _withAdTimeline(Widget Function(Duration, List<AdTimelineRange>) builder) {
    final engine = widget.playerEngine;
    return _withDuration((duration) {
      try {
        final ads = engine.hlsAds;
        return ListenableBuilder(
          listenable: ads,
          builder: (_, _) {
            final report = ads.report;
            final ranges = widget.showHlsAdTimeline &&
                    report != null &&
                    ads.timelineMatches &&
                    engine.duration == duration
                ? adTimelineRanges(report.intervals, duration, splice: ads.activeSplice)
                : const <AdTimelineRange>[];
            return builder(duration, ranges);
          },
        );
      } on UnimplementedError {
        return builder(duration, const []);
      }
    });
  }

  List<SegmentMark> _localSkipMarks(double durationMs) {
    final nav = widget.skipNav;
    if (nav == null || durationMs <= 0) return const [];
    return [
      for (final (id, ms) in [
        if (nav.openingMs > 0) ('local-intro', nav.openingMs.toDouble()),
        if (nav.endingMs > 0) ('local-outro', durationMs - nav.endingMs),
      ])
        if (ms > 0 && ms < durationMs)
          SegmentMark(
            id: id,
            start: ms / durationMs,
            end: ms / durationMs,
            color: AppOverlay.foreground,
          ),
    ];
  }

  Widget _buildProgressBar({bool pip = false}) {
    // D4：真直播隐藏进度条（不是只禁用）——Slider 的 max 依赖 duration，
    // 直播下常为 1 或滑动窗口长度，位置显示会失真，且会诱导用户拖动。
    if (_isLiveMode) return _buildLiveProgressIndicator();
    return _withAdTimeline(
      (duration, adRanges) => _withCachedRanges(
        (ranges) => StreamBuilder<Duration>(
            key: ObjectKey(widget.playerEngine),
            stream: widget.playerEngine.positionStream,
            initialData: widget.playerEngine.position,
            builder: (context, snapshot) {
              final glass = context.isGlass;
              final durMs = duration.inMilliseconds.toDouble();
              final hasDuration = durMs > 0;
              final position = snapshot.data ?? Duration.zero;
              final positionMs = position.inMilliseconds.toDouble();
              final posMs =
                  (_dragSeekPositionMs >= 0 ? _dragSeekPositionMs : positionMs)
                      .clamp(0.0, hasDuration ? durMs : 0.0);
              // A dragged thumb may be across a gap from the real playhead.
              // The slider cannot paint disjoint secondary ranges.
              final bufferedMs = _isDraggingSeek
                  ? null
                  : contiguousPlaybackCacheEnd(
                      ranges,
                      position: position,
                      duration: duration,
                      completed:
                          widget.playerEngine.status ==
                          PlaybackStatus.completed,
                    )?.inMilliseconds.toDouble();
              final localMarks = _chromeVisible
                  ? _localSkipMarks(durMs)
                  : const <SegmentMark>[];
              return MouseRegion(
                onEnter: (_) => _progressHovered.value = true,
                onExit: (_) => _progressHovered.value = false,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _progressHovered,
                  builder: (context, hovered, _) => TweenAnimationBuilder<double>(
                    // 悬停加粗（B5）：轨道 3.5→6、滑点 6→7，200ms 过渡。
                    tween: Tween<double>(end: hovered ? 1.0 : 0.0),
                    duration: _chromeMotion(context, visible: true),
                    curve: AppMotion.ease,
                    builder: (context, t, _) => SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      padding: pip ? null : EdgeInsets.zero,
                      trackHeight: (glass ? 5 : 4) + 2 * t,
                      trackShape: SegmentTrackShape([
                        if (_chromeVisible && _hasIntro && durMs > 0)
                          for (final s in _intro!.visible(opening: _localOpening, ending: _localEnding))
                            SegmentMark(
                              id: s.id,
                              start: s.startMs / durMs,
                              end: s.endMs / durMs,
                              color: SegmentColors.of(s.category, s.action),
                            ),
                        ...localMarks,
                      ], adRanges: adRanges, glass: glass),
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 7,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 11,
                      ),
                      activeTrackColor: glass ? PlayerGlass.mint : AppPalette.dark.ink,
                      inactiveTrackColor: glass ? PlayerGlass.track : AppPalette.dark.lineStrong,
                      secondaryActiveTrackColor: glass ? const Color(0x42FFFFFF) : AppPalette.dark.t3,
                      thumbColor: _chromeInk,
                      overlayColor: glass ? const Color(0x2E7BEFE4) : AppPalette.dark.ink.withValues(alpha: 0.32),
                    ),
                    child: _TimelineHoverPreview(
                      duration: duration,
                      thumbnailSource: timelineThumbnailSourceFor(widget.playerEngine),
                      formatLabel: _formatDuration,
                      skipMarks: localMarks,
                      adRanges: adRanges,
                      visible: _chromeVisible,
                      onContextMenu: pip ? null : _showTimelineMenu,
                      child: Slider(
                        key: const ValueKey('player-timeline'),
                        value: posMs,
                        secondaryTrackValue:
                            bufferedMs != null && bufferedMs > posMs
                            ? bufferedMs
                            : null,
                        semanticFormatterCallback: (value) =>
                            '播放进度 ${_formatDuration(Duration(milliseconds: value.round()))}',
                        max: hasDuration ? durMs : 1.0,
                        onChangeStart: hasDuration ? _previewSeek : null,
                        onChanged: hasDuration ? _previewSeek : null,
                        onChangeEnd: hasDuration ? _commitSeek : null,
                      ),
                    ),
                    ),
                  ),
                ),
              );
            },
          ),
      ),
    );
  }

  /// 直播模式下的进度区：`LIVE` 徽标 + 提示，替代 Slider（D4）。
  ///
  /// 语义上显式标注「直播中，不支持拖动进度」（不只靠颜色/隐藏表达状态）；
  /// 高度与 Slider 行接近，避免控制条高度跳动。
  Widget _buildLiveProgressIndicator() {
    return Semantics(
      label: '直播中，不支持拖动进度',
      enabled: false,
      child: SizedBox(
        height: 24,
        child: Row(
          key: const ValueKey('player-live-progress'),
          children: [
            const LiveIndicator(label: 'LIVE'),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '直播不支持拖动进度',
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: TextStyle(
                  color: _chromeInk.withValues(alpha: 0.72),
                  fontSize: AppType.caption,
                ),
              ),
            ),
            if (context.isGlass)
              const Expanded(
                flex: 2,
                child: SizedBox(
                  height: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.all(Radius.circular(9)),
                      gradient: LinearGradient(colors: [Color(0x40FF6775), Color(0xFFFF6479)]),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 控制条显隐 / 细线的动画时长（D2：进 200 / 出 140）。
  ///
  /// [visible] 为目标显隐态：显 → `AppMotion.enter`，隐 → `AppMotion.exit`。
  /// 鼠标与键盘路径都汇到 `_showControls` 这一处状态，节奏天然一致；
  /// 系统开启「减少动画」时瞬切（skill `reduced-motion`）。
  Duration _chromeMotion(BuildContext context, {required bool visible}) =>
      AppMotion.durationOf(context, visible ? AppMotion.enter : AppMotion.exit);

  Widget _buildMiniProgressLine(BuildContext context) {
    if (_isLiveMode) return const SizedBox.shrink();
    return _withAdTimeline(
      (duration, adRanges) => _withCachedRanges(
        (ranges) => StreamBuilder<Duration>(
          key: ValueKey((widget.playerEngine, widget.playerEngine.currentSpec)),
          stream: widget.playerEngine.positionStream,
          initialData: widget.playerEngine.position,
          builder: (context, snapshot) {
            if (duration <= Duration.zero) return const SizedBox.shrink();
            final visible = widget.showMiniProgress && !_chromeVisible;
            return TweenAnimationBuilder<double>(
              key: const ValueKey('player-mini-progress'),
              tween: Tween<double>(end: visible ? 1.0 : 0.0),
              duration: _chromeMotion(context, visible: visible),
              builder: (context, alpha, _) => ValueListenableBuilder<double?>(
                valueListenable: _miniHover,
                builder: (_, fraction, _) => PlayerMiniProgressTrack(
                  hoverFraction: widget.showMiniProgress ? fraction : null,
                  position: snapshot.data ?? Duration.zero,
                  duration: duration,
                  cachedRanges: ranges,
                  adRanges: adRanges,
                  completed: widget.playerEngine.status == PlaybackStatus.completed,
                  alpha: alpha,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // SET-32 控制条精简：一级动作 + 播放设置面板 + 跳过片头浮层胶囊
  // ---------------------------------------------------------------------------

  /// 控制按钮行统一高度（44）：行内所有入口都在这一行里垂直居中。
  ///
  /// 行高不变（`_bottomChromeHeight` 预算依赖它），只是不再把入口拉伸到 44：
  /// `FocusOutline` 内部是 Stack（topStart 对齐），拉伸会让高度不同的入口
  /// 在行内各自贴顶，图标中心线因此高低不一（实机「水平高度不符」）。
  static const double _controlRowHeight = 44;

  Widget _buildControlGroup(List<Widget> controls) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 4,
    children: [
      for (final control in controls)
        SizedBox(
          height: _controlRowHeight,
          // 入口按自身高度（`_controlHitSize`）居中，图标中心即行中线。
          child: Align(
            alignment: Alignment.center,
            widthFactor: 1,
            child: control,
          ),
        ),
    ],
  );

  Widget _buildPlayPauseButton() {
    return StreamBuilder<PlaybackStatus>(
      stream: widget.playerEngine.statusStream,
      initialData: widget.playerEngine.status,
      builder: (context, snapshot) {
        final engine = widget.playerEngine;
        final isPlaying =
            snapshot.data == PlaybackStatus.playing ||
            (engine.isRecoveringPausedResume && !engine.isPlaybackPaused);
        return _buildBottomControlTooltip(
          iconOnly: true,
          message:
              '${isPlaying ? '暂停' : '播放'} '
              '(${_shortcutLabel(PlayerShortcutAction.playPause)})',
          child: _ControlButton(
            icon: isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            iconSize: 24,
            primary: true,
            onPressed: _togglePlayPause,
          ),
        );
      },
    );
  }

  Widget _keepChromeOnPill(Widget child) => MouseRegion(
    onEnter: (_) {
      _pointerOnPill = true;
      _pointerInChrome = true;
      _hideControlsTimer?.cancel();
    },
    onExit: (_) => _pointerOnPill = false,
    child: child,
  );

  /// 直播没有「总时长」概念：改为「直播 · 已播 mm:ss」，不显示 `pos / dur`。
  Widget _buildTimeLabel({bool wrap = false}) {
    return StreamBuilder<Duration>(
      stream: widget.playerEngine.positionStream,
      initialData: widget.playerEngine.position,
      builder: (context, snapshot) {
        final pos = !_isLiveMode && _isDraggingSeek
            ? Duration(milliseconds: _dragSeekPositionMs.toInt())
            : snapshot.data ?? Duration.zero;
        final dur = widget.playerEngine.duration;
        return ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 108),
          child: context.isGlass && !_isLiveMode
              ? Text.rich(
                  TextSpan(text: _formatDuration(pos), children: [
                    TextSpan(
                      text: ' / ${_formatDuration(dur)}',
                      style: const TextStyle(color: PlayerGlass.muted),
                    ),
                  ]),
                  maxLines: wrap ? 2 : 1,
                  overflow: TextOverflow.fade,
                  softWrap: wrap,
                  style: const TextStyle(
                    color: PlayerGlass.text,
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w500,
                    fontFeatures: AppType.numbers,
                  ),
                )
              : Text(
            _isLiveMode
                ? '直播 · 已播 ${_formatDuration(pos)}'
                : '${_formatDuration(pos)} / ${_formatDuration(dur)}',
            maxLines: wrap ? 2 : 1,
            overflow: TextOverflow.fade,
            softWrap: wrap,
            style: const TextStyle(
              color: _chromeInk,
              fontSize: AppType.label,
              fontWeight: FontWeight.w500,
              fontFeatures: AppType.numbers,
            ),
          ),
        );
      },
    );
  }

  bool get _hasDanmaku =>
      widget.liveDanmakuNav != null || widget.danmakuNav != null;

  /// 「搜索弹幕」入口：仅点播弹幕 + 宿主接上了手动搜索 + 弹幕开关开着时显示。
  ///
  /// 关着弹幕时不显示：搜索完也看不见效果，先开弹幕再换源（与「弹」按钮一致）。
  bool get _canSearchDanmaku =>
      widget.liveDanmakuNav == null &&
      !_isLiveMode &&
      widget.danmakuNav?.searchController != null;

  bool get _hasDanmakuSearch => _canSearchDanmaku && widget.danmakuNav!.enabled;

  String _liveDanmakuStatusLabel(PlayerLiveDanmakuNav nav) {
    switch (nav.status()) {
      case LiveDanmakuStatus.idle:
        return '直播弹幕待连接';
      case LiveDanmakuStatus.connecting:
        return '直播弹幕连接中';
      case LiveDanmakuStatus.ready:
        return '直播弹幕已连接';
      case LiveDanmakuStatus.retrying:
        return '直播弹幕重连中';
      case LiveDanmakuStatus.error:
        final error = nav.error()?.trim();
        return error == null || error.isEmpty ? '直播弹幕连接失败' : '直播弹幕连接失败：$error';
      case LiveDanmakuStatus.closed:
        return '直播弹幕已断开';
    }
  }

  /// 开关读取最新来源，使快捷键和已打开的设置抽屉共用宿主状态。
  void _handleToggleDanmaku() {
    final liveNav = widget.liveDanmakuNav;
    if (liveNav != null) {
      final turningOn = !liveNav.enabled.value;
      liveNav.onToggle();
      _osdController.show(
        turningOn ? Icons.subtitles_rounded : Icons.subtitles_off_rounded,
        turningOn
            ? (liveNav.status() == LiveDanmakuStatus.ready
                  ? '弹幕已开启'
                  : '弹幕已开启 · ${_liveDanmakuStatusLabel(liveNav)}')
            : '弹幕已关闭',
      );
      return;
    }
    final nav = widget.danmakuNav;
    if (nav == null) return;
    final turningOn = !nav.enabled;
    nav.onToggle();
    final state = nav.state.value;
    _osdController.show(
      turningOn ? Icons.subtitles_rounded : Icons.subtitles_off_rounded,
      turningOn
          ? (state.phase == DanmakuLoadPhase.ready
                ? '弹幕已开启'
                : '弹幕已开启 · ${state.label}')
          : '弹幕已关闭',
    );
  }

  Widget _buildDanmakuLayer({required bool pip}) {
    final liveNav = widget.liveDanmakuNav;
    if (liveNav != null) {
      return ListenableBuilder(
        listenable: Listenable.merge([
          liveNav.enabled,
          liveNav.settings,
          widget.windowManager.isFullScreenNotifier,
        ]),
        builder: (context, _) {
          final settings = liveNav.settings.value;
          if (!liveNav.enabled.value || (pip && settings.hideInPip)) {
            return const SizedBox.shrink();
          }
          final fullScreen = widget.windowManager.isFullScreenNotifier.value;
          return StreamBuilder<PlaybackStatus>(
            stream: widget.playerEngine.statusStream,
            initialData: widget.playerEngine.status,
            builder: (context, status) => LayoutBuilder(
              builder: (context, box) => LiveDanmakuLayer(
                messages: liveNav.messages,
                playing: status.data == PlaybackStatus.playing,
                settings: settings,
                fontSize: pip
                    ? pipDanmakuFontSize(settings.fontSize, box.maxHeight)
                    : (fullScreen
                          ? settings.fullscreenFontSize
                          : settings.fontSize),
                area: pip ? settings.pipArea : settings.area,
              ),
            ),
          );
        },
      );
    }
    final nav = widget.danmakuNav!;
    final settings = nav.settings;
    if (!nav.enabled || (pip && settings.hideInPip)) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<DanmakuState>(
      valueListenable: nav.state,
      builder: (context, state, _) {
        final track = state.track;
        if (state.phase != DanmakuLoadPhase.ready || track == null) {
          return const SizedBox.shrink();
        }
        return StreamBuilder<PlaybackStatus>(
          stream: widget.playerEngine.statusStream,
          initialData: widget.playerEngine.status,
          builder: (context, status) => StreamBuilder<double>(
            stream: widget.playerEngine.rateStream,
            initialData: widget.playerEngine.rate,
            builder: (context, rate) => ValueListenableBuilder<bool>(
              valueListenable: widget.windowManager.isFullScreenNotifier,
              builder: (context, fullScreen, _) => LayoutBuilder(
                builder: (context, box) => DanmakuLayer(
                  key: ValueKey('danmaku-${state.requestKey}'),
                  track: track,
                  positionStream: widget.playerEngine.positionStream,
                  initialPosition: widget.playerEngine.position,
                  playing: status.data == PlaybackStatus.playing,
                  rate: rate.data ?? 1.0,
                  settings: settings,
                  fontSize: pip
                      ? pipDanmakuFontSize(settings.fontSize, box.maxHeight)
                      : (fullScreen
                            ? settings.fullscreenFontSize
                            : settings.fontSize),
                  area: pip ? settings.pipArea : settings.area,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openDanmakuSearch() async {
    if (!_hasDanmakuSearch) return;
    final controller = widget.danmakuNav?.searchController;
    if (controller == null) return;
    final before = controller.value.candidate?.url;
    await showDanmakuSearchDialog(
      context: context,
      controller: controller,
      settings: ref.read(settingsRepositoryProvider),
      onSourceChanged: widget.danmakuNav?.onSettingsChanged == null
          ? null
          : (source) {
              final nav = widget.danmakuNav;
              nav?.onSettingsChanged?.call(
                nav.settings.copyWith(source: source),
              );
            },
    );
    if (!mounted) return;
    final after = controller.value;
    // 弹窗选中后自己关掉：这里补一个 OSD，确认换源已经生效
    if (after.phase == DanmakuLoadPhase.ready &&
        after.candidate?.url != before) {
      _osdController.show(Icons.subtitles_rounded, '弹幕已切换');
    }
  }

  /// 「弹」按钮：开 / 关两种图标；开启且加载中时右上角一个小圆点。
  Widget _buildDanmakuButton() {
    final liveNav = widget.liveDanmakuNav;
    if (liveNav != null) {
      return ListenableBuilder(
        listenable: Listenable.merge([liveNav.enabled, liveNav.state]),
        builder: (context, _) {
          final enabled = liveNav.enabled.value;
          final status = liveNav.status();
          final keys = _shortcutLabel(PlayerShortcutAction.toggleDanmaku);
          final tip = !enabled
              ? '开启弹幕 ($keys)'
              : (status == LiveDanmakuStatus.ready
                    ? '关闭弹幕 ($keys)'
                    : '关闭弹幕 ($keys) · ${_liveDanmakuStatusLabel(liveNav)}');
          return _buildDanmakuToggleControl(
            enabled: enabled,
            busy:
                status == LiveDanmakuStatus.connecting ||
                status == LiveDanmakuStatus.retrying,
            message: tip,
          );
        },
      );
    }
    final nav = widget.danmakuNav!;
    return ValueListenableBuilder<DanmakuState>(
      valueListenable: nav.state,
      builder: (context, state, _) {
        // 已加载时只提示快捷键；加载中 / 失败才附带状态（不显示条数）
        final keys = _shortcutLabel(PlayerShortcutAction.toggleDanmaku);
        final tip = !nav.enabled
            ? '开启弹幕 ($keys)'
            : (state.phase == DanmakuLoadPhase.ready
                  ? '关闭弹幕 ($keys)'
                  : '关闭弹幕 ($keys) · ${state.label}');
        return _buildDanmakuToggleControl(
          enabled: nav.enabled,
          busy: state.busy,
          message: tip,
        );
      },
    );
  }

  Widget _buildDanmakuToggleControl({
    required bool enabled,
    required bool busy,
    required String message,
  }) {
    return _buildBottomControlTooltip(
      iconOnly: true,
      message: message,
      child: Semantics(
        toggled: enabled,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            _ControlButton(
              key: const ValueKey('player-danmaku-toggle'),
              icon: enabled
                  ? Icons.subtitles_rounded
                  : Icons.subtitles_off_rounded,
              selected: enabled,
              danmaku: true,
              onPressed: _handleToggleDanmaku,
            ),
            if (enabled && busy)
              const Positioned(
                right: 6,
                top: 6,
                child: SizedBox(
                  width: 6,
                  height: 6,
                  child: DecoratedBox(
                    key: ValueKey('player-danmaku-busy'),
                    decoration: BoxDecoration(
                      color: _chromeHighlight,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlaybackInfoButton() {
    return Semantics(
      toggled: _showPlaybackInfo,
      child: _buildBottomControlTooltip(
        iconOnly: true,
        message: _showPlaybackInfo ? '隐藏播放信息' : '显示播放信息',
        child: _ControlButton(
          icon: _showPlaybackInfo
              ? Icons.info_rounded
              : Icons.info_outline_rounded,
          onPressed: () =>
              setState(() => _showPlaybackInfo = !_showPlaybackInfo),
        ),
      ),
    );
  }

  Widget _buildFullscreenButton() {
    return _buildBottomControlTooltip(
      iconOnly: true,
      message:
          '全屏 (${_shortcutLabel(PlayerShortcutAction.toggleFullscreen)} / 双击)',
      child: _ControlButton(
        icon: Icons.fullscreen_rounded,
        iconSize: 22,
        onPressed: () => widget.windowManager.toggleFullScreen(),
      ),
    );
  }

  void _launchExternalPlayer() {
    final nav = widget.externalNav;
    if (!_canShowExternalPlayer || nav == null || !nav.enabled || nav.busy)
      return;
    _onUserActivity();
    nav.onLaunch();
  }

  void _toggleWindowPin() async {
    try {
      await widget.windowManager.toggleAlwaysOnTop();
    } catch (_) {
      if (mounted) _osdController.show(Icons.warning_rounded, '无法切换窗口置顶');
    }
  }

  /// 「画中画」入口：缩小为置顶小窗，返回键还原，拖画面可换位。
  Widget _buildPipButton() {
    return _buildBottomControlTooltip(
      iconOnly: true,
      message:
          '画中画（小窗悬浮播放，${_shortcutLabel(PlayerShortcutAction.exitFullscreen)} 还原）',
      child: _ControlButton(
        icon: Icons.picture_in_picture_alt_rounded,
        iconSize: 22,
        onPressed: () => unawaited(widget.windowManager.enterPip()),
      ),
    );
  }

  /// PiP 精简控制条：还原、上一集、播放/暂停、下一集、进度与时间。
  Widget _buildPipCompactBar() {
    return Container(
      key: const ValueKey('player-bottom-bar-pip'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [_chromeScrim, _chromeScrimFade],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final progress = Overlay.wrap(
                alwaysSizeToContent: true,
                clipBehavior: Clip.none,
                child: _buildProgressBar(pip: true),
              );
              if (constraints.maxWidth < 420 ||
                  MediaQuery.textScalerOf(context).scale(AppType.label) > 18) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    progress,
                    Align(
                      alignment: Alignment.centerRight,
                      child: _buildTimeLabel(wrap: true),
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: progress),
                  const SizedBox(width: 10),
                  _buildTimeLabel(),
                ],
              );
            },
          ),
          const SizedBox(height: 2),
          SizedBox(
            height: 40,
            child: Overlay.wrap(
              clipBehavior: Clip.none,
              child: Row(
                children: [
                  _buildBottomControlTooltip(
                    iconOnly: true,
                    message:
                        '还原窗口 (${_shortcutLabel(PlayerShortcutAction.exitFullscreen)})',
                    child: _ControlButton(
                      icon: Icons.open_in_full_rounded,
                      iconSize: 22,
                      onPressed: () {
                        unawaited(widget.windowManager.exitPip());
                        _osdController.show(
                          Icons.open_in_full_rounded,
                          '已还原窗口',
                        );
                      },
                    ),
                  ),
                  ?_buildPrevEpisodeButton(),
                  _buildPlayPauseButton(),
                  ?_buildNextEpisodeButton(),
                  const Spacer(),
                  _buildPlaybackInfoButton(),
                  _buildBottomControlTooltip(
                    message: '退出修狗 TV',
                    child: _ControlButton(
                      key: const ValueKey('player-pip-quit'),
                      icon: Icons.close_rounded,
                      iconSize: 22,
                      onPressed: () async {
                        final client = ref.read(detachedPlaybackClientProvider);
                        try {
                          if (client == null) {
                            await widget.windowManager.close();
                          } else {
                            await client.request('app.quit', const {});
                          }
                        } catch (_) {
                          if (mounted) _osdController.show(Icons.warning_rounded, '退出失败，请重试');
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _setQualityMenuOpen(bool open) {
    if (!mounted) return;
    if (open) _holdGesture.cancel();
    setState(() {
      _qualityMenuOpen = open;
      if (open) _showControls = true;
    });
    _startHideTimer();
  }

  void _selectQuality(int index, List<String> expectedNames) {
    final nav = widget.qualityNav;
    if (!_hasQualityChoices ||
        nav == null ||
        nav.busy ||
        index == nav.selectedIndex ||
        index < 0 ||
        index >= nav.names.length ||
        !listEquals(nav.names, expectedNames)) {
      return;
    }
    nav.onSelect(index);
  }

  Widget _buildQualitySelector() {
    final nav = widget.qualityNav!;
    return FocusOutline(
      radius: AppRadii.pill,
      child: PopupMenuButton<int>(
        key: const ValueKey('player-quality-menu'),
        tooltip: nav.busy ? '正在切换${nav.label}' : nav.label,
        color: PlayerGlass.popupColor(context),
        surfaceTintColor: Colors.transparent,
        menuPadding: PlayerGlass.popupPadding,
        elevation: 8,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        shape: PlayerGlass.popupShape(context),
        enabled: !nav.busy,
        onOpened: () => _setQualityMenuOpen(true),
        onCanceled: () => _setQualityMenuOpen(false),
        onSelected: (index) {
          _setQualityMenuOpen(false);
          _selectQuality(index, nav.names);
        },
        itemBuilder: (_) => [
          for (var index = 0; index < nav.names.length; index++)
            PlayerSelectMenuItem<int>(
              key: ValueKey('player-quality-option-$index'),
              value: index,
              checked: index == nav.selectedIndex,
              enabled: !nav.busy && index != nav.selectedIndex,
              child: Text(
                nav.names[index],
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        child: _PlayerMenuLabel(nav.currentName, busy: nav.busy),
      ),
    );
  }

  Widget _embeddedVideo(EmbeddedPlaybackSession session) =>
      StreamBuilder<VideoDimensions>(
        stream: widget.playerEngine.dimensionsStream,
        initialData: widget.playerEngine.dimensions,
        builder: (context, snapshot) {
          final ratio = switch (widget.scale) {
            '16:9' => 16 / 9,
            '4:3' => 4 / 3,
            _ => snapshot.data?.aspectRatio ?? 16 / 9,
          };
          return ColoredBox(
            color: Colors.black,
            child: ClipRect(
              child: FittedBox(
                fit: videoFitForScale(widget.scale),
                child: SizedBox(
                  width: ratio * 100,
                  height: 100,
                  child: Texture(
                    key: ValueKey('embedded-video-${session.backend.name}'),
                    textureId: session.textureId,
                  ),
                ),
              ),
            ),
          );
        },
      );

  Widget _buildPanelToggle() {
    return ListenableBuilder(
      listenable: _panelState,
      builder: (context, _) => Semantics(
        toggled: _panelOpen,
        child: _buildBottomControlTooltip(
          iconOnly: true,
          message: '播放面板',
          child: _ControlButton(
            key: const ValueKey('player-panel-toggle'),
            icon: Icons.view_sidebar_outlined,
            selected: _panelOpen,
            onPressed: _togglePanel,
          ),
        ),
      ),
    );
  }

  void _refreshPanel() {
    if (mounted && _panelOpen) _panelState.bump();
  }

  Widget _hwdecSelector() {
    final repository = ref.read(settingsRepositoryProvider);
    return StreamBuilder<PlayerSettings>(
      stream: repository.playerSettingsStream,
      initialData: repository.playerSettings,
      builder: (context, snapshot) {
        final settings = snapshot.data ?? repository.playerSettings;
        final selected = PlayerSettings.normalizeHwdec(settings.hwdec);
        final palette = context.palette;
        return SizedBox(
          height: 42,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Icon(
                  Icons.memory_rounded,
                  size: 18,
                  color: context.isGlass ? PlayerGlass.muted : AppPalette.dark.t2,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '解码方式',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: context.isGlass ? PlayerGlass.text : palette.playerText,
                      fontSize: AppType.label,
                    ),
                  ),
                ),
                SizedBox(
                  width: 178,
                  child: AppSelectMenu<String>(
                    controlKey: const ValueKey('player-hwdec-dropdown'),
                    label: '解码方式',
                    value: selected,
                    dense: true,
                    onPlayerOverlay: true,
                    options: {
                      for (final option in PlayerSettings.hwdecOptions)
                        option.value: option.label,
                    },
                    itemKeyBuilder: (value) => ValueKey('player-hwdec-$value'),
                    onChanged: (mode) async {
                      if (mode == selected) return;
                      try {
                        await repository.updatePlayerSettings(
                          repository.playerSettings.copyWith(hwdec: mode),
                        );
                      } catch (_) {
                        if (mounted) {
                          _osdController.show(
                            Icons.warning_rounded,
                            '解码方式保存失败',
                          );
                        }
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _animeSelector() {
    final repo = ref.read(settingsRepositoryProvider);
    return StreamBuilder<PlayerSettings>(
      stream: repo.playerSettingsStream,
      initialData: repo.playerSettings,
      builder: (context, snapshot) {
        final current = snapshot.requireData.anime4k;
        return FocusOutline(
          inset: const EdgeInsets.symmetric(horizontal: 8),
          child: PopupMenuButton<Anime4K>(
            key: const ValueKey('player-anime4k'),
            tooltip: 'Anime4K 动画增强（高清档需要更高 GPU 性能）',
            color: PlayerGlass.popupColor(context),
            surfaceTintColor: Colors.transparent,
            elevation: 8,
            menuPadding: PlayerGlass.popupPadding,
            shape: PlayerGlass.popupShape(context),
            onSelected: (mode) async {
              if (mode == current) return;
              try {
                await repo.updatePlayerSettings(repo.playerSettings.copyWith(anime4k: mode));
              } catch (_) {
                if (mounted) _osdController.show(Icons.warning_rounded, 'Anime4K 设置保存失败');
              }
            },
            itemBuilder: (_) => [
              for (final mode in Anime4K.values)
                PlayerSelectMenuItem<Anime4K>(
                  value: mode,
                  checked: current == mode,
                  child: Text(mode.label),
                ),
            ],
            child: _panelRow(icon: Icons.auto_fix_high_rounded,
                label: 'Anime4K', value: current.label),
          ),
        );
      },
    );
  }

  Widget _superResSelector() {
    final repo = ref.read(settingsRepositoryProvider);
    return StreamBuilder<PlayerSettings>(
      stream: repo.playerSettingsStream,
      initialData: repo.playerSettings,
      builder: (context, snapshot) {
        final enhancement = snapshot.requireData.videoEnhancement;
        final current = enhancement.superResolution;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FocusOutline(
              inset: const EdgeInsets.symmetric(horizontal: 8),
              child: PopupMenuButton<SuperResolutionPreset>(
                key: const ValueKey('player-super-resolution'),
                tooltip: '实拍视频超分与锐化（Fragment GLSL，兼容 Windows / macOS）',
                color: PlayerGlass.popupColor(context),
                surfaceTintColor: Colors.transparent,
                elevation: 8,
                menuPadding: PlayerGlass.popupPadding,
                shape: PlayerGlass.popupShape(context),
                onSelected: (preset) async {
                  if (preset == current) return;
                  try {
                    await repo.updatePlayerSettings(
                      repo.playerSettings.copyWith(
                        videoEnhancement: enhancement.copyWith(
                          superResolution: preset,
                        ),
                      ),
                    );
                  } catch (_) {
                    if (mounted) {
                      _osdController.show(Icons.warning_rounded, '超分设置保存失败');
                    }
                  }
                },
                itemBuilder: (_) => [
                  for (final preset in SuperResolutionPreset.values)
                    PlayerSelectMenuItem<SuperResolutionPreset>(
                      value: preset,
                      checked: current == preset,
                      child: Text(preset.label),
                    ),
                ],
                child: _panelRow(
                  icon: Icons.hd_outlined,
                  label: '实拍超分',
                  value: current.label,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 10, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '轻量帧插值（实验）',
                      style: TextStyle(
                        color: context.palette.playerText,
                        fontSize: AppType.label,
                      ),
                    ),
                  ),
                  Transform.scale(
                    scale: 0.8,
                    alignment: Alignment.centerRight,
                    child: Switch(
                      key: const ValueKey('player-interpolation'),
                      value: enhancement.interpolation,
                      onChanged: (enabled) => unawaited(
                        repo.updatePlayerSettings(
                          repo.playerSettings.copyWith(
                            videoEnhancement: enhancement.copyWith(
                              interpolation: enabled,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPicturePage() {
    final refreshPanel = _refreshPanel;
    final imageRows = <Widget>[];
    final trackRows = <Widget>[];
    final qualityRows = <Widget>[];
    // 画面：画面比例（单选，与设置中心同源）
    if (widget.onScaleChanged != null) {
      imageRows.add(
        _buildScaleSelector(
          rowBuilder: (label) => _panelRow(
            icon: Icons.aspect_ratio_rounded,
            label: '画面比例',
            value: label,
          ),
          onSelectionHandled: refreshPanel,
        ),
      );
    }

    if (!_usingEmbedded && defaultTargetPlatform == TargetPlatform.windows) {
      imageRows.add(_hwdecSelector());
    }
    if (!_usingEmbedded &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS)) {
      imageRows.add(_superResSelector());
      imageRows.add(_animeSelector());
    }
    if (!_usingEmbedded && widget.subtitleTracksNav != null) {
      trackRows.add(
        _buildSubtitleSelector(
          rowBuilder: (tracks) => _panelRow(
            icon: Icons.subtitles_rounded,
            label: '字幕',
            value: tracks.any((t) => t.isSelected)
                ? tracks.firstWhere((t) => t.isSelected).displayName
                : '已关闭',
          ),
          onSelectionHandled: refreshPanel,
        ),
      );
    } else if (_usingEmbedded &&
        widget.subtitleTracksNav?.readSession != null) {
      trackRows.add(
        _panelRow(
          icon: Icons.subtitles_rounded,
          label: '字幕需切换到 mpv',
          trailing: const SizedBox.shrink(),
        ),
      );
    }
    if (!_usingEmbedded && widget.audioTracksNav != null) {
      trackRows.add(
        _buildAudioSelector(
          rowBuilder: (tracks) => _panelRow(
            icon: Icons.audiotrack_rounded,
            label: '音轨',
            value: tracks.isEmpty
                ? null
                : tracks
                      .firstWhere(
                        (t) => t.isSelected,
                        orElse: () => tracks.first,
                      )
                      .displayName,
          ),
          onSelectionHandled: refreshPanel,
        ),
      );
    }
    if (!_usingEmbedded && widget.videoTracksNav != null) {
      trackRows.add(
        _buildVideoSelector(
          rowBuilder: (tracks, selectedId) => _panelRow(
            icon: Icons.video_settings_rounded,
            label: '视轨',
            value: switch (selectedId) {
              'auto' => '自动选择',
              'no' => '已关闭',
              _ =>
                tracks
                    .firstWhere(
                      (t) => 'video:${t.id}' == selectedId,
                      orElse: () => tracks.first,
                    )
                    .displayName,
            },
          ),
          onSelectionHandled: refreshPanel,
        ),
      );
    }

    final qualityNav = widget.qualityNav;
    if (_hasQualityChoices && qualityNav != null) {
      for (var index = 0; index < qualityNav.names.length; index++) {
        final selected = index == qualityNav.selectedIndex;
        qualityRows.add(
          _panelActionRow(
            icon: selected
                ? Icons.check_circle_rounded
                : Icons.high_quality_rounded,
            label: qualityNav.names[index],
            value: qualityNav.busy
                ? '切换中…'
                : (selected ? '当前${qualityNav.label}' : null),
            selected: selected,
            enabled: !qualityNav.busy && !selected,
            onTap: () {
              _closePanel();
              _selectQuality(index, qualityNav.names);
            },
          ),
        );
      }
    }

    return _scrollPanel([
      if (_isLiveMode && qualityRows.isNotEmpty) ...[
        _panelSection(qualityNav!.label),
        ...qualityRows,
      ],
      if (widget.embeddedPlayback != null &&
          widget.playerEngine.currentSpec != null)
        NativePlaybackChoices(
          engine: widget.playerEngine,
          onSwitched: _closePanel,
        ),
      if (imageRows.isNotEmpty || !_usingEmbedded) _panelSection('画面'),
      ...imageRows,
      if (!_usingEmbedded) ...[
        PlayerVideoBrightnessControl(
          key: ObjectKey(widget.playerEngine),
          engine: widget.playerEngine,
        ),
        if (_trySettingsRepository() case final settingsRepo?) ...[
          PlayerColorHdrPanel(
            engine: widget.playerEngine,
            settingsRepository: settingsRepo,
            onLaunchExternalHdr: widget.externalNav?.enabled == true
                ? () {
                    _closePanel();
                    widget.externalNav!.onLaunch();
                  }
                : null,
          ),
          _panelSection('工具箱'),
          PlayerToolboxPanel(
            engine: widget.playerEngine,
            settingsRepository: settingsRepo,
            sleepTimer: _sleepTimer,
            onScreenshot: _handleScreenshot,
            onFrameStep: _handleFrameStep,
            subtitleTracks: widget.playerEngine.subtitleTracks,
          ),
        ],
      ],
      if (trackRows.isNotEmpty) ...[_panelSection('轨道'), ...trackRows],
      if (!_isLiveMode && qualityRows.isNotEmpty) ...[
        _panelSection(qualityNav!.label),
        ...qualityRows,
      ],
    ], key: const ValueKey('player-settings-panel'));
  }

  SettingsRepository? _trySettingsRepository() {
    try {
      return ref.read(settingsRepositoryProvider);
    } on UnimplementedError {
      return null;
    }
  }
  /// 面板分组标题。
  Widget _panelSection(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
      child: Text(
        title,
        style: TextStyle(
          color: context.isGlass ? PlayerGlass.muted : AppPalette.dark.t3,
          fontSize: AppType.caption,
          letterSpacing: 0.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  /// 面板只读行 / 弹层入口行（点击由内层 `PopupMenuButton` 负责）。
  ///
  /// [trailing] 缺省为右向箭头；片头 / 片尾行在已设值时传入清除按钮。
  Widget _panelRow({
    Key? key,
    required IconData icon,
    required String label,
    String? value,
    bool danger = false,
    bool selected = false,
    Widget? trailing,
  }) {
    final glass = context.isGlass;
    final highlight = glass && selected;
    final secondary = glass ? PlayerGlass.muted : AppPalette.dark.t2;
    final warning = glass ? const Color(0xFFFFADB3) : AppPalette.dark.danger;
    return SizedBox(
      key: key,
      height: 40,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: danger ? warning : highlight ? PlayerGlass.mint : secondary,
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: value == null ? 1 : 2,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: danger ? warning : highlight ? PlayerGlass.mint
                      : glass ? PlayerGlass.text : context.palette.playerText,
                  fontSize: AppType.label,
                ),
              ),
            ),
            if (value != null)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: highlight ? PlayerGlass.mint : secondary,
                      fontSize: glass ? AppType.caption : AppType.body,
                    ),
                  ),
                ),
              ),
            trailing ??
                Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: glass ? PlayerGlass.muted : AppPalette.dark.t3,
                ),
          ],
        ),
      ),
    );
  }

  /// 面板动作行（刷新 / 片头 / 片尾 / 重置）。
  Widget _panelActionRow({
    required IconData icon,
    required String label,
    String? value,
    bool enabled = true,
    bool danger = false,
    bool selected = false,
    Widget? trailing,
    required VoidCallback onTap,
  }) {
    final row = _panelRow(
      icon: icon,
      label: label,
      value: value,
      danger: danger && enabled,
      selected: selected,
      trailing: trailing,
    );
    return FocusOutline(
      radius: AppRadii.sm,
      inset: const EdgeInsets.symmetric(horizontal: 8),
      child: SizedBox(
        height: 40,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: context.isGlass ? BorderRadius.circular(12) : null,
          child: Opacity(opacity: enabled || (context.isGlass && selected) ? 1.0 : 0.4, child: row),
        ),
      ),
    );
  }

  /// 面板行尾清除按钮（仅片头 / 片尾已设时出现）。
  Widget _buildPanelClearButton({
    required String tooltip,
    required VoidCallback? onPressed,
  }) {
    return FocusOutline(
      radius: AppRadii.pill,
      child: IconButton(
        icon: Icon(
          Icons.close_rounded,
          size: 16,
          color: AppPalette.dark.t2.withValues(
            alpha: onPressed == null ? .4 : 1,
          ),
        ),
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 32, height: 32),
        onPressed: onPressed,
      ),
    );
  }

  /// 跳过片头胶囊：仅在已设片头且当前播放位置仍落在片头区间内时出现。
  Widget _buildSkipIntroPill() {
    final nav = widget.skipNav;
    if (nav == null ||
        nav.openingMs <= 0 ||
        !nav.enabled ||
        nav.openingMs >= widget.playerEngine.duration.inMilliseconds) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<Duration>(
      stream: widget.playerEngine.positionStream,
      initialData: widget.playerEngine.position,
      builder: (context, snapshot) {
        final posMs = (snapshot.data ?? Duration.zero).inMilliseconds;
        if (posMs < 0 || posMs >= nav.openingMs) {
          return const SizedBox.shrink();
        }
        return FocusOutline(
          radius: AppRadii.pill,
          color: context.isGlass ? PlayerGlass.mint : AppPalette.dark.ink,
          child: Material(
            color: context.isGlass ? const Color(0xCF141D26) : AppOverlay.panel,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              side: const BorderSide(color: AppOverlay.line),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              hoverColor: AppOverlay.fillHover,
              onTap: () {
                widget.playerEngine.seek(Duration(milliseconds: nav.openingMs));
                _osdController.show(Icons.skip_next_rounded, '已跳过片头');
                _onUserActivity();
              },
              child: Container(
                key: const ValueKey('player-skip-intro'),
                constraints: const BoxConstraints(
                  minHeight: _skipIntroPillMinHeight,
                ),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.skip_next_rounded,
                      size: 16,
                      color: AppOverlay.foreground,
                    ),
                    SizedBox(width: AppSpacing.sm),
                    Text(
                      '跳过片头',
                      style: TextStyle(
                        color: AppOverlay.foreground,
                        fontSize: AppType.label,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 菜单项「图标 + 文案」行（B5：轨道 / 倍速 / 时间轴菜单统一规格）。
  Widget _menuIconRow(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16),
        const SizedBox(width: AppSpacing.sm),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  void _setSpeedMenuOpen(bool open) {
    if (!mounted) return;
    if (open) _holdGesture.cancel();
    setState(() {
      _speedMenuOpen = open;
      if (open) _showControls = true;
    });
    _startHideTimer();
  }

  Widget _buildSpeedSelector() {
    // 覆盖设置中心的默认倍速档位，并提供 2.5× 快捷选项。
    const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0];
    return StreamBuilder<double>(
      stream: widget.playerEngine.rateStream,
      initialData: widget.playerEngine.rate,
      builder: (context, snapshot) {
        final currentRate = snapshot.data ?? 1.0;
        return FocusOutline(
          child: Theme(
            // 底栏文本控件 hover 统一为浅色 12%（默认主题 hover 在深底上不可辨）。
            data: Theme.of(
              context,
            ).copyWith(hoverColor: _chromeInk.withValues(alpha: 0.12)),
            child: PopupMenuButton<double>(
              key: const ValueKey('player-speed-menu'),
              tooltip:
                  '播放倍速 (${_shortcutLabel(PlayerShortcutAction.rateUp)}加速 / '
                  '${_shortcutLabel(PlayerShortcutAction.rateDown)}减速 / '
                  '${_shortcutLabel(PlayerShortcutAction.rateReset)}重置)',
              color: PlayerGlass.popupColor(context),
              surfaceTintColor: Colors.transparent,
              elevation: 8,
              menuPadding: PlayerGlass.popupPadding,
              borderRadius: BorderRadius.circular(AppRadii.pill),
              shape: PlayerGlass.popupShape(context),
              onOpened: () => _setSpeedMenuOpen(true),
              onCanceled: () => _setSpeedMenuOpen(false),
              onSelected: (rate) {
                // 先恢复临时倍速，再提交选择；之后的 key-up 不得覆盖新值。
                _holdGesture.cancel();
                if (!_isLiveMode) {
                  widget.playerEngine.setRate(rate);
                  widget.onRateCommitted?.call(rate);
                }
                _setSpeedMenuOpen(false);
              },
              child: _PlayerMenuLabel('$currentRate×'),
              itemBuilder: (ctx) {
                // itemBuilder 先于 onOpened：勾选必须读取恢复后的实际倍速。
                _holdGesture.cancel();
                final selectedRate = widget.playerEngine.rate;
                return speeds
                    .map(
                      (speed) => PlayerSelectMenuItem<double>(
                        value: speed,
                        checked: (speed - selectedRate).abs() < 0.001,
                        child: Text('$speed×'),
                      ),
                    )
                    .toList();
              },
            ),
          ),
        );
      },
    );
  }

  /// 播放器信息（SET-22 / SET-32）：作为设置面板底部的只读行展示，不再占用控制条。

  /// 字幕入口（SET-26 / SET-32）：面板行入口时由 `rowBuilder` 提供行内容。
  Widget _buildSubtitleSelector({
    Widget Function(List<TrackInfo> tracks)? rowBuilder,
    VoidCallback? onSelectionHandled,
  }) {
    final nav = widget.subtitleTracksNav;
    if (nav == null) return const SizedBox.shrink();
    return StreamBuilder<List<TrackInfo>>(
      stream: nav.tracksStream,
      initialData: nav.tracks,
      builder: (context, snapshot) {
        final tracks = snapshot.data ?? const <TrackInfo>[];
        final hasSelected = tracks.any((t) => t.isSelected);
        final canDisable = nav.onDisable != null;
        return _buildBottomControlTooltip(
          message: '字幕（开关 / 轨道）',
          child: FocusOutline(
            inset: const EdgeInsets.symmetric(horizontal: 8),
            child: PopupMenuButton<String>(
              tooltip: '',
              color: PlayerGlass.popupColor(context),
              surfaceTintColor: Colors.transparent,
              elevation: 8,
              menuPadding: PlayerGlass.popupPadding,
              shape: PlayerGlass.popupShape(context),
              onSelected: (value) => unawaited(
                _handleSubtitleSelected(
                  value,
                  tracks,
                  nav,
                ).whenComplete(() => onSelectionHandled?.call()),
              ),
              child:
                  rowBuilder?.call(tracks) ??
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                    child: Icon(
                      Icons.subtitles_rounded,
                      color: _chromeInk,
                      size: 20,
                    ),
                  ),
              itemBuilder: (ctx) => [
                if (canDisable)
                  PlayerSelectMenuItem<String>(
                    value: 'off',
                    enabled:
                        nav.readSession == null || nav.readSession!() != null,
                    checked: !hasSelected,
                    child: const Text('关闭字幕'),
                  ),
                if (tracks.isEmpty)
                  PlayerActionMenuItem<String>(
                    enabled: false,
                    child: Text(
                      '无可用字幕轨',
                      style: TextStyle(
                        fontSize: AppType.caption,
                        color: AppPalette.dark.t3,
                      ),
                    ),
                  )
                else
                  ...tracks.map(
                    (t) => PlayerSelectMenuItem<String>(
                      value: 'sub:${t.id}',
                      checked: t.isSelected,
                      child: Tooltip(
                        message: t.displayName,
                        excludeFromSemantics: true,
                        child: _menuIconRow(
                          Icons.subtitles_rounded,
                          t.displayName,
                        ),
                      ),
                    ),
                  ),
                ..._subtitleActionItems(nav, onSelectionHandled),
              ],
            ),
          ),
        );
      },
    );
  }

  // 动作项在菜单打开时捕获会话，onTap 后只刷新设置，不再走轨道的 onSelected。
  List<PopupMenuEntry<String>> _subtitleActionItems(
    PlayerSubtitleTracksNav nav,
    VoidCallback? onSelectionHandled,
  ) {
    final engine = widget.playerEngine;
    final session = nav.readSession?.call();
    bool current() =>
        mounted &&
        identical(widget.playerEngine, engine) &&
        !_usingEmbedded &&
        session != null &&
        widget.subtitleTracksNav?.readSession?.call() == session;
    void handle(Future<void> action) =>
        unawaited(action.whenComplete(() => onSelectionHandled?.call()));
    final loadLabel = session == null
        ? '加载字幕（等待媒体就绪）'
        : (_loadingLocalSubtitle ? '正在加载字幕…' : '加载本地字幕…');
    return [
      if (nav.onLoadLocal != null)
        PlayerActionMenuItem<String>(
          enabled: session != null && !_loadingLocalSubtitle,
          onTap: session == null
              ? null
              : () => handle(_loadLocalSubtitle(nav, session, current)),
          child: _menuIconRow(Icons.folder_open_rounded, loadLabel),
        ),
      if (nav.onSetScale != null)
        ...subtitleScaleMenuItems(
          current: session != null && nav.canScale?.call() == true
              ? nav.readScale?.call()
              : null,
          onSelected: (factor) =>
              handle(_setSubtitleScale(nav, factor, current)),
        ),
    ];
  }

  Future<void> _setSubtitleScale(
    PlayerSubtitleTracksNav nav,
    double factor,
    bool Function() current,
  ) async {
    if (!current()) return;
    if (nav.canScale?.call() != true) {
      _osdController.show(Icons.error_outline_rounded, '当前字幕轨不支持调整字号');
      return;
    }
    try {
      final applied = await nav.onSetScale!(factor);
      if (applied && current()) {
        _osdController.show(
          Icons.format_size,
          '字幕字号：${(factor * 100).round()}%',
        );
      }
    } on UnsupportedError catch (error) {
      if (current()) {
        _osdController.show(
          Icons.error_outline_rounded,
          error.message ?? '当前字幕轨不支持调整字号',
        );
      }
    } catch (_) {
      if (current()) {
        _osdController.show(Icons.error_outline_rounded, '调整字幕字号失败');
      }
    }
  }

  Future<void> _loadLocalSubtitle(
    PlayerSubtitleTracksNav nav,
    int session,
    bool Function() current,
  ) async {
    if (_loadingLocalSubtitle || !current()) return;
    _loadingLocalSubtitle = true;
    var failure = '无法打开字幕文件选择器';
    try {
      final path = await pickLocalSubtitleFile(nav.filePicker);
      if (path == null || !current()) return;
      failure = '加载本地字幕失败，请检查文件是否可读';
      final loaded = await nav.onLoadLocal!(path, session: session);
      if (loaded && current()) {
        _osdController.show(Icons.subtitles_rounded, '已加载本地字幕');
      }
    } on UnsupportedError catch (error) {
      if (current()) {
        _osdController.show(
          Icons.error_outline_rounded,
          error.message ?? failure,
        );
      }
    } catch (_) {
      if (current()) {
        _osdController.show(Icons.error_outline_rounded, failure);
      }
    } finally {
      _loadingLocalSubtitle = false;
    }
  }

  /// 音轨入口（SET-27）：轨道勾选。
  /// 音轨入口（SET-27 / SET-32）：面板行入口时由 `rowBuilder` 提供行内容。
  Widget _buildAudioSelector({
    Widget Function(List<TrackInfo> tracks)? rowBuilder,
    VoidCallback? onSelectionHandled,
  }) {
    final nav = widget.audioTracksNav;
    if (nav == null) return const SizedBox.shrink();
    return StreamBuilder<List<TrackInfo>>(
      stream: nav.tracksStream,
      initialData: nav.tracks,
      builder: (context, snapshot) {
        final tracks = snapshot.data ?? const <TrackInfo>[];
        return _buildBottomControlTooltip(
          message: '音轨',
          child: FocusOutline(
            inset: const EdgeInsets.symmetric(horizontal: 8),
            child: PopupMenuButton<String>(
              tooltip: '',
              color: PlayerGlass.popupColor(context),
              surfaceTintColor: Colors.transparent,
              elevation: 8,
              menuPadding: PlayerGlass.popupPadding,
              shape: PlayerGlass.popupShape(context),
              onSelected: (value) => unawaited(
                _handleAudioSelected(
                  value,
                  tracks,
                  nav,
                ).whenComplete(() => onSelectionHandled?.call()),
              ),
              child:
                  rowBuilder?.call(tracks) ??
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                    child: Icon(
                      Icons.audiotrack_rounded,
                      color: _chromeInk,
                      size: 20,
                    ),
                  ),
              itemBuilder: (ctx) => tracks.isEmpty
                  ? [
                      PlayerActionMenuItem<String>(
                        enabled: false,
                        child: Text(
                          '无可用音轨',
                          style: TextStyle(
                            fontSize: AppType.caption,
                            color: AppPalette.dark.t3,
                          ),
                        ),
                      ),
                    ]
                  : tracks
                        .map(
                          (t) => PlayerSelectMenuItem<String>(
                            value: 'audio:${t.id}',
                            checked: t.isSelected,
                            child: _menuIconRow(
                              Icons.audiotrack_rounded,
                              t.displayName,
                            ),
                          ),
                        )
                        .toList(),
            ),
          ),
        );
      },
    );
  }

  /// 视轨入口（SET-28 / SET-32）：面板行入口时由 `rowBuilder` 提供行内容。
  Widget _buildVideoSelector({
    Widget Function(List<TrackInfo> tracks, String selectedId)? rowBuilder,
    VoidCallback? onSelectionHandled,
  }) {
    final nav = widget.videoTracksNav;
    if (nav == null) return const SizedBox.shrink();
    return StreamBuilder<List<TrackInfo>>(
      stream: nav.tracksStream,
      initialData: nav.tracks,
      builder: (context, snapshot) {
        final tracks = snapshot.data ?? const <TrackInfo>[];
        final selectedId =
            _videoSelectionOverride ??
            (nav.isDisabled
                ? 'no'
                : (tracks.any((t) => t.isSelected)
                      ? 'video:${tracks.firstWhere((t) => t.isSelected).id}'
                      : 'auto'));
        return _buildBottomControlTooltip(
          message: '视轨',
          child: FocusOutline(
            inset: const EdgeInsets.symmetric(horizontal: 8),
            child: PopupMenuButton<String>(
              tooltip: '',
              color: PlayerGlass.popupColor(context),
              surfaceTintColor: Colors.transparent,
              elevation: 8,
              menuPadding: PlayerGlass.popupPadding,
              shape: PlayerGlass.popupShape(context),
              onSelected: (value) => unawaited(
                _handleVideoSelected(
                  value,
                  tracks,
                  nav,
                ).whenComplete(() => onSelectionHandled?.call()),
              ),
              child:
                  rowBuilder?.call(tracks, selectedId) ??
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                    child: Icon(
                      Icons.video_settings_rounded,
                      color: _chromeInk,
                      size: 20,
                    ),
                  ),
              itemBuilder: (ctx) => [
                PlayerSelectMenuItem<String>(
                  value: 'auto',
                  checked: selectedId == 'auto',
                  child: const Text('自动'),
                ),
                PlayerSelectMenuItem<String>(
                  value: 'no',
                  checked: selectedId == 'no',
                  child: const Text('关闭'),
                ),
                ...tracks.map(
                  (t) => PlayerSelectMenuItem<String>(
                    value: 'video:${t.id}',
                    checked: selectedId == 'video:${t.id}',
                    child: _menuIconRow(
                      Icons.video_settings_rounded,
                      t.displayName,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 画面比例（SET-30 / SET-32）：面板行入口时由 `rowBuilder` 提供行内容。
  Widget _buildScaleSelector({
    Widget Function(String label)? rowBuilder,
    VoidCallback? onSelectionHandled,
  }) {
    if (widget.onScaleChanged == null) return const SizedBox.shrink();
    const options = PlayerSettings.scaleOptions;
    final current = widget.scale;
    final currentLabel = PlayerSettings.labelOf(options, current);
    return _buildBottomControlTooltip(
      message: '画面比例（当前：$currentLabel）',
      child: FocusOutline(
        inset: const EdgeInsets.symmetric(horizontal: 8),
        child: PopupMenuButton<String>(
          tooltip: '',
          color: PlayerGlass.popupColor(context),
          surfaceTintColor: Colors.transparent,
          elevation: 8,
          menuPadding: PlayerGlass.popupPadding,
          shape: PlayerGlass.popupShape(context),
          onSelected: (value) => unawaited(
            _handleScaleSelected(
              value,
            ).whenComplete(() => onSelectionHandled?.call()),
          ),
          child:
              rowBuilder?.call(currentLabel) ??
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                child: Icon(
                  Icons.aspect_ratio_rounded,
                  color: _chromeInk,
                  size: 20,
                ),
              ),
          itemBuilder: (ctx) => options
              .map(
                (o) => PlayerSelectMenuItem<String>(
                  value: o.value,
                  checked: o.value == current,
                  child: Text(o.label),
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  Future<void> _handleSubtitleSelected(
    String value,
    List<TrackInfo> tracks,
    PlayerSubtitleTracksNav nav,
  ) async {
    try {
      if (value == 'off') {
        final disable = nav.onDisable;
        if (disable == null) return;
        await disable();
        if (!mounted) return;
        _osdController.show(Icons.subtitles_off_rounded, '字幕: 已关闭');
        return;
      }
      final track = tracks.firstWhere((t) => 'sub:${t.id}' == value);
      await nav.onSelect(track);
      if (!mounted) return;
      _osdController.show(Icons.subtitles_rounded, '字幕: ${track.displayName}');
    } on UnsupportedError catch (error) {
      if (!mounted) return;
      _osdController.show(
        Icons.error_outline_rounded,
        error.message ?? '播放器未能启用这条字幕',
      );
    } catch (_) {
      if (!mounted) return;
      _osdController.show(Icons.error_outline_rounded, '切换失败，请稍后再试');
    }
  }

  Future<void> _handleAudioSelected(
    String value,
    List<TrackInfo> tracks,
    PlayerAudioTracksNav nav,
  ) async {
    try {
      final track = tracks.firstWhere((t) => 'audio:${t.id}' == value);
      await nav.onSelect(track);
      if (!mounted) return;
      _osdController.show(Icons.audiotrack_rounded, '音轨: ${track.displayName}');
    } catch (_) {
      if (!mounted) return;
      _osdController.show(Icons.error_outline_rounded, '切换失败，请稍后再试');
    }
  }

  Future<void> _handleVideoSelected(
    String value,
    List<TrackInfo> tracks,
    PlayerVideoTracksNav nav,
  ) async {
    try {
      final TrackInfo track;
      if (value == 'auto') {
        track = const TrackInfo(id: 'auto', type: TrackType.video, title: '自动');
      } else if (value == 'no') {
        track = const TrackInfo(id: 'no', type: TrackType.video, title: '关闭');
      } else {
        track = tracks.firstWhere((t) => 'video:${t.id}' == value);
      }
      await nav.onSelect(track);
      if (!mounted) return;
      setState(() => _videoSelectionOverride = value);
      _osdController.show(
        Icons.video_settings_rounded,
        '视轨: ${track.displayName}',
      );
    } catch (_) {
      if (!mounted) return;
      _osdController.show(Icons.error_outline_rounded, '切换失败，请稍后再试');
    }
  }

  Future<void> _handleScaleSelected(String value) async {
    final callback = widget.onScaleChanged;
    if (callback == null) return;
    try {
      await callback(value);
      if (!mounted) return;
      _osdController.show(
        Icons.aspect_ratio_rounded,
        '画面比例: ${PlayerSettings.labelOf(PlayerSettings.scaleOptions, value)}',
      );
    } catch (_) {
      if (!mounted) return;
      _osdController.show(Icons.error_outline_rounded, '画面比例保存失败，请重试');
    }
  }

  Future<void> _confirmReset() async {
    final nav = widget.resetNav;
    if (nav == null || !nav.enabled) return;
    final confirmed = await confirmCurtainAction(
      context: context,
      title: '重置播放器数据',
      message: '将还原当前影片的片头 / 片尾、播放器设置与画面比例为默认值。此操作不可撤销。',
      confirmLabel: '重置',
    );
    if (!confirmed || !mounted) return;
    try {
      await nav.onReset();
      if (!mounted) return;
      _osdController.show(Icons.restart_alt_rounded, '已重置播放器数据');
    } catch (_) {
      if (!mounted) return;
      _osdController.show(Icons.error_outline_rounded, '重置失败，请稍后再试');
    }
  }

  Widget _buildVolumeControl() {
    return StreamBuilder<double>(
      stream: widget.playerEngine.volumeStream,
      initialData: widget.playerEngine.volume,
      builder: (context, snapshot) {
        final vol = snapshot.data ?? 100.0;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildBottomControlTooltip(
              iconOnly: true,
              message:
                  '${vol == 0 ? '取消静音' : '静音'} '
                  '(${_shortcutLabel(PlayerShortcutAction.toggleMute)})',
              child: _ControlButton(
                icon: vol == 0
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                onPressed: _handleToggleMute,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 8, right: 12),
              child: SizedBox(
                width: 72,
                height: _controlHitSize,
                child: Overlay.wrap(
                  alwaysSizeToContent: true,
                  clipBehavior: Clip.none,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      trackShape: const SegmentTrackShape([]),
                      thumbShape: RoundSliderThumbShape(
                        enabledThumbRadius: context.isGlass ? 5 : 2,
                        elevation: 0,
                        pressedElevation: 0,
                      ),
                      activeTrackColor: context.isGlass ? PlayerGlass.mint : _chromeInk,
                      inactiveTrackColor: context.isGlass ? PlayerGlass.track : _chromeTrack,
                      thumbColor: context.isGlass ? PlayerGlass.mint : _chromeInk,
                    ),
                    child: Slider(
                      padding: EdgeInsets.zero,
                      value: vol.clamp(0.0, _maxVolume),
                      max: _maxVolume,
                      onChanged: (v) => widget.playerEngine.setVolume(v),
                      onChangeEnd: (v) {
                        if (v > 0) _lastUnmutedVolume = v;
                        _commitVolume(v);
                      },
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 控制条图标按钮；提示气泡由调用方统一包裹。
class _ControlButton extends StatelessWidget {
  final IconData icon;
  final double iconSize;
  final VoidCallback? onPressed;
  final bool selected;
  final bool primary;
  final bool danmaku;

  const _ControlButton({
    super.key,
    required this.icon,
    this.iconSize = 18,
    this.onPressed,
    this.selected = false,
    this.primary = false,
    this.danmaku = false,
  });

  @override
  Widget build(BuildContext context) {
    final glass = context.isGlass;
    return FocusOutline(
      radius: AppRadii.pill,
      color: glass ? PlayerGlass.mint : AppPalette.dark.ink,
      child: IconButton(
        icon: glass && danmaku
            ? _GlassDanmakuIcon(enabled: selected)
            : icon == Icons.play_arrow_rounded
            ? Transform.translate(
                offset: const Offset(1.5, 0),
                child: Icon(icon, size: iconSize),
              )
            : Icon(icon, size: iconSize),
        style: _playerIconStyle(
          const Size.square(_controlHitSize),
          selected: selected && !(glass && danmaku),
          glass: glass,
          primary: primary,
        ),
        onPressed: onPressed,
      ),
    );
  }
}

/// 片头标题标识：横标固定 160×46；竖标（解码宽 < 高）加高到 84。
/// 底边由 `_buildBottomChrome` 的 `bottom` 锚点固定（始终在片头胶囊上方），
/// 长高只向上延伸，不挤压时间轴、控制栏或按钮行。
///
/// 尺寸取自**同一个** [ImageProvider] 的解码帧，与画面里的 `Image` 共用
/// ImageCache 条目（不会为同一 url 二次请求）；换片时先摘掉旧监听、按
/// provider 身份丢弃迟到回调，避免同标签切换闪一下或串标。
class _PlaybackTitleLogo extends StatefulWidget {
  const _PlaybackTitleLogo({required this.image});

  final ImageProvider image;

  static const double width = 160;
  static const double landscapeHeight = 46;
  static const double portraitHeight = 84;

  @override
  State<_PlaybackTitleLogo> createState() => _PlaybackTitleLogoState();
}

class _PlaybackTitleLogoState extends State<_PlaybackTitleLogo> {
  ImageProvider? _source;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  bool _portrait = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _listen();
  }

  @override
  void didUpdateWidget(covariant _PlaybackTitleLogo oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 值相等的 provider（同一 url / asset）不必重挂监听。
    if (oldWidget.image != widget.image) _listen();
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  void _listen() {
    final image = widget.image;
    if (_source == image) return;
    _detach();
    _source = image;
    _portrait = false;
    final stream = image.resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener((info, _) {
      final portrait = info.image.width < info.image.height;
      info.dispose();
      if (!mounted || image != _source) return;
      if (portrait == _portrait) return;
      setState(() => _portrait = portrait);
    }, onError: (_, _) {});
    stream.addListener(listener);
    _stream = stream;
    _listener = listener;
  }

  void _detach() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) stream.removeListener(listener);
    _stream = null;
    _listener = null;
    _source = null;
  }

  @override
  Widget build(BuildContext context) => Image(
    key: const ValueKey('player-playback-title-logo'),
    image: widget.image,
    width: _PlaybackTitleLogo.width,
    height: _portrait
        ? _PlaybackTitleLogo.portraitHeight
        : _PlaybackTitleLogo.landscapeHeight,
    fit: BoxFit.contain,
    alignment: Alignment.bottomLeft,
    excludeFromSemantics: true,
    errorBuilder: (_, _, _) => const SizedBox.shrink(),
  );
}
