part of 'netflix_home_view.dart';

typedef _HeroCandidate = ({ImageProvider full, ImageProvider? preview});

/// The slide owns the stream; only the winning frame can publish a caption or
/// a lens texture. Switching slides removes unfinished lookups/listeners too.
class _HomeSlide extends StatelessWidget {
  const _HomeSlide({
    required super.key,
    required this.lookup,
    required this.poster,
    required this.preferred,
    required this.size,
    this.masks = const [],
    this.classic = false,
  });

  final Future<List<String>>? lookup;
  final ImageProvider? poster;
  final List<_HeroCandidate> Function() preferred;
  final Size size;
  final List<Gradient> masks;
  final bool classic;

  @override
  Widget build(BuildContext context) {
    Widget show(ImageInfo? frame, {bool blurred = false}) => _HeroPlate(
      frame: frame,
      size: size,
      masks: masks,
      classic: classic,
      blurred: blurred,
    );
    Widget fallback() => _HeroFirstFrame(
      provider: poster,
      builder: (frame, _, _) => show(frame),
    );
    Widget tryPreferred(List<_HeroCandidate> candidates, int index) {
      if (index >= candidates.length) return fallback();
      final candidate = candidates[index];
      return _HeroFirstFrame(
        key: ValueKey(index),
        provider: candidate.full,
        preview: candidate.preview,
        builder: (frame, settled, blurred) {
          if (frame != null &&
              (blurred || frame.image.width > frame.image.height)) {
            return show(frame, blurred: blurred);
          }
          if (!settled) return show(null);
          return tryPreferred(candidates, index + 1);
        },
      );
    }

    return FutureBuilder<List<String>>(
      future: lookup,
      builder: (context, snapshot) {
        final candidates = preferred();
        if (candidates.isEmpty) {
          return snapshot.connectionState == ConnectionState.waiting
              ? show(null)
              : fallback();
        }
        return tryPreferred(candidates, 0);
      },
    );
  }
}

Widget _heroFade(Widget child) => IgnorePointer(
  child: RepaintBoundary(child: child),
);

Size _imageSize(ui.Image image) =>
    Size(image.width.toDouble(), image.height.toDouble());

/// No readback of the page and no additional ImageProvider. The texture is
/// tiny even for a large desktop. Clamp prevents a dark halo at the edges.
ui.Image _raster(Size size, int edge, void Function(Canvas, Rect) paint) {
  final factor = edge / size.longestSide;
  final w = math.max(1, (size.width * factor).round());
  final h = math.max(1, (size.height * factor).round());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(w / size.width, h / size.height);
  paint(canvas, Offset.zero & size);
  final picture = recorder.endRecording();
  try {
    return picture.toImageSync(w, h);
  } finally {
    picture.dispose();
  }
}

void _paintCover(
  Canvas canvas,
  Rect rect,
  ui.Image image, {
  Alignment alignment = Alignment.center,
}) {
  final size = _imageSize(image);
  final crop = applyBoxFit(BoxFit.cover, size, rect.size).source;
  canvas.drawImageRect(
    image,
    alignment.inscribe(crop, Offset.zero & size),
    rect,
    Paint()..filterQuality = FilterQuality.low,
  );
}

ui.Image _blurPoster(ui.Image image) {
  final size = _imageSize(image);
  final sigma = size.shortestSide * .09;
  return _raster(size, 144, (canvas, rect) {
    canvas.saveLayer(
      rect,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: sigma,
          sigmaY: sigma,
          tileMode: TileMode.clamp,
        ),
    );
    _paintCover(canvas, rect, image);
    canvas.restore();
  });
}

class _HeroPlate extends StatefulWidget {
  const _HeroPlate({
    required this.frame,
    required this.size,
    required this.masks,
    required this.classic,
    this.blurred = false,
  });
  final ImageInfo? frame;
  final Size size;
  final List<Gradient> masks;
  final bool classic;
  final bool blurred;

  @override
  State<_HeroPlate> createState() => _HeroPlateState();
}

class _HeroPlateState extends State<_HeroPlate>
    with SingleTickerProviderStateMixin {
  ui.Image? blur, _sample, _outgoingBlur;
  late final _page = context.findAncestorStateOfType<_HomeBackdropState>()!;
  late final _reveal = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 220),
  )..addStatusListener((status) {
    if (status == AnimationStatus.completed && _outgoingBlur != null) {
      setState(_releaseOutgoingBlur);
    }
  });

  void _releaseOutgoingBlur() {
    _outgoingBlur?.dispose();
    _outgoingBlur = null;
  }

  ui.Image? _tryCloneImage(ui.Image image) {
    try {
      return image.clone();
    } on StateError {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(_HeroPlate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.frame != oldWidget.frame ||
        widget.blurred != oldWidget.blurred ||
        widget.size != oldWidget.size ||
        !listEquals(widget.masks, oldWidget.masks)) {
      final previousImage = oldWidget.frame?.image;
      final nextImage = widget.frame?.image;
      if (oldWidget.blurred &&
          !widget.blurred &&
          previousImage != null &&
          nextImage != null &&
          !AppMotion.reduced(context)) {
        final outgoing = _tryCloneImage(previousImage);
        if (outgoing != null) {
          _releaseOutgoingBlur();
          _outgoingBlur = outgoing;
          _reveal.forward(from: 0);
        } else {
          _releaseOutgoingBlur();
          _reveal.value = 1;
        }
      } else if (widget.blurred || nextImage == null) {
        _releaseOutgoingBlur();
        _reveal.value = 1;
      }
      _update(sameFrame: widget.frame == oldWidget.frame);
    }
  }
  void _update({bool sameFrame = false}) {
    final frame = widget.frame;
    final image = frame?.image;
    if (!sameFrame) {
      blur?.dispose();
      blur = image == null ? null : _blurPoster(image);
    }
    _sample?.dispose();
    _sample = null;
    final size = widget.size;
    if (image != null && !size.isEmpty && !widget.classic) {
      // Register the exact top-aligned cover crop shown in the hero slide.
      _sample = _raster(size, 384, (canvas, bounds) {
        _paintCover(canvas, bounds, image, alignment: _alignment);
      });
    }
    _page.hero = this;
    _page.schedule();
    final home = _page.widget.home;
    home.onHeroArtworkFrame?.call(frame, size);
    home.onTitleBarArtwork?.call(
      _sample == null ? null : ImageInfo(image: _sample!),
      size,
      _alignment,
      widget.masks,
    );
  }

  Alignment get _alignment => Alignment.topCenter;

  @override
  void deactivate() {
    if (_page.hero == this) {
      _page.hero = null;
      _page.schedule();
      _page.widget.home.onTitleBarArtwork?.call(
        null,
        Size.zero,
        Alignment.center,
        const [],
      );
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _reveal.dispose();
    _releaseOutgoingBlur();
    blur?.dispose();
    _sample?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.frame?.image;
    final Widget picture;
    if (image == null || widget.size.isEmpty) {
      picture = ColoredBox(
        color: (widget.classic ? context.palette.bg : AppPalette.dark.bg)
            .withValues(alpha: .62),
      );
    } else if (widget.blurred) {
      picture = KeyedSubtree(
        key: const ValueKey('hero-plate-art'),
        child: _blurredArt(
          context,
          image,
          key: const ValueKey('home-blurred-hero'),
          wrapGlass: true,
        ),
      );
    } else {
      final clear = _art(context, image);
      final outgoing = _outgoingBlur;
      picture = KeyedSubtree(
        key: const ValueKey('hero-plate-art'),
        child: outgoing != null
            ? Stack(
                fit: StackFit.expand,
                children: [
                  _blurredArt(context, outgoing, wrapGlass: false),
                  FadeTransition(opacity: _reveal, child: clear),
                ],
              )
            : clear,
      );
    }
    if (widget.classic) return picture;
    return AnimatedSwitcher(
      duration: AppMotion.durationOf(context, AppMotion.enter),
      switchInCurve: AppMotion.ease,
      // Drop old stream owners immediately; the page keeps the previous wash.
      layoutBuilder: (current, _) => current ?? const SizedBox.expand(),
      child: picture,
    );
  }

  Widget _blurredArt(
    BuildContext context,
    ui.Image image, {
    Key? key,
    required bool wrapGlass,
  }) {
    final art = ClipRect(
      child: ImageFiltered(
        key: key,
        imageFilter: ui.ImageFilter.blur(
          sigmaX: 16,
          sigmaY: 16,
          tileMode: TileMode.clamp,
        ),
        child: SizedBox.expand(
          child: RawImage(
            image: image,
            fit: BoxFit.cover,
            alignment: _alignment,
            filterQuality: FilterQuality.low,
          ),
        ),
      ),
    );
    return wrapGlass && context.isGlass && _sample != null
        ? GlassArtwork(image: _sample!, alignment: _alignment, child: art)
        : art;
  }

  Widget _art(BuildContext context, ui.Image image) {
    final art = SizedBox.expand(
      child: RawImage(
        key: const ValueKey('home-clear-hero'),
        image: image,
        fit: BoxFit.cover,
        alignment: _alignment,
        filterQuality: FilterQuality.medium,
      ),
    );
    return context.isGlass && _sample != null
        ? GlassArtwork(image: _sample!, alignment: _alignment, child: art)
        : art;
  }
}
