part of 'vod_detail_dialog.dart';

typedef _DetailRailEntry = ({
  String title,
  String subtitle,
  String? image,
  ImageProvider? provider,
});

List<_DetailRailEntry> _castEntries(
  VodNativeDetail? native,
  String? names,
  List<TmdbActor> cast,
) {
  final people = [
    if (native != null)
      for (final person in native.actors)
        if (person.name.trim().isNotEmpty) person,
  ];
  if (people.isEmpty && names != null && (native != null || cast.isEmpty)) {
    final actors = names.split(RegExp(r'[,，、/;；|]')).map((s) => s.trim());
    for (final name in actors.where((s) => s.isNotEmpty).toSet()) {
      people.add((name: name, role: '', image: null));
    }
  }
  if (people.isEmpty) {
    return [
      for (final a in cast)
        (title: a.name, subtitle: a.role, image: a.portrait, provider: null),
    ];
  }
  return people.map((person) {
    final name = person.name.trim();
    final match = cast.where((a) => a.name.trim() == name).singleOrNull;
    return (
      title: name,
      subtitle: _firstText([person.role, match?.role]) ?? '',
      image: person.image == null ? match?.portrait : null,
      provider: person.image,
    );
  }).toList();
}

_DetailRail _similarRail(VodNativeDetail native, {bool compact = false}) =>
    _DetailRail(
      heading: '相似推荐',
      pictureSize: compact ? const Size(88, 132) : const Size(156, 234),
      placeholder: Icons.movie_outlined,
      entries: [
        for (final r in native.similar.take(12))
          (title: r.title, subtitle: r.year, image: null, provider: r.image),
      ],
      onSimilar: native.onSimilar,
      similarPlayed: native.similarPlayed,
    );

class _DetailRail extends StatefulWidget {
  const _DetailRail({
    required this.heading,
    required this.entries,
    required this.pictureSize,
    required this.placeholder,
    this.emptyText,
    this.onPick,
    this.onSimilar,
    this.similarPlayed,
    this.onBrowse,
    this.showHeading = true,
    this.circularPictures = false,
    this.onImageUnavailable,
    this.tmdbScope,
  });

  final String heading;
  final String? emptyText;
  final List<_DetailRailEntry> entries;
  final Size pictureSize;
  final IconData placeholder;
  final ValueChanged<String>? onPick;
  final ValueChanged<int>? onSimilar;
  final bool Function(int index)? similarPlayed;
  final VoidCallback? onBrowse;
  static const titleLines = 1;
  final bool showHeading;
  final bool circularPictures;
  final ValueChanged<_DetailRailEntry>? onImageUnavailable;
  final TmdbRouteScope? tmdbScope;

  @override
  State<_DetailRail> createState() => _DetailRailState();
}

class _DetailRailState extends State<_DetailRail> {
  final _scroll = ScrollController();
  static const _lineHeight = 1.4;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _drag(DragUpdateDetails details) {
    if (!_scroll.hasClients) return;
    _shift(
      axisDirectionIsReversed(_scroll.position.axisDirection)
          ? details.delta.dx
          : -details.delta.dx,
    );
  }

  void _shift(double delta) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    _scroll.jumpTo(
      (position.pixels + delta).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final n = widget.entries.length;
      final glass = context.isGlass
          ? GlassMediaMetrics(context, MediaQuery.sizeOf(context).width)
          : null;
      final gap = glass == null
          ? AppSpacing.md
          : widget.circularPictures
          ? (glass.width <= 575 ? 14.0 : 22.0)
          : glass.gap;
      final width = glass == null
          ? widget.pictureSize.width
          : widget.circularPictures
          ? (glass.width <= 575 ? 62.0 : 75.0)
          : (box.maxWidth + gap) / glass.columns(box.maxWidth) - gap;
      final size = glass == null
          ? widget.pictureSize
          : Size(width, widget.circularPictures ? width : width * 1.5);
      final overflow = n * width + (n - 1) * gap - box.maxWidth;
      final scaler = MediaQuery.textScalerOf(context);
      final textHeight =
          (scaler.scale(AppType.title) * _lineHeight).ceil() *
              _DetailRail.titleLines +
          (scaler.scale(AppType.label) * _lineHeight).ceil();
      final children = <Widget>[
        if (widget.showHeading)
          if (widget.onBrowse case final onBrowse?)
            Row(
              children: [
                Expanded(child: _heading()),
                FocusOutline(
                  radius: AppRadii.xs,
                  child: TextButton.icon(
                    onPressed: onBrowse,
                    icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                    label: const Text('查看全部'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(24, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
              ],
            )
          else
            _heading(),
        if (widget.showHeading) const SizedBox(height: AppSpacing.sm),
        if (n == 0 && widget.emptyText != null) Text(widget.emptyText!),
        if (n > 0)
          SizedBox(
            height: size.height + AppSpacing.sm + textHeight + AppSpacing.xs,
            child: _gallery(
              overflow: overflow > 0,
              count: n,
              size: size,
              gap: gap,
            ),
          ),
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    },
  );

  Widget _heading() => Semantics(
    header: true,
    child: Text(
      widget.heading,
      style: TextStyle(
        color: context.palette.t1,
        fontSize: context.isGlass
            ? MediaQuery.sizeOf(context).width <= 720
                  ? 20
                  : MediaQuery.sizeOf(context).width <= 979
                  ? 22
                  : MediaQuery.sizeOf(context).width < 1600
                  ? 26
                  : 30
            : AppType.h2,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _gallery({
    required bool overflow,
    required int count,
    required Size size,
    required double gap,
  }) {
    final interactive = widget.onPick != null || widget.onSimilar != null;
    final gallery = MouseRegion(
      cursor: overflow ? SystemMouseCursors.grab : MouseCursor.defer,
      child: MouseHorizontalDragArea(
        enabled: overflow,
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: _drag,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          // Keep all actionable cards mounted so Tab can reach past the initial viewport.
          child: interactive
              ? SingleChildScrollView(
                  key: PageStorageKey(widget.heading),
                  controller: _scroll,
                  physics: const NeverScrollableScrollPhysics(),
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: gap,
                    children: [
                      for (final (i, entry) in widget.entries.indexed)
                        _card(i, entry, size),
                    ],
                  ),
                )
              : ListView.separated(
                  key: PageStorageKey(widget.heading),
                  controller: _scroll,
                  // Vertical wheel events belong to the page, not the rail.
                  physics: const NeverScrollableScrollPhysics(),
                  scrollDirection: Axis.horizontal,
                  itemCount: count,
                  separatorBuilder: (_, _) => SizedBox(width: gap),
                  itemBuilder: (_, i) => _card(i, widget.entries[i], size),
                ),
        ),
      ),
    );
    if (!overflow || interactive) return gallery;
    final step = size.width + gap;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return FocusOutline(
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _shift(rtl ? step : -step),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _shift(rtl ? -step : step),
        },
        child: Focus(
          child: Semantics(label: widget.heading, child: gallery),
        ),
      ),
    );
  }

  Widget _card(int index, _DetailRailEntry entry, Size size) {
    final palette = context.palette;
    final placeholder = ColoredBox(
      color: palette.raised,
      child: Icon(widget.placeholder, color: palette.textDim),
    );
    final radius = BorderRadius.circular(
      widget.circularPictures
          ? size.width / 2
          : context.isGlass
          ? GlassTokens.coverRadius(MediaQuery.sizeOf(context).width)
          : AppRadii.sm,
    );
    final content = SizedBox(
      width: size.width,
      child: Column(
        crossAxisAlignment: context.isGlass && widget.circularPictures
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: radius,
            child: SizedBox.fromSize(
              size: size,
              child: posterWithTags(
                entry.provider == null && entry.image == null
                    ? placeholder
                    : Image(
                        image:
                            entry.provider ??
                            (DoubanRepository.isDoubanPoster(entry.image!)
                                ? DoubanPosterImage(entry.image!)
                                : tmdbArtworkImage(
                                    entry.image!,
                                    scope: widget.tmdbScope,
                                  )),
                        fit: BoxFit.cover,
                        excludeFromSemantics: true,
                        errorBuilder: (_, __, ___) => Stack(
                          fit: StackFit.expand,
                          children: [
                            placeholder,
                            if (widget.onImageUnavailable case final notify?
                                when entry.image != null)
                              _ArtworkExhausted(() => notify(entry)),
                          ],
                        ),
                      ),
                _playedTag(widget.similarPlayed?.call(index) ?? false),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            entry.title,
            maxLines: _DetailRail.titleLines,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.textMain,
              fontSize: AppType.title,
              height: _lineHeight,
            ),
          ),
          if (entry.subtitle.isNotEmpty)
            Text(
              entry.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.textSub,
                fontSize: AppType.label,
                height: _lineHeight,
              ),
            ),
        ],
      ),
    );
    final pick = widget.onPick;
    final similar = widget.onSimilar;
    if (pick == null && similar == null) return content;
    return FocusOutline(
      child: Semantics(
        button: true,
        child: Tooltip(
          message: similar == null
              ? '在站源中搜索《${entry.title}》'
              : '查看《${entry.title}》',
          child: InkWell(
            borderRadius: radius,
            onTap: similar == null
                ? () => pick!(entry.title)
                : () => similar(index),
            child: content,
          ),
        ),
      ),
    );
  }
}
