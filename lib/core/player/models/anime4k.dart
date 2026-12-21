import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as p;

/// Windows mpv chains from bloc97/Anime4K v4.0.1 (MIT), md/Template.
/// Only preset identifiers are persisted, never absolute paths or user shaders.
enum Anime4K {
  off('关闭'),
  aFast('A · 1080p 快速'),
  bFast('B · 720p 快速'),
  cFast('C · 480p 快速'),
  aHq('A · 1080p 高清'),
  bHq('B · 720p 高清'),
  cHq('C · 480p 高清');

  const Anime4K(this.label);
  final String label;

  static Anime4K parse(Object? raw) =>
      values.firstWhere((mode) => mode.name == raw, orElse: () => off);

  List<String> get files {
    if (this == off) return const [];
    final hq = this == aHq || this == bHq || this == cHq;
    final model = hq ? 'VL' : 'M';
    final soft = this == bFast || this == bHq;
    return [
      'Anime4K_Clamp_Highlights.glsl',
      if (this == cFast || this == cHq)
        'Anime4K_Upscale_Denoise_CNN_x2_$model.glsl'
      else ...[
        'Anime4K_Restore_CNN_${soft ? 'Soft_' : ''}$model.glsl',
        'Anime4K_Upscale_CNN_x2_$model.glsl',
      ],
      'Anime4K_AutoDownscalePre_x2.glsl',
      'Anime4K_AutoDownscalePre_x4.glsl',
      'Anime4K_Upscale_CNN_x2_${hq ? 'M' : 'S'}.glsl',
    ];
  }

  String get shaderList => files.map((name) => p.join(
      p.dirname(Platform.resolvedExecutable), 'data', 'flutter_assets',
      'assets', 'anime4k', name)).join(';');
}

/// media_kit normally renders at source size, skipping resolution-gated passes.
/// Preserve display aspect and never shrink a source that already exceeds UHD.
(int, int)? animeOutputSize(int width, int height) {
  if (width <= 0 || height <= 0) return null;
  final scale = min(2.0, min(3840 / max(width, height), 2160 / min(width, height)));
  if (scale <= 1) return null;
  return ((width * scale).round(), (height * scale).round());
}
