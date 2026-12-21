import 'player_settings.dart' show PlayerOption;

/// 当前视频流动态范围类型（由 mpv `video-params/*` 实时探测）。
enum VideoDynamicRange {
  sdr('SDR'),
  hlg('HLG'),
  hdr10('HDR10'),
  dolbyVision('Dolby Vision');

  const VideoDynamicRange(this.label);
  final String label;

  bool get isHdr => this != VideoDynamicRange.sdr;
}

/// 当前播放视频流的色彩与动态范围元数据快照。
class VideoColorInfo {
  const VideoColorInfo({
    required this.dynamicRange,
    this.primaries = '',
    this.gamma = '',
    this.colormatrix = '',
    this.sigPeak,
    this.pixelFormat = '',
    this.isDolbyVisionProfile5 = false,
  });

  final VideoDynamicRange dynamicRange;
  final String primaries;
  final String gamma;
  final String colormatrix;
  final double? sigPeak;
  final String pixelFormat;
  final bool isDolbyVisionProfile5;

  bool get isHdr => dynamicRange.isHdr;

  /// 简洁的徽章副文案，例如 `BT.2020 · PQ · 1000 nits`。
  String get summary {
    final parts = <String>[];
    if (primaries.isNotEmpty) parts.add(primaries.toUpperCase());
    if (gamma.isNotEmpty) parts.add(gamma.toUpperCase());
    if (sigPeak != null && sigPeak! > 1.0) {
      // mpv sig-peak 是相对参考白（203 nits）的倍率。
      final nits = (sigPeak! * 203).round();
      if (nits >= 250) parts.add('$nits nits');
    }
    return parts.join(' · ');
  }

  /// 从 mpv `video-params/*` 属性解析动态范围类型。
  static VideoColorInfo? fromMpvParams({
    String? primaries,
    String? gamma,
    String? colormatrix,
    String? sigPeak,
    String? pixelFormat,
    String? codecName,
  }) {
    final prim = (primaries ?? '').trim().toLowerCase();
    final trc = (gamma ?? '').trim().toLowerCase();
    final matrix = (colormatrix ?? '').trim().toLowerCase();
    final pixfmt = (pixelFormat ?? '').trim().toLowerCase();
    final codec = (codecName ?? '').trim().toLowerCase();
    final peak = double.tryParse((sigPeak ?? '').trim());

    if (prim.isEmpty && trc.isEmpty && matrix.isEmpty && pixfmt.isEmpty) {
      return null;
    }

    final isDvMatrix = matrix.contains('dolbyvision') ||
        matrix.contains('ipt') ||
        prim.contains('dolby') ||
        codec.contains('dvhe') ||
        codec.contains('dvh1');
    final isPq = trc == 'pq' || trc == 'smpte2084' || trc == 'st2084';
    final isHlg = trc == 'hlg' || trc == 'arib-std-b67';

    final VideoDynamicRange range;
    if (isDvMatrix) {
      range = VideoDynamicRange.dolbyVision;
    } else if (isPq) {
      range = VideoDynamicRange.hdr10;
    } else if (isHlg) {
      range = VideoDynamicRange.hlg;
    } else {
      range = VideoDynamicRange.sdr;
    }

    final isProfile5 = range == VideoDynamicRange.dolbyVision &&
        (matrix.contains('dolbyvision') || matrix.contains('ipt'));

    return VideoColorInfo(
      dynamicRange: range,
      primaries: prim,
      gamma: trc,
      colormatrix: matrix,
      sigPeak: (peak != null && peak.isFinite && peak > 0) ? peak : null,
      pixelFormat: pixfmt,
      isDolbyVisionProfile5: isProfile5,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is VideoColorInfo &&
      other.dynamicRange == dynamicRange &&
      other.primaries == primaries &&
      other.gamma == gamma &&
      other.colormatrix == colormatrix &&
      other.sigPeak == sigPeak &&
      other.pixelFormat == pixelFormat &&
      other.isDolbyVisionProfile5 == isDolbyVisionProfile5;

  @override
  int get hashCode => Object.hash(
        dynamicRange,
        primaries,
        gamma,
        colormatrix,
        sigPeak,
        pixelFormat,
        isDolbyVisionProfile5,
      );
}

/// 色彩管理与 HDR / 杜比视界设置（Phase 1：vo=libmpv 色调映射、色域、ICC、去色带与外部 mpv 移交）。
class ColorHdrSettings {
  const ColorHdrSettings({
    this.hdrComputePeak = true,
    this.targetPeak = 0,
    this.toneMappingMaxBoost = 1.0,
    this.gamutMappingMode = 'auto',
    this.iccProfileAuto = false,
    this.iccProfilePath = '',
    this.targetPrim = 'auto',
    this.targetTrc = 'auto',
    this.videoOutputLevels = 'auto',
    this.deband = false,
    this.ditherDepth = 'auto',
    this.externalMpvHdrPassthrough = true,
  });

  static const ColorHdrSettings defaults = ColorHdrSettings();

  /// mpv `hdr-compute-peak`：逐帧动态峰值亮度计算。
  final bool hdrComputePeak;

  /// mpv `target-peak`：0 = `auto`，否则 100..1000 nits。
  final int targetPeak;

  /// mpv `tone-mapping-max-boost`：1.0..4.0。
  final double toneMappingMaxBoost;

  /// mpv `gamut-mapping-mode`。
  final String gamutMappingMode;

  /// mpv `icc-profile-auto`：自动使用系统显示器 ICC 配置文件。
  final bool iccProfileAuto;

  /// mpv `icc-profile`：手动选择的 `.icc` / `.icm` 路径（关闭自动 ICC 时生效）。
  final String iccProfilePath;

  /// mpv `target-prim`：目标显示器色域。
  final String targetPrim;

  /// mpv `target-trc`：目标传递曲线（Gamma/TRC）。
  final String targetTrc;

  /// mpv `video-output-levels`：输出灰阶范围。
  final String videoOutputLevels;

  /// mpv `deband`：去色带平滑滤镜（适合低码率/8-bit 暗部断层）。
  final bool deband;

  /// mpv `dither-depth`：抖动位深。
  final String ditherDepth;

  /// 使用外部 mpv 播放 HDR / 杜比视界片源时，自动附加
  /// `--vo=gpu-next --target-colorspace-hint=yes` 以启用真 10-bit HDR 与 DV 渲染。
  final bool externalMpvHdrPassthrough;

  static const int minTargetPeak = 0;
  static const int maxTargetPeak = 1000;
  static const double minToneMappingMaxBoost = 1.0;
  static const double maxToneMappingMaxBoost = 4.0;

  static const List<PlayerOption> gamutMappingOptions = [
    PlayerOption('auto', '自动'),
    PlayerOption('perceptual', '感知压缩（推荐）'),
    PlayerOption('relative', '相对比色'),
    PlayerOption('saturation', '饱和度优先'),
    PlayerOption('absolute', '绝对比色'),
    PlayerOption('desaturate', '去饱和防溢色'),
    PlayerOption('clip', '硬裁切'),
  ];

  static const List<PlayerOption> targetPrimOptions = [
    PlayerOption('auto', '自动（跟随系统）'),
    PlayerOption('bt.709', 'Rec.709 / sRGB'),
    PlayerOption('dci-p3', 'DCI-P3'),
    PlayerOption('display-p3', 'Display P3'),
    PlayerOption('bt.2020', 'Rec.2020（广色域）'),
  ];

  static const List<PlayerOption> targetTrcOptions = [
    PlayerOption('auto', '自动'),
    PlayerOption('bt.1886', 'BT.1886（影院标准）'),
    PlayerOption('srgb', 'sRGB'),
    PlayerOption('gamma2.2', 'Gamma 2.2'),
    PlayerOption('gamma2.4', 'Gamma 2.4'),
    PlayerOption('pq', 'PQ (ST.2084)'),
    PlayerOption('hlg', 'HLG'),
  ];

  static const List<PlayerOption> videoOutputLevelsOptions = [
    PlayerOption('auto', '自动'),
    PlayerOption('full', 'Full (0–255 电脑显示器)'),
    PlayerOption('limited', 'Limited (16–235 电视)'),
  ];

  static const List<PlayerOption> ditherDepthOptions = [
    PlayerOption('auto', '自动'),
    PlayerOption('8', '8-bit（标准显示器）'),
    PlayerOption('10', '10-bit（广色深面板）'),
    PlayerOption('no', '关闭抖动'),
  ];

  static bool _allowed(List<PlayerOption> options, String value) =>
      options.any((o) => o.value == value);

  factory ColorHdrSettings.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    String pick(String key, List<PlayerOption> options, String fallback) {
      final v = raw[key]?.toString().trim().toLowerCase();
      return v != null && _allowed(options, v) ? v : fallback;
    }

    double number(String key, double fallback, double min, double max) {
      final v = raw[key];
      final d = v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
      if (d == null || !d.isFinite) return fallback;
      return d.clamp(min, max).toDouble();
    }

    final rawPeak = number('targetPeak', 0, 0, maxTargetPeak.toDouble()).round();
    final peak = rawPeak <= 0 ? 0 : rawPeak.clamp(100, maxTargetPeak);

    return ColorHdrSettings(
      hdrComputePeak: raw['hdrComputePeak'] != false,
      targetPeak: peak,
      toneMappingMaxBoost: double.parse(
        number(
          'toneMappingMaxBoost',
          1.0,
          minToneMappingMaxBoost,
          maxToneMappingMaxBoost,
        ).toStringAsFixed(1),
      ),
      gamutMappingMode: pick('gamutMappingMode', gamutMappingOptions, 'auto'),
      iccProfileAuto: raw['iccProfileAuto'] == true,
      iccProfilePath:
          raw['iccProfilePath'] is String ? (raw['iccProfilePath'] as String).trim() : '',
      targetPrim: pick('targetPrim', targetPrimOptions, 'auto'),
      targetTrc: pick('targetTrc', targetTrcOptions, 'auto'),
      videoOutputLevels: pick('videoOutputLevels', videoOutputLevelsOptions, 'auto'),
      deband: raw['deband'] == true,
      ditherDepth: pick('ditherDepth', ditherDepthOptions, 'auto'),
      externalMpvHdrPassthrough: raw['externalMpvHdrPassthrough'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'hdrComputePeak': hdrComputePeak,
        'targetPeak': targetPeak,
        'toneMappingMaxBoost': toneMappingMaxBoost,
        'gamutMappingMode': gamutMappingMode,
        'iccProfileAuto': iccProfileAuto,
        'iccProfilePath': iccProfilePath,
        'targetPrim': targetPrim,
        'targetTrc': targetTrc,
        'videoOutputLevels': videoOutputLevels,
        'deband': deband,
        'ditherDepth': ditherDepth,
        'externalMpvHdrPassthrough': externalMpvHdrPassthrough,
      };

  /// 转为 mpv 属性映射。
  ///
  /// 保持全部为默认项时返回空映射，避免对未修改色彩设置的用户产生多余的 mpv 属性写入；
  /// 一旦任一色彩/HDR 项非默认，按当前配置输出对应属性。
  Map<String, String> toMpvProperties() => {
        'hdr-compute-peak': hdrComputePeak ? 'yes' : 'no',
        'target-peak': targetPeak <= 0 ? 'auto' : '$targetPeak',
        'tone-mapping-max-boost': toneMappingMaxBoost.toStringAsFixed(1),
        'gamut-mapping-mode': gamutMappingMode,
        'icc-profile-auto': iccProfileAuto ? 'yes' : 'no',
        if (!iccProfileAuto) 'icc-profile': iccProfilePath,
        'target-prim': targetPrim,
        'target-trc': targetTrc,
        'video-output-levels': videoOutputLevels,
        'deband': deband ? 'yes' : 'no',
        'dither-depth': ditherDepth,
      };

  ColorHdrSettings copyWith({
    bool? hdrComputePeak,
    int? targetPeak,
    double? toneMappingMaxBoost,
    String? gamutMappingMode,
    bool? iccProfileAuto,
    String? iccProfilePath,
    String? targetPrim,
    String? targetTrc,
    String? videoOutputLevels,
    bool? deband,
    String? ditherDepth,
    bool? externalMpvHdrPassthrough,
  }) =>
      ColorHdrSettings(
        hdrComputePeak: hdrComputePeak ?? this.hdrComputePeak,
        targetPeak: targetPeak ?? this.targetPeak,
        toneMappingMaxBoost: toneMappingMaxBoost ?? this.toneMappingMaxBoost,
        gamutMappingMode: gamutMappingMode ?? this.gamutMappingMode,
        iccProfileAuto: iccProfileAuto ?? this.iccProfileAuto,
        iccProfilePath: iccProfilePath ?? this.iccProfilePath,
        targetPrim: targetPrim ?? this.targetPrim,
        targetTrc: targetTrc ?? this.targetTrc,
        videoOutputLevels: videoOutputLevels ?? this.videoOutputLevels,
        deband: deband ?? this.deband,
        ditherDepth: ditherDepth ?? this.ditherDepth,
        externalMpvHdrPassthrough:
            externalMpvHdrPassthrough ?? this.externalMpvHdrPassthrough,
      );

  @override
  bool operator ==(Object other) =>
      other is ColorHdrSettings &&
      other.hdrComputePeak == hdrComputePeak &&
      other.targetPeak == targetPeak &&
      other.toneMappingMaxBoost == toneMappingMaxBoost &&
      other.gamutMappingMode == gamutMappingMode &&
      other.iccProfileAuto == iccProfileAuto &&
      other.iccProfilePath == iccProfilePath &&
      other.targetPrim == targetPrim &&
      other.targetTrc == targetTrc &&
      other.videoOutputLevels == videoOutputLevels &&
      other.deband == deband &&
      other.ditherDepth == ditherDepth &&
      other.externalMpvHdrPassthrough == externalMpvHdrPassthrough;

  @override
  int get hashCode => Object.hash(
        hdrComputePeak,
        targetPeak,
        toneMappingMaxBoost,
        gamutMappingMode,
        iccProfileAuto,
        iccProfilePath,
        targetPrim,
        targetTrc,
        videoOutputLevels,
        deband,
        ditherDepth,
        externalMpvHdrPassthrough,
      );
}
