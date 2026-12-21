part of 'netflix_home_view.dart';

class _HomeRail extends StatefulWidget {
  const _HomeRail({
    super.key,
    required this.title,
    required this.gutter,
    required this.count,
    required this.cardBuilder,
    this.landscape = false,
    this.onViewAll,
    this.glass = false,
    this.hasMore = false,
    this.loadingMore = false,
    this.onLoadMore,
  });
  final String title;
  final double gutter;
  final bool landscape, glass, hasMore, loadingMore;
  final int count;
  final Widget Function(BuildContext, int, _HomeDecode) cardBuilder;
  final VoidCallback? onViewAll;
  final VoidCallback? onLoadMore;

  @override
  State<_HomeRail> createState() => _HomeRailState();
}

class _HomeRailState extends State<_HomeRail> {
  final _scroll = ScrollController();
  bool _pendingLoad = false;
  double? _pendingAdvance;

  @override
  void didUpdateWidget(_HomeRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.count != oldWidget.count ||
        widget.loadingMore != oldWidget.loadingMore ||
        widget.hasMore != oldWidget.hasMore) {
      _pendingLoad = false;
    }
    if (widget.count > oldWidget.count && _pendingAdvance != null) {
      final delta = _pendingAdvance!;
      _pendingAdvance = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _page(delta);
      });
    } else if (!widget.hasMore ||
        (oldWidget.loadingMore && !widget.loadingMore)) {
      _pendingAdvance = null;
    }
  }

  void _requestMore({double? advanceStep}) {
    if (!widget.hasMore ||
        widget.loadingMore ||
        _pendingLoad ||
        widget.onLoadMore == null) {
      return;
    }
    _pendingLoad = true;
    if (advanceStep != null) _pendingAdvance = advanceStep;
    widget.onLoadMore!();
  }
  void _page(double delta) {
    if (!_scroll.hasClients) return;
    final target = (_scroll.offset + delta).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    if (AppMotion.reduced(context)) {
      _scroll.jumpTo(target);
    } else {
      unawaited(
        _scroll.animateTo(
          target,
          duration: AppMotion.rowScroll,
          curve: AppMotion.ease,
        ),
      );
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final width = bounds.maxWidth;
      final gap = widget.glass ? GlassTokens.gap(width) : AppSpacing.lg;
      final available = width - 2 * widget.gutter;
      final targetWidth = widget.landscape ? 224.0 : 156.0;
      final columns = widget.glass
          ? GlassTokens.columns(width, wide: widget.landscape)
          : math.max(1, ((available + gap) / (targetWidth + gap)).round());
      final cardWidth = (available - (columns - 1) * gap) / columns;
      final maxScroll = (widget.count - columns) * (cardWidth + gap);
      final ratio = widget.landscape
          ? 9 / 16
          : widget.glass
          ? 3 / 2
          : 8 / 5;
      final imageHeight = cardWidth * ratio;
      final decodeWidth = widget.glass
          ? cardWidth
          : (targetWidth + gap) * 1.5 - gap;
      final decode = _homeDecodeFor(
        context,
        Size(decodeWidth, decodeWidth * ratio),
        cover: true,
      );
      final captionHeight = widget.glass
          ? (widget.count > 0
                ? _GlassCardData(width, '').captionHeight(context)
                : 0.0)
          : _captionExtent(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: widget.gutter),
            child: Row(
              spacing: AppSpacing.md,
              children: [
                if (widget.glass && widget.landscape)
                  ExcludeSemantics(
                    child: Icon(
                      Icons.history_rounded,
                      size: 22,
                      color: context.palette.ink,
                    ),
                  ),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.palette.t1,
                        fontSize: widget.glass
                            ? (width * .0156).clamp(20.0, 30.0)
                            : AppType.h2,
                        height: widget.glass ? 1.32 : 1.33,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                if (widget.onViewAll != null)
                  Semantics(
                    button: true,
                    excludeSemantics: true,
                    label: '查看全部 ${widget.title}',
                    onTap: widget.onViewAll,
                    child: _HomeMore(onTap: widget.onViewAll!),
                  ),
                if (maxScroll > 0 || widget.hasMore)
                  ListenableBuilder(
                    listenable: _scroll,
                    builder: (context, _) {
                      final offset = _scroll.hasClients ? _scroll.offset : 0.0;
                      final step = (cardWidth + gap) * columns;
                      final canAdvance = offset < maxScroll - .5;
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _HomeIcon(
                            tooltip: '向左滚动',
                            icon: Icons.chevron_left_rounded,
                            size: 32,
                            onTap: offset > .5 ? () => _page(-step) : null,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          _HomeIcon(
                            tooltip: canAdvance ? '向右滚动' : '加载更多',
                            icon: Icons.chevron_right_rounded,
                            size: 32,
                            onTap: canAdvance
                                ? () {
                                    _page(step);
                                    if (offset + step >=
                                        maxScroll - (cardWidth + gap) * 2) {
                                      _requestMore();
                                    }
                                  }
                                : widget.hasMore && !widget.loadingMore
                                ? () => _requestMore(advanceStep: step)
                                : null,
                          ),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
          SizedBox(
            height: widget.glass ? (width >= 1600 ? 12 : 6) : AppSpacing.xs,
          ),
          if (widget.count == 0)
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: widget.gutter,
                vertical: AppSpacing.md,
              ),
              child: Row(
                spacing: AppSpacing.sm,
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      Icons.history_rounded,
                      size: 20,
                      color: context.palette.t3,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      '暂无可继续观看的影片',
                      style: TextStyle(
                        fontSize: AppType.body,
                        color: context.palette.t2,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            SizedBox(
              height: imageHeight + captionHeight + (widget.glass ? 16 : 18),
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification.metrics.axis == Axis.horizontal &&
                      (notification is ScrollUpdateNotification ||
                          notification is ScrollEndNotification) &&
                      notification.metrics.extentAfter <=
                          (cardWidth + gap) * 2) {
                    _requestMore();
                  }
                  return false;
                },
                child: ListView.builder(
                  key: PageStorageKey(('home-rail-offset', widget.key)),
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  primary: false,
                  itemExtent: cardWidth + gap,
                  padding: EdgeInsets.fromLTRB(
                    widget.gutter,
                    widget.glass ? 6 : 8,
                    math.max(0.0, widget.gutter - gap),
                    10,
                  ),
                  itemCount: widget.count + (widget.loadingMore ? 1 : 0),
                  addSemanticIndexes: false,
                  itemBuilder: (context, i) => Padding(
                    padding: EdgeInsets.only(right: gap),
                    child: i == widget.count
                        ? _HomeRailLoadingTile(imageHeight: imageHeight)
                        : IndexedSemantics(
                            index: i,
                            child: _PosterAnchor(
                              child: widget.cardBuilder(context, i, decode),
                            ),
                          ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _HomeRailLoadingTile extends StatelessWidget {
  const _HomeRailLoadingTile({required this.imageHeight});

  final double imageHeight;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: imageHeight,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: p.s2.withValues(alpha: .6),
              borderRadius: BorderRadius.circular(AppRadii.sm),
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: p.t2,
                    ),
                  ),
                  Text(
                    '加载更多…',
                    style: TextStyle(fontSize: AppType.caption, color: p.t2),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _HomeCard extends StatefulWidget {
  const _HomeCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.action,
    required this.icon,
    required this.artwork,
    required this.onTap,
    this.score,
    this.progress,
    this.titleLeading,
    this.glassData,
    this.tags,
  });
  final String title, subtitle, action;
  final IconData icon;
  final Widget artwork;
  final Widget? titleLeading;
  final String? score;
  final double? progress;
  final VoidCallback onTap;
  final _GlassCardData? glassData;
  final EmbyPosterTags? tags;

  @override
  State<_HomeCard> createState() => _HomeCardState();
}

double _captionExtent(BuildContext context) {
  final scale = MediaQuery.textScalerOf(context);
  return 8 +
      (scale.scale(AppType.label) * 1.4).ceilToDouble() +
      (scale.scale(AppType.caption) * 1.5).ceilToDouble();
}

class _HomeMore extends StatelessWidget {
  const _HomeMore({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => FocusOutline(
    radius: AppRadii.pill,
    child: TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: context.palette.t2,
        textStyle: context.isGlass
            ? Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 14)
            : const TextStyle(
                fontSize: AppType.label,
                fontWeight: FontWeight.w500,
              ),
        padding: const EdgeInsets.only(left: 10, right: 6),
        minimumSize: Size(32, context.isGlass ? 36 : 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [Text('查看全部'), Icon(Icons.chevron_right_rounded, size: 15)],
      ),
    ),
  );
}

const _homeImagePad = TextHeightBehavior(
  applyHeightToFirstAscent: true,
  applyHeightToLastDescent: true,
);

StrutStyle _homeCardStrut(double size, double height) => StrutStyle(
  fontFamily: AppType.family,
  fontFamilyFallback: AppType.fallback,
  fontSize: size,
  height: height,
  forceStrutHeight: true,
);

class _HomeCardState extends State<_HomeCard> {
  bool _hover = false, _focus = false;
  @override
  Widget build(BuildContext context) {
    final p = context.palette,
        active = _focus || _hover,
        progress = widget.progress;
    final radius = BorderRadius.circular(AppRadii.sm);
    final captionHeight = _captionExtent(context);
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: '${widget.action} ${widget.title}',
      value: _taggedSubtitle(widget.tags, widget.subtitle),
      onTap: widget.onTap,
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: radius,
        onHover: (v) => setState(() => _hover = v),
        onFocusChange: (v) => setState(() => _focus = v),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        mouseCursor: SystemMouseCursors.click,
        child: widget.glassData != null
            ? _GlassCardBody(widget, widget.glassData!, _hover, active)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        boxShadow: AppShadows.level1(
                          Theme.of(context).brightness,
                        ),
                      ),
                      child: CustomPaint(
                        foregroundPainter: active ? _InnerRing(p.focus) : null,
                        child: ClipRRect(
                          borderRadius: radius,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              AnimatedScale(
                                scale: _hover && !AppMotion.reduced(context)
                                    ? 1.03
                                    : 1,
                                duration: AppMotion.durationOf(
                                  context,
                                  _hover ? AppMotion.enter : AppMotion.exit,
                                ),
                                curve: AppMotion.ease,
                                child: widget.artwork,
                              ),
                              if (active)
                                Center(
                                  child: DecoratedBox(
                                    decoration: const BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: AppOverlay.foreground,
                                    ),
                                    child: SizedBox.square(
                                      dimension: 44,
                                      child: Icon(
                                        widget.icon,
                                        color: AppOverlay.ink,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                                ),
                              if (widget.tags case final tags?)
                                Positioned(
                                  top: AppSpacing.sm,
                                  left: AppSpacing.sm,
                                  child: tags,
                                ),
                              if (widget.score != null &&
                                  widget.score!.trim().isNotEmpty &&
                                  widget.score!.trim() != '0' &&
                                  widget.score!.trim() != '0.0')
                                Positioned(
                                  top: AppSpacing.sm,
                                  left: AppSpacing.sm,
                                  right: AppSpacing.sm,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: AppOverlay.chip,
                                        borderRadius: BorderRadius.circular(
                                          AppRadii.xs,
                                        ),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.star_rounded,
                                              color: AppOverlay.star,
                                              size: 14,
                                            ),
                                            const SizedBox(width: 3),
                                            Flexible(
                                              child: Text(
                                                widget.score!,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  color: AppOverlay.foreground,
                                                  fontSize: AppType.caption,
                                                  fontFeatures: AppType.numbers,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (progress != null)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  child: LinearProgressIndicator(
                                    value: progress,
                                    minHeight: 3,
                                    color: p.ink,
                                    backgroundColor: AppOverlay.track,
                                    stopIndicatorRadius: 0,
                                    borderRadius: BorderRadius.zero,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: captionHeight,
                    child: Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (widget.titleLeading case final leading?)
                                leading,
                              Expanded(
                                child: Text(
                                  widget.title,
                                  strutStyle: _homeCardStrut(
                                    AppType.label,
                                    1.4,
                                  ),
                                  textHeightBehavior: _homeImagePad,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: p.t1,
                                    fontWeight: FontWeight.w500,
                                    fontSize: AppType.label,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (widget.subtitle.isNotEmpty)
                            Text(
                              widget.subtitle,
                              strutStyle: _homeCardStrut(AppType.caption, 1.5),
                              textHeightBehavior: _homeImagePad,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.t3,
                                fontSize: AppType.caption,
                                height: 1.5,
                                fontFeatures: AppType.numbers,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _InnerRing extends CustomPainter {
  const _InnerRing(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(1);
    if (rect.isEmpty) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(AppRadii.sm - 1)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_InnerRing oldDelegate) => color != oldDelegate.color;
}

class _HomeIcon extends StatelessWidget {
  const _HomeIcon({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.over = false,
    this.size = 36,
  });
  final String tooltip;
  final IconData icon;
  final bool over;
  final double size;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SizedBox.square(
      dimension: size,
      child: Overlay.wrap(
        clipBehavior: Clip.none,
        child: FocusOutline(
          radius: AppRadii.pill,
          color: over ? AppPalette.dark.focus : p.focus,
          child: IconButton(
            tooltip: tooltip,
            icon: Icon(icon, size: size == 28 ? 17.5 : 18.75),
            onPressed: onTap,
            style: ButtonStyle(
              animationDuration: Duration.zero,
              padding: const WidgetStatePropertyAll(EdgeInsets.zero),
              fixedSize: WidgetStatePropertyAll(Size.square(size)),
              minimumSize: WidgetStatePropertyAll(Size.square(size)),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: WidgetStatePropertyAll(
                onTap == null
                    ? (over ? AppOverlay.buffer : p.t3)
                    : (over ? AppOverlay.foreground : p.t2),
              ),
              backgroundColor: WidgetStateProperty.fromMap({
                WidgetState.hovered: over ? AppOverlay.fillHover : p.s3,
                WidgetState.any: over ? AppOverlay.fill : Colors.transparent,
              }),
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
              shape: const WidgetStatePropertyAll(CircleBorder()),
              side: over
                  ? const WidgetStatePropertyAll(
                      BorderSide(color: AppOverlay.line),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
