import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'site_source_icon.dart' show siteIconImageProvider;

@immutable
class ArtworkTitleBarStyle {
  const ArtworkTitleBarStyle({
    required this.foreground,
    this.minimumContrast = 21,
    this.isArtwork = true,
  });

  final Color foreground;
  final double minimumContrast;
  final bool isArtwork;
  Color get overlay => Colors.transparent;
  Brightness get brightness =>
      foreground == Colors.black ? Brightness.light : Brightness.dark;
  List<Shadow>? get shadows => minimumContrast < 4.5
      ? [
          Shadow(
            color: foreground == Colors.white ? Colors.black87 : Colors.white70,
            blurRadius: 1.5,
          ),
        ]
      : null;
}

/// Missing frames use the dark artwork's white ink; system high contrast
/// selects the strongest neutral ink without retaining a previous choice.
ArtworkTitleBarStyle artworkTitleBarStyle(
  Color? sample, {
  bool highContrast = false,
  Color? previous,
}) {
  if (sample == null) {
    return const ArtworkTitleBarStyle(foreground: Colors.white);
  }
  return _chooseInk([sample], highContrast ? null : previous);
}

ArtworkTitleBarStyle _chooseInk(Iterable<Color> colors, Color? previous) {
  var white = 21.0, black = 21.0;
  for (final color in colors) {
    final l = color.computeLuminance();
    white = math.min(white, 1.05 / (l + .05));
    black = math.min(black, (l + .05) / .05);
  }
  // Keep a passing choice around the crossover; never retain failing text
  // contrast when the other choice can meet it.
  final keep = previous == Colors.white ? white : black;
  final ink =
      previous != null &&
          (keep >= 4.5 ||
              (white < 4.5 &&
                  black < 4.5 &&
                  keep >= math.max(white, black) * .9))
      ? previous
      : black > white
      ? Colors.black
      : Colors.white;
  return ArtworkTitleBarStyle(
    foreground: ink,
    minimumContrast: ink == Colors.white ? white : black,
  );
}

/// A small raster of the displayed cover crop, including existing page masks.
/// Its visible top band is sampled once by the caption's foreground owner.
class ArtworkTitleBarSample {
  ArtworkTitleBarSample._(
    this._rgba,
    this.width,
    this.height,
    this.viewport,
    this.scrollOffset,
  );
  final Uint8List _rgba;
  final int width, height;
  final Size viewport;
  final double scrollOffset;

  ArtworkTitleBarSample scrolled(double offset) =>
      ArtworkTitleBarSample._(_rgba, width, height, viewport, offset);

  ArtworkTitleBarStyle styleFor(
    Rect region, {
    Color? surface,
    Color? previous,
  }) => _chooseInk(_colors(region, surface), previous);

  Iterable<Color> _colors(Rect region, Color? surface) sync* {
    final left = (region.left / viewport.width * width).floor().clamp(
      0,
      width - 1,
    );
    final right = (region.right / viewport.width * width).ceil().clamp(
      left + 1,
      width,
    );
    final top = ((region.top + scrollOffset) / viewport.height * height)
        .floor()
        .clamp(0, height - 1);
    final bottom = ((region.bottom + scrollOffset) / viewport.height * height)
        .ceil()
        .clamp(top + 1, height);
    for (var y = top; y < bottom; y++) {
      for (var x = left; x < right; x++) {
        final i = (y * width + x) * 4;
        final color = Color.fromARGB(255, _rgba[i], _rgba[i + 1], _rgba[i + 2]);
        yield surface == null ? color : Color.alphaBlend(surface, color);
      }
    }
  }
}

Future<ArtworkTitleBarSample?> sampleArtworkTitleBarRegions(
  ui.Image image, {
  required Size viewport,
  Alignment alignment = Alignment.center,
  List<Gradient> masks = const [],
  double blurSigma = 0,
}) async {
  if (viewport.isEmpty || image.width <= 0 || image.height <= 0) return null;
  const width = 256, height = 128;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..scale(width / viewport.width, height / viewport.height);
  final bounds = Offset.zero & viewport;
  canvas.drawColor(const Color(0xFF10141C), BlendMode.src);
  final imageSize = Size(image.width.toDouble(), image.height.toDouble());
  final source = alignment.inscribe(
    applyBoxFit(BoxFit.cover, imageSize, viewport).source,
    Offset.zero & imageSize,
  );
  if (blurSigma > 0) {
    canvas.saveLayer(
      bounds,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: blurSigma,
          sigmaY: blurSigma,
          tileMode: TileMode.clamp,
        ),
    );
  }
  canvas.drawImageRect(
    image,
    source,
    bounds,
    Paint()..filterQuality = FilterQuality.medium,
  );
  if (blurSigma > 0) canvas.restore();
  for (final mask in masks) {
    canvas.drawRect(bounds, Paint()..shader = mask.createShader(bounds));
  }
  final picture = recorder.endRecording();
  final raster = await picture.toImage(width, height);
  picture.dispose();
  try {
    final bytes = await raster.toByteData(format: ui.ImageByteFormat.rawRgba);
    return bytes == null
        ? null
        : ArtworkTitleBarSample._(
            bytes.buffer.asUint8List(),
            width,
            height,
            viewport,
            0,
          );
  } finally {
    raster.dispose();
  }
}

/// Owns a frame clone until sampling finishes; resize requests coalesce, and
/// stale results cannot replace a newer frame. The last crop is the cache.
class ArtworkTitleBarSampler {
  ArtworkTitleBarSampler(this.onChanged);
  final ValueChanged<ArtworkTitleBarSample?> onChanged;
  ui.Image? _source;
  Size? _viewport;
  Alignment? _alignment;
  List<Gradient> _masks = const [];
  double _blur = 0;
  Timer? _timer;
  var _epoch = 0;
  bool _disposed = false;

  void update(
    ui.Image? image, {
    required Size viewport,
    Alignment alignment = Alignment.center,
    List<Gradient> masks = const [],
    double blurSigma = 0,
  }) {
    if (_disposed) return;
    final sameFrame = image == null
        ? _source == null
        : _source != null && image.isCloneOf(_source!);
    final oldSize = _viewport;
    if (sameFrame &&
        oldSize != null &&
        (oldSize.width - viewport.width).abs() < 32 &&
        (oldSize.height - viewport.height).abs() < 32 &&
        alignment == _alignment &&
        listEquals(masks, _masks) &&
        blurSigma == _blur) {
      return;
    }
    final epoch = ++_epoch;
    _timer?.cancel();
    _source?.dispose();
    _source = image?.clone();
    _viewport = viewport;
    _alignment = alignment;
    _masks = masks;
    _blur = blurSigma;
    _timer = Timer(
      sameFrame ? const Duration(milliseconds: 120) : Duration.zero,
      () async {
        final frame = _source?.clone();
        ArtworkTitleBarSample? sample;
        try {
          if (frame != null) {
            sample = await sampleArtworkTitleBarRegions(
              frame,
              viewport: viewport,
              alignment: alignment,
              masks: masks,
              blurSigma: blurSigma,
            );
          }
        } catch (_) {
          sample = null;
        } finally {
          frame?.dispose();
        }
        if (!_disposed && epoch == _epoch) onChanged(sample);
      },
    );
  }

  void dispose() {
    _disposed = true;
    _epoch++;
    _timer?.cancel();
    _source?.dispose();
    _source = null;
  }
}

/// Owns one foreground decision for the entire caption, including the search
/// field. A control's fill or position must never select a second ink colour.
class ArtworkTitleBarScope extends StatefulWidget {
  const ArtworkTitleBarScope({
    super.key,
    required this.active,
    this.sample,
    this.regions,
    this.plainForeground,
    this.height = 52,
    required this.child,
  });
  final bool active;
  final Color? sample, plainForeground;
  final ArtworkTitleBarSample? regions;
  final double height;
  final Widget child;

  @override
  State<ArtworkTitleBarScope> createState() => _ArtworkTitleBarScopeState();
}

class _ArtworkTitleBarScopeState extends State<ArtworkTitleBarScope> {
  Color? _previous;

  @override
  Widget build(BuildContext context) {
    ArtworkTitleBarStyle? style;
    if (widget.active) {
      final previous = MediaQuery.highContrastOf(context) ? null : _previous;
      final regions = widget.regions;
      style = regions == null
          ? artworkTitleBarStyle(widget.sample, previous: previous)
          : regions.styleFor(
              Rect.fromLTWH(0, 0, regions.viewport.width, widget.height),
              previous: previous,
            );
      _previous = style.foreground;
    } else {
      _previous = null;
      if (widget.plainForeground case final foreground?) {
        style = ArtworkTitleBarStyle(foreground: foreground, isArtwork: false);
      }
    }
    return _TitleBarInk(style: style, child: widget.child);
  }
}

class _TitleBarInk extends InheritedWidget {
  const _TitleBarInk({required this.style, required super.child});
  final ArtworkTitleBarStyle? style;

  @override
  bool updateShouldNotify(_TitleBarInk oldWidget) =>
      style?.foreground != oldWidget.style?.foreground ||
      style?.minimumContrast != oldWidget.style?.minimumContrast ||
      style?.isArtwork != oldWidget.style?.isArtwork;
}

/// Standalone controls can still use a sample; caption descendants always use
/// the shared owner, without per-control measurement or post-frame callbacks.
class ArtworkForeground extends StatelessWidget {
  const ArtworkForeground({
    super.key,
    required this.builder,
    this.active = false,
    this.sample,
  });
  final Widget Function(BuildContext, ArtworkTitleBarStyle?) builder;
  final Color? sample;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final owner = context.dependOnInheritedWidgetOfExactType<_TitleBarInk>();
    return builder(
      context,
      owner != null
          ? owner.style
          : active
          ? artworkTitleBarStyle(
              sample,
              highContrast: MediaQuery.highContrastOf(context),
            )
          : null,
    );
  }
}

/// Compatibility seam for callers that need a single top-band sample.
Future<Color?> sampleArtworkTitleBarColor(
  ui.Image image, {
  Size? viewport,
  Alignment alignment = Alignment.center,
}) async {
  final size =
      viewport ?? Size(image.width.toDouble(), image.height.toDouble());
  final sample = await sampleArtworkTitleBarRegions(
    image,
    viewport: size,
    alignment: alignment,
  );
  if (sample == null) return null;
  final colors = sample
      ._colors(Rect.fromLTWH(0, 0, size.width, size.height * .16), null)
      .toList();
  var r = 0.0, g = 0.0, b = 0.0;
  for (final color in colors) {
    r += color.r;
    g += color.g;
    b += color.b;
  }
  return Color.from(
    alpha: 1,
    red: r / colors.length,
    green: g / colors.length,
    blue: b / colors.length,
  );
}

/// Caption fallback glyph follows the shared ink; supplied source artwork
/// remains in its original colours.
class TitleBarSourceIcon extends StatelessWidget {
  const TitleBarSourceIcon({
    super.key,
    this.iconUrl,
    this.headers,
    this.color,
    this.shadows,
  });
  final String? iconUrl;
  final Map<String, String>? headers;
  final Color? color;
  final List<Shadow>? shadows;
  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      Icons.source_rounded,
      size: 14,
      color: color,
      shadows: shadows,
    );
    final provider = siteIconImageProvider(iconUrl, headers: headers);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: 14,
        child: provider == null
            ? fallback
            : Image(
                image: provider,
                width: 14,
                height: 14,
                fit: BoxFit.contain,
                frameBuilder: (context, child, frame, synchronous) =>
                    synchronous || frame != null ? child : fallback,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}
