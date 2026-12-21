import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'app_appearance.dart';
import 'app_palette.dart';
import 'app_tokens.dart';

extension GlassContext on BuildContext {
  bool get isGlass => AppAppearance.of(this).isLiquidGlass;
}

abstract final class GlassTokens {
  static double gutter(double w) => w <= 575
      ? 16
      : w <= 720
      ? 18
      : (w * .043).clamp(22, 100);
  static double gap(double w) => w <= 575
      ? 11
      : w <= 720
      ? 12
      : (w * .0136).clamp(14, 28);
  static double coverRadius(double w) => (w * .0115).clamp(13, 24);
  static int columns(double w, {bool wide = false}) => switch (w) {
    <= 575 => wide ? 2 : 3,
    <= 720 => wide ? 3 : 4,
    <= 979 => wide ? 4 : 5,
    <= 1180 => wide ? 5 : 6,
    _ => wide ? 5 : 7,
  };
  static double barHeight(double w) => switch (w) {
    <= 720 => 56,
    <= 1180 => 60,
    < 1600 => 66,
    _ => 72,
  };
  static double capsuleHeight(double w) => switch (w) {
    <= 1180 => 36,
    < 1600 => 38,
    _ => 40,
  };
  static double captionButtonSize(double w) =>
      w <= 1100 ? 28 : capsuleHeight(w) - 6;

  // Fixed space for icons, actions and padding beside the scaled text.
  static double captionSearchFont(double w) => w >= 1600 ? 14 : AppType.label;
  static double searchWidthFor(double w, TextScaler scaler, int characters) =>
      98 + scaler.scale(captionSearchFont(w)) * characters;
  static double sourceWidthFor(TextScaler scaler, int characters) =>
      60 + scaler.scale(AppType.label) * characters;

  static const spring = Cubic(.22, 1.0, .36, 1.0);
  static const leadInk = Color(0xFF0D1117);
  static Color wash(BuildContext context) =>
      context.palette.t1.withValues(alpha: .07);

  static BoxDecoration backdrop(BuildContext context) {
    final p = context.palette;
    if (MediaQuery.highContrastOf(context)) return BoxDecoration(color: p.bg);
    final light = p.brightness == Brightness.light;
    Color glow(Color color, double opacity) =>
        Color.alphaBlend(color.withValues(alpha: opacity), p.bg);
    // Calm studio ambient light instead of saturated multi-hue aurora bands.
    return BoxDecoration(
      gradient: LinearGradient(
        begin: const Alignment(-.85, -1),
        end: const Alignment(.85, 1),
        stops: const [0, .42, 1],
        colors: light
            ? [
                glow(Colors.white, .65),
                glow(p.ink, .035),
                p.bg,
              ]
            : [
                glow(p.ink, .065),
                glow(const Color(0xFFFFFFFF), .02),
                p.bg,
              ],
      ),
    );
  }

  static BoxDecoration decoration(
    BuildContext context, {
    double radius = 21,
    bool selected = false,
    bool artwork = false,
    bool primary = false,
    Color? tint,
  }) {
    final p = context.palette;
    final light = !artwork && p.brightness == Brightness.light;
    final solid = MediaQuery.highContrastOf(context);
    final base = tint ?? (artwork ? const Color(0x6B12151C) : p.s1);
    final fill = selected
        ? Color.alphaBlend(
            p.ink.withValues(alpha: light ? .12 : .18),
            base,
          )
        : base;
    final edge = selected
        ? p.ink.withValues(alpha: light ? .52 : .64)
        : primary
        ? const Color(0x66FFFFFF)
        : artwork
        ? const Color(0x36FFFFFF)
        : p.line;
    return BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: solid ? (artwork ? Colors.white : p.ctl) : edge,
      ),
      gradient: LinearGradient(
        begin: const Alignment(-.25, -1),
        end: const Alignment(.25, 1),
        colors: primary
            ? const [Color(0xFFFFFFFF), Color(0xFFF1F4F8), Color(0xFFE4E9F0)]
            : solid
            ? [fill.withValues(alpha: 1), fill.withValues(alpha: 1)]
            : light
            ? [
                Color.alphaBlend(const Color(0x38FFFFFF), fill),
                fill,
                Color.alphaBlend(const Color(0x0A101520), fill),
              ]
            : [
                Color.alphaBlend(const Color(0x14FFFFFF), fill),
                fill,
                Color.alphaBlend(const Color(0x06FFFFFF), fill),
              ],
        stops: solid && !primary ? null : const [0, .52, 1],
      ),
      boxShadow: solid
          ? null
          : [
              BoxShadow(
                color: light
                    ? const Color(0x120A0E16)
                    : const Color(0x38000000),
                offset: Offset(0, radius >= 100 ? 4 : 8),
                blurRadius: radius >= 100 ? 14 : 26,
              ),
            ],
    );
  }
}

/// Only filter the user's static wallpaper. Content and video are siblings.
class GlassWallpaper extends StatelessWidget {
  const GlassWallpaper({super.key, required this.image});

  final Widget image;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ClipRect(
      child: ImageFiltered(
        imageFilter: ui.ImageFilter.blur(
          sigmaX: 75,
          sigmaY: 75,
          tileMode: TileMode.clamp,
        ),
        child: image,
      ),
    ),
  );
}

/// A scene owns handles to the decoded background images in this window only.
/// Never capture the render tree: that would also sample video and controls.
class GlassScene extends StatefulWidget {
  const GlassScene({super.key, required this.child});
  final Widget child;
  @override
  State<GlassScene> createState() => _GlassSceneState();
}

class _GlassSceneState extends State<GlassScene> {
  final _scene = _Scene();
  @override
  void dispose() {
    _scene.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _SceneScope(
    scene: _scene,
    child: NotificationListener<ScrollNotification>(
      onNotification: (event) {
        if (event.metrics.axis == Axis.vertical &&
            event is ScrollUpdateNotification) {
          _scene.invalidate();
        }
        return false;
      },
      child: widget.child,
    ),
  );
}

class _SceneScope extends InheritedWidget {
  const _SceneScope({required this.scene, required super.child});
  final _Scene scene;
  @override
  bool updateShouldNotify(_SceneScope oldWidget) => scene != oldWidget.scene;
  static _Scene? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SceneScope>()?.scene;
}

class _Scene extends ChangeNotifier {
  static const _maxLensEdge = 512;
  final frames = <_GlassArtworkState, ui.Image>{};
  final _generations = <_GlassArtworkState, int>{};
  ui.FragmentProgram? program;
  bool _loading = false, _closed = false, _pending = false;

  void invalidate() {
    if (_closed || _pending || !hasListeners) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (!_closed) notifyListeners();
    });
  }

  void update(_GlassArtworkState owner, ui.Image? image) {
    if (_closed) return;
    final gen = (_generations[owner] ?? 0) + 1;
    _generations[owner] = gen;
    frames.remove(owner)?.dispose();
    if (image != null) {
      final clone = image.clone();
      frames[owner] = clone;
      if (!_loading) _load();
      if (image.width > _maxLensEdge || image.height > _maxLensEdge) {
        _downsampleAsync(owner, gen, clone);
      }
    } else {
      _generations.remove(owner);
    }
    invalidate();
  }

  Future<void> _downsampleAsync(
    _GlassArtworkState owner,
    int gen,
    ui.Image source,
  ) async {
    final src = source.clone();
    try {
      final longest = math.max(src.width, src.height);
      final scale = _maxLensEdge / longest;
      final w = math.max(1, (src.width * scale).round());
      final h = math.max(1, (src.height * scale).round());
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        src,
        Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()..filterQuality = FilterQuality.low,
      );
      final picture = recorder.endRecording();
      ui.Image? proxy;
      try {
        proxy = await picture.toImage(w, h);
      } finally {
        picture.dispose();
      }
      if (_closed || _generations[owner] != gen) {
        proxy.dispose();
        return;
      }
      frames.remove(owner)?.dispose();
      frames[owner] = proxy;
      invalidate();
    } catch (_) {
      // 降采样不可用时继续保留原克隆帧。
    } finally {
      src.dispose();
    }
  }

  Future<void> _load() async {
    _loading = true;
    try {
      program = await ui.FragmentProgram.fromAsset('shaders/liquid_lens.frag');
      if (!_closed) notifyListeners();
    } catch (error) {
      debugPrint('Glass shader unavailable, using tinted surface: $error');
    }
  }

  @override
  void dispose() {
    _closed = true;
    _generations.clear();
    for (final frame in frames.values) {
      frame.dispose();
    }
    frames.clear();
    super.dispose();
  }
}

/// A landscape still leaves room for the title on the left. Register the
/// shifted image itself so lenses sample the same crop as the visible art.
class GlassHeroStill extends StatelessWidget {
  const GlassHeroStill({
    super.key,
    required this.image,
    this.imageKey,
    this.blurred = false,
  });

  final ui.Image image;
  final Key? imageKey;
  final bool blurred;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: LayoutBuilder(
      builder: (context, bounds) {
      final width = bounds.maxWidth;
      final shift = width <= 575 ? 0.0 : width <= 979 ? .11 : .10;
      final top = width <= 575 ? .08 : width <= 979 ? .06 : width <= 1180 ? .03 : 0.0;
      Widget art = RawImage(
        key: imageKey,
        image: image,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        filterQuality: blurred ? FilterQuality.low : FilterQuality.medium,
      );
      if (blurred) {
        art = ClipRect(
          child: ImageFiltered(
            key: imageKey != null ? const ValueKey('detail-blurred-preview') : null,
            imageFilter: ui.ImageFilter.blur(
              sigmaX: 16,
              sigmaY: 16,
              tileMode: TileMode.clamp,
            ),
            child: art,
          ),
        );
      }
      return Stack(fit: StackFit.expand, children: [
        const ColoredBox(color: Color(0xFF0A0C10)),
        Positioned(
          left: width * shift,
          top: bounds.maxHeight * top,
          width: width,
          height: bounds.maxHeight * (width <= 575 ? .70 : 1.10),
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => (width <= 575
                ? const LinearGradient(
                    begin: Alignment.topCenter, end: Alignment.bottomCenter,
                    stops: [0, .1, .66, 1],
                    colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
                  )
                : const LinearGradient(
                    stops: [0, .16], colors: [Colors.transparent, Colors.white],
                  )).createShader(rect),
            child: GlassArtwork(
              image: image,
              alignment: Alignment.topCenter,
              child: art,
            ),
          ),
        ),
      ]);
    },
  ),
  );
}

class GlassArtwork extends StatefulWidget {
  const GlassArtwork({
    super.key,
    required this.image,
    this.alignment = Alignment.center,
    required this.child,
  });
  final ui.Image image;
  final Alignment alignment;
  final Widget child;
  @override
  State<GlassArtwork> createState() => _GlassArtworkState();
}

class _GlassArtworkState extends State<GlassArtwork> {
  _Scene? scene;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = _SceneScope.of(context);
    if (scene == next) return;
    scene?.update(this, null);
    scene = next;
    scene?.update(this, widget.image);
  }

  @override
  void didUpdateWidget(GlassArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image ||
        oldWidget.alignment != widget.alignment) {
      scene?.update(this, widget.image);
    }
  }

  @override
  void deactivate() {
    // A removed artwork can still be mounted while other lenses paint this frame.
    scene?.update(this, null);
    scene = null;
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Paint behind the existing control. Its focus, gestures and semantics stay native.
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    this.radius = 999,
    this.artwork = false,
    this.primary = false,
    this.selected = false,
    this.interactive = false,
  });
  final Widget child;
  final double radius;
  final bool artwork, primary, selected, interactive;
  @override
  Widget build(BuildContext context) {
    if (!context.isGlass) return child;
    final scene = artwork && !MediaQuery.highContrastOf(context)
        ? _SceneScope.of(context)
        : null;
    final surface = CustomPaint(
      painter: _Lens(
        context,
        scene,
        radius,
        GlassTokens.decoration(
          context,
          radius: radius,
          primary: primary,
          artwork: artwork,
          selected: selected,
        ),
        primary,
        artwork,
      ),
      child: child,
    );
    return interactive && !AppMotion.reduced(context)
        ? _Press(child: surface)
        : surface;
  }
}

class _Press extends StatefulWidget {
  const _Press({required this.child});
  final Widget child;
  @override
  State<_Press> createState() => _PressState();
}

class _PressState extends State<_Press> {
  bool hover = false, down = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
    opaque: false,
    onEnter: (_) => setState(() => hover = true),
    onExit: (_) => setState(() => hover = down = false),
    child: Listener(
      onPointerDown: (_) => setState(() => down = true),
      onPointerUp: (_) => setState(() => down = false),
      onPointerCancel: (_) => setState(() => down = false),
      child: AnimatedScale(
        scale: down
            ? .975
            : hover
            ? 1.015
            : 1,
        duration: Duration(milliseconds: down ? 80 : 220),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    ),
  );
}

class _Lens extends CustomPainter {
  _Lens(
    this.context,
    this.scene,
    this.radius,
    this.surface,
    this.primary,
    this.artwork,
  ) : super(repaint: scene);
  final BuildContext context;
  final _Scene? scene;
  final double radius;
  final BoxDecoration surface;
  final bool primary;
  final bool artwork;
  @override
  bool? hitTest(Offset position) => false;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final r = math.min(radius, size.shortestSide / 2);
    final shape = RRect.fromRectAndRadius(bounds, Radius.circular(r));
    final decoration = surface.createBoxPainter();
    decoration.paint(canvas, Offset.zero, ImageConfiguration(size: size));
    decoration.dispose();
    final source = scene;
    if (source != null && source.program != null) {
      final box = context.findRenderObject() as RenderBox;
      final top = box.localToGlobal(Offset.zero);
      for (final entry in source.frames.entries.toList().reversed) {
        final owner = entry.key;
        if (!owner.mounted) continue;
        final imageBox = owner.context.findRenderObject() as RenderBox?;
        if (imageBox == null ||
            !imageBox.attached ||
            !imageBox.hasSize ||
            imageBox.size.isEmpty) {
          continue;
        }
        final rect = imageBox.localToGlobal(Offset.zero) & imageBox.size;
        if (!rect.contains(top + size.center(Offset.zero))) continue;
        final image = entry.value;
        final factor = math.max(
          rect.width / image.width,
          rect.height / image.height,
        );
        final extent = Size(image.width * factor, image.height * factor);
        final offset =
            top - owner.widget.alignment.inscribe(extent, rect).topLeft;
        final shader = source.program!.fragmentShader();
        final light = !artwork && context.palette.brightness == Brightness.light;
        final tintR = light ? 0.96 : 0.08;
        final tintG = light ? 0.97 : 0.095;
        final tintB = light ? 0.985 : 0.125;
        final tintA = light ? 0.58 : 0.44;
        shader
          ..setFloat(0, size.width)
          ..setFloat(1, size.height)
          ..setFloat(2, offset.dx)
          ..setFloat(3, offset.dy)
          ..setFloat(4, extent.width)
          ..setFloat(5, extent.height)
          ..setFloat(6, r)
          ..setFloat(7, 1)
          ..setFloat(8, tintR)
          ..setFloat(9, tintG)
          ..setFloat(10, tintB)
          ..setFloat(11, tintA)
          ..setImageSampler(0, image);
        canvas.drawRRect(
          shape,
          Paint()
            ..shader = shader
            ..color = Colors.white.withValues(alpha: primary ? .06 : .72),
        );
        shader.dispose();
        break;
      }
    }
    final light = !artwork && context.palette.brightness == Brightness.light;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: light
            ? const [
                Color(0xB8FFFFFF),
                Color(0x28FFFFFF),
                Color(0x0A101520),
                Color(0x1F101520),
              ]
            : const [
                Color(0x66FFFFFF),
                Color(0x12FFFFFF),
                Color(0x08FFFFFF),
                Color(0x24FFFFFF),
              ],
        stops: const [0, .25, .75, 1],
      ).createShader(bounds);
    canvas.drawRRect(shape.deflate(.65), edge);
  }

  @override
  bool shouldRepaint(_Lens oldDelegate) =>
      scene != oldDelegate.scene ||
      radius != oldDelegate.radius ||
      surface != oldDelegate.surface ||
      primary != oldDelegate.primary ||
      artwork != oldDelegate.artwork;
}
