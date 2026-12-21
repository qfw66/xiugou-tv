import 'danmaku_blocklist.dart';
import 'danmaku_protocol.dart';
import 'danmaku_source.dart';

/// 弹幕外观与过滤设置（§43 二期）。持久化在 `player_settings.json` 的 `danmaku` 对象里。
///
/// 所有字段反序列化时做范围校验，非法 / 缺失回落默认值（与 [PlayerSettings] 同口径）。
class DanmakuSettings {
  const DanmakuSettings({
    this.source = DanmakuSource.automatic,
    this.customApiUrl = '',
    this.customApiProtocol = DanmakuProtocol.auto,
    this.fontFamilyPath = '',
    this.blockScroll = false,
    this.blockTop = false,
    this.blockBottom = false,
    this.blockColorful = false,
    this.blocklist = const DanmakuBlocklist.empty(),
    this.blockAdvanced = false,
    this.area = 0.75,
    this.maxLines = 0,
    this.pipArea = 1 / 3,
    this.hideInPip = false,
    this.opacity = 0.85,
    this.fontWeight = 600,
    this.strokeWidth = 1.0,
    this.fontSize = 22,
    this.fullscreenFontSize = 28,
    this.scrollDuration = 8.0,
    this.fixedDuration = 4.0,
    this.lineHeight = 1.4,
    this.density = 1,
    this.mergeDuplicates = false,
  });

  static const DanmakuSettings defaults = DanmakuSettings();

  /// 自动匹配与手动搜索共用的弹幕接口。
  final DanmakuSource source;

  /// 用户自己填的弹幕服务地址（可含令牌路径），留空 = 只用内置接口。
  ///
  /// 与内置地址不同，它不依赖构建配置，存在 `player_settings.json` 里，
  /// 填写后「弹幕接口」多一项「自定义接口」，实例化见 `danmaku_api.dart`。
  final String customApiUrl;

  /// 自定义接口的协议方言（`fongmi` / `dandanplay`）：只影响自定义接口，内置接口固定 `fongmi`。
  final DanmakuProtocol customApiProtocol;

  /// 用户自选的弹幕字体文件路径（`.ttf / .otf / .ttc`），留空 = 系统默认字体。
  ///
  /// 只影响弹幕文字，不动字幕；加载见 `danmaku_font.dart`。
  final String fontFamilyPath;

  // ---- 屏蔽（按类型）----
  final bool blockScroll;
  final bool blockTop;
  final bool blockBottom;
  final DanmakuBlocklist blocklist;

  /// 非白色弹幕
  final bool blockColorful;

  /// 高级弹幕（B 站 mode 7 定位 / 8 代码弹幕等，非滚动 / 顶 / 底的特殊类型）。
  /// 默认关闭（不屏蔽）；如遇错位可按需开启屏蔽。
  final bool blockAdvanced;

  // ---- 显示 ----
  /// 弹幕可占用的画面比例（自上而下）
  final double area;

  /// 固定显示行数：0 = 不限（按显示区域比例计算）；1–20 = 最多显示 N 行。
  final int maxLines;

  /// 画中画小窗里的显示区域（默认上 1/3，小窗本就挤）
  final double pipArea;

  /// 画中画小窗模式下自动隐藏弹幕（同时停止弹幕渲染定时器）
  final bool hideInPip;

  /// 不透明度 0.1–1.0
  final double opacity;

  /// 字体粗细 100–900（FontWeight 档位）
  final int fontWeight;

  /// 描边粗细（逻辑像素）0–4，0 = 不描边
  final double strokeWidth;

  /// 窗口模式字号
  final double fontSize;

  /// 全屏字号（全屏时画面大，字号单独设）
  final double fullscreenFontSize;

  /// 滚动弹幕横穿屏幕用时（秒，1x 播放）
  final double scrollDuration;

  /// 顶部 / 底部弹幕停留时长（秒）
  final double fixedDuration;

  /// 行高（字号的倍数）
  final double lineHeight;

  /// 弹幕密度：每 N 条显示 1 条（1 = 全部）。取值只能是 [densityOptions] 里的档位。
  final int density;

  /// 合并重复弹幕（issue #14）：短时间内内容相同的弹幕只显示一条并标注条数，见 `danmaku_merge.dart`。
  /// 默认关：服务端已按分钟合并完全相同的弹幕，这里额外合并写法略有不同的（全半角 / 叠字 / 末尾标点）。
  final bool mergeDuplicates;

  // ---- 取值范围（设置页滑块与校验共用）----
  static const double minArea = 0.1, maxArea = 1.0;
  static const int minMaxLines = 0, maxMaxLines = 20;
  static const double minOpacity = 0.1, maxOpacity = 1.0;
  static const int minFontWeight = 100, maxFontWeight = 900;
  static const double minStroke = 0, maxStroke = 4;
  static const double minFontSize = 12, maxFontSize = 48;
  static const double minScroll = 3, maxScroll = 20;
  static const double minFixed = 1, maxFixed = 10;
  static const double minLineHeight = 1.0, maxLineHeight = 2.5;
  /// 合并重复弹幕的时间窗（秒）：从一组的首条算起，这段时间内的重复并成一条（设置页说明文案共用）。
  static const double mergeWindow = 10;

  /// 显示区域档位（设置页下拉）
  static const List<(double, String)> areaOptions = [
    (0.25, '1/4 屏'),
    (1 / 3, '1/3 屏'),
    (0.5, '半屏'),
    (0.75, '3/4 屏'),
    (1.0, '全屏'),
  ];

  /// 字体粗细档位（设置页下拉）
  static const List<(int, String)> fontWeightOptions = [
    (300, '细'),
    (400, '常规'),
    (500, '中等'),
    (600, '半粗'),
    (700, '粗'),
    (900, '特粗'),
  ];

  /// 弹幕密度档位（issue #14）
  static const List<(int, String)> densityOptions = [
    (1, '全部'),
    (2, '1/2'),
    (4, '1/4'),
    (8, '1/8'),
    (10, '1/10'),
  ];

  factory DanmakuSettings.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    double number(String k, double fallback, double min, double max) {
      final v = raw[k];
      final d = v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
      if (d == null || !d.isFinite) return fallback;
      return d.clamp(min, max).toDouble();
    }

    bool flag(String k, bool fallback) {
      final v = raw[k];
      return v is bool ? v : fallback;
    }

    int density() {
      final v = raw['density'];
      if (v is! num) return 1;
      for (final o in densityOptions) {
        if (o.$1 == v) return o.$1;
      }
      return 1;
    }

    int parseMaxLines() {
      final v = raw['maxLines'];
      final parsed = v is num ? v.round() : int.tryParse('${v ?? ''}');
      if (parsed == null) return 0;
      return parsed.clamp(minMaxLines, maxMaxLines);
    }
    return DanmakuSettings(
      source: DanmakuSource.fromJson(raw['source']),
      customApiUrl: raw['customApiUrl'] is String
          ? (raw['customApiUrl'] as String).trim()
          : '',
      customApiProtocol: DanmakuProtocol.fromJson(raw['customApiProtocol']),
      fontFamilyPath:
          raw['fontFamilyPath'] is String ? (raw['fontFamilyPath'] as String).trim() : '',
      blockScroll: flag('blockScroll', false),
      blockTop: flag('blockTop', false),
      blockBottom: flag('blockBottom', false),
      blockColorful: flag('blockColorful', false),
      blocklist: DanmakuBlocklist.fromJson(raw['personalWords']),
      blockAdvanced: flag('blockAdvanced', false),
      area: number('area', 0.75, minArea, maxArea),
      maxLines: parseMaxLines(),
      pipArea: number('pipArea', 1 / 3, minArea, maxArea),
      hideInPip: flag('hideInPip', false),
      opacity: number('opacity', 0.85, minOpacity, maxOpacity),
      fontWeight: (number('fontWeight', 600, minFontWeight.toDouble(), maxFontWeight.toDouble()) / 100).round() * 100,
      strokeWidth: number('strokeWidth', 1.0, minStroke, maxStroke),
      fontSize: number('fontSize', 22, minFontSize, maxFontSize),
      fullscreenFontSize: number('fullscreenFontSize', 28, minFontSize, maxFontSize),
      scrollDuration: number('scrollDuration', 8, minScroll, maxScroll),
      fixedDuration: number('fixedDuration', 4, minFixed, maxFixed),
      lineHeight: number('lineHeight', 1.4, minLineHeight, maxLineHeight),
      density: density(),
      mergeDuplicates: flag('mergeDuplicates', false),
    );
  }

  Map<String, dynamic> toJson() => {
        'source': source.id,
        'customApiUrl': customApiUrl,
        'customApiProtocol': customApiProtocol.id,
        'fontFamilyPath': fontFamilyPath,
        'blockScroll': blockScroll,
        'blockTop': blockTop,
        'blockBottom': blockBottom,
        'blockColorful': blockColorful,
        'personalWords': blocklist.words,
        'blockAdvanced': blockAdvanced,
        'area': area,
        'maxLines': maxLines,
        'pipArea': pipArea,
        'hideInPip': hideInPip,
        'opacity': opacity,
        'fontWeight': fontWeight,
        'strokeWidth': strokeWidth,
        'fontSize': fontSize,
        'fullscreenFontSize': fullscreenFontSize,
        'scrollDuration': scrollDuration,
        'fixedDuration': fixedDuration,
        'lineHeight': lineHeight,
        'density': density,
        'mergeDuplicates': mergeDuplicates,
      };

  DanmakuSettings copyWith({
    DanmakuSource? source,
    String? customApiUrl,
    DanmakuProtocol? customApiProtocol,
    String? fontFamilyPath,
    bool? blockScroll,
    bool? blockTop,
    bool? blockBottom,
    bool? blockColorful,
    DanmakuBlocklist? blocklist,
    bool? blockAdvanced,
    double? area,
    int? maxLines,
    double? pipArea,
    bool? hideInPip,
    double? opacity,
    int? fontWeight,
    double? strokeWidth,
    double? fontSize,
    double? fullscreenFontSize,
    double? scrollDuration,
    double? fixedDuration,
    double? lineHeight,
    int? density,
    bool? mergeDuplicates,
  }) =>
      DanmakuSettings(
        source: source ?? this.source,
        customApiUrl: customApiUrl ?? this.customApiUrl,
        customApiProtocol: customApiProtocol ?? this.customApiProtocol,
        fontFamilyPath: fontFamilyPath ?? this.fontFamilyPath,
        blockScroll: blockScroll ?? this.blockScroll,
        blockTop: blockTop ?? this.blockTop,
        blockBottom: blockBottom ?? this.blockBottom,
        blockColorful: blockColorful ?? this.blockColorful,
        blocklist: blocklist ?? this.blocklist,
        blockAdvanced: blockAdvanced ?? this.blockAdvanced,
        area: area ?? this.area,
        maxLines: maxLines ?? this.maxLines,
        pipArea: pipArea ?? this.pipArea,
        hideInPip: hideInPip ?? this.hideInPip,
        opacity: opacity ?? this.opacity,
        fontWeight: fontWeight ?? this.fontWeight,
        strokeWidth: strokeWidth ?? this.strokeWidth,
        fontSize: fontSize ?? this.fontSize,
        fullscreenFontSize: fullscreenFontSize ?? this.fullscreenFontSize,
        scrollDuration: scrollDuration ?? this.scrollDuration,
        fixedDuration: fixedDuration ?? this.fixedDuration,
        lineHeight: lineHeight ?? this.lineHeight,
        density: density ?? this.density,
        mergeDuplicates: mergeDuplicates ?? this.mergeDuplicates,
      );

  @override
  bool operator ==(Object other) =>
      other is DanmakuSettings &&
      other.source == source &&
      other.customApiUrl == customApiUrl &&
      other.customApiProtocol == customApiProtocol &&
      other.fontFamilyPath == fontFamilyPath &&
      other.blockScroll == blockScroll &&
      other.blockTop == blockTop &&
      other.blockBottom == blockBottom &&
      other.blockColorful == blockColorful &&
      other.blocklist == blocklist &&
      other.blockAdvanced == blockAdvanced &&
      other.area == area &&
      other.maxLines == maxLines &&
      other.pipArea == pipArea &&
      other.hideInPip == hideInPip &&
      other.opacity == opacity &&
      other.fontWeight == fontWeight &&
      other.strokeWidth == strokeWidth &&
      other.fontSize == fontSize &&
      other.fullscreenFontSize == fullscreenFontSize &&
      other.scrollDuration == scrollDuration &&
      other.fixedDuration == fixedDuration &&
      other.lineHeight == lineHeight &&
      other.density == density &&
      other.mergeDuplicates == mergeDuplicates;

  @override
  int get hashCode => Object.hashAll([
        source,
        customApiUrl,
        customApiProtocol,
        fontFamilyPath,
        blockScroll,
        blockTop,
        blockBottom,
        blockColorful,
        blocklist,
        blockAdvanced,
        area,
        maxLines,
        pipArea,
        hideInPip,
        opacity,
        fontWeight,
        strokeWidth,
        fontSize,
        fullscreenFontSize,
        scrollDuration,
        fixedDuration,
        lineHeight,
        density,
        mergeDuplicates,
      ]);
}
