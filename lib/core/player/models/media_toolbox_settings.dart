import 'player_settings.dart' show PlayerOption;

/// 音频增强模式（通过 mpv `af` 音频滤镜链实时生效）。
enum AudioEnhanceMode {
  off('关闭'),
  night('夜间模式（平衡响度 · dynaudnorm）'),
  voice('人声增强（清晰对白）');

  const AudioEnhanceMode(this.label);
  final String label;

  static AudioEnhanceMode parse(Object? raw) => values.firstWhere(
        (m) => m.name == raw?.toString().trim(),
        orElse: () => off,
      );

  String get mpvAudioFilter => switch (this) {
        off => '',
        night => 'lavfi=[dynaudnorm=f=150:g=15:p=0.9:m=10]',
        voice =>
          'lavfi=[highpass=f=120,equalizer=f=2800:width_type=o:w=2:g=4,dynaudnorm=f=200:g=15]',
      };
}

/// 字幕同步与样式设置（嵌套保存于 `player_settings.json` 的 `subtitleStyle`）。
class SubtitleStyleSettings {
  const SubtitleStyleSettings({
    this.subDelayMs = 0,
    this.subPos = 100,
    this.subColor = '#FFFFFF',
    this.subBorderSize = 3.0,
    this.subBold = false,
  });

  static const SubtitleStyleSettings defaults = SubtitleStyleSettings();

  /// mpv `sub-delay`（毫秒，-10000 ~ +10000；正值延后字幕，负值提前字幕）。
  final int subDelayMs;

  /// mpv `sub-pos`（0 ~ 100，100 为画面底边，数值越小越靠上）。
  final int subPos;

  /// mpv `sub-color`（十六进制颜色）。
  final String subColor;

  /// mpv `sub-border-size`（0.0 ~ 6.0）。
  final double subBorderSize;

  /// mpv `sub-bold`。
  final bool subBold;

  static const int minDelayMs = -10000;
  static const int maxDelayMs = 10000;
  static const int minSubPos = 50;
  static const int maxSubPos = 100;
  static const double minBorderSize = 0.0;
  static const double maxBorderSize = 6.0;

  static const List<PlayerOption> colorOptions = [
    PlayerOption('#FFFFFF', '纯白（默认）'),
    PlayerOption('#FFE066', '暖黄（影院字幕）'),
    PlayerOption('#80E5FF', '冰蓝'),
    PlayerOption('#A8FF9E', '柔绿'),
  ];

  static bool _allowed(List<PlayerOption> options, String value) =>
      options.any((o) => o.value.toUpperCase() == value.toUpperCase());

  factory SubtitleStyleSettings.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    double number(String key, double fallback, double min, double max) {
      final v = raw[key];
      final d = v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
      if (d == null || !d.isFinite) return fallback;
      return d.clamp(min, max).toDouble();
    }

    final rawColor = raw['subColor']?.toString().trim().toUpperCase() ?? '';
    final color = _allowed(colorOptions, rawColor) ? rawColor : '#FFFFFF';

    // subDelayMs 为单次会话临时偏移，不跨片持久化，始终默认 0。
    return SubtitleStyleSettings(
      subDelayMs: 0,
      subPos: number(
        'subPos',
        100,
        minSubPos.toDouble(),
        maxSubPos.toDouble(),
      ).round(),
      subColor: color,
      subBorderSize: double.parse(
        number('subBorderSize', 3.0, minBorderSize, maxBorderSize)
            .toStringAsFixed(1),
      ),
      subBold: raw['subBold'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'subPos': subPos,
        'subColor': subColor,
        'subBorderSize': subBorderSize,
        'subBold': subBold,
      };

  Map<String, String> toMpvProperties() => {
        'sub-pos': '$subPos',
        'sub-color': subColor,
        'sub-border-size': subBorderSize.toStringAsFixed(1),
        'sub-bold': subBold ? 'yes' : 'no',
      };

  SubtitleStyleSettings copyWith({
    int? subDelayMs,
    int? subPos,
    String? subColor,
    double? subBorderSize,
    bool? subBold,
  }) =>
      SubtitleStyleSettings(
        subDelayMs: subDelayMs ?? this.subDelayMs,
        subPos: subPos ?? this.subPos,
        subColor: subColor ?? this.subColor,
        subBorderSize: subBorderSize ?? this.subBorderSize,
        subBold: subBold ?? this.subBold,
      );

  @override
  bool operator ==(Object other) =>
      other is SubtitleStyleSettings &&
      other.subDelayMs == subDelayMs &&
      other.subPos == subPos &&
      other.subColor == subColor &&
      other.subBorderSize == subBorderSize &&
      other.subBold == subBold;

  @override
  int get hashCode =>
      Object.hash(subDelayMs, subPos, subColor, subBorderSize, subBold);
}
