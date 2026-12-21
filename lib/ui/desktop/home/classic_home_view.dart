part of 'netflix_home_view.dart';

/// v1.2.0 的首屏与海报轨道。保留当前业务回调，焦点区只绘制静态海报。
class _ClassicHomeView extends StatelessWidget {
  const _ClassicHomeView({required this.home});

  final NetflixHomeView home;

  @override
  Widget build(BuildContext context) {
    final focus = home._focusItems();
    final resumes = home._continueWatching();
    final resumeTags = _resumeTagsFor(resumes);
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
                  size: _classicResumeSize,
                  count: resumes.length,
                  onViewAll: home.onViewHistory,
                  cardBuilder: (context, index) {
                    final record = resumes[index];
                    return _ClassicPosterCard(
                      key: ValueKey(record.id),
                      size: _classicResumeSize,
                      title: record.vodName,
                      isEmby: record.isEmby,
                      tags: resumeTags(record),
                      titleLeading: _resumeMarker(record),
                      subtitle: _resumeSubtitle(record, classic: true),
                      onTap: () => home.onResume!(record),
                      progress:
                          record.hasResumePosition && record.durationMs > 0
                          ? record.progress
                          : null,
                      artwork: home._resumeArtwork(
                        record,
                        covers[(record.siteKey, record.vodId)],
                        (width: 512, height: 288, cover: true),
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
                final tagsFor = posterTagsFor(items);
                return _ClassicPosterRail(
                  key: ValueKey(category.id),
                  title: category.name,
                  count: items.length,
                  hasMore: home.categoryHasMore[category.id] ?? false,
                  loadingMore: home.categoryLoadingMore.contains(category.id),
                  onLoadMore: home.onLoadMoreCategory == null
                      ? null
                      : () => home.onLoadMoreCategory!(category),
                  onViewAll: () => home.onCategoryTap(category),
                  cardBuilder: (context, index) {
                    final item = items[index];
                    return _ClassicPosterCard(
                      key: ValueKey((item.siteKey, item.id)),
                      title: item.name,
                      isEmby: item.sourceType == VodSourceType.emby,
                      tags: tagsFor(item),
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
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: view,
        );
      },
    );
  }
}

const _classicHeroDecode = (width: 1024, height: 576, cover: true);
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
  final _art = _HeroArtCache();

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
    final tagsFor = posterTagsFor(widget.items);
    final palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final image = _classicPoster(widget.home, item, _classicHeroDecode);
    final home = widget.home;
    final artKey = (home.key, home.stillScope, item.siteKey,
        home.siteName ?? item.siteName, item.id, item.name, item.pic,
        item.year, item.doubanId, item.typeName);
    final entry = _art.use(artKey);
    final summary = (item.content ?? '')
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final meta = _itemMeta(item);
    final (action, icon) = _itemAction(item, widget.home.siteName);
    final hasMany = widget.items.length > 1;
    final height = widget.viewportHeight;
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
          color: Colors.transparent,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: math.max(480, height)),
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                if (image != null ||
                    home.stillUrlFor != null ||
                    home.stillUrlsFor != null) ...[
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (_, bounds) => _heroFade(_HomeSlide(
                        key: ValueKey(artKey),
                        classic: true,
                        size: bounds.biggest,
                        poster: image,
                        lookup: entry.resolve(
                          item,
                          single: home.stillUrlFor,
                          multi: home.stillUrlsFor,
                        ),
                        preferred: () => [
                          if (home.stillUrlFor != null || home.stillUrlsFor != null)
                            for (final url in entry.stills ?? const <String>[])
                              if (entry.provider(
                                    item,
                                    _classicHeroDecode,
                                    url,
                                    home.imageProviderFor,
                                  )
                                  case final full?)
                                (
                                  full: full,
                                  preview: entry.previewProvider(
                                    item,
                                    url,
                                    home.imageProviderFor,
                                  ),
                                ),
                        ],
                      )),
                    ),
                  ),
                ],
                if (tagsFor(item) case final tags?)
                  Positioned(top: 16, right: gutter, child: tags),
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
                                            child: posterWithTags(
                                              _classicImage(
                                                _classicPoster(
                                                  widget.home,
                                                  thumb,
                                                  _classicThumbDecode,
                                                ),
                                                palette,
                                              ),
                                              tagsFor(thumb),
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

const _classicResumeSize = Size(256, 144);
const _classicPosterSize = Size(154, 236);

class _ClassicPosterRail extends StatefulWidget {
  const _ClassicPosterRail({
    super.key,
    required this.title,
    required this.count,
    required this.cardBuilder,
    this.size = _classicPosterSize,
    this.onViewAll,
    this.hasMore = false,
    this.loadingMore = false,
    this.onLoadMore,
  });
  final String title;
  final int count;
  final IndexedWidgetBuilder cardBuilder;
  final Size size;
  final VoidCallback? onViewAll;
  final bool hasMore, loadingMore;
  final VoidCallback? onLoadMore;

  @override
  State<_ClassicPosterRail> createState() => _ClassicPosterRailState();
}

class _ClassicPosterRailState extends State<_ClassicPosterRail> {
  final _scroll = ScrollController();
  bool _hovered = false;
  bool _pendingLoad = false;
  double? _pendingAdvance;

  @override
  void didUpdateWidget(_ClassicPosterRail oldWidget) {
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
            height: widget.size.height,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final showArrows =
                    _hovered &&
                    (widget.hasMore ||
                        widget.count * (widget.size.width + 14) + 72 >
                            constraints.maxWidth);
                return Stack(
                  children: [
                    NotificationListener<ScrollNotification>(
                      onNotification: (notification) {
                        if (notification.metrics.axis == Axis.horizontal &&
                            (notification is ScrollUpdateNotification ||
                                notification is ScrollEndNotification) &&
                            notification.metrics.extentAfter <=
                                (widget.size.width + 14) * 2) {
                          _requestMore();
                        }
                        return false;
                      },
                      child: ListView.builder(
                        controller: _scroll,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 36),
                        itemCount: widget.count + (widget.loadingMore ? 1 : 0),
                        itemBuilder: (context, index) => Padding(
                          padding: const EdgeInsets.only(right: 14),
                          child: index == widget.count
                              ? SizedBox(
                                  width: widget.size.width,
                                  height: widget.size.height,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: context.palette.raised,
                                      borderRadius: _classicSmallRadius,
                                    ),
                                    child: Center(
                                      child: SizedBox.square(
                                        dimension: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: context.palette.textDim,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : _PosterAnchor(
                                  child: widget.cardBuilder(context, index),
                                ),
                        ),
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
                            onPressed: () {
                              if (!_scroll.hasClients) return;
                              final pos = _scroll.position;
                              if (pos.pixels < pos.maxScrollExtent - .5) {
                                _page(460);
                                if (pos.pixels + 460 >=
                                    pos.maxScrollExtent -
                                        (widget.size.width + 14) * 2) {
                                  _requestMore();
                                }
                              } else if (widget.hasMore && !widget.loadingMore) {
                                _requestMore(advanceStep: 460);
                              }
                            },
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
    this.size = _classicPosterSize,
    this.score,
    this.progress,
    this.titleLeading,
    this.isEmby = false,
    this.tags,
  });
  final String title, subtitle;
  final String? score;
  final Widget artwork;
  final Size size;
  final Widget? titleLeading;
  final VoidCallback onTap;
  final double? progress;
  final bool isEmby;
  final EmbyPosterTags? tags;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return FocusRing(
      onTap: onTap,
      semanticLabel: isEmby
          ? [
              title,
              _taggedSubtitle(tags, subtitle),
            ].where((s) => s.isNotEmpty).join('，')
          : title,
      borderRadius: _classicSmallRadius,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          key: const ValueKey('classic-poster-card'),
          width: size.width,
          height: size.height,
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
              if (tags case final badges?)
                Positioned(top: 7, left: 7, child: badges),
              if (score case final value? when value.isNotEmpty)
                Positioned(
                  top: 7,
                  left: isEmby ? null : 7,
                  right: isEmby ? 7 : null,
                  child: _ClassicScore(score: value),
                ),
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
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.star_rounded,
              size: 13,
              color: dark ? const Color(0xFFFFD27D) : const Color(0xFF704000),
            ),
            const SizedBox(width: 2),
            Text(
              score,
              style: TextStyle(
                color: dark ? const Color(0xFFFFD27D) : const Color(0xFF704000),
                fontWeight: FontWeight.bold,
                fontSize: ClassicTokens.body,
                fontFeatures: AppType.numbers,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
