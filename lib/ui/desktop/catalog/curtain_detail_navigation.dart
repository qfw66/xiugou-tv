part of 'vod_detail_dialog.dart';

enum _DetailSection {
  episodes('选集'),
  sites('其他站点'),
  cast('演职员'),
  comments('短评'),
  recommendations('相似推荐');

  const _DetailSection(this.label);
  final String label;
}

class _DetailContent extends StatelessWidget {
  const _DetailContent({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: context.isGlass ? double.infinity : 1120),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}

class _DetailSectionHeading extends StatelessWidget {
  const _DetailSectionHeading({required this.title, this.caption});

  final String title;
  final String? caption;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 32),
      child: Row(
        spacing: 12,
        children: [
          Flexible(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: context.isGlass
                      ? MediaQuery.sizeOf(context).width <= 720
                            ? 20
                            : MediaQuery.sizeOf(context).width <= 979
                            ? 22
                            : MediaQuery.sizeOf(context).width < 1600
                            ? 26
                            : 30
                      : AppType.h2,
                  height: 1.35,
                  fontWeight: FontWeight.w600,
                  color: context.palette.t1,
                ),
              ),
            ),
          ),
          if (caption case final text?)
            Flexible(
              flex: 5,
              child: Text(
                text,
                style: TextStyle(
                  fontSize: AppType.caption,
                  height: 1.5,
                  color: context.palette.t3,
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// The page owns one vertical scroll position. The tab strip starts below the
/// hero and sticks below the native caption bar, not on top of its drag zone.
class _DetailNavigation extends StatefulWidget {
  const _DetailNavigation({
    required this.windowBack,
    required this.onArtworkOffset,
    required this.insets,
    required this.siteCount,
    required this.hero,
    required this.sections,
    this.viewState,
  });
  final bool windowBack;
  final ValueChanged<double?> onArtworkOffset;
  final EdgeInsets insets;
  final int siteCount;
  final Widget hero;
  final Map<_DetailSection, Widget> sections;
  final VodDetailViewState? viewState;

  @override
  State<_DetailNavigation> createState() => _DetailNavigationState();
}

class _DetailNavigationState extends State<_DetailNavigation> {
  late final _scroll = ScrollController(
    initialScrollOffset: widget.viewState?._scroll ?? 0,
    keepScrollOffset: false,
  );
  final _tabsScroll = ScrollController();
  final _viewKey = GlobalKey();
  final _heroKey = GlobalKey();
  final _anchors = {
    for (final section in _DetailSection.values) section: GlobalKey(),
  };
  _DetailSection _active = _DetailSection.episodes;
  _DetailSection? _requested;
  double? _heroHeight;

  double get _chromeHeight => _detailChromeHeight(context);
  bool _reportedArtwork = true;
  bool _artworkUpdatePending = false;
  bool _heroMeasurePending = false;
  late double _lastArtworkOffset = widget.viewState?._scroll ?? 0;
  bool get _overArtwork => _offset <= (_heroHeight ?? 360) - _chromeHeight;
  double get _tabHeight => context.isGlass
      ? (MediaQuery.textScalerOf(context).scale(15) * 1.5).ceil() + 40.0
      : math.max(
    41,
    MediaQuery.textScalerOf(context).scale(AppType.body) * 1.5 + 12,
  );
  double get _offset => _scroll.hasClients ? _scroll.offset : 0;

  @override
  void initState() {
    super.initState();
    if (widget.viewState case final state?) {
      _active = state._section;
      _scroll.addListener(() => state._scroll = _offset);
    }
    _scroll.addListener(_syncArtwork);
    _measureHero();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _tabsScroll.dispose();
    super.dispose();
  }

  void _measureHero() {
    if (_heroMeasurePending) return;
    _heroMeasurePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _heroMeasurePending = false;
      if (!mounted) return;
      final height = _heroKey.currentContext?.size?.height;
      if (height != null && _heroHeight != height) {
        setState(() => _heroHeight = height);
        _syncArtwork();
      }
    });
  }

  void _syncArtwork() {
    if (!widget.windowBack || _artworkUpdatePending) return;
    if (_overArtwork == _reportedArtwork &&
        (!_overArtwork || (_offset - _lastArtworkOffset).abs() < 4)) {
      return;
    }
    // Position and visibility must describe the same frame, even on rapid reversals.
    _artworkUpdatePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _artworkUpdatePending = false;
      if (!mounted || !widget.windowBack) return;
      final visible = _overArtwork;
      if (visible != _reportedArtwork) {
        _reportedArtwork = visible;
        DetailArtworkChanged(visible).dispatch(context);
      }
      _lastArtworkOffset = _offset;
      widget.onArtworkOffset(visible ? _offset : null);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  double? _top(BuildContext? target) {
    final child = target?.findRenderObject();
    final viewport = _viewKey.currentContext?.findRenderObject();
    if (child is! RenderBox ||
        viewport == null ||
        !child.attached ||
        !child.hasSize) {
      return null;
    }
    return child.localToGlobal(Offset.zero, ancestor: viewport).dy;
  }

  double _clamp(double target) => target.clamp(
    _scroll.position.minScrollExtent,
    _scroll.position.maxScrollExtent,
  );

  Future<void> _jumpTo(_DetailSection section) async {
    if (!_scroll.hasClients) return;
    final top = _top(_anchors[section]!.currentContext);
    if (top == null) return;
    setState(() {
      _active = section;
      widget.viewState?._section = section;
      _requested = section;
    });
    final target = _clamp(_offset + top - _chromeHeight - _tabHeight - 4);
    if (AppMotion.reduced(context)) {
      _scroll.jumpTo(target);
    } else {
      await _scroll.animateTo(
        target,
        duration: AppMotion.rowScroll,
        curve: AppMotion.ease,
      );
    }
    if (_requested == section) _requested = null;
  }

  bool _onScrollEnd(ScrollEndNotification event) {
    if (event.depth != 0 || _requested != null) return false;
    final threshold = _chromeHeight + _tabHeight + (context.isGlass ? 22 : AppSpacing.xl);
    var section = _DetailSection.episodes;
    for (final candidate in widget.sections.keys) {
      if ((_top(_anchors[candidate]!.currentContext) ?? double.infinity) <=
          threshold) {
        section = candidate;
      }
    }
    if (context.isGlass && event.metrics.extentAfter <= 1 && event.metrics.extentBefore > 0) {
      section = widget.sections.keys.last;
    }
    if (_active != section) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _requested == null) {
          setState(() => _active = section);
          widget.viewState?._section = section;
        }
      });
    }
    return false;
  }

  void _scrollOverTabs(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.scrollDelta.dx != 0 ||
        !_scroll.hasClients) {
      return;
    }
    final position = _scroll.position;
    final dy = event.scrollDelta.dy;
    if (dy == 0 ||
        (dy > 0 ? position.extentAfter == 0 : position.extentBefore == 0)) {
      return;
    }
    // Inner horizontal handling registers first; when it has no room the page can scroll.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      position.pointerScroll(dy);
      event.respond(allowPlatformDefault: false);
    });
  }

  void _focusInView(
    FocusNode node, {
    double? alignment,
    ScrollPositionAlignmentPolicy? alignmentPolicy,
    Duration? duration,
    Curve? curve,
  }) {
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
      node,
      alignment: alignment,
      alignmentPolicy: alignmentPolicy,
      duration: duration,
      curve: curve,
    );
    final focusContext = node.context;
    if (focusContext == null) return;
    final withinTabs =
        Scrollable.maybeOf(
          focusContext,
          axis: Axis.horizontal,
        )?.widget.controller ==
        _tabsScroll;
    final withinPage =
        Scrollable.maybeOf(
          focusContext,
          axis: Axis.vertical,
        )?.widget.controller ==
        _scroll;
    if (!withinTabs && !withinPage) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !node.hasFocus || !_scroll.hasClients) return;
      if (withinTabs) {
        final heroHeight = _heroHeight;
        final viewport = _viewKey.currentContext?.size?.height;
        if (heroHeight != null && viewport != null) {
          final target = _clamp(
            heroHeight + _tabHeight + AppSpacing.xs - viewport,
          );
          if (target > _offset) _scroll.jumpTo(target);
        }
        return;
      }
      final top = _top(node.context);
      if (top == null) return;
      final tabsPinned =
          (_heroHeight ?? double.infinity) - _offset <= _chromeHeight;
      final visibleTop =
          _chromeHeight + (tabsPinned ? _tabHeight : 0) + AppSpacing.xs;
      if (top < visibleTop) {
        final target = _clamp(_offset + top - visibleTop);
        if (target != _offset) _scroll.jumpTo(target);
      }
    });
  }

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    policy: OrderedTraversalPolicy(requestFocusCallback: _focusInView),
    // The thumb must paint and hit-test above the pinned tab strip.
    child: Scrollbar(
      controller: _scroll,
      interactive: true,
      notificationPredicate: (event) =>
          event.depth == 0 && event.metrics.axis == Axis.vertical,
      child: _buildViewport(context),
    ),
  );

  Widget _buildViewport(BuildContext context) => Stack(
    key: _viewKey,
    fit: StackFit.expand,
    children: [
      NotificationListener<ScrollEndNotification>(
        onNotification: _onScrollEnd,
        child: _pageScroll(
          context,
          Column(
            children: [
              FocusTraversalOrder(
                order: const NumericFocusOrder(1),
                child: NotificationListener<SizeChangedLayoutNotification>(
                  onNotification: (_) {
                    _measureHero();
                    return false;
                  },
                  child: RepaintBoundary(
                    child: SizeChangedLayoutNotifier(
                      key: _heroKey,
                      child: widget.hero,
                    ),
                  ),
                ),
              ),
              SizedBox(height: _tabHeight),
              Padding(
                padding: widget.insets.copyWith(bottom: context.isGlass ? 54 : AppSpacing.page),
                child: _DetailContent(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final entry in widget.sections.entries)
                        FocusTraversalOrder(
                          order: NumericFocusOrder(3.0 + entry.key.index),
                          child: Padding(
                            key: _anchors[entry.key],
                            padding: context.isGlass
                                ? const EdgeInsets.only(top: 24, bottom: 20)
                                : const EdgeInsets.only(top: 20),
                            child: RepaintBoundary(
                              child: KeyedSubtree(
                                key: ValueKey(
                                  'curtain-detail-section-${entry.key.name}',
                                ),
                                child: entry.value,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      if (!widget.windowBack)
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: _chromeHeight,
          child: IgnorePointer(
            child: ListenableBuilder(
              listenable: _scroll,
              builder: (context, _) => _overArtwork
                  ? const SizedBox.shrink()
                  : ColoredBox(
                      key: const ValueKey('curtain-detail-solid-chrome'),
                      color: context.palette.bg,
                    ),
            ),
          ),
        ),
      ListenableBuilder(
        listenable: _scroll,
        child: FocusTraversalOrder(
          order: const NumericFocusOrder(2),
          child: Listener(onPointerSignal: _scrollOverTabs, child: _tabs()),
        ),
        builder: (context, child) => Positioned(
          top: math.max(_chromeHeight, (_heroHeight ?? 360) - _offset),
          left: 0,
          right: 0,
          height: _tabHeight,
          child: child!,
        ),
      ),
      if (!widget.windowBack)
        Positioned(
          top: (_chromeHeight - 36) / 2,
          left: 12,
          child: FocusTraversalOrder(
            order: const NumericFocusOrder(0),
            child: FocusOutline(
              radius: AppRadii.pill,
              child: ListenableBuilder(
                listenable: _scroll,
                builder: (context, _) => IconButton(
                  style: IconButton.styleFrom(
                    fixedSize: const Size.square(36),
                    visualDensity: VisualDensity.standard,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    animationDuration: Duration.zero,
                    foregroundColor: _overArtwork
                        ? AppOverlay.foreground
                        : context.palette.t1,
                  ),
                  icon: const Icon(Icons.arrow_back_rounded, size: 18),
                  tooltip: '返回',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
          ),
        ),
    ],
  );

  Widget _pageScroll(BuildContext context, Widget child) {
    final behavior = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: behavior.copyWith(scrollbars: false),
      child: SingleChildScrollView(
        key: const ValueKey('curtain-detail-scroll'),
        controller: _scroll,
        child: ScrollConfiguration(behavior: behavior, child: child),
      ),
    );
  }

  Widget _tabs() {
    final p = context.palette;
    final active = widget.sections.containsKey(_active)
        ? _active
        : _DetailSection.episodes;
    final glass = context.isGlass;
    final strip = DecoratedBox(
      key: const ValueKey('curtain-detail-anchors'),
      decoration: BoxDecoration(
        color: glass
            ? p.bg.withValues(
                alpha: p.brightness == Brightness.light ? .92 : .88,
              )
            : p.bg,
      ),
      child: Padding(
        padding: widget.insets,
        child: _DetailContent(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: ColoredBox(
                  key: const ValueKey('curtain-detail-tab-line'),
                  color: p.line,
                  child: const SizedBox(height: 1),
                ),
              ),
              HorizontalScrollArea(
                controller: _tabsScroll,
                child: SingleChildScrollView(
                  key: widget.viewState == null ? null : const PageStorageKey('tabs'),
                  controller: _tabsScroll,
                  scrollDirection: Axis.horizontal,
                  dragStartBehavior: DragStartBehavior.down,
                  child: Row(
                    spacing: glass ? 4 : 28,
                    children: [
                      for (final section in widget.sections.keys)
                        _tab(section, active: section == active),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return RepaintBoundary(child: strip);
  }

  Widget _tab(_DetailSection section, {required bool active}) {
    final p = context.palette;
    final glass = context.isGlass;
    final width = MediaQuery.sizeOf(context).width;
    return Semantics(
      selected: active,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          FocusOutline(
            radius: glass ? AppRadii.pill : AppRadii.xs,
            child: TextButton(
              key: ValueKey('curtain-detail-anchor-${section.name}'),
              onPressed: () => _jumpTo(section),
              style:
                  TextButton.styleFrom(
                    animationDuration: Duration.zero,
                    visualDensity: VisualDensity.standard,
                    padding: glass
                        ? EdgeInsets.symmetric(horizontal: width <= 575 ? 9 : (width <= 850 ? 13 : 17))
                        : EdgeInsets.zero,
                    shape: glass ? const StadiumBorder() : null,
                    side: glass && active ? BorderSide(color: p.line) : null,
                    backgroundColor: glass && active ? GlassTokens.wash(context) : null,
                    overlayColor: glass ? p.ink : Colors.transparent,
                    minimumSize: Size(32, _tabHeight - (glass ? 22 : 1)),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: TextStyle(
                      fontFamily: glass ? AppType.family : null,
                      fontFamilyFallback: glass ? AppType.fallback : null,
                      fontSize: glass ? (width <= 575 ? 13 : 15) : AppType.body,
                      fontWeight: glass && !active ? FontWeight.w500 : FontWeight.w600,
                      height: 1.5,
                    ),
                  ).copyWith(
                    foregroundColor: WidgetStateProperty.fromMap({
                      WidgetState.hovered: p.t1,
                      WidgetState.any: active ? p.t1 : p.t2,
                    }),
                  ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Text(section.label),
                  if (section == _DetailSection.sites && widget.siteCount > 0)
                    Text(
                      '${widget.siteCount}',
                      key: const ValueKey('curtain-detail-site-count'),
                      style: TextStyle(
                        color: p.t3,
                        fontSize: AppType.caption,
                        fontWeight: FontWeight.w500,
                        fontFeatures: AppType.numbers,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (active && !glass)
            Positioned(
              bottom: 0,
              child: IgnorePointer(
                child: SizedBox(
                  key: const ValueKey('curtain-detail-tab-mark'),
                  width: 20,
                  height: 2,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: p.ink,
                      borderRadius: BorderRadius.circular(AppRadii.hairline),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
