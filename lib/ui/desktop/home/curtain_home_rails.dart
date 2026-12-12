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
  });
  final String title;
  final double gutter;
  final bool landscape;
  final int count;
  final Widget Function(BuildContext, int, _HomeDecode) cardBuilder;
  final VoidCallback? onViewAll;
  @override
  State<_HomeRail> createState() => _HomeRailState();
}

class _HomeRailState extends State<_HomeRail> {
  final _scroll = ScrollController();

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
      const gap = AppSpacing.lg;
      final available = bounds.maxWidth - 2 * widget.gutter;
      final targetWidth = widget.landscape ? 224 : 156;
      final columns = math.max(
        1,
        ((available + gap) / (targetWidth + gap)).round(),
      );
      final w = (available - (columns - 1) * gap) / columns;
      final maxScroll = (widget.count - columns) * (w + gap);
      final imageHeight = w * (widget.landscape ? 9 / 16 : 8 / 5);
      // Upper bound of the rounded column grid. Resize the card, not its decoder.
      final decodeWidth = (targetWidth + gap) * 1.5 - gap;
      final decode = _homeDecodeFor(
        context,
        Size(decodeWidth, decodeWidth * (widget.landscape ? 9 / 16 : 8 / 5)),
        cover: true,
      );
      final captionHeight = _captionExtent(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: widget.gutter),
            child: Row(
              spacing: AppSpacing.md,
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.palette.t1,
                        fontSize: AppType.h2,
                        height: 1.33,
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
                if (maxScroll > 0)
                  ListenableBuilder(
                    listenable: _scroll,
                    builder: (context, _) {
                      final offset = _scroll.hasClients ? _scroll.offset : 0.0;
                      final step = (w + gap) * columns;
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
                            tooltip: '向右滚动',
                            icon: Icons.chevron_right_rounded,
                            size: 32,
                            onTap: offset < maxScroll - .5
                                ? () => _page(step)
                                : null,
                          ),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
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
              height: imageHeight + captionHeight + 18,
              child: ListView.builder(
                key: PageStorageKey(('home-rail-offset', widget.key)),
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                primary: false,
                // 固定步长，未布局的末页与已布局的首屏使用同一滚动范围。
                itemExtent: w + gap,
                padding: EdgeInsets.fromLTRB(
                  widget.gutter,
                  8,
                  math.max(0.0, widget.gutter - gap),
                  10,
                ),
                itemCount: widget.count,
                addSemanticIndexes: false,
                itemBuilder: (context, i) => Padding(
                  padding: const EdgeInsets.only(right: gap),
                  child: IndexedSemantics(
                    index: i,
                    child: widget.cardBuilder(context, i, decode),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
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
  });
  final String title, subtitle, action;
  final IconData icon;
  final Widget artwork;
  final Widget? titleLeading;
  final String? score;
  final double? progress;
  final VoidCallback onTap;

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
        textStyle: const TextStyle(
          fontSize: AppType.label,
          fontWeight: FontWeight.w500,
        ),
        padding: const EdgeInsets.only(left: 10, right: 6),
        minimumSize: const Size(32, 32),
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
      value: widget.subtitle,
      onTap: widget.onTap,
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: radius,
        onHover: (v) => setState(() => _hover = v),
        onFocusChange: (v) => setState(() => _focus = v),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        mouseCursor: SystemMouseCursors.click,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  boxShadow: AppShadows.level1(Theme.of(context).brightness),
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
                        if (active && widget.score?.isNotEmpty == true)
                          Positioned(
                            top: AppSpacing.sm,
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
                        if (widget.titleLeading case final leading?) leading,
                        Expanded(
                          child: Text(
                            widget.title,
                            strutStyle: _homeCardStrut(AppType.label, 1.4),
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
