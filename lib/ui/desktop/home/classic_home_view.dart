part of 'netflix_home_view.dart';

/// v1.2.0 的首屏与海报轨道。保留当前业务回调，焦点区只绘制静态海报。
class _ClassicHomeView extends StatelessWidget {
  const _ClassicHomeView({required this.home});

  final NetflixHomeView home;

  @override
  Widget build(BuildContext context) {
    final focus = home._focusItems();
    final resumes = home._continueWatching();
    final rows = home.categories
        .where(
          (category) => home.categoryItemsMap[category.id]?.isNotEmpty ?? false,
        )
        .toList(growable: false);
    final covers = home._resumeFeedCovers(resumes, focus, rows);
    return LayoutBuilder(
      builder: (context, constraints) {
        final view = CustomScrollView(
          key: const ValueKey('classic-home'),
          controller: home.scrollController,
          primary: false,
          slivers: [
            if (focus.isNotEmpty)
              SliverToBoxAdapter(
                child: _ClassicBillboard(
                  key: ValueKey(home.siteName),
                  items: focus,
                  home: home,
                  viewportHeight: constraints.hasBoundedHeight
                      ? constraints.maxHeight
                      : MediaQuery.sizeOf(context).height,
                ),
              ),
            if (focus.isEmpty && rows.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(36),
                  child: Column(
                    children: [
                      Icon(
                        home.error == null
                            ? Icons.movie_outlined
                            : Icons.error_outline,
                        size: 36,
                        color: context.palette.accentInk,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        home.error ??
                            (home.isLoading ? '正在载入热门影视大厅…' : '当前站源暂无推荐'),
                        textAlign: TextAlign.center,
                      ),
                      if (home.error != null && home.onRetry != null)
                        TextButton(
                          onPressed: home.onRetry,
                          child: const Text('重试'),
                        ),
                      if (home.error == null &&
                          !home.isLoading &&
                          home.onBrowse != null)
                        TextButton(
                          onPressed: home.onBrowse,
                          child: const Text('浏览片库'),
                        ),
                    ],
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 20)),
            if (resumes.isNotEmpty)
              SliverToBoxAdapter(
                child: _ClassicPosterRail(
                  title: '继续观看',
                  count: resumes.length,
                  onViewAll: home.onViewHistory,
                  cardBuilder: (context, index) {
                    final record = resumes[index];
                    return _ClassicPosterCard(
                      title: record.vodName,
                      titleLeading: PlayingMarker(
                        configIdentity: record.configIdentity,
                        siteKey: record.siteKey,
                        vodId: record.vodId,
                      ),
                      subtitle: record.episodeName,
                      onTap: () => home.onResume!(record),
                      progress:
                          record.hasResumePosition && record.durationMs > 0
                          ? record.progress
                          : null,
                      artwork: home._resumeArtwork(
                        record,
                        covers[(record.siteKey, record.vodId)],
                        _classicRailDecode,
                      ),
                    );
                  },
                ),
              ),
            SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final category = rows[index];
                final items = home.categoryItemsMap[category.id]!;
                return _ClassicPosterRail(
                  key: ValueKey(category.id),
                  title: category.name,
                  count: items.length,
                  onViewAll: () => home.onCategoryTap(category),
                  cardBuilder: (context, index) {
                    final item = items[index];
                    return _ClassicPosterCard(
                      key: ValueKey((item.siteKey, item.id)),
                      title: item.name,
                      subtitle: item.remarks ?? '',
                      score: item.score,
                      artwork: _classicImage(
                        _classicPoster(home, item, _classicRailDecode),
                        context.palette,
                      ),
                      onTap: () => home.onItemTap(item),
                    );
                  },
                );
              },
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 40)),
          ],
        );
        final onScroll = home.onScrollNotification;
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: onScroll == null
              ? view
              : NotificationListener<ScrollNotification>(
                  onNotification: onScroll,
                  child: view,
                ),
        );
      },
    );
  }
}

const _classicHeroDecode = (width: 1024, height: 576, cover: false);
const _classicThumbDecode = (width: 384, height: 576, cover: false);
const _classicRailDecode = (width: 512, height: 786, cover: false);
const _classicPosterAspect = 1.5;
const _classicSmallRadius = BorderRadius.all(
  Radius.circular(ClassicTokens.smallRadius),
);

ImageProvider? _classicPoster(
  NetflixHomeView home,
  VodItem item,
  _HomeDecode size,
) => _homePoster(item, size, home.imageProviderFor, highRes: false);

Widget _classicImage(
  ImageProvider? image,
  AppPalette palette, {
  Widget? placeholder,
}) {
  final fallback =
      placeholder ??
      ColoredBox(
        color: palette.raised,
        child: Center(
          child: Icon(Icons.movie_outlined, size: 36, color: palette.textDim),
        ),
      );
  return image == null
      ? fallback
      : Image(
          image: image,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.low,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => fallback,
        );
}

class _ClassicBillboard extends StatefulWidget {
  const _ClassicBillboard({
    super.key,
    required this.items,
    required this.home,
    required this.viewportHeight,
  });
  final List<VodItem> items;
  final NetflixHomeView home;
  final double viewportHeight;

  @override
  State<_ClassicBillboard> createState() => _ClassicBillboardState();
}

class _ClassicBillboardState extends State<_ClassicBillboard> {
  int _index = 0;
  final _thumbs = ScrollController();

  @override
  void dispose() {
    _thumbs.dispose();
    super.dispose();
  }

  void _select(int index, double stride) {
    final next = index % widget.items.length;
    setState(() => _index = next);
    if (!_thumbs.hasClients) return;
    final position = _thumbs.position;
    final start = next * stride;
    final end = start + stride;
    final target = start < position.pixels
        ? start
        : end > position.pixels + position.viewportDimension
        ? end - position.viewportDimension
        : position.pixels;
    if (target != position.pixels) {
      _thumbs.jumpTo(target.clamp(0.0, position.maxScrollExtent));
    }
  }

  @override
  Widget build(BuildContext context) {
    final index = _index.clamp(0, widget.items.length - 1);
    final item = widget.items[index];
    final palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final image = _classicPoster(widget.home, item, _classicHeroDecode);
    final summary = (item.content ?? '')
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final meta = _itemMeta(item);
    final (action, icon) = _itemAction(item, widget.home.siteName);
    final hasMany = widget.items.length > 1;
    final height = widget.viewportHeight;
    final artTone = dark ? Colors.black : Colors.white;
    final artBody = dark ? const Color(0xE6FFFFFF) : palette.textBody;
    const synopsisHeight = 1.55;
    final synopsisExtent =
        MediaQuery.textScalerOf(context).scale(ClassicTokens.label) *
        synopsisHeight *
        3;
    final copyShadows = dark
        ? const [
            Shadow(
              color: Color(0x99000000),
              blurRadius: 6,
              offset: Offset(0, 1),
            ),
            Shadow(
              color: Color(0x66000000),
              blurRadius: 14,
              offset: Offset(0, 3),
            ),
          ]
        : const [
            Shadow(
              color: Color(0xC7FFFFFF),
              blurRadius: 5,
              offset: Offset(0, 1),
            ),
          ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final gutter = width < 600
            ? 24.0
            : width < 1500
            ? 36.0
            : 44.0;
        final available = math.max(0.0, width - gutter * 2);
        final thumbWidth = math
            .min(available * .127, height * .325 / _classicPosterAspect)
            .clamp(112.0, 240.0);
        final thumbGap = (thumbWidth * .147).clamp(10.0, 34.0);
        final stride = thumbWidth + thumbGap;
        final stripWidth = widget.items.length * stride - thumbGap;
        final thumbTitle = (thumbWidth * .085).clamp(
          ClassicTokens.body,
          ClassicTokens.heading,
        );
        final titleHeight =
            MediaQuery.textScalerOf(context).scale(thumbTitle) * 1.35;
        return ColoredBox(
          key: const ValueKey('classic-hero-billboard'),
          color: palette.background,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: math.max(480, height)),
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                if (image != null) ...[
                  Positioned.fill(
                    child: _classicImage(
                      image,
                      palette,
                      placeholder: const SizedBox.shrink(),
                    ),
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          stops: const [0, .52, .80, 1],
                          colors: dark
                              ? const [
                                  Color(0x9E000000),
                                  Color(0x94000000),
                                  Color(0x0F000000),
                                  Colors.transparent,
                                ]
                              : const [
                                  Color(0xD1FFFFFF),
                                  Color(0xB8FFFFFF),
                                  Color(0x0FFFFFFF),
                                  Color(0x00FFFFFF),
                                ],
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [.72, 1],
                          colors: [
                            artTone.withValues(alpha: 0),
                            artTone.withValues(alpha: dark ? .12 : .18),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                Align(
                  alignment: Alignment.bottomLeft,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      gutter,
                      (height * .12).clamp(48.0, 140.0),
                      gutter,
                      24,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.min(
                              width < 900 ? available : width * .5,
                              560,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 3,
                                    height: 14,
                                    color: palette.accentInk,
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      hasMany
                                          ? '今日焦点  ${index + 1} / ${widget.items.length}'
                                          : '今日焦点',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: palette.textTitle,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: .5,
                                        shadows: copyShadows,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text(
                                item.name,
                                key: const ValueKey('classic-hero-title'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: ClassicTokens.display,
                                  height: 1.15,
                                  color: palette.textTitle,
                                  fontWeight: FontWeight.w800,
                                  shadows: copyShadows,
                                ),
                              ),
                              if (meta.isNotEmpty ||
                                  item.score?.trim().isNotEmpty == true) ...[
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    if (item.score case final score?
                                        when score.trim().isNotEmpty)
                                      _ClassicScore(score: score),
                                    if (meta.isNotEmpty)
                                      Text(
                                        meta,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: artBody,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                              const SizedBox(height: 12),
                              SizedBox(
                                key: const ValueKey('classic-hero-synopsis'),
                                height: synopsisExtent,
                                width: double.infinity,
                                child: Text(
                                  summary.isEmpty ? '暂无剧情简介' : summary,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  strutStyle: const StrutStyle(
                                    fontSize: ClassicTokens.label,
                                    height: synopsisHeight,
                                    forceStrutHeight: true,
                                  ),
                                  style: TextStyle(
                                    fontSize: ClassicTokens.label,
                                    height: synopsisHeight,
                                    color: artBody,
                                    shadows: copyShadows,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  FilledButton.icon(
                                    onPressed: () =>
                                        widget.home.onItemTap(item),
                                    style: FilledButton.styleFrom(
                                      padding: const EdgeInsets.fromLTRB(
                                        20,
                                        11,
                                        24,
                                        11,
                                      ),
                                      textStyle: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                      backgroundColor: dark
                                          ? Colors.white
                                          : palette.accentInk,
                                      foregroundColor: dark
                                          ? const Color(0xFF181818)
                                          : Colors.white,
                                    ),
                                    icon: Icon(icon, size: 22),
                                    label: Text(action),
                                  ),
                                  if (hasMany) ...[
                                    _ClassicArrow(
                                      back: true,
                                      tooltip: '上一部',
                                      onPressed: () =>
                                          _select(index - 1, stride),
                                    ),
                                    _ClassicArrow(
                                      back: false,
                                      tooltip: '下一部',
                                      onPressed: () =>
                                          _select(index + 1, stride),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (hasMany) ...[
                          const SizedBox(height: 24),
                          SizedBox(
                            key: const ValueKey('classic-hero-thumbnails'),
                            height:
                                thumbWidth * _classicPosterAspect +
                                6 +
                                titleHeight,
                            child: ListView.separated(
                              controller: _thumbs,
                              scrollDirection: Axis.horizontal,
                              padding: EdgeInsets.symmetric(
                                horizontal: math.max(
                                  0,
                                  (available - stripWidth) / 2,
                                ),
                              ),
                              itemCount: widget.items.length,
                              separatorBuilder: (_, _) =>
                                  SizedBox(width: thumbGap),
                              itemBuilder: (context, i) {
                                final thumb = widget.items[i];
                                void select() => _select(i, stride);
                                return FocusRing(
                                  onTap: select,
                                  semanticLabel: '切换到 ${thumb.name}',
                                  borderRadius: _classicSmallRadius,
                                  child: GestureDetector(
                                    onTap: select,
                                    child: SizedBox(
                                      width: thumbWidth,
                                      child: Column(
                                        children: [
                                          Container(
                                            width: thumbWidth,
                                            height:
                                                thumbWidth *
                                                _classicPosterAspect,
                                            decoration: const BoxDecoration(
                                              borderRadius: _classicSmallRadius,
                                            ),
                                            foregroundDecoration: BoxDecoration(
                                              borderRadius: _classicSmallRadius,
                                              border: Border.all(
                                                color: i == index
                                                    ? palette.accentInk
                                                    : (dark
                                                          ? const Color(
                                                              0x6BFFFFFF,
                                                            )
                                                          : const Color(
                                                              0x4D000000,
                                                            )),
                                                width: i == index ? 2 : 1,
                                              ),
                                            ),
                                            clipBehavior: Clip.hardEdge,
                                            child: _classicImage(
                                              _classicPoster(
                                                widget.home,
                                                thumb,
                                                _classicThumbDecode,
                                              ),
                                              palette,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          ExcludeSemantics(
                                            child: DecoratedBox(
                                              decoration: BoxDecoration(
                                                color: dark
                                                    ? palette.background
                                                          .withValues(
                                                            alpha: .72,
                                                          )
                                                    : palette.panel.withValues(
                                                        alpha: .92,
                                                      ),
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                              ),
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 4,
                                                    ),
                                                child: Text(
                                                  thumb.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    fontSize: thumbTitle,
                                                    height: 1.35,
                                                    color: i == index
                                                        ? palette.textTitle
                                                        : artBody,
                                                    fontWeight: i == index
                                                        ? FontWeight.w700
                                                        : FontWeight.w500,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ClassicArrow extends StatelessWidget {
  const _ClassicArrow({
    required this.back,
    required this.tooltip,
    required this.onPressed,
  });
  final bool back;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return FocusOutline(
      child: IconButton(
        onPressed: onPressed,
        tooltip: tooltip,
        icon: Icon(
          back
              ? Icons.arrow_back_ios_new_rounded
              : Icons.arrow_forward_ios_rounded,
        ),
        style: IconButton.styleFrom(
          backgroundColor: palette.card.withValues(alpha: .94),
          hoverColor: palette.hover,
          foregroundColor: palette.textMain,
          side: BorderSide(color: palette.borderStrong, width: .8),
        ),
      ),
    );
  }
}

class _ClassicPosterRail extends StatefulWidget {
  const _ClassicPosterRail({
    super.key,
    required this.title,
    required this.count,
    required this.cardBuilder,
    this.onViewAll,
  });
  final String title;
  final int count;
  final IndexedWidgetBuilder cardBuilder;
  final VoidCallback? onViewAll;

  @override
  State<_ClassicPosterRail> createState() => _ClassicPosterRailState();
}

class _ClassicPosterRailState extends State<_ClassicPosterRail> {
  final _scroll = ScrollController();
  bool _hovered = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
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
          duration: ClassicTokens.rowScroll,
          curve: ClassicTokens.ease,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 36),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: context.palette.textTitle,
                    ),
                  ),
                ),
                if (widget.onViewAll case final onViewAll?)
                  FocusRing(
                    onTap: onViewAll,
                    semanticLabel: '查看全部 ${widget.title}',
                    borderRadius: _classicSmallRadius,
                    child: InkWell(
                      canRequestFocus: false,
                      onTap: onViewAll,
                      borderRadius: _classicSmallRadius,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '查看全部',
                              style: TextStyle(
                                fontSize: ClassicTokens.body,
                                fontWeight: FontWeight.w600,
                                color: context.palette.accentInk,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 11,
                              color: context.palette.accentInk,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 236,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final showArrows =
                    _hovered &&
                    widget.count * (154 + 14) + 72 > constraints.maxWidth;
                return Stack(
                  children: [
                    ListView.builder(
                      controller: _scroll,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 36),
                      itemCount: widget.count,
                      itemBuilder: (context, index) => Padding(
                        padding: const EdgeInsets.only(right: 14),
                        child: widget.cardBuilder(context, index),
                      ),
                    ),
                    if (showArrows) ...[
                      Positioned(
                        left: 12,
                        top: 0,
                        bottom: 0,
                        child: Center(
                          child: _ClassicArrow(
                            back: true,
                            tooltip: '向左滚动',
                            onPressed: () => _page(-460),
                          ),
                        ),
                      ),
                      Positioned(
                        right: 12,
                        top: 0,
                        bottom: 0,
                        child: Center(
                          child: _ClassicArrow(
                            back: false,
                            tooltip: '向右滚动',
                            onPressed: () => _page(460),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _ClassicPosterCard extends StatelessWidget {
  const _ClassicPosterCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.artwork,
    required this.onTap,
    this.score,
    this.progress,
    this.titleLeading,
  });
  final String title, subtitle;
  final String? score;
  final Widget artwork;
  final Widget? titleLeading;
  final VoidCallback onTap;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return FocusRing(
      onTap: onTap,
      semanticLabel: title,
      borderRadius: _classicSmallRadius,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          key: const ValueKey('classic-poster-card'),
          width: 154,
          height: 236,
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(
            color: palette.raised,
            borderRadius: _classicSmallRadius,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              artwork,
              DecoratedBox(
                key: const ValueKey('classic-poster-scrim'),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, .62, .82, 1],
                    colors: dark
                        ? const [
                            Colors.transparent,
                            Colors.transparent,
                            Color(0x47000000),
                            Color(0xB8000000),
                          ]
                        : const [
                            Color(0x00FFFFFF),
                            Color(0x00FFFFFF),
                            Color(0xA3FFFFFF),
                            Color(0xF5FFFFFF),
                          ],
                  ),
                ),
              ),
              Positioned(
                left: 9,
                right: 9,
                bottom: 9,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        if (titleLeading case final leading?) leading,
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: ClassicTokens.body,
                              fontWeight: FontWeight.bold,
                              color: palette.textTitle,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: ClassicTokens.body,
                          color: dark
                              ? const Color(0xE6FFFFFF)
                              : palette.textBody,
                        ),
                      ),
                    ],
                    if (progress != null) ...[
                      const SizedBox(height: 6),
                      LinearProgressIndicator(
                        value: progress!.clamp(0.0, 1.0),
                        minHeight: 2,
                      ),
                    ],
                  ],
                ),
              ),
              if (score case final value? when value.isNotEmpty)
                Positioned(top: 7, left: 7, child: _ClassicScore(score: value)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClassicScore extends StatelessWidget {
  const _ClassicScore({required this.score});
  final String score;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? const Color(0x66000000) : const Color(0xE6FFFFFF),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: dark ? const Color(0x66777777) : const Color(0x29000000),
          width: .5,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
        child: Text(
          '★ $score',
          style: TextStyle(
            color: dark ? const Color(0xFFFFD27D) : const Color(0xFF704000),
            fontWeight: FontWeight.bold,
            fontSize: ClassicTokens.body,
          ),
        ),
      ),
    );
  }
}
