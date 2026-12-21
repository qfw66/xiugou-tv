import 'dart:io';

import 'package:path/path.dart' as p;

import 'anime4k.dart';
import 'player_settings.dart' show PlayerOption;

/// 实拍 / 通用视频超分与锐化预设（基于兼容 ANGLE GLES 2.0 与 macOS OpenGL 的 Fragment GLSL）。
enum SuperResolutionPreset {
  off('关闭'),
  casSharpen('实拍锐化（AMD CAS）'),
  filmHd('实拍超分 · 均衡（EASU 2× + CAS）'),
  filmHq('实拍超分 · 影院（EASU 2× + 色度重建 + CAS）'),
  chromaOnly('仅色度边缘重建（4:2:0 增强）'),
  custom('自定义 GLSL 着色器');

  const SuperResolutionPreset(this.label);
  final String label;

  static SuperResolutionPreset parse(Object? raw) => values.firstWhere(
        (preset) => preset.name == raw?.toString().trim(),
        orElse: () => off,
      );

  /// 需要拉大渲染目标分辨率（`controller.setSize`）才能触发 2× 超分通道。
  bool get requiresUpscaledOutput =>
      this == filmHd || this == filmHq || this == custom;

  List<String> get assetFiles => switch (this) {
        off || custom => const [],
        casSharpen => const ['CAS_Scaled.glsl'],
        filmHd => const ['FSR_EASU_Light.glsl', 'CAS_Scaled.glsl'],
        filmHq => const [
            'FSR_EASU_Light.glsl',
            'Bilateral_Chroma.glsl',
            'CAS_Scaled.glsl',
          ],
        chromaOnly => const ['Bilateral_Chroma.glsl'],
      };
}

/// 视频超分、mpv 缩放器与实验性轻量帧插值（`interpolation` + `tscale`）设置。
class VideoEnhancementSettings {
  const VideoEnhancementSettings({
    this.superResolution = SuperResolutionPreset.off,
    this.customShaderPaths = const [],
    this.lumaScaler = 'auto',
    this.chromaScaler = 'auto',
    this.downscaler = 'auto',
    this.sigmoidUpscaling = false,
    this.correctDownscaling = false,
    this.interpolation = false,
    this.tscale = 'oversample',
    this.displayFpsOverride = 0,
  });

  static const VideoEnhancementSettings defaults = VideoEnhancementSettings();

  /// 实拍超分 / 锐化预设（与 Anime4K 独立，可单独或组合生效）。
  final SuperResolutionPreset superResolution;

  /// 用户手动导入的本地 `.glsl` / `.hook` 着色器路径列表（`superResolution == custom` 时生效）。
  final List<String> customShaderPaths;

  /// mpv `scale`：亮度上采样缩放器。
  final String lumaScaler;

  /// mpv `cscale`：色度上采样缩放器。
  final String chromaScaler;

  /// mpv `dscale`：下采样缩放器。
  final String downscaler;

  /// mpv `sigmoid-upscaling`：降低锐利边缘振铃伪影。
  final bool sigmoidUpscaling;

  /// mpv `correct-downscaling`：抗锯齿精确下采样。
  final bool correctDownscaling;

  /// 实验性轻量帧插值：开启 mpv `video-sync=display-resample` + `interpolation=yes` + `tscale`。
  /// 适合消除 24fps 电影在 60/120Hz 屏幕上的 3:2 抖动（非光流/AI 补帧）。
  final bool interpolation;

  /// mpv `tscale`：时间轴帧插值滤波器。
  final String tscale;

  /// mpv `display-fps-override`：0 = 自动探测显示器刷新率，其余为手动 Hz 档位。
  final int displayFpsOverride;

  static const List<String> customShaderExtensions = ['glsl', 'hook'];

  static const List<PlayerOption> lumaScalerOptions = [
    PlayerOption('auto', '默认（跟随 mpv）'),
    PlayerOption('bilinear', 'Bilinear（极速省电）'),
    PlayerOption('spline36', 'Spline36（锐利均衡）'),
    PlayerOption('ewa_lanczos', 'EWA Lanczos（高画质）'),
    PlayerOption('ewa_lanczossharp', 'EWA Lanczos Sharp（影院锐利）'),
    PlayerOption('mitchell', 'Mitchell（柔和自然）'),
    PlayerOption('catmull_rom', 'Catmull-Rom'),
  ];

  static const List<PlayerOption> chromaScalerOptions = [
    PlayerOption('auto', '默认（跟随 mpv）'),
    PlayerOption('bilinear', 'Bilinear（极速）'),
    PlayerOption('spline36', 'Spline36（推荐）'),
    PlayerOption('ewa_lanczos', 'EWA Lanczos（高画质）'),
    PlayerOption('mitchell', 'Mitchell（柔和）'),
  ];

  static const List<PlayerOption> downscalerOptions = [
    PlayerOption('auto', '默认（跟随 mpv）'),
    PlayerOption('hermite', 'Hermite（自然柔和）'),
    PlayerOption('mitchell', 'Mitchell（推荐）'),
    PlayerOption('spline36', 'Spline36（清晰）'),
    PlayerOption('catmull_rom', 'Catmull-Rom'),
  ];

  static const List<PlayerOption> tscaleOptions = [
    PlayerOption('oversample', 'Oversample（推荐 · 最轻无拖影）'),
    PlayerOption('linear', 'Linear（平滑混合）'),
    PlayerOption('catmull_rom', 'Catmull-Rom（柔和过渡）'),
    PlayerOption('mitchell', 'Mitchell（平衡）'),
    PlayerOption('sphinx', 'Sphinx（锐利）'),
  ];

  static const List<PlayerOption> displayFpsOptions = [
    PlayerOption('0', '自动探测显示器刷新率'),
    PlayerOption('60', '60 Hz'),
    PlayerOption('75', '75 Hz'),
    PlayerOption('120', '120 Hz'),
    PlayerOption('144', '144 Hz'),
    PlayerOption('165', '165 Hz'),
    PlayerOption('240', '240 Hz'),
  ];

  static bool _allowed(List<PlayerOption> options, String value) =>
      options.any((o) => o.value == value);

  static String get shaderPathSeparator => Platform.isWindows ? ';' : ':';

  /// 解析当前平台打包后的 `flutter_assets` 根目录。
  static String flutterAssetsRoot({String? executablePath, bool? isMacOS}) {
    final exe = executablePath ?? Platform.resolvedExecutable;
    final mac = isMacOS ?? Platform.isMacOS;
    if (mac) {
      return p.normalize(
        p.join(
          p.dirname(exe),
          '..',
          'Frameworks',
          'App.framework',
          'Resources',
          'flutter_assets',
        ),
      );
    }
    return p.join(p.dirname(exe), 'data', 'flutter_assets');
  }

  /// 计算最终传给 mpv `glsl-shaders` 的完整路径串（兼容 Windows `;` 与 macOS `:`）。
  String resolvedShaderList({
    required Anime4K anime4k,
    String? assetsRoot,
    String? separator,
  }) {
    final root = assetsRoot ?? flutterAssetsRoot();
    final sep = separator ?? shaderPathSeparator;
    final paths = <String>[];
    if (anime4k != Anime4K.off) {
      for (final file in anime4k.files) {
        paths.add(p.join(root, 'assets', 'anime4k', file));
      }
    }
    if (superResolution == SuperResolutionPreset.custom) {
      for (final raw in customShaderPaths) {
        final trimmed = raw.trim();
        if (trimmed.isNotEmpty && !paths.contains(trimmed)) {
          paths.add(trimmed);
        }
      }
    } else if (superResolution != SuperResolutionPreset.off) {
      for (final file in superResolution.assetFiles) {
        final full = p.join(root, 'assets', 'shaders', file);
        if (!paths.contains(full)) paths.add(full);
      }
    }
    return paths.join(sep);
  }

  bool requiresUpscaledOutput(Anime4K anime4k) =>
      anime4k != Anime4K.off ||
      (superResolution == SuperResolutionPreset.custom
          ? customShaderPaths.isNotEmpty
          : superResolution.requiresUpscaledOutput);

  factory VideoEnhancementSettings.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    String pick(String key, List<PlayerOption> options, String fallback) {
      final v = raw[key]?.toString().trim().toLowerCase();
      return v != null && _allowed(options, v) ? v : fallback;
    }

    final rawShaders = raw['customShaderPaths'];
    final shaders = <String>[];
    if (rawShaders is List) {
      for (final item in rawShaders) {
        final text = item?.toString().trim() ?? '';
        if (text.isNotEmpty && !shaders.contains(text)) {
          shaders.add(text);
        }
      }
    }

    final rawFps = raw['displayFpsOverride'];
    final parsedFps = rawFps is num
        ? rawFps.round()
        : int.tryParse(rawFps?.toString() ?? '') ?? 0;
    final validFps = _allowed(displayFpsOptions, '$parsedFps') ? parsedFps : 0;

    return VideoEnhancementSettings(
      superResolution: SuperResolutionPreset.parse(raw['superResolution']),
      customShaderPaths: List<String>.unmodifiable(shaders),
      lumaScaler: pick('lumaScaler', lumaScalerOptions, 'auto'),
      chromaScaler: pick('chromaScaler', chromaScalerOptions, 'auto'),
      downscaler: pick('downscaler', downscalerOptions, 'auto'),
      sigmoidUpscaling: raw['sigmoidUpscaling'] == true,
      correctDownscaling: raw['correctDownscaling'] == true,
      interpolation: raw['interpolation'] == true,
      tscale: pick('tscale', tscaleOptions, 'oversample'),
      displayFpsOverride: validFps,
    );
  }

  Map<String, dynamic> toJson() => {
        'superResolution': superResolution.name,
        'customShaderPaths': customShaderPaths,
        'lumaScaler': lumaScaler,
        'chromaScaler': chromaScaler,
        'downscaler': downscaler,
        'sigmoidUpscaling': sigmoidUpscaling,
        'correctDownscaling': correctDownscaling,
        'interpolation': interpolation,
        'tscale': tscale,
        'displayFpsOverride': displayFpsOverride,
      };

  /// 转为 mpv 缩放器与时间插值属性（`glsl-shaders` 由 [PlayerSettings.toMpvProperties] 统一组装）。
  Map<String, String> toMpvProperties({double? detectedDisplayFps}) {
    final map = <String, String>{};
    if (lumaScaler != 'auto') map['scale'] = lumaScaler;
    if (chromaScaler != 'auto') map['cscale'] = chromaScaler;
    if (downscaler != 'auto') map['dscale'] = downscaler;
    if (sigmoidUpscaling) map['sigmoid-upscaling'] = 'yes';
    if (correctDownscaling) map['correct-downscaling'] = 'yes';
    if (interpolation) {
      map['video-sync'] = 'display-resample';
      map['interpolation'] = 'yes';
      map['tscale'] = tscale;
      final fps = displayFpsOverride > 0
          ? displayFpsOverride
          : (detectedDisplayFps != null &&
                  detectedDisplayFps.isFinite &&
                  detectedDisplayFps >= 24 &&
                  detectedDisplayFps <= 480)
              ? detectedDisplayFps.round()
              : 60;
      map['display-fps-override'] = '$fps';
    }
    return map;
  }

  VideoEnhancementSettings copyWith({
    SuperResolutionPreset? superResolution,
    List<String>? customShaderPaths,
    String? lumaScaler,
    String? chromaScaler,
    String? downscaler,
    bool? sigmoidUpscaling,
    bool? correctDownscaling,
    bool? interpolation,
    String? tscale,
    int? displayFpsOverride,
  }) =>
      VideoEnhancementSettings(
        superResolution: superResolution ?? this.superResolution,
        customShaderPaths: customShaderPaths != null
            ? List<String>.unmodifiable(customShaderPaths)
            : this.customShaderPaths,
        lumaScaler: lumaScaler ?? this.lumaScaler,
        chromaScaler: chromaScaler ?? this.chromaScaler,
        downscaler: downscaler ?? this.downscaler,
        sigmoidUpscaling: sigmoidUpscaling ?? this.sigmoidUpscaling,
        correctDownscaling: correctDownscaling ?? this.correctDownscaling,
        interpolation: interpolation ?? this.interpolation,
        tscale: tscale ?? this.tscale,
        displayFpsOverride: displayFpsOverride ?? this.displayFpsOverride,
      );

  @override
  bool operator ==(Object other) {
    if (other is! VideoEnhancementSettings) return false;
    if (other.superResolution != superResolution ||
        other.lumaScaler != lumaScaler ||
        other.chromaScaler != chromaScaler ||
        other.downscaler != downscaler ||
        other.sigmoidUpscaling != sigmoidUpscaling ||
        other.correctDownscaling != correctDownscaling ||
        other.interpolation != interpolation ||
        other.tscale != tscale ||
        other.displayFpsOverride != displayFpsOverride ||
        other.customShaderPaths.length != customShaderPaths.length) {
      return false;
    }
    for (var i = 0; i < customShaderPaths.length; i++) {
      if (other.customShaderPaths[i] != customShaderPaths[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll([
        superResolution,
        ...customShaderPaths,
        lumaScaler,
        chromaScaler,
        downscaler,
        sigmoidUpscaling,
        correctDownscaling,
        interpolation,
        tscale,
        displayFpsOverride,
      ]);
}
