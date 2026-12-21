import 'dart:io' show Platform;

import '../../danmaku/danmaku_settings.dart';
import '../../settings/models/external_player_settings.dart';
import '../../settings/models/player_shortcut_bindings.dart';
import 'anime4k.dart';
import 'color_hdr_settings.dart';
import 'corner_osd_settings.dart';
import 'media_toolbox_settings.dart';
import 'video_enhancement_settings.dart';

export 'anime4k.dart';
export 'color_hdr_settings.dart';
export 'corner_osd_settings.dart';
export 'media_toolbox_settings.dart';
export 'video_enhancement_settings.dart';

/// 可选项：显示名 + mpv 取值
class PlayerOption {
  final String value;
  final String label;

  const PlayerOption(this.value, this.label);
}

enum HlsAdMode {
  off('关闭'), analyze('仅分析'), autoSkip('自动跳过');

  const HlsAdMode(this.label);
  final String label;
}

/// 自动进入画中画（小窗）模式触发时机。
enum AutoPipMode {
  off('关闭'),
  onBlur('切出窗口时'),
  onMinimize('最小化时');

  const AutoPipMode(this.label);
  final String label;

  static AutoPipMode parse(Object? raw) {
    final name = raw?.toString().trim();
    for (final v in values) {
      if (v.name == name) return v;
    }
    return AutoPipMode.off;
  }
}

/// 播放器与解码首选项（持久化于 %APPDATA%/XiugouTV/player_settings.json）。
///
/// 反序列化时做白名单 / 范围校验；缺失或无法解析的值回落默认值，
/// 保证旧版本或手工编辑的文件不会导致崩溃。
class PlayerSettings {
  /// mpv `hwdec` 取值
  final String hwdec;

  /// 启动时的默认音量 (0 ~ 100)
  final double defaultVolume;

  /// 播放器软件音量上限（mpv `volume-max`：100 / 150 / 200）。
  final int maxVolume;

  /// 音频增强模式（夜间响度均衡 / 人声增强，经 mpv `af` 生效）。
  final AudioEnhanceMode audioEnhanceMode;

  /// 字幕延迟与外观样式设置（嵌套保存为 `subtitleStyle`）。
  final SubtitleStyleSettings subtitleStyle;
  /// 启动时的默认倍速 (0.25 ~ 3.0)
  final double defaultRate;

  /// 记住播放倍速：关闭时每次起播按 [defaultRate]，开启时把手动切换的倍速写回 [defaultRate]。
  final bool rememberPlaybackRate;

  /// 开始播放时自动进入全屏（仅在首次起播进入播放状态时触发，退出全屏后不重复强拉）。
  final bool autoFullScreenOnPlay;

  /// 后台播放（窗口最小化或隐藏到托盘时继续播放）。默认关闭：隐藏/最小化自动暂停，恢复时自动续播。
  /// 注意：返回退出播放页始终停止播放。
  final bool backgroundPlayback;

  /// 播放中自动进入画中画小窗模式。
  final AutoPipMode autoPipMode;

  /// mpv `audio-channels`：auto / stereo / 5.1 / 7.1
  final String audioChannels;

  /// 音画同步偏置（毫秒，正值表示音频延后）
  final int audioDelayMs;

  /// mpv `tone-mapping`：HDR → SDR 色调映射算法
  final String toneMapping;

  /// 色彩管理与 HDR / 杜比视界高级设置（嵌套保存为 `colorHdr`）。
  final ColorHdrSettings colorHdr;

  /// 画面缩放模式：`fit` / `fill` / `crop` / `16:9` / `4:3`。
  ///
  /// 比例模式经 mpv `video-aspect-override` 强制显示比例；
  /// 其余模式复位为该属性默认态（`-1`），与既有行为一致。
  final String scale;

  /// 画面色彩补偿 (-100 ~ 100)
  final int brightness;
  final int contrast;
  final int saturation;
  final int gamma;

  /// 网络缓冲时长（秒），mpv `cache-secs`
  final int cacheSecs;

  /// 播放页激活时隐藏窗口自绘标题栏（§38 沉浸播放）。
  ///
  /// 默认 true：播放时画面顶到窗口上沿，鼠标移到窗口顶部再滑出标题栏。
  /// 关掉后回到「始终显示标题栏」的传统布局。
  final bool hideWindowTitleBar;

  /// 下一次主动打开影片时使用专用播放进程，不改变当前会话。
  final bool independentPlaybackWindow;
  final bool multiplePlaybackWindows;

  /// 点播弹幕总开关（§43）。默认 true；播放器内「弹」按钮只影响当前播放，
  /// 这里是每次起播的初始状态。
  final bool danmakuEnabled;

  /// 弹幕外观与屏蔽（§43 二期），嵌套保存为 `danmaku` 对象。
  final DanmakuSettings danmaku;

  /// HLS 广告识别模式。默认自动跳过，保留已保存的模式。
  final HlsAdMode hlsAdMode;

  /// 是否显示时间轴上的广告标记。默认开启，不改变识别与跳过模式。
  final bool showHlsAdTimeline;

  /// §51 底栏隐藏后贴窗口底边的常驻细进度线。默认 true（保持原有观感）；
  /// 关闭后控制条收起时画面底部不再留任何线条。
  final bool showMiniProgress;

  /// 控制条显示时在时间轴上方显示匹配到的片名标识。默认开启。
  final bool showPlaybackTitleLogo;

  /// 在播放器左上角显示实际视频宽高。默认关闭；尺寸未知时不显示。
  final bool showResolution;
  final CornerOsdSettings cornerOsd;

  /// §14 起播早期出错时自动尝试备用线路。默认 true（与此前常开行为一致）；
  /// 关闭后出错只提示，由用户在线路抽屉里手动换。
  final bool autoLineSwitch;

  /// 同站备用线路耗尽时尝试其他站点，默认关闭。
  final bool autoCrossSiteSwitch;

  /// 资源失效或详情不可用时自动按片名跳转搜索，默认开启。
  /// 关闭后仅提示并保留当前页面，不影响手动搜索或自动换线路。
  final bool autoSearchOnResourceFailure;

  /// 点播自然结束或到达自定义片尾点时，是否接着播放下一集。
  final bool autoPlayNextEpisode;

  /// 自动播放下一集时，是否提前缓冲下一集的媒体数据。
  final bool preloadNextEpisode;

  /// 当前集达到此进度后开始预加载（百分比）。
  final int nextEpisodePreloadProgressPercent;

  /// 下一集预加载的缓冲上限（MiB）。
  final int nextEpisodePreloadBufferMiB;

  /// 长按快进主快捷键的临时倍速；松开恢复原倍速。
  final double holdRate;

  final PlayerShortcutBindings shortcuts;

  /// 第三方播放器的程序路径与模式，嵌套保存为 `externalPlayer`。
  final ExternalPlayerSettings externalPlayer;

  /// §55 播放中鼠标静止 [cursorIdleDelay] 后自动隐藏光标。默认 true；
  /// 关闭后光标在播放页始终可见。鼠标一动光标立即出现，与控制条显隐互不牵连。
  final bool autoHideCursor;

  /// 起播时补浏览器 UA / Referer（仅在站点没提供时）。
  ///
  /// 有些源站按 UA 拦非浏览器请求：清单只给一半、或直接断连（实测 py1080p 专线）。
  /// 默认开启；若某个源反而被搞坏，可在这里关掉，回到「按站点原始请求头播放」。
  final bool browserHeaders;
  final Anime4K anime4k;

  /// 视频超分、缩放器与实验性轻量帧插值设置（嵌套保存为 `videoEnhancement`）。
  final VideoEnhancementSettings videoEnhancement;

  /// 播放直链时自动识别播放方式（P1）：起播前只读清单 ≤1.2 s 判定点播 / 直播。
  ///
  /// 默认开启；关闭后不再探测，直接按主机记忆 / 直播播放（弹窗里仍可手动选）。
  /// 应对「探测请求有副作用」的源（方案 R2/R3 的降级开关）。
  final bool autoDetectLiveDirectMode;

  /// 鼠标静止多久后隐藏光标（§55 口径：5 秒）。
  static const Duration cursorIdleDelay = Duration(seconds: 5);

  const PlayerSettings({
    this.hwdec = 'auto-safe',
    this.defaultVolume = 100,
    this.maxVolume = 100,
    this.audioEnhanceMode = AudioEnhanceMode.off,
    this.subtitleStyle = SubtitleStyleSettings.defaults,
    this.defaultRate = 1.0,
    this.rememberPlaybackRate = false,
    this.autoFullScreenOnPlay = false,
    this.backgroundPlayback = false,
    this.autoPipMode = AutoPipMode.off,
    this.audioChannels = 'auto',
    this.audioDelayMs = 0,
    this.toneMapping = 'auto',
    this.colorHdr = ColorHdrSettings.defaults,
    this.scale = 'fit',
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.gamma = 0,
    this.cacheSecs = 30,
    this.hideWindowTitleBar = true,
    this.independentPlaybackWindow = false,
    this.multiplePlaybackWindows = false,
    this.danmakuEnabled = true,
    this.danmaku = DanmakuSettings.defaults,
    this.hlsAdMode = HlsAdMode.autoSkip,
    this.showHlsAdTimeline = true,
    this.showMiniProgress = true,
    this.showPlaybackTitleLogo = true,
    this.showResolution = false,
    this.cornerOsd = CornerOsdSettings.defaults,
    this.autoLineSwitch = true,
    this.autoCrossSiteSwitch = false,
    this.autoSearchOnResourceFailure = true,
    this.autoPlayNextEpisode = true,
    this.preloadNextEpisode = true,
    this.nextEpisodePreloadProgressPercent =
        defaultNextEpisodePreloadProgressPercent,
    this.nextEpisodePreloadBufferMiB = defaultNextEpisodePreloadBufferMiB,
    this.holdRate = defaultHoldRate,
    this.shortcuts = PlayerShortcutBindings.defaults,
    this.externalPlayer = ExternalPlayerSettings.defaults,
    this.autoHideCursor = true,
    this.browserHeaders = true,
    this.anime4k = Anime4K.off,
    this.videoEnhancement = VideoEnhancementSettings.defaults,
    this.autoDetectLiveDirectMode = true,
  });

  static const PlayerSettings defaults = PlayerSettings();

  /// 自动模式沿用原有存储值，手选硬解只提供拷回模式。
  static const List<PlayerOption> hwdecOptions = [
    PlayerOption('auto-safe', '自动（推荐）'),
    PlayerOption('d3d11va-copy', 'D3D11VA 硬解'),
    PlayerOption('dxva2-copy', 'DXVA2 硬解（旧显卡）'),
    PlayerOption('nvdec-copy', 'NVIDIA NVDEC 硬解'),
    PlayerOption('no', '软件解码'),
  ];

  static const List<PlayerOption> audioChannelOptions = [
    PlayerOption('auto', '自动（跟随音源）'),
    PlayerOption('stereo', '双声道混音'),
    PlayerOption('5.1', '5.1 环绕声'),
    PlayerOption('7.1', '7.1 环绕声'),
  ];

  static const List<PlayerOption> toneMappingOptions = [
    PlayerOption('auto', '自动'),
    PlayerOption('bt.2390', 'BT.2390（标准）'),
    PlayerOption('bt.2446a', 'BT.2446a（广播级）'),
    PlayerOption('spline', 'Spline（平滑曲线）'),
    PlayerOption('st2094-40', 'ST2094-40（动态高光）'),
    PlayerOption('st2094-10', 'ST2094-10（动态）'),
    PlayerOption('hable', 'Hable（电影感）'),
    PlayerOption('mobius', 'Mobius（保留细节）'),
    PlayerOption('reinhard', 'Reinhard'),
    PlayerOption('clip', 'Clip（硬裁切）'),
  ];

  /// 画面缩放选项（对齐上游 TVBox「缩放比例」：适应窗口 / 填充 / 裁剪 / 16:9 / 4:3）
  static const List<PlayerOption> scaleOptions = [
    PlayerOption('fit', '适应窗口'),
    PlayerOption('fill', '填充'),
    PlayerOption('crop', '裁剪'),
    PlayerOption('16:9', '16:9'),
    PlayerOption('4:3', '4:3'),
  ];

  /// 播放器软件音量上限档位（白名单；越界回落 100）
  static const List<int> maxVolumeOptions = [100, 150, 200];

  /// 长按倍速档位（白名单；越界或非档位值回落 [defaultHoldRate]）
  static const List<double> holdRateOptions = [2.0, 3.0, 4.0];
  static const double defaultHoldRate = 3.0;
  static const double minRate = 0.25;
  static const double maxRate = 3.0;
  static const int minAudioDelayMs = -5000;
  static const int maxAudioDelayMs = 5000;
  static const int minCacheSecs = 5;
  static const int maxCacheSecs = 300;
  static const int minPicture = -100;
  static const int maxPicture = 100;
  static const int minNextEpisodePreloadProgressPercent = 1;
  static const int maxNextEpisodePreloadProgressPercent = 99;
  static const int defaultNextEpisodePreloadProgressPercent = 80;
  static const int minNextEpisodePreloadBufferMiB = 4;
  static const int maxNextEpisodePreloadBufferMiB = 128;
  static const int defaultNextEpisodePreloadBufferMiB = 32;

  static bool _allowed(List<PlayerOption> options, String value) =>
      options.any((o) => o.value == value);

  static String labelOf(List<PlayerOption> options, String value) {
    for (final option in options) {
      if (option.value == value) return option.label;
    }
    return value;
  }

  /// 旧配置里的自动、直通模式和未知值统一迁回自动。
  static String normalizeHwdec(String? raw) {
    final value = raw?.trim().toLowerCase() ?? '';
    if (value == 'auto' || value.isEmpty) return 'auto-safe';
    return _allowed(hwdecOptions, value) ? value : 'auto-safe';
  }

  factory PlayerSettings.fromJson(Map<String, dynamic> json) {
    String pick(String key, List<PlayerOption> options, String fallback) {
      final value = json[key]?.toString().trim().toLowerCase();
      return value != null && _allowed(options, value) ? value : fallback;
    }

    double number(String key, double fallback, double min, double max) {
      final raw = json[key];
      final parsed = raw is num ? raw.toDouble() : double.tryParse(raw?.toString() ?? '');
      if (parsed == null || !parsed.isFinite) return fallback;
      return parsed.clamp(min, max).toDouble();
    }

    int integer(String key, int fallback, int min, int max) =>
        number(key, fallback.toDouble(), min.toDouble(), max.toDouble()).round();

    int preloadInteger(String key, int fallback, int min, int max) {
      final raw = json[key];
      if (raw is! num || !raw.isFinite) return fallback;
      return raw.clamp(min, max).round();
    }

    return PlayerSettings(
      hwdec: normalizeHwdec(json['hwdec']?.toString()),
      defaultVolume: number('defaultVolume', 100, 0, 100),
      maxVolume: _pickMaxVolume(json['maxVolume']),
      audioEnhanceMode: AudioEnhanceMode.parse(json['audioEnhanceMode']),
      subtitleStyle: SubtitleStyleSettings.fromJson(json['subtitleStyle']),
      defaultRate: number('defaultRate', 1.0, minRate, maxRate),
      rememberPlaybackRate: json['rememberPlaybackRate'] == true,
      autoFullScreenOnPlay: json['autoFullScreenOnPlay'] == true,
      backgroundPlayback: json['backgroundPlayback'] == true,
      autoPipMode: AutoPipMode.parse(json['autoPipMode']),
      audioChannels: pick('audioChannels', audioChannelOptions, 'auto'),
      audioDelayMs: integer('audioDelayMs', 0, minAudioDelayMs, maxAudioDelayMs),
      toneMapping: pick('toneMapping', toneMappingOptions, 'auto'),
      colorHdr: ColorHdrSettings.fromJson(json['colorHdr']),
      scale: pick('scale', scaleOptions, 'fit'),
      brightness: integer('brightness', 0, minPicture, maxPicture),
      contrast: integer('contrast', 0, minPicture, maxPicture),
      saturation: integer('saturation', 0, minPicture, maxPicture),
      gamma: integer('gamma', 0, minPicture, maxPicture),
      cacheSecs: integer('cacheSecs', 30, minCacheSecs, maxCacheSecs),
      // 缺字段（旧配置文件）按默认 true 处理；只有显式 false 才关闭。
      hideWindowTitleBar: json['hideWindowTitleBar'] != false,
      independentPlaybackWindow: json['independentPlaybackWindow'] == true,
      multiplePlaybackWindows: json['multiplePlaybackWindows'] == true,
      danmakuEnabled: json['danmakuEnabled'] != false,
      danmaku: DanmakuSettings.fromJson(json['danmaku']),
      hlsAdMode: HlsAdMode.values.asNameMap()[json['hlsAdMode']] ?? HlsAdMode.autoSkip,
      showHlsAdTimeline: json['showHlsAdTimeline'] != false,
      showMiniProgress: json['showMiniProgress'] != false,
      showPlaybackTitleLogo: json['showPlaybackTitleLogo'] != false,
      showResolution: json['showResolution'] == true,
      cornerOsd: CornerOsdSettings.fromJson(json['cornerOsd']),
      autoLineSwitch: json['autoLineSwitch'] != false,
      autoCrossSiteSwitch: json['autoCrossSiteSwitch'] == true,
      autoSearchOnResourceFailure: json['autoSearchOnResourceFailure'] != false,
      autoPlayNextEpisode: json['autoPlayNextEpisode'] != false,
      preloadNextEpisode: json['preloadNextEpisode'] != false,
      nextEpisodePreloadProgressPercent: preloadInteger(
        'nextEpisodePreloadProgressPercent',
        defaultNextEpisodePreloadProgressPercent,
        minNextEpisodePreloadProgressPercent,
        maxNextEpisodePreloadProgressPercent,
      ),
      nextEpisodePreloadBufferMiB: preloadInteger(
        'nextEpisodePreloadBufferMiB',
        defaultNextEpisodePreloadBufferMiB,
        minNextEpisodePreloadBufferMiB,
        maxNextEpisodePreloadBufferMiB,
      ),
      holdRate: _pickHoldRate(json['holdRate']),
      shortcuts: PlayerShortcutBindings.fromJson(json['shortcuts']),
      externalPlayer: ExternalPlayerSettings.fromJson(json['externalPlayer']),
      autoHideCursor: json['autoHideCursor'] != false,
      browserHeaders: json['browserHeaders'] != false,
      anime4k: Anime4K.parse(json['anime4k']),
      videoEnhancement: VideoEnhancementSettings.fromJson(json['videoEnhancement']),
      autoDetectLiveDirectMode: json['autoDetectLiveDirectMode'] != false,
    );
  }

  static int _pickMaxVolume(Object? raw) {
    final parsed = raw is num ? raw.round() : int.tryParse(raw?.toString() ?? '');
    return parsed != null && maxVolumeOptions.contains(parsed) ? parsed : 100;
  }

  static double _pickHoldRate(Object? raw) {
    final parsed = raw is num ? raw.toDouble() : double.tryParse(raw?.toString() ?? '');
    return parsed != null && holdRateOptions.contains(parsed) ? parsed : defaultHoldRate;
  }
  Map<String, dynamic> toJson() => {
        'hwdec': hwdec,
        'defaultVolume': defaultVolume,
        'maxVolume': maxVolume,
        'audioEnhanceMode': audioEnhanceMode.name,
        'subtitleStyle': subtitleStyle.toJson(),
        'defaultRate': defaultRate,
        'rememberPlaybackRate': rememberPlaybackRate,
        'autoFullScreenOnPlay': autoFullScreenOnPlay,
        'backgroundPlayback': backgroundPlayback,
        'autoPipMode': autoPipMode.name,
        'audioChannels': audioChannels,
        'audioDelayMs': audioDelayMs,
        'toneMapping': toneMapping,
        'colorHdr': colorHdr.toJson(),
        'scale': scale,
        'brightness': brightness,
        'contrast': contrast,
        'saturation': saturation,
        'gamma': gamma,
        'cacheSecs': cacheSecs,
        'hideWindowTitleBar': hideWindowTitleBar,
        'independentPlaybackWindow': independentPlaybackWindow,
        'multiplePlaybackWindows': multiplePlaybackWindows,
        'danmakuEnabled': danmakuEnabled,
        'danmaku': danmaku.toJson(),
        'hlsAdMode': hlsAdMode.name,
        'showHlsAdTimeline': showHlsAdTimeline,
        'showMiniProgress': showMiniProgress,
        'showPlaybackTitleLogo': showPlaybackTitleLogo,
        'showResolution': showResolution,
        'cornerOsd': cornerOsd.toJson(),
        'autoLineSwitch': autoLineSwitch,
        'autoCrossSiteSwitch': autoCrossSiteSwitch,
        'autoSearchOnResourceFailure': autoSearchOnResourceFailure,
        'autoPlayNextEpisode': autoPlayNextEpisode,
        'preloadNextEpisode': preloadNextEpisode,
        'nextEpisodePreloadProgressPercent': nextEpisodePreloadProgressPercent,
        'nextEpisodePreloadBufferMiB': nextEpisodePreloadBufferMiB,
        'holdRate': holdRate,
        'shortcuts': shortcuts.toJson(),
        'externalPlayer': externalPlayer.toJson(),
        'autoHideCursor': autoHideCursor,
        'browserHeaders': browserHeaders,
        'anime4k': anime4k.name,
        'videoEnhancement': videoEnhancement.toJson(),
        'autoDetectLiveDirectMode': autoDetectLiveDirectMode,
      };

  /// 画面缩放对应的 mpv 属性取值：比例模式强制对应比例，其余复位默认态。
  ///
  /// 复位值 `-1` 与 mpv 出厂默认回读一致（实测 mpv v0.36：默认 `-1.000000`；
  /// `no` 字符串映射为 `0.000000`，非默认态，故不采用），保证未启用比例时与现状零差异。
  String get mpvAspectOverride => switch (scale) {
        '16:9' => '16:9',
        '4:3' => '4:3',
        _ => '-1',
      };

  /// Windows 的 HEVC 直通硬解可能显示表面底部的填充行。
  String get mpvHwdec =>
      Platform.isWindows && hwdec == 'auto-safe' ? 'auto-copy' : hwdec;

  /// 可在播放中即时生效的 mpv 属性（音量 / 倍速仅作为启动默认值，不在此列）
  Map<String, String> toMpvProperties({double? detectedDisplayFps}) => {
        'hwdec': mpvHwdec,
        if (maxVolume != 100) 'volume-max': '$maxVolume',
        'audio-channels': audioChannels,
        'audio-delay': (audioDelayMs / 1000).toStringAsFixed(3),
        if (audioEnhanceMode != AudioEnhanceMode.off)
          'af': audioEnhanceMode.mpvAudioFilter,
        if (subtitleStyle != SubtitleStyleSettings.defaults)
          ...subtitleStyle.toMpvProperties(),
        'tone-mapping': toneMapping,
        if (colorHdr != ColorHdrSettings.defaults) ...colorHdr.toMpvProperties(),
        'video-aspect-override': mpvAspectOverride,
        'brightness': '$brightness',
        'contrast': '$contrast',
        'saturation': '$saturation',
        'gamma': '$gamma',
        'cache-secs': '$cacheSecs',
        if (Platform.isWindows || Platform.isMacOS)
          'glsl-shaders': videoEnhancement.resolvedShaderList(anime4k: anime4k),
        if (videoEnhancement != VideoEnhancementSettings.defaults)
          ...videoEnhancement.toMpvProperties(
            detectedDisplayFps: detectedDisplayFps,
          ),
      };

  /// 经 JSON 往返的规范化副本（用于对 UI 输入做同样的校验）
  PlayerSettings normalized() => PlayerSettings.fromJson(toJson());

  PlayerSettings copyWith({
    String? hwdec,
    double? defaultVolume,
    int? maxVolume,
    AudioEnhanceMode? audioEnhanceMode,
    SubtitleStyleSettings? subtitleStyle,
    double? defaultRate,
    bool? rememberPlaybackRate,
    bool? autoFullScreenOnPlay,
    bool? backgroundPlayback,
    AutoPipMode? autoPipMode,
    String? audioChannels,
    int? audioDelayMs,
    String? toneMapping,
    ColorHdrSettings? colorHdr,
    String? scale,
    int? brightness,
    int? contrast,
    int? saturation,
    int? gamma,
    int? cacheSecs,
    bool? hideWindowTitleBar,
    bool? independentPlaybackWindow,
    bool? multiplePlaybackWindows,
    bool? danmakuEnabled,
    DanmakuSettings? danmaku,
    HlsAdMode? hlsAdMode,
    bool? showHlsAdTimeline,
    bool? showMiniProgress,
    bool? showPlaybackTitleLogo,
    bool? showResolution,
    CornerOsdSettings? cornerOsd,
    bool? autoLineSwitch,
    bool? autoCrossSiteSwitch,
    bool? autoSearchOnResourceFailure,
    bool? autoPlayNextEpisode,
    bool? preloadNextEpisode,
    int? nextEpisodePreloadProgressPercent,
    int? nextEpisodePreloadBufferMiB,
    double? holdRate,
    PlayerShortcutBindings? shortcuts,
    ExternalPlayerSettings? externalPlayer,
    bool? autoHideCursor,
    bool? browserHeaders,
    Anime4K? anime4k,
    VideoEnhancementSettings? videoEnhancement,
    bool? autoDetectLiveDirectMode,
  }) {
    return PlayerSettings(
      hwdec: hwdec ?? this.hwdec,
      defaultVolume: defaultVolume ?? this.defaultVolume,
      maxVolume: maxVolume ?? this.maxVolume,
      audioEnhanceMode: audioEnhanceMode ?? this.audioEnhanceMode,
      subtitleStyle: subtitleStyle ?? this.subtitleStyle,
      defaultRate: defaultRate ?? this.defaultRate,
      rememberPlaybackRate: rememberPlaybackRate ?? this.rememberPlaybackRate,
      autoFullScreenOnPlay: autoFullScreenOnPlay ?? this.autoFullScreenOnPlay,
      backgroundPlayback: backgroundPlayback ?? this.backgroundPlayback,
      autoPipMode: autoPipMode ?? this.autoPipMode,
      audioChannels: audioChannels ?? this.audioChannels,
      audioDelayMs: audioDelayMs ?? this.audioDelayMs,
      toneMapping: toneMapping ?? this.toneMapping,
      colorHdr: colorHdr ?? this.colorHdr,
      scale: scale ?? this.scale,
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      saturation: saturation ?? this.saturation,
      gamma: gamma ?? this.gamma,
      cacheSecs: cacheSecs ?? this.cacheSecs,
      hideWindowTitleBar: hideWindowTitleBar ?? this.hideWindowTitleBar,
      independentPlaybackWindow: independentPlaybackWindow ?? this.independentPlaybackWindow,
      multiplePlaybackWindows: multiplePlaybackWindows ?? this.multiplePlaybackWindows,
      danmakuEnabled: danmakuEnabled ?? this.danmakuEnabled,
      danmaku: danmaku ?? this.danmaku,
      hlsAdMode: hlsAdMode ?? this.hlsAdMode,
      showHlsAdTimeline: showHlsAdTimeline ?? this.showHlsAdTimeline,
      showMiniProgress: showMiniProgress ?? this.showMiniProgress,
      showPlaybackTitleLogo: showPlaybackTitleLogo ?? this.showPlaybackTitleLogo,
      showResolution: showResolution ?? this.showResolution,
      cornerOsd: cornerOsd ?? this.cornerOsd,
      autoLineSwitch: autoLineSwitch ?? this.autoLineSwitch,
      autoCrossSiteSwitch: autoCrossSiteSwitch ?? this.autoCrossSiteSwitch,
      autoSearchOnResourceFailure:
          autoSearchOnResourceFailure ?? this.autoSearchOnResourceFailure,
      autoPlayNextEpisode: autoPlayNextEpisode ?? this.autoPlayNextEpisode,
      preloadNextEpisode: preloadNextEpisode ?? this.preloadNextEpisode,
      nextEpisodePreloadProgressPercent:
          nextEpisodePreloadProgressPercent ?? this.nextEpisodePreloadProgressPercent,
      nextEpisodePreloadBufferMiB:
          nextEpisodePreloadBufferMiB ?? this.nextEpisodePreloadBufferMiB,
      holdRate: holdRate ?? this.holdRate,
      shortcuts: shortcuts ?? this.shortcuts,
      externalPlayer: externalPlayer ?? this.externalPlayer,
      autoHideCursor: autoHideCursor ?? this.autoHideCursor,
      browserHeaders: browserHeaders ?? this.browserHeaders,
      anime4k: anime4k ?? this.anime4k,
      videoEnhancement: videoEnhancement ?? this.videoEnhancement,
      autoDetectLiveDirectMode:
          autoDetectLiveDirectMode ?? this.autoDetectLiveDirectMode,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PlayerSettings &&
      other.hwdec == hwdec &&
      other.defaultVolume == defaultVolume &&
      other.maxVolume == maxVolume &&
      other.audioEnhanceMode == audioEnhanceMode &&
      other.subtitleStyle == subtitleStyle &&
      other.defaultRate == defaultRate &&
      other.rememberPlaybackRate == rememberPlaybackRate &&
      other.autoFullScreenOnPlay == autoFullScreenOnPlay &&
      other.backgroundPlayback == backgroundPlayback &&
      other.autoPipMode == autoPipMode &&
      other.audioChannels == audioChannels &&
      other.audioDelayMs == audioDelayMs &&
      other.toneMapping == toneMapping &&
      other.colorHdr == colorHdr &&
      other.scale == scale &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.saturation == saturation &&
      other.gamma == gamma &&
      other.cacheSecs == cacheSecs &&
      other.hideWindowTitleBar == hideWindowTitleBar &&
      other.independentPlaybackWindow == independentPlaybackWindow &&
      other.multiplePlaybackWindows == multiplePlaybackWindows &&
      other.danmakuEnabled == danmakuEnabled &&
      other.danmaku == danmaku &&
      other.hlsAdMode == hlsAdMode &&
      other.showHlsAdTimeline == showHlsAdTimeline &&
      other.showMiniProgress == showMiniProgress &&
      other.showPlaybackTitleLogo == showPlaybackTitleLogo &&
      other.showResolution == showResolution &&
      other.cornerOsd == cornerOsd &&
      other.autoLineSwitch == autoLineSwitch &&
      other.autoCrossSiteSwitch == autoCrossSiteSwitch &&
      other.autoSearchOnResourceFailure == autoSearchOnResourceFailure &&
      other.autoPlayNextEpisode == autoPlayNextEpisode &&
      other.preloadNextEpisode == preloadNextEpisode &&
      other.nextEpisodePreloadProgressPercent == nextEpisodePreloadProgressPercent &&
      other.nextEpisodePreloadBufferMiB == nextEpisodePreloadBufferMiB &&
      other.holdRate == holdRate &&
      other.shortcuts == shortcuts &&
      other.externalPlayer == externalPlayer &&
      other.autoHideCursor == autoHideCursor &&
      other.browserHeaders == browserHeaders &&
      other.anime4k == anime4k &&
      other.videoEnhancement == videoEnhancement &&
      other.autoDetectLiveDirectMode == autoDetectLiveDirectMode;

  @override
  int get hashCode => Object.hashAll([hwdec, defaultVolume, maxVolume,
      audioEnhanceMode, subtitleStyle, defaultRate, rememberPlaybackRate,
      autoFullScreenOnPlay, backgroundPlayback, autoPipMode, audioChannels, audioDelayMs,
      toneMapping, colorHdr, scale, brightness, contrast, saturation, gamma, cacheSecs, hideWindowTitleBar,
      danmakuEnabled, danmaku, showMiniProgress, showPlaybackTitleLogo,
      hlsAdMode, showHlsAdTimeline, showResolution, cornerOsd, autoLineSwitch, autoCrossSiteSwitch,
      autoSearchOnResourceFailure,
      autoPlayNextEpisode, preloadNextEpisode,
      nextEpisodePreloadProgressPercent, nextEpisodePreloadBufferMiB, holdRate, shortcuts,
      externalPlayer, autoHideCursor, browserHeaders, autoDetectLiveDirectMode,
      anime4k, videoEnhancement,
      independentPlaybackWindow, multiplePlaybackWindows]);
}
