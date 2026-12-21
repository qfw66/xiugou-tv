part of 'curtain_library_page.dart';

double _captionHeight(BuildContext context, {bool byline = false}) {
  final scaler = MediaQuery.textScalerOf(context);
  return AppSpacing.sm +
      (scaler.scale(AppType.label) * 18 / AppType.label).ceilToDouble() +
      (scaler.scale(AppType.caption) * 18 / AppType.caption).ceilToDouble() *
          (byline ? 2 : 1);
}

String _historyTime(int timestamp) {
  if (timestamp == 0) return '';
  final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
  String digits(int value) => value.toString().padLeft(2, '0');
  final now = DateTime.now();
  final recent =
      DateUtils.isSameDay(now, date) ||
      DateUtils.isSameDay(DateTime(now.year, now.month, now.day - 1), date);
  return '${recent ? '' : '${date.month}/${date.day} '}'
      '${digits(date.hour)}:${digits(date.minute)}';
}

Widget _historyCard(
  HistoryRecord record, {
  required VoidCallback onResume,
  required bool search,
  required bool mixed,
  GlassMediaMetrics? glass,
  VoidCallback? onRemove,
  ImageProvider? image,
  WatchArtwork? artwork,
}) {
  final time = _historyTime(record.timestamp);
  final site = record.isEmby
      ? null
      : _nonBlank(record.siteName) ??
            _nonBlank(record.siteKey) ??
            _nonBlank(record.sourceName);
  final position = record.isFinished
      ? (record.isEmby ? null : '已看完')
      : record.durationMs > 0 && (!record.isEmby || record.hasResumePosition)
      ? '剩 ${formatPlaybackTime(record.durationMs - record.positionMs.clamp(0, record.durationMs))}'
      : record.hasResumePosition
      ? '已看 ${formatPlaybackTime(record.positionMs)}'
      : null;
  return _MediaCard(
    key: ValueKey((record.id, record.siteKey, record.siteName)),
    title: record.vodName,
    isEmby: record.isEmby,
    showSource: mixed && record.isEmby,
    played: record.embyPlayed,
    image: image,
    artwork: (fallback) => artwork?.history(record, fallback) ?? fallback,
    titleLeading: record.isEmby
        ? null
        : PlayingMarker(
            configIdentity: record.configIdentity,
            siteKey: record.siteKey,
            vodId: record.vodId,
          ),
    pic: record.vodPic,
    byline: (site: site, time: time),
    glass: glass,
    note: glass == null ? null : position,
    subtitle: [
      if (search) '在当前源查找',
      if (record.isEmby) ?_nonBlank(_embyHistorySource(record)),
      ?_nonBlank(record.episodeName),
      if (glass == null) ?position,
    ].join(' · '),
    progress: record.durationMs > 0
        ? (record.isFinished ? 1 : record.progress)
        : null,
    aspect: 16 / 9,
    actionIcon: search ? Icons.search_rounded : Icons.play_arrow_rounded,
    actionLabel: record.isEmby
        ? '查看 Emby 详情：${record.vodName}'
        : search
        ? '在当前源查找：${record.vodName}'
        : '续播：${record.vodName}',
    onOpen: onResume,
    removeLabel: record.isEmby
        ? '删除记录：${record.vodName}'
        : '移除历史：${record.vodName}',
    removeIcon: Icons.close_rounded,
    onRemove: onRemove,
  );
}

ImageProvider? _libraryPoster(
  ImageProvider? image,
  bool isEmby,
  String pic,
  int width,
) => image ?? (isEmby ? null : posterImageProvider(pic, targetWidth: width));

class _MediaCard extends StatefulWidget {
  const _MediaCard({
    super.key,
    required this.title,
    required this.pic,
    required this.subtitle,
    required this.aspect,
    required this.actionLabel,
    required this.actionIcon,
    required this.onOpen,
    required this.removeLabel,
    required this.removeIcon,
    required this.onRemove,
    this.glass,
    this.note,
    required this.isEmby,
    this.showSource = false,
    this.played = false,
    this.image,
    this.artwork,
    this.byline,
    this.progress,
    this.score,
    this.titleLeading,
  });
  final String title, pic, subtitle, actionLabel, removeLabel;
  final GlassMediaMetrics? glass;
  final String? note;
  final bool isEmby;
  final bool showSource, played;
  final ImageProvider? image;
  final Widget Function(Widget fallback)? artwork;
  final ({String? site, String time})? byline;
  final String? score;
  final Widget? titleLeading;
  final double aspect;
  final double? progress;
  final IconData actionIcon, removeIcon;
  final VoidCallback onOpen;
  final VoidCallback? onRemove;

  @override
  State<_MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<_MediaCard> {
  bool _hovered = false, _focused = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final active = _hovered || _focused;
    final glass = widget.glass;
    final showRemove = active || (glass != null && glass.width <= 720);
    final radius = BorderRadius.circular(glass?.radius ?? AppRadii.sm);
    final small = glass?.subtitle ?? text.bodySmall!;
    final byline = widget.byline;
    final site = byline?.site;
    Widget caption(String value, TextStyle style) => Text(
      value,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
      strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
    );
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [p.wash, p.s2],
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Text(
            widget.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: text.titleLarge!.copyWith(color: p.t1),
          ),
        ),
      ),
    );
    return FocusTraversalGroup(
      policy: WidgetOrderTraversalPolicy(),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onFocusChange: (value) => setState(() => _focused = value),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Stack(
            children: [
              Semantics(
                button: true,
                excludeSemantics: true,
                label: widget.actionLabel,
                hint: [
                  if (widget.subtitle.isNotEmpty) widget.subtitle,
                  ?widget.note,
                  if (byline != null)
                    [
                      ?site,
                      if (byline.time.isNotEmpty) byline.time,
                    ].join(' · '),
                  if (widget.score case final score?) '评分 $score',
                ].join('，'),
                onTap: widget.onOpen,
                child: FocusRing(
                  color: p.focus,
                  borderRadius: radius,
                  onTap: widget.onOpen,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: widget.onOpen,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AspectRatio(
                          key: const ValueKey('curtain-library-card-image'),
                          aspectRatio: widget.aspect,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: radius,
                              boxShadow: AppShadows.level1(
                                Theme.of(context).brightness,
                              ),
                            ),
                            child: CustomPaint(
                              foregroundPainter: active && glass == null
                                  ? _ImageOutline(p.focus)
                                  : null,
                              child: ClipRRect(
                                borderRadius: radius,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    LayoutBuilder(
                                      builder: (context, box) {
                                        final dpr =
                                            MediaQuery.devicePixelRatioOf(
                                              context,
                                            );
                                        final poster = Builder(builder: (_) {
                                          final image = _libraryPoster(
                                            widget.image,
                                            widget.isEmby,
                                            widget.pic,
                                            (box.maxWidth * dpr).ceil(),
                                          );
                                          return image == null ? fallback : Image(
                                            image: image,
                                            fit: BoxFit.cover,
                                            excludeFromSemantics: true,
                                            errorBuilder: (_, _, _) => fallback,
                                          );
                                        });
                                        return AnimatedScale(
                                          scale: active && !AppMotion.reduced(context)
                                              ? (glass == null ? 1.03 : 1.06)
                                              : 1,
                                          duration: AppMotion.durationOf(
                                            context,
                                            active ? AppMotion.enter : AppMotion.exit,
                                          ),
                                          child: widget.artwork?.call(poster) ?? poster,
                                        );
                                      },
                                    ),
                                    if (widget.isEmby)
                                      Positioned(
                                        top: AppSpacing.sm,
                                        left: AppSpacing.sm,
                                        child: EmbyPosterTags(
                                          showSource: widget.showSource,
                                          played: widget.played,
                                        ),
                                      ),
                                    if (glass != null) ...[
                                      if (byline != null)
                                        _historyOverlay(glass)
                                      else if (widget.score case final score?)
                                        Positioned(
                                          top: widget.isEmby ? null : 10,
                                          bottom: widget.isEmby ? 10 : null,
                                          left: 8,
                                          right: showRemove && !widget.isEmby
                                              ? 42
                                              : 11,
                                          child: Align(
                                            alignment: showRemove
                                                ? Alignment.topLeft
                                                : Alignment.topRight,
                                            child: GlassCoverTag(
                                              score,
                                              score: true,
                                            ),
                                          ),
                                        ),
                                      DecoratedBox(
                                        decoration: glass.outline(active),
                                      ),
                                    ] else if (widget.score case final score?
                                        when score.trim().isNotEmpty &&
                                            score.trim() != '0' &&
                                            score.trim() != '0.0')
                                      Positioned(
                                        top: widget.isEmby
                                            ? null
                                            : AppSpacing.sm,
                                        bottom: widget.isEmby
                                            ? AppSpacing.sm
                                            : null,
                                        left: AppSpacing.sm,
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
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const Icon(
                                                  Icons.star_rounded,
                                                  size: 12,
                                                  color: AppOverlay.star,
                                                ),
                                                const SizedBox(
                                                  width: AppSpacing.xs,
                                                ),
                                                caption(
                                                  score,
                                                  text.bodySmall!.copyWith(
                                                    color:
                                                        AppOverlay.foreground,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (active && glass == null)
                                      Center(
                                        child: DecoratedBox(
                                          decoration: const BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: AppOverlay.chip,
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.all(
                                              AppSpacing.sm,
                                            ),
                                            child: Icon(
                                              widget.actionIcon,
                                              color: AppOverlay.foreground,
                                              size: 24,
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (widget.progress case final progress?)
                                      Positioned(
                                        left: glass == null ? 0 : 11,
                                        right: glass == null ? 0 : 11,
                                        bottom: glass == null ? 0 : 4,
                                        child: LinearProgressIndicator(
                                          value: progress,
                                          minHeight: 3,
                                          color: glass == null
                                              ? p.ink
                                              : const Color(0xffa7e6ff),
                                          backgroundColor: AppOverlay.track,
                                          borderRadius: glass == null
                                              ? BorderRadius.zero
                                              : BorderRadius.circular(6),
                                          stopIndicatorRadius: 0,
                                          trackGap: 0,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(height: glass?.top ?? AppSpacing.sm),
                        Row(
                          children: [
                            if (widget.titleLeading case final leading?)
                              leading,
                            Expanded(
                              child: caption(
                                widget.title,
                                glass?.title ?? text.labelLarge!,
                              ),
                            ),
                          ],
                        ),
                        if (glass != null) SizedBox(height: glass.spacing),
                        if (widget.subtitle.isNotEmpty)
                          caption(widget.subtitle, small),
                        if (byline != null)
                          Row(
                            children: [
                              if (site != null) ...[
                                Icon(Icons.dns_outlined, size: 12, color: p.t3),
                                const SizedBox(width: AppSpacing.xs),
                                Flexible(child: caption(site, small)),
                              ],
                              if (byline.time.isNotEmpty)
                                Flexible(
                                  child: caption(
                                    site == null
                                        ? byline.time
                                        : ' · ${byline.time}',
                                    small,
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (!widget.isEmby || widget.onRemove != null)
                Positioned(
                  top: AppSpacing.sm,
                  right: AppSpacing.sm,
                  child: IgnorePointer(
                    ignoring: !showRemove,
                    child: Opacity(
                      opacity: showRemove ? 1 : 0,
                      alwaysIncludeSemantics: true,
                      child: _IconAction(
                        label: widget.removeLabel,
                        icon: widget.removeIcon,
                        overImage: true,
                        onTap: widget.onRemove,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _historyOverlay(GlassMediaMetrics glass) {
    final compact = glass.width <= 1180;
    final size = glass.width <= 575 ? 24.0 : (compact ? 29.0 : 32.0);
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [.48, 1],
          colors: [Colors.transparent, Color(0x8c010816)],
        ),
      ),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 8 : 12,
            0,
            compact ? 8 : 11,
            11,
          ),
          child: Row(
            spacing: 6,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              LiquidGlass(
                artwork: true,
                child: SizedBox.square(
                  dimension: size,
                  child: Icon(widget.actionIcon, size: 17, color: Colors.white),
                ),
              ),
              if (widget.note case final note?)
                Flexible(child: GlassCoverTag(note)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImageOutline extends CustomPainter {
  const _ImageOutline(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = AppFocus.ringWidth / 2;
    final rect = (Offset.zero & size).deflate(inset);
    if (rect.isEmpty) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(AppRadii.sm - inset)),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = AppFocus.ringWidth,
    );
  }

  @override
  bool shouldRepaint(_ImageOutline oldDelegate) => color != oldDelegate.color;
}

class _IconAction extends StatelessWidget {
  const _IconAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.overImage = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool overImage;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final glass = context.isGlass;
    final button = FocusOutline(
      radius: AppRadii.pill,
      color: overImage ? AppOverlay.foreground : p.focus,
      child: IconButton(
        tooltip: label,
        onPressed: onTap,
        icon: Icon(icon, size: 16),
        style: ButtonStyle(
          animationDuration: Duration.zero,
          minimumSize: const WidgetStatePropertyAll(Size.square(32)),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const WidgetStatePropertyAll(EdgeInsets.all(5)),
          foregroundColor: WidgetStateProperty.fromMap({
            WidgetState.disabled: p.t3,
            if (overImage) WidgetState.hovered: p.onDanger,
            WidgetState.any: overImage
                ? AppOverlay.foreground
                : (glass && icon == Icons.star_rounded ? p.warning : p.t2),
          }),
          backgroundColor: WidgetStateProperty.fromMap({
            WidgetState.hovered: overImage ? p.dangerFill : p.s3,
            WidgetState.any: overImage && !glass
                ? AppOverlay.chip
                : Colors.transparent,
          }),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        ),
      ),
    );
    return glass && overImage
        ? LiquidGlass(artwork: true, child: button)
        : button;
  }
}
