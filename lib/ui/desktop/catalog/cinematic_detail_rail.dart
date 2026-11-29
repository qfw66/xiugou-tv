part of 'vod_detail_dialog.dart';

typedef _DetailRailEntry = ({String title, String subtitle, String? image});

class _DetailRail extends StatefulWidget {
  const _DetailRail({
    required this.heading,
    required this.entries,
    required this.pictureSize,
    required this.placeholder,
    this.emptyText,
    this.onPick,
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
      final width = widget.pictureSize.width;
      final overflow = n * width + (n - 1) * AppSpacing.md - box.maxWidth;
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
            height:
                widget.pictureSize.height +
                AppSpacing.sm +
                textHeight +
                AppSpacing.xs,
            child: _gallery(overflow: overflow > 0, count: n),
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
        fontSize: AppType.h2,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  Widget _gallery({required bool overflow, required int count}) {
    final interactive = widget.onPick != null;
    final gallery = MouseRegion(
      cursor: overflow ? SystemMouseCursors.grab : MouseCursor.defer,
      child: GestureDetector(
        supportedDevices: const {PointerDeviceKind.mouse},
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: overflow ? _drag : null,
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
                    spacing: AppSpacing.md,
                    children: [
                      for (final entry in widget.entries) _card(entry),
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
                  separatorBuilder: (_, _) =>
                      const SizedBox(width: AppSpacing.md),
                  itemBuilder: (_, i) => _card(widget.entries[i]),
                ),
        ),
      ),
    );
    if (!overflow || interactive) return gallery;
    final step = widget.pictureSize.width + AppSpacing.md;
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

  Widget _card(_DetailRailEntry entry) {
    final palette = context.palette;
    final placeholder = ColoredBox(
      color: palette.raised,
      child: Icon(widget.placeholder, color: palette.textDim),
    );
    final radius = BorderRadius.circular(
      widget.circularPictures ? widget.pictureSize.width / 2 : AppRadii.sm,
    );
    final content = SizedBox(
      width: widget.pictureSize.width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: radius,
            child: SizedBox.fromSize(
              size: widget.pictureSize,
              child: entry.image == null
                  ? placeholder
                  : Image(
                      image: DoubanRepository.isDoubanPoster(entry.image!)
                          ? DoubanPosterImage(entry.image!)
                          : tmdbArtworkImage(entry.image!, scope: widget.tmdbScope),
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                      errorBuilder: (_, __, ___) => Stack(
                        fit: StackFit.expand,
                        children: [
                          placeholder,
                          if (widget.onImageUnavailable case final notify?)
                            _ArtworkExhausted(() => notify(entry)),
                        ],
                      ),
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
    if (pick == null) return content;
    return FocusOutline(
      child: Semantics(
        button: true,
        child: Tooltip(
          message: '在站源中搜索《${entry.title}》',
          child: InkWell(
            borderRadius: radius,
            onTap: () => pick(entry.title),
            child: content,
          ),
        ),
      ),
    );
  }
}
