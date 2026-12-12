part of 'curtain_library_page.dart';

double _captionHeight(BuildContext context, {bool byline = false}) {
  final scaler = MediaQuery.textScalerOf(context);
  return AppSpacing.sm +
      (scaler.scale(AppType.label) * 18 / AppType.label).ceilToDouble() +
      (scaler.scale(AppType.caption) * 18 / AppType.caption).ceilToDouble() *
          (byline ? 2 : 1);
}

Widget _historyCard(
  HistoryRecord record, {
  required VoidCallback onResume,
  VoidCallback? onRemove,
}) {
  final date = DateTime.fromMillisecondsSinceEpoch(record.timestamp);
  String digits(int value) => value.toString().padLeft(2, '0');
  final site =
      _nonBlank(record.siteName) ??
      _nonBlank(record.siteKey) ??
      _nonBlank(record.sourceName);
  final now = DateTime.now();
  final recent =
      DateUtils.isSameDay(now, date) ||
      DateUtils.isSameDay(DateTime(now.year, now.month, now.day - 1), date);
  final time =
      '${recent ? '' : '${date.month}/${date.day} '}'
      '${digits(date.hour)}:${digits(date.minute)}';
  final position = record.isFinished
      ? '已看完'
      : record.durationMs > 0
      ? '剩 ${formatPlaybackTime(record.durationMs - record.positionMs.clamp(0, record.durationMs))}'
      : record.hasResumePosition
      ? '已看 ${formatPlaybackTime(record.positionMs)}'
      : null;
  return _MediaCard(
    key: ValueKey((record.id, record.siteKey, record.siteName)),
    title: record.vodName,
    titleLeading: PlayingMarker(configIdentity: record.configIdentity, siteKey: record.siteKey, vodId: record.vodId),
    pic: record.vodPic,
    byline: (site: site, time: time),
    subtitle: [?_nonBlank(record.episodeName), ?position].join(' · '),
    progress: record.durationMs > 0
        ? (record.isFinished ? 1 : record.progress)
        : null,
    aspect: 16 / 9,
    actionIcon: Icons.play_arrow_rounded,
    actionLabel: '续播：${record.vodName}',
    onOpen: onResume,
    removeLabel: '移除历史：${record.vodName}',
    removeIcon: Icons.close_rounded,
    onRemove: onRemove,
  );
}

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
    this.byline,
    this.progress,
    this.score,
    this.titleLeading,
  });
  final String title, pic, subtitle, actionLabel, removeLabel;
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
    final radius = BorderRadius.circular(AppRadii.sm);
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
                  if (byline != null)
                    site == null ? byline.time : '$site · ${byline.time}',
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
                              foregroundPainter: active
                                  ? _ImageOutline(p.focus)
                                  : null,
                              child: ClipRRect(
                                borderRadius: radius,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    LayoutBuilder(
                                      builder: (context, box) {
                                        final image = posterImageProvider(
                                          widget.pic,
                                          targetWidth:
                                              (box.maxWidth *
                                                      MediaQuery.devicePixelRatioOf(
                                                        context,
                                                      ))
                                                  .ceil(),
                                        );
                                        return image == null
                                            ? fallback
                                            : AnimatedScale(
                                                scale:
                                                    active &&
                                                        !AppMotion.reduced(
                                                          context,
                                                        )
                                                    ? 1.03
                                                    : 1,
                                                duration: AppMotion.durationOf(
                                                  context,
                                                  active
                                                      ? AppMotion.enter
                                                      : AppMotion.exit,
                                                ),
                                                child: Image(
                                                  image: image,
                                                  fit: BoxFit.cover,
                                                  excludeFromSemantics: true,
                                                  errorBuilder: (_, _, _) =>
                                                      fallback,
                                                ),
                                              );
                                      },
                                    ),
                                    if (widget.score case final score?
                                        when active)
                                      Positioned(
                                        top: AppSpacing.sm,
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
                                    if (active)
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
                                        left: 0,
                                        right: 0,
                                        bottom: 0,
                                        child: LinearProgressIndicator(
                                          value: progress,
                                          minHeight: 3,
                                          color: p.ink,
                                          backgroundColor: AppOverlay.track,
                                          borderRadius: BorderRadius.zero,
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
                        const SizedBox(height: AppSpacing.sm),
                        Row(
                          children: [
                            if (widget.titleLeading case final leading?)
                              leading,
                            Expanded(
                              child: caption(widget.title, text.labelLarge!),
                            ),
                          ],
                        ),
                        if (widget.subtitle.isNotEmpty)
                          caption(widget.subtitle, text.bodySmall!),
                        if (byline != null)
                          Row(
                            children: [
                              if (site != null) ...[
                                Icon(Icons.dns_outlined, size: 12, color: p.t3),
                                const SizedBox(width: AppSpacing.xs),
                                Flexible(child: caption(site, text.bodySmall!)),
                              ],
                              Flexible(
                                child: caption(
                                  site == null ? byline.time : ' · ${byline.time}',
                                  text.bodySmall!,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: AppSpacing.sm,
                right: AppSpacing.sm,
                child: IgnorePointer(
                  ignoring: !active,
                  child: Opacity(
                    opacity: active ? 1 : 0,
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
    return FocusOutline(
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
            WidgetState.any: overImage ? AppOverlay.foreground : p.t2,
          }),
          backgroundColor: WidgetStateProperty.fromMap({
            WidgetState.hovered: overImage ? p.dangerFill : p.s3,
            WidgetState.any: overImage ? AppOverlay.chip : Colors.transparent,
          }),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        ),
      ),
    );
  }
}
