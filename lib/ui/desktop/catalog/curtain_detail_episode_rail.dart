part of 'vod_detail_dialog.dart';

typedef _EpisodePoster = ({String title, List<String> urls, ImageProvider? provider});

typedef _EpisodeCardEntry = ({
  int index,
  int? number,
  String label,
  String? sizeLabel,
  bool includesNumber,
  String? still,
  ImageProvider? nativeImage,
  bool played,
  _EpisodePoster poster,
  bool current,
  HistoryRecord? record,
  bool skeleton,
});

typedef _EpisodeThumbWindow = ({
  ScrollController scroll,
  double start,
  double stride,
  double viewportWidth,
});

class _DetailEpisodeRail extends StatefulWidget {
  const _DetailEpisodeRail({
    super.key,
    required this.entries,
    required this.onPlay,
    this.initialIndex,
    this.initialOffset,
    this.onScroll,
    this.stillImage,
    this.emptySkeletonCount = 0,
  });

  final List<_EpisodeCardEntry> entries;
  final ValueChanged<int> onPlay;
  final int? initialIndex;
  final double? initialOffset;
  final ValueChanged<double>? onScroll;
  final ImageProvider Function(String)? stillImage;
  final int emptySkeletonCount;

  @override
  State<_DetailEpisodeRail> createState() => _DetailEpisodeRailState();
}

class _DetailEpisodeRailState extends State<_DetailEpisodeRail> {
  late final _scroll = ScrollController(
    keepScrollOffset: false,
    initialScrollOffset: widget.initialOffset ?? 0,
  );
  bool _positioned = false;
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    if (widget.onScroll != null) {
      _scroll.addListener(() {
        if (!_locating) widget.onScroll?.call(_scroll.offset);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _showInitial(double stride) {
    if (_positioned || widget.initialOffset != null || widget.entries.isEmpty) return;
    _positioned = true;
    final index = widget.entries.indexWhere(
      (entry) => entry.index == widget.initialIndex,
    );
    if (index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final position = _episodeRailPosition(_scroll);
      if (position == null) return;
      // Automatic resume positioning must not become a manual selection.
      _locating = true;
      _jumpEpisodeRailTo(position, index * stride - AppSpacing.md);
      _locating = false;
    });
  }

  void _drag(DragUpdateDetails details) {
    final position = _episodeRailPosition(_scroll);
    if (position == null) return;
    final delta = axisDirectionIsReversed(position.axisDirection)
        ? details.delta.dx
        : -details.delta.dx;
    _jumpEpisodeRailTo(position, position.pixels + delta);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final entries = widget.entries;
      final count = entries.isEmpty
          ? widget.emptySkeletonCount
          : entries.length;
      if (count <= 0) return const SizedBox.shrink();
      final gap = context.isGlass ? 10.0 : AppSpacing.md;
      final columns = math.max(1, ((box.maxWidth + gap) / (184 + gap)).floor());
      final width = context.isGlass
          ? (box.maxWidth + gap) / columns - gap
          : math.min(box.maxWidth, (box.maxWidth * .52).clamp(148.0, 208.0));
      _showInitial(width + gap);
      final overflow = count * (width + gap) - gap > box.maxWidth;
      return NotificationListener<ScrollMetricsNotification>(
        onNotification: (event) {
          if (overflow &&
              event.depth == 0 &&
              event.metrics.axis == Axis.horizontal) {
            // The controller handles pixel changes; dimensions notify separately.
            setState(() {});
          }
          return false;
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MouseHorizontalDragArea(
              enabled: overflow,
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragUpdate: _drag,
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  context,
                ).copyWith(scrollbars: false),
                child: SingleChildScrollView(
                  key: const ValueKey('detail-episode-rail'),
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  // Leave wheel signals to the page; Tab can still reveal cards.
                  physics: const NeverScrollableScrollPhysics(),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: gap,
                    children: [
                      for (final (index, entry) in entries.indexed)
                        SizedBox(
                          key: ValueKey('detail-episode-${entry.index}'),
                          width: width,
                          child: _DetailEpisodeCard(
                            entry: entry,
                            stillImage: widget.stillImage,
                            thumbWindow: overflow
                                ? (
                                    scroll: _scroll,
                                    start: index * (width + gap),
                                    stride: width + gap,
                                    viewportWidth: box.maxWidth,
                                  )
                                : null,
                            onTap: () => widget.onPlay(entry.index),
                          ),
                        ),
                      if (entries.isEmpty)
                        for (var i = 0; i < count; i++)
                          SizedBox(
                            width: width,
                            child: const _DetailEpisodeCard.placeholder(),
                          ),
                    ],
                  ),
                ),
              ),
            ),
            // A sibling hit region: the card drag never sees presses here.
            if (overflow) _DetailEpisodeScrollbar(controller: _scroll),
          ],
        ),
      );
    },
  );
}

ScrollPosition? _episodeRailPosition(ScrollController controller) {
  if (!controller.hasClients) return null;
  final position = controller.position;
  return position.hasContentDimensions ? position : null;
}

void _jumpEpisodeRailTo(ScrollPosition position, double offset) {
  final target = offset
      .clamp(position.minScrollExtent, position.maxScrollExtent)
      .toDouble();
  if (target != position.pixels) position.jumpTo(target);
}

class _DetailEpisodeScrollbar extends StatefulWidget {
  const _DetailEpisodeScrollbar({required this.controller});

  final ScrollController controller;

  @override
  State<_DetailEpisodeScrollbar> createState() =>
      _DetailEpisodeScrollbarState();
}

class _DetailEpisodeScrollbarState extends State<_DetailEpisodeScrollbar> {
  double? _grabOffset;
  bool _hovered = false;
  bool _focused = false;

  void _endDrag() {
    if (_grabOffset != null) setState(() => _grabOffset = null);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: AppSpacing.xl,
    child: LayoutBuilder(
      builder: (context, box) => ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => _buildTrack(context, box.maxWidth),
      ),
    ),
  );

  Widget _buildTrack(BuildContext context, double width) {
    final position = _episodeRailPosition(widget.controller);
    if (position == null || width <= 0) return const SizedBox.shrink();
    final min = position.minScrollExtent;
    final max = position.maxScrollExtent;
    final extent = max - min;
    if (extent <= 0) return const SizedBox.shrink();

    final p = context.palette;
    const radius = BorderRadius.all(Radius.circular(AppRadii.pill));
    final reversed = axisDirectionIsReversed(position.axisDirection);
    final viewport = position.viewportDimension;
    final thumbWidth = (width * viewport / (viewport + extent))
        .clamp(math.min(AppSpacing.xxl, width / 2), width)
        .toDouble();
    final travel = width - thumbWidth;
    double fraction(double offset) =>
        ((offset - min) / extent).clamp(0.0, 1.0).toDouble();
    final progress = fraction(position.pixels);
    final thumbLeft = travel * (reversed ? 1 - progress : progress);
    final step = viewport / 5;

    bool overThumb(double x) => x >= thumbLeft && x <= thumbLeft + thumbWidth;
    void seek(double left) {
      if (travel <= 0) return;
      final visual = (left / travel).clamp(0.0, 1.0).toDouble();
      _jumpEpisodeRailTo(
        position,
        min + (reversed ? 1 - visual : visual) * extent,
      );
    }

    void move(double delta) =>
        _jumpEpisodeRailTo(position, position.pixels + delta);
    String percent(double offset) => '${(fraction(offset) * 100).round()}%';
    final next = position.pixels < max;
    final previous = position.pixels > min;
    final active = _hovered || _focused || _grabOffset != null;
    return Semantics(
      label: '选集横向滚动条',
      slider: true,
      value: percent(position.pixels),
      increasedValue: next ? percent(position.pixels + step) : null,
      decreasedValue: previous ? percent(position.pixels - step) : null,
      onIncrease: next ? () => move(step) : null,
      onDecrease: previous ? () => move(-step) : null,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              move(reversed ? step : -step),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              move(reversed ? -step : step),
          const SingleActivator(LogicalKeyboardKey.home): () =>
              _jumpEpisodeRailTo(position, min),
          const SingleActivator(LogicalKeyboardKey.end): () =>
              _jumpEpisodeRailTo(position, max),
        },
        child: Focus(
          onFocusChange: (focused) => setState(() => _focused = focused),
          child: MouseRegion(
            cursor: _grabOffset == null
                ? SystemMouseCursors.grab
                : SystemMouseCursors.grabbing,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              dragStartBehavior: DragStartBehavior.down,
              onTapUp: (details) {
                final x = details.localPosition.dx;
                if (!overThumb(x)) seek(x - thumbWidth / 2);
              },
              onHorizontalDragStart: (details) {
                final x = details.localPosition.dx;
                final hit = overThumb(x);
                final grab = hit ? x - thumbLeft : thumbWidth / 2;
                setState(() => _grabOffset = grab);
                if (!hit) seek(x - grab);
              },
              onHorizontalDragUpdate: (details) {
                final grab = _grabOffset;
                if (grab != null) seek(details.localPosition.dx - grab);
              },
              onHorizontalDragEnd: (_) => _endDrag(),
              onHorizontalDragCancel: _endDrag,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: const BorderRadius.all(
                    Radius.circular(AppRadii.xs),
                  ),
                  border: _focused
                      ? Border.all(color: p.ink, width: AppFocus.ringWidth)
                      : null,
                ),
                child: Center(
                  child: SizedBox(
                    height: AppSpacing.sm,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: p.lineStrong,
                            borderRadius: radius,
                          ),
                        ),
                        Positioned(
                          left: thumbLeft,
                          width: thumbWidth,
                          top: 0,
                          bottom: 0,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: active ? p.ink : p.ctl,
                              borderRadius: radius,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailEpisodeCard extends StatefulWidget {
  const _DetailEpisodeCard({
    required this.entry,
    required this.stillImage,
    required this.onTap,
    this.thumbWindow,
  });

  const _DetailEpisodeCard.placeholder()
    : entry = null,
      stillImage = null,
      thumbWindow = null,
      onTap = null;

  final _EpisodeCardEntry? entry;
  final ImageProvider Function(String)? stillImage;
  final _EpisodeThumbWindow? thumbWindow;
  final VoidCallback? onTap;

  @override
  State<_DetailEpisodeCard> createState() => _DetailEpisodeCardState();
}

class _DetailEpisodeCardState extends State<_DetailEpisodeCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final entry = widget.entry;
    final finished = entry?.record?.isFinished ?? false;
    final partial = entry?.record?.resumePosition != null;
    final (status, icon) = entry?.current == true
        ? ('当前播放集', Icons.equalizer_rounded)
        : entry?.played == true
        ? ('已看', null)
        : finished
        ? ('已看完', Icons.check_rounded)
        : partial
        ? ('已看部分', Icons.history_rounded)
        : ('未看', null);
    final number = entry?.number;
    final sequence = entry == null || entry.includesNumber
        ? ''
        : number == null
        ? '选集 ${entry.index + 1}'
        : '第 $number 集';
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: AppSpacing.sm,
      children: [
        _thumbnail(p, entry),
        _caption(context, p, entry, sequence, icon),
      ],
    );
    final content = context.isGlass
        ? _episodeProgress(context, entry?.record, Container(
            padding: const EdgeInsets.only(bottom: 9),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: _hovered ? p.wash : GlassTokens.wash(context),
              border: Border.all(
                color: _focused || entry?.current == true ? p.ink : p.line,
                width: _focused ? 2 : 1,
                strokeAlign: BorderSide.strokeAlignOutside,
              ),
            ),
            child: body,
          ))
        : body;
    if (entry == null) return ExcludeSemantics(child: content);

    final accessible = [
      if (sequence.isNotEmpty) sequence,
      if (entry.label.isNotEmpty) entry.label,
      status,
      if (entry.sizeLabel case final size?) size,
    ].join('，');
    return Tooltip(
      message: accessible,
      excludeFromSemantics: true,
      child: InkWell(
        onTap: widget.onTap,
        onHover: (hovered) => setState(() => _hovered = hovered),
        onFocusChange: (focused) => setState(() => _focused = focused),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        child: Semantics(
          label: accessible,
          button: true,
          selected: entry.current,
          excludeSemantics: true,
          child: content,
        ),
      ),
    );
  }

  Widget _caption(
    BuildContext context,
    AppPalette p,
    _EpisodeCardEntry? entry,
    String sequence,
    IconData? icon,
  ) {
    final scaler = MediaQuery.textScalerOf(context);
    const lineHeight = 1.25;
    final height = math.max(
      AppType.body,
      (scaler.scale(AppType.body) * lineHeight).ceilToDouble() + 2,
    );
    final statusColor = entry?.current == true ? p.ink : p.t2;
    final skeleton = entry == null || entry.skeleton;

    Widget block() => SizedBox(
      height: scaler.scale(AppType.caption),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.raised,
          borderRadius: const BorderRadius.all(
            Radius.circular(AppRadii.hairline),
          ),
        ),
      ),
    );

    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: width >= AppSpacing.page
                ? AppSpacing.sm
                : width >= AppSpacing.lg
                ? AppSpacing.xs
                : 0,
            children: [
              if (icon != null && width >= AppSpacing.page + AppSpacing.xxl)
                Icon(icon, size: AppType.body, color: statusColor),
              if (skeleton) ...[
                SizedBox(width: width * .22, child: block()),
                SizedBox(width: width * .4, child: block()),
              ] else ...[
                if (sequence.isNotEmpty) ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width * .42),
                  child: Text(
                    sequence,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: statusColor,
                      fontSize: AppType.label,
                      fontFeatures: AppType.numbers,
                      height: lineHeight,
                    ),
                  ),
                ),
                if (entry.label.isNotEmpty)
                  Flexible(
                    child: Text(
                      entry.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _hovered ? p.ink : p.t1,
                        fontSize: AppType.body,
                        fontWeight: FontWeight.w600,
                        height: lineHeight,
                      ),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _thumbnail(AppPalette p, _EpisodeCardEntry? entry) {
    final radius = context.isGlass ? BorderRadius.zero : BorderRadius.circular(AppRadii.sm);
    ImageProvider provider(String url) =>
        widget.stillImage?.call(url) ?? tmdbArtworkImage(url);
    Widget artwork(_EpisodeCardEntry card) {
      final poster = card.poster;
      Widget cover(int index) => index >= poster.urls.length
          ? DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [p.wash, p.s3],
                ),
              ),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Text(poster.title, maxLines: 2,
                    overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                    style: TextStyle(color: p.t1, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            )
          : Image(
              image: provider(poster.urls[index]), fit: BoxFit.cover,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => cover(index + 1),
            );
      Widget fallback() => Stack(fit: StackFit.expand, children: [
        if (poster.provider case final image?)
          Image(
            image: image, fit: BoxFit.cover, excludeFromSemantics: true,
            errorBuilder: (_, _, _) => cover(0),
          )
        else
          cover(0),
        Positioned(
          right: AppSpacing.xs, bottom: AppSpacing.xs,
          child: DecoratedBox(
            decoration: BoxDecoration(color: AppOverlay.panel,
              borderRadius: BorderRadius.circular(AppRadii.xs)),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              child: Text('海报', style: TextStyle(color: AppOverlay.foreground,
                fontSize: AppType.caption)),
            ),
          ),
        ),
      ]);
      final still = card.still;
      final image = card.nativeImage ?? (still == null ? null : provider(still));
      return image == null ? fallback() : Image(
        image: image, fit: BoxFit.cover, excludeFromSemantics: true,
        errorBuilder: (_, _, _) => fallback(),
      );
    }
    return AspectRatio(
      aspectRatio: context.isGlass ? 2.5 : 16 / 9,
      child: ClipRRect(
        borderRadius: radius,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: _focused || entry?.current == true
                  ? p.ink
                  : _hovered
                  ? p.lineStrong
                  : Colors.transparent,
              width: _focused ? AppFocus.ringWidth : 1,
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: p.card),
              if (entry != null && !entry.skeleton)
                _inThumbWindow(artwork(entry)),
              if (entry != null && !entry.skeleton &&
                  (entry.played || entry.sizeLabel != null))
                Positioned(
                  left: AppSpacing.xs,
                  right: AppSpacing.xs,
                  top: AppSpacing.xs,
                  child: IgnorePointer(child: _posterTags(entry)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _posterTags(_EpisodeCardEntry entry) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: AppSpacing.xs,
    children: [
      if (entry.played) const EmbyPosterTags(showSource: false, played: true),
      if (entry.sizeLabel case final size?)
        Expanded(
          child: Align(
            alignment: Alignment.topRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  color: AppOverlay.panel,
                  borderRadius: BorderRadius.all(Radius.circular(AppRadii.xs)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: DefaultTextStyle(
                    style: const TextStyle(
                      color: AppOverlay.foreground,
                      fontSize: AppType.caption,
                      fontWeight: FontWeight.w600,
                      fontFeatures: AppType.numbers,
                      height: 1.25,
                    ),
                    child: Text(size),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );

  Widget _inThumbWindow(Widget image) {
    final window = widget.thumbWindow;
    if (window == null) return image;
    // Keep the card and its focus node mounted, but not an offscreen image.
    return ListenableBuilder(
      listenable: window.scroll,
      child: image,
      builder: (_, child) {
        final offset = _episodeRailPosition(window.scroll)?.pixels ?? 0;
        return offset < window.start + 2 * window.stride &&
                window.start < offset + window.viewportWidth + window.stride
            ? child!
            : const SizedBox.shrink();
      },
    );
  }
}
