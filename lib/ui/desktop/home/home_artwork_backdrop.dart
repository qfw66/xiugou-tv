part of 'netflix_home_view.dart';

/// One selection per laid-out frame, without rebuilding the scroll view or
/// resolving (possibly authenticated) providers a second time.
class _HomeBackdrop extends StatefulWidget {
  const _HomeBackdrop({super.key, required this.home, required this.child});
  final NetflixHomeView home;
  final Widget child;

  @override
  State<_HomeBackdrop> createState() => _HomeBackdropState();
}

class _HomeBackdropState extends State<_HomeBackdrop>
    with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(vsync: this, duration: AppMotion.slow)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _releasePrevious();
    });
  final cards = <_PosterBox>{};
  _HeroPlateState? hero;
  _PosterBox? selected;
  ui.Image? _current, _previous;
  // Borrow the frame identity only. The rail's RenderImage retains ownership.
  WeakReference<ui.Image>? _source;
  Timer? _settle;
  bool _scheduled = false;
  bool _enabled = true, _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled =
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.highContrastOf(context);
    _reduced = AppMotion.reduced(context);
    if (!_enabled) {
      _settle?.cancel();
      _settle = null;
      _source = null;
      _current?.dispose();
      _current = null;
      _releasePrevious();
      selected = null;
    }
    if (!_enabled || _reduced) _fade.value = 1;
  }

  void schedule() {
    if (!_enabled || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted && _enabled) _select();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _scroll(ScrollNotification event) {
    if (event.metrics.axis == Axis.horizontal &&
        (event is ScrollUpdateNotification || event is ScrollEndNotification)) {
      _settle?.cancel();
      // Pointer wheel deltas can each produce a start/end pair.
      _settle = Timer(const Duration(milliseconds: 90), () {
        _settle = null;
        schedule();
      });
    } else if (event.depth == 0 && event is ScrollUpdateNotification) {
      schedule();
    }
    return widget.home.onScrollNotification?.call(event) ?? false;
  }

  void _select() {
    final box = context.findRenderObject() as RenderBox;
    if (!box.attached || !box.hasSize || box.size.isEmpty) return;
    final viewport = Offset.zero & box.size;
    final center = viewport.center;
    var behindHero = false;
    final slide = hero;
    if (slide != null) {
      final art = slide.context.findRenderObject() as RenderBox;
      final top = art.localToGlobal(Offset.zero, ancestor: box).dy;
      behindHero = top + art.size.height > 0;
      // Tall windows can show several rows even at scroll offset zero.
      if (top >= -.5 || top + art.size.height > center.dy) {
        _setHeroVisible(true);
        selected = null;
        final blur = slide.blur;
        if (blur != null && _source?.target != blur) _show(blur, blur.clone());
        return;
      }
    }
    _setHeroVisible(behindHero);
    if (_settle != null) return;
    _PosterBox? best;
    double dy = double.infinity, dx = double.infinity;
    for (final card in cards) {
      if (!card.hasSize || !card.attached) continue;
      final rect = card.localToGlobal(Offset.zero, ancestor: box) & card.size;
      if (!viewport.overlaps(rect)) continue;
      final vertical = math.max(
        0.0,
        (rect.center.dy - center.dy).abs() - rect.height / 2,
      );
      final horizontal = card.focused
          ? -1.0
          : (rect.center.dx - center.dx).abs();
      if (vertical < dy || vertical == dy && horizontal < dx) {
        best = card;
        dy = vertical;
        dx = horizontal;
      }
    }
    selected = best;
    final image = best?.frame;
    // A miss leaves this page's last good wash in place, never a blank flash.
    if (image != null && image != _source?.target) {
      _show(image, _blurPoster(image));
    }
  }

  bool _heroVisible = true;
  void _setHeroVisible(bool value) {
    if (_heroVisible != value) setState(() => _heroVisible = value);
  }

  void _releasePrevious() {
    _previous?.dispose();
    _previous = null;
  }

  void _show(ui.Image source, ui.Image next) {
    _source = WeakReference(source);
    _releasePrevious();
    _previous = _current;
    _current = next;
    if (_previous != null && !_reduced) {
      _fade.forward(from: 0);
    } else {
      _fade.value = 1;
      _releasePrevious();
    }
    setState(() {});
  }

  @override
  void dispose() {
    _settle?.cancel();
    _fade.dispose();
    _current?.dispose();
    _releasePrevious();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = context.palette.bg;
    final solid = MediaQuery.highContrastOf(context);
    final light = Theme.of(context).brightness == Brightness.light;
    final tint = bg.withValues(
      alpha: solid
          ? 1
          : light
          ? .83
          : .79,
    );
    schedule();
    final layer = CustomPaint(
      key: const ValueKey('home-backdrop'),
      painter: _BackdropPainter(this, tint),
    );
    final image = _current;
    // While the hero is visible it owns the glass scene. Once it leaves,
    // lenses can use the same cover crop as the fixed background instead.
    final background = !_heroVisible && context.isGlass && image != null
        ? GlassArtwork(image: image, child: layer)
        : layer;
    return ColoredBox(
      color: bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(child: IgnorePointer(child: background)),
          NotificationListener<ScrollNotification>(
            onNotification: _scroll,
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

class _BackdropPainter extends CustomPainter {
  _BackdropPainter(this.page, this.tint)
    : current = page._current,
      super(repaint: page._fade);
  final _HomeBackdropState page;
  final ui.Image? current;
  final Color tint;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || tint.a == 1 || current == null) return;
    final bounds = Offset.zero & size;
    final old = page._previous;
    final opacity = old == null
        ? 1.0
        : AppMotion.ease.transform(page._fade.value);
    if (old != null) _paintCover(canvas, bounds, old);
    paintImage(
      canvas: canvas,
      rect: bounds,
      image: current!,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.low,
      opacity: opacity,
    );
    canvas.drawRect(bounds, Paint()..color = tint);
  }

  @override
  bool shouldRepaint(_BackdropPainter oldDelegate) =>
      current != oldDelegate.current || tint != oldDelegate.tint;
}

/// Passive focus observer around the existing card. Never react to hover.
class _PosterAnchor extends StatefulWidget {
  const _PosterAnchor({required this.child});
  final Widget child;
  @override
  State<_PosterAnchor> createState() => _PosterAnchorState();
}

class _PosterAnchorState extends State<_PosterAnchor> {
  final _node = FocusNode(canRequestFocus: false, skipTraversal: true);
  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = context.findAncestorStateOfType<_HomeBackdropState>()!;
    return Focus(
      focusNode: _node,
      skipTraversal: true,
      canRequestFocus: false,
      includeSemantics: false,
      onFocusChange: (_) => page.schedule(),
      child: _PosterProbe(page, _node, widget.child),
    );
  }
}

class _PosterProbe extends SingleChildRenderObjectWidget {
  const _PosterProbe(this.page, this.node, Widget child) : super(child: child);
  final _HomeBackdropState page;
  final FocusNode node;
  @override
  _PosterBox createRenderObject(BuildContext context) => _PosterBox(page, node);
}

class _PosterBox extends RenderProxyBox {
  _PosterBox(this.page, this.node);
  final _HomeBackdropState page;
  final FocusNode node;
  bool get focused => node.hasFocus;

  // Read only the selected card's decoded frame after layout. This includes
  // WatchArtwork's snapshot/Emby fallback, not labels or a screen capture.
  ui.Image? get frame {
    ui.Image? result;
    void visit(RenderObject object) {
      if (result != null) return;
      if (object is RenderImage) {
        result = object.image;
      } else {
        object.visitChildren(visit);
      }
    }

    visitChildren(visit);
    return result;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    page.cards.add(this);
    page.schedule();
  }

  @override
  void detach() {
    page.cards.remove(this);
    if (page.selected == this) {
      page.selected = null;
      page.schedule();
    }
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    if (page.selected == this) page.schedule();
  }
}
