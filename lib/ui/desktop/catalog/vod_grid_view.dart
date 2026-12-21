import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/api/models/vod_models.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../components/curtain_panels.dart';
import '../library/emby_tag.dart';
import '../widgets/focus_ring.dart';
import 'catalog_poster_tags.dart';
import 'poster_image.dart';
import 'classic_catalog_grid.dart';
import 'glass_media.dart';
import 'search_site_groups.dart';

abstract final class VodGridMetrics {
  static const double spacing = AppSpacing.lg;
  static const int posterCacheWidth = 512;
  static const _rowPosterSize = Size(60, 90);
  static const _posterHoverScale = 1.03;

  static double gutter(double width) =>
      width >= 1160 ? AppSpacing.page : AppSpacing.xl;

  static ({
    EdgeInsets padding,
    SliverGridDelegate delegate,
    double caption,
    int titleLines,
    Size posterSize,
  })
  layout(
    BuildContext context,
    double width, {
    bool search = false,
    bool inPage = false,
  }) {
    if (context.isGlass) {
      final media = GlassMediaMetrics(context, width);
      final inset = GlassTokens.gutter(width);
      final available = math.max(1.0, width - 2 * inset);
      final cols = search
          ? (width >= 980 && media.scaler.scale(17) <= 28 ? 2 : 1)
          : media.columns(available);
      final gap = search ? 14.0 : media.gap;
      final w = (available - gap * (cols - 1)) / cols;
      final poster = search ? const Size(66, 93) : Size(w, w * 1.5);
      final caption = media.captionHeight();
      final rowHeight = math.max(
        poster.height,
        (media.scaler.scale(17) * 1.4).ceil() +
            (media.scaler.scale(13) * 1.5).ceil() * 2 +
            22.0,
      );
      return (
        padding: EdgeInsets.symmetric(
          horizontal: inset,
          vertical: inPage ? 0 : 16,
        ),
        delegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          crossAxisSpacing: gap,
          mainAxisSpacing: search ? gap : media.rowGap,
          mainAxisExtent: search
              ? rowHeight + (width <= 720 ? 18 : 24)
              : poster.height + caption,
        ),
        caption: caption,
        titleLines: 1,
        posterSize: poster,
      );
    }
    final inset = gutter(width);
    final available = math.max(1.0, width - 2 * inset);
    final cols = search
        ? (width >= 740 ? 2 : 1)
        : ((available + spacing) / (150 + spacing)).floor().clamp(2, 8);
    final w = (available - (cols - 1) * spacing) / cols;
    final posterSize = search ? _rowPosterSize : Size(w, w * 1.5);
    final scaler = MediaQuery.textScalerOf(context);
    final titleLines =
        width < 960 || scaler.scale(AppType.label) > AppType.label ? 2 : 1;
    final caption = math.max(
      44.0,
      AppSpacing.sm +
          (scaler.scale(AppType.label) * 1.4).ceil() * titleLines +
          (scaler.scale(AppType.caption) * 1.5).ceil(),
    );
    return (
      padding: inPage
          ? EdgeInsets.symmetric(horizontal: inset)
          : EdgeInsets.fromLTRB(inset, AppSpacing.sm, inset, AppSpacing.xl),
      delegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        crossAxisSpacing: spacing,
        mainAxisSpacing: search ? AppSpacing.sm : AppSpacing.xl,
        mainAxisExtent: search
            ? math.max(
                108.0,
                scaler.scale(AppType.title) * 1.4 +
                    scaler.scale(AppType.caption) * 3 +
                    26,
              )
            : posterSize.height + caption,
      ),
      caption: caption,
      titleLines: titleLines,
      posterSize: posterSize,
    );
  }
}

class VodGridView extends StatelessWidget {
  const VodGridView({
    super.key,
    required this.items,
    required this.onItemTap,
    this.onItemSearch,
    this.imageProviderFor,
    this.controller,
    this.searchResults = false,
    this.horizontalRows = false,
    this.searchQuery,
    this.asSliver = false,
  });
  final List<VodItem> items;
  final ValueChanged<VodItem> onItemTap;
  final ValueChanged<VodItem>? onItemSearch;
  final ImageProvider? Function(VodItem)? imageProviderFor;
  final ScrollController? controller;
  final bool searchResults, horizontalRows, asSliver;
  final String? searchQuery;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      const empty = CurtainStatusPanel(
        icon: Icons.movie_outlined,
        title: '当前分类暂无影视内容',
        message: '试试其他分类，或切换片源后重新查看。',
      );
      return asSliver ? const SliverToBoxAdapter(child: empty) : empty;
    }
    if (context.palette.classic &&
        !asSliver &&
        !horizontalRows &&
        !searchResults) {
      return ClassicCatalogGrid(
        items: items,
        onItem: onItemTap,
        onItemSearch: onItemSearch,
        controller: controller,
        imageProviderFor: imageProviderFor,
      );
    }
    final horizontal = horizontalRows || searchResults;
    final tagsFor = posterTagsFor(items);
    final itemIndexes = searchResults
        ? {for (final (index, item) in items.indexed) ObjectKey(item): index}
        : null;
    final ChildIndexGetter? findItemIndex = itemIndexes == null
        ? null
        : (key) => itemIndexes[key];
    Widget grid(BuildContext context, double width) {
      final layout = VodGridMetrics.layout(
        context,
        width,
        search: horizontal,
        inPage: asSliver,
      );
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final glass = context.isGlass ? GlassMediaMetrics(context, width) : null;
      final scale = horizontal
          ? dpr
          : dpr * (glass == null ? VodGridMetrics._posterHoverScale : 1.06);
      // Bucket physical sizes so tiny window resizes keep the same cache key.
      int pixelTier(double length) =>
          math.max(1, (length * scale / 32).ceil()) * 32;
      final pixelWidth = pixelTier(layout.posterSize.width);
      final pixelHeight = pixelTier(layout.posterSize.height);
      Widget itemBuilder(BuildContext context, int index) {
        final item = items[index];
        final image =
            imageProviderFor?.call(item) ??
            coverPosterImageProvider(
              item.pic,
              pixelWidth: pixelWidth,
              pixelHeight: pixelHeight,
              maxWidth: horizontal ? 240 : VodGridMetrics.posterCacheWidth,
            );
        return _CatalogCard(
          key: searchResults ? ObjectKey(item) : null,
          item: item,
          tags: tagsFor(item),
          image: image,
          glass: glass,
          posterSize: layout.posterSize,
          onOpen: () => onItemTap(item),
          onSearch:
              onItemSearch != null &&
                  !item.isFolder &&
                  (item.action?.trim().isEmpty ?? true) &&
                  item.name.trim().isNotEmpty
              ? () => onItemSearch!(item)
              : null,
          horizontal: horizontal,
          searchResult: searchResults,
          query: searchQuery,
          caption: layout.caption,
          titleLines: layout.titleLines,
        );
      }

      if (asSliver) {
        return SliverPadding(
          padding: layout.padding,
          sliver: SliverGrid.builder(
            gridDelegate: layout.delegate,
            itemCount: items.length,
            itemBuilder: itemBuilder,
            findChildIndexCallback: findItemIndex,
          ),
        );
      }
      return GridView.builder(
        controller: controller,
        padding: layout.padding,
        gridDelegate: layout.delegate,
        itemCount: items.length,
        itemBuilder: itemBuilder,
        findChildIndexCallback: findItemIndex,
      );
    }

    return asSliver
        ? SliverLayoutBuilder(
            builder: (context, c) => grid(context, c.crossAxisExtent),
          )
        : LayoutBuilder(builder: (context, c) => grid(context, c.maxWidth));
  }
}

class _CatalogCard extends StatefulWidget {
  const _CatalogCard({
    super.key,
    required this.item,
    required this.tags,
    required this.image,
    required this.glass,
    required this.posterSize,
    required this.onOpen,
    this.onSearch,
    required this.horizontal,
    required this.searchResult,
    required this.query,
    required this.caption,
    required this.titleLines,
  });
  final VodItem item;
  final Widget? tags;
  final ImageProvider? image;
  final GlassMediaMetrics? glass;
  final Size posterSize;
  final VoidCallback onOpen;
  final VoidCallback? onSearch;
  final bool horizontal, searchResult;
  final String? query;
  final double caption;
  final int titleLines;

  @override
  State<_CatalogCard> createState() => _CatalogCardState();
}

class _CatalogCardState extends State<_CatalogCard> {
  bool _hover = false;
  bool _focus = false;

  String? get _badge {
    if (widget.item.isFolder) {
      final kind = widget.item.typeName?.trim() ?? '';
      if (widget.item.sourceType == VodSourceType.emby && kind.isNotEmpty) {
        return kind;
      }
      return '目录';
    }
    final tag = widget.item.tag?.trim() ?? '';
    if (widget.item.sourceType == VodSourceType.site && tag.isNotEmpty) {
      return tag;
    }
    final remarks = widget.item.remarks ?? '';
    return const ['4K', '1080P', 'HD', '更新至', '完结', '超清'].any(remarks.contains)
        ? remarks
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final active = _hover || _focus;
    final radius = BorderRadius.circular(
      widget.horizontal
          ? (widget.glass == null ? AppRadii.md : 21)
          : widget.glass?.radius ?? AppRadii.sm,
    );
    return Tooltip(
      message: widget.onSearch == null ? item.name : '${item.name}\n长按左键搜索此片',
      excludeFromSemantics: true,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onFocusChange: (value) {
          if (_focus != value) setState(() => _focus = value);
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: FocusRing(
            onTap: widget.onOpen,
            borderRadius: radius,
            semanticLabel: item.name,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onOpen,
              onLongPress: widget.onSearch,
              excludeFromSemantics: item.sourceType != VodSourceType.emby,
              child: widget.horizontal
                  ? _row(context, active)
                  : _poster(context, active),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, bool active) {
    final p = context.palette;
    final item = widget.item;
    final details = _metadata([item.year, item.typeName, item.area]);
    final remark = _metadata([item.remarks]);
    final score = item.score?.trim() ?? '';
    final glass = widget.glass;
    final compact = glass != null && glass.width <= 720;
    final imageRadius = BorderRadius.circular(glass == null ? AppRadii.xs : 11);
    final cap = TextStyle(
      fontSize: glass == null ? AppType.caption : 13,
      height: 1.5,
      color: glass == null ? p.t3 : p.t2,
    );
    final showOrigin =
        widget.searchResult && item.sourceType == VodSourceType.site;
    final caption = showOrigin ? searchSiteGroupName(item) : score;
    final style = TextStyle(
      fontSize: glass == null ? AppType.title : 17,
      height: 1.4,
      fontWeight: FontWeight.w600,
      color: p.t1,
    );
    final query = widget.query;
    final Iterable<Match> hits = query == null || query.isEmpty
        ? const <Match>[]
        : RegExp(
            RegExp.escape(query),
            caseSensitive: false,
          ).allMatches(item.name);
    final decoratedName = <InlineSpan>[];
    var offset = 0;
    for (final hit in hits) {
      if (hit.start > offset) {
        decoratedName.add(
          TextSpan(text: item.name.substring(offset, hit.start)),
        );
      }
      decoratedName.add(
        TextSpan(
          text: hit.group(0),
          style: TextStyle(color: p.ink),
        ),
      );
      offset = hit.end;
    }
    if (offset < item.name.length) {
      decoratedName.add(TextSpan(text: item.name.substring(offset)));
    }
    return DecoratedBox(
      key: ValueKey('catalog-result-${item.id}'),
      decoration: glass != null
          ? GlassTokens.decoration(context, selected: active)
          : BoxDecoration(
              color: active ? p.s2 : p.s1,
              border: Border.all(color: active ? p.lineStrong : p.line),
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
      child: Padding(
        padding: glass == null
            ? const EdgeInsets.fromLTRB(9, 9, 13, 9)
            : compact
            ? const EdgeInsets.all(9)
            : const EdgeInsets.fromLTRB(12, 12, 18, 12),
        child: Row(
          spacing: glass == null ? AppSpacing.lg : (compact ? 10 : 18),
          children: [
            SizedBox(
              key: ValueKey('catalog-poster-${item.id}'),
              width: widget.posterSize.width,
              height: widget.posterSize.height,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: imageRadius,
                  boxShadow: AppShadows.level1(Theme.of(context).brightness),
                ),
                child: ClipRRect(
                  borderRadius: imageRadius,
                  child: posterWithTags(
                    _image(context, thumbnail: true),
                    widget.tags,
                    inset: 3,
                  ),
                ),
              ),
            ),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: glass == null ? AppSpacing.xs : 6,
                children: [
                  Text.rich(
                    TextSpan(children: decoratedName),
                    style: style,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (details.isNotEmpty)
                    Text(
                      details,
                      style: cap,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (caption.isNotEmpty || remark.isNotEmpty)
                    Row(
                      spacing: AppSpacing.sm,
                      children: [
                        if (caption.isNotEmpty)
                          Flexible(
                            child: _Badge(
                              label: caption,
                              bg: glass == null
                                  ? p.s3
                                  : GlassTokens.wash(context),
                              fg: p.t2,
                              icon: showOrigin
                                  ? Icons.storage_rounded
                                  : Icons.star_rounded,
                            ),
                          ),
                        if (remark.isNotEmpty)
                          Expanded(
                            child: Text(
                              remark,
                              style: cap.copyWith(color: p.t2),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
            ExcludeSemantics(
              child: Icon(Icons.chevron_right_rounded, color: p.t3, size: 17.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _poster(BuildContext context, bool active) {
    final item = widget.item;
    final p = context.palette;
    final glass = widget.glass;
    final radius = BorderRadius.circular(glass?.radius ?? AppRadii.sm);
    final score = item.score?.trim() ?? '';
    final badge = _badge;
    final details = _metadata([
      item.year,
      item.remarks ??
          (item.isFolder && item.typeName == badge ? null : item.typeName),
    ]);
    final rated = score.isNotEmpty && score != '0' && score != '0.0';
    final tag = rated && !item.isFolder ? score : badge;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: active
                  ? AppShadows.level2(Theme.of(context).brightness)
                  : AppShadows.level1(Theme.of(context).brightness),
            ),
            child: CustomPaint(
              key: ValueKey('catalog-poster-${item.id}'),
              foregroundPainter: active && glass == null
                  ? _PosterOutline(p.ink)
                  : null,
              child: ClipRRect(
                borderRadius: radius,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedScale(
                      scale: active && !AppMotion.reduced(context)
                          ? (glass == null
                                ? VodGridMetrics._posterHoverScale
                                : 1.06)
                          : 1,
                      duration: AppMotion.durationOf(
                        context,
                        active ? AppMotion.enter : AppMotion.exit,
                      ),
                      curve: AppMotion.ease,
                      child: _image(context),
                    ),
                    if (glass != null) ...[
                      if (widget.tags != null)
                        Positioned(
                          top: AppSpacing.sm,
                          left: AppSpacing.sm,
                          child: widget.tags!,
                        ),
                      if (tag != null)
                        Positioned(
                          top: glass.width <= 575 ? 6 : 10,
                          right: glass.width <= 575 ? 6 : 11,
                          left: 6,
                          child: Align(
                            alignment: Alignment.topRight,
                            child: GlassCoverTag(
                              tag,
                              score: rated && !item.isFolder,
                            ),
                          ),
                        ),
                      DecoratedBox(decoration: glass.outline(active)),
                    ] else ...[
                      if (widget.tags != null || badge != null)
                        Positioned(
                          top: AppSpacing.sm,
                          left: AppSpacing.sm,
                          right: rated && !item.isFolder ? 56 : AppSpacing.sm,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: AppSpacing.xs,
                            children: [
                              ?widget.tags,
                              if (badge != null)
                                _Badge(
                                  label: badge,
                                  fg: AppOverlay.foreground,
                                  bg: AppOverlay.chip,
                                ),
                            ],
                          ),
                        ),
                      if (rated && !item.isFolder)
                        Positioned(
                          right: AppSpacing.sm,
                          top: AppSpacing.sm,
                          child: _Badge(
                            label: score,
                            fg: AppOverlay.foreground,
                            bg: AppOverlay.chip,
                            icon: Icons.star_rounded,
                            iconColor: AppOverlay.star,
                          ),
                        ),
                    ],
                    if (item.embyFavorite)
                      const Positioned(
                        right: AppSpacing.sm,
                        bottom: AppSpacing.sm,
                        child: EmbyFavoriteBadge(),
                      ),
                    if (active && glass == null)
                      Center(
                        child: DecoratedBox(
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppOverlay.foreground,
                          ),
                          child: SizedBox.square(
                            dimension: 44,
                            child: Icon(
                              item.isFolder
                                  ? Icons.folder_open_outlined
                                  : Icons.play_arrow_rounded,
                              size: 20,
                              color: AppOverlay.ink,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        SizedBox(
          height: widget.caption,
          child: Padding(
            padding: glass == null
                ? const EdgeInsets.only(top: AppSpacing.sm)
                : EdgeInsets.fromLTRB(2, glass.top, 2, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: glass?.spacing ?? 0,
              children: [
                Flexible(
                  child: Text(
                    item.name,
                    maxLines: widget.titleLines,
                    overflow: TextOverflow.ellipsis,
                    style:
                        glass?.title ??
                        TextStyle(
                          fontSize: AppType.label,
                          height: 1.4,
                          fontWeight: FontWeight.w500,
                          color: p.t1,
                        ),
                  ),
                ),
                if (details.isNotEmpty)
                  Flexible(
                    child: Text(
                      details,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          glass?.subtitle ??
                          TextStyle(
                            fontSize: AppType.caption,
                            height: 1.5,
                            color: p.t3,
                          ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _image(BuildContext context, {bool thumbnail = false}) {
    final p = context.palette;
    final item = widget.item;
    final fallback = ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [p.s3, p.s1],
          ),
        ),
        child: item.isFolder || thumbnail
            ? Center(
                child: Icon(
                  item.isFolder
                      ? Icons.folder_outlined
                      : Icons.movie_creation_outlined,
                  color: p.t2,
                ),
              )
            : Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: RichText(
                    text: TextSpan(
                      text: item.name,
                      style: DefaultTextStyle.of(context).style.copyWith(
                        fontSize: AppType.h2,
                        height: 1.3,
                        color: p.t2,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    textScaler: MediaQuery.textScalerOf(context),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
      ),
    );
    return widget.image == null
        ? fallback
        : Image(
            image: widget.image!,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => fallback,
          );
  }
}

String _metadata(List<String?> parts) => parts
    .whereType<String>()
    .map((value) => value.trim())
    .where((value) => value.isNotEmpty)
    .join(' · ');

class _Badge extends StatelessWidget {
  const _Badge({
    required this.label,
    required this.fg,
    required this.bg,
    this.icon,
    this.iconColor,
  });
  final String label;
  final Color fg, bg;
  final Color? iconColor;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(context.isGlass ? 8 : AppRadii.xs),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 20),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: context.isGlass ? 3 : 0,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            if (icon != null) Icon(icon, color: iconColor ?? fg, size: 13.75),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: context.isGlass ? 13 : AppType.caption,
                  height: context.isGlass ? 1.5 : null,
                  color: fg,
                  fontWeight: FontWeight.w600,
                  fontFeatures: AppType.numbers,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _PosterOutline extends CustomPainter {
  const _PosterOutline(this.color);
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
  bool shouldRepaint(_PosterOutline old) => old.color != color;
}
