import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/api/models/vod_models.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../components/curtain_panels.dart';
import '../widgets/focus_ring.dart';
import 'poster_image.dart';
import 'classic_catalog_grid.dart';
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
      final scale = horizontal ? dpr : dpr * VodGridMetrics._posterHoverScale;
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
          image: image,
          onOpen: () => onItemTap(item),
          onSearch: onItemSearch != null &&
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
    required this.image,
    required this.onOpen,
    this.onSearch,
    required this.horizontal,
    required this.searchResult,
    required this.query,
    required this.caption,
    required this.titleLines,
  });
  final VodItem item;
  final ImageProvider? image;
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
    if (widget.item.isFolder) return '目录';
    final tag = widget.item.tag?.trim() ?? '';
    if (tag.isNotEmpty) return tag;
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
      widget.horizontal ? AppRadii.md : AppRadii.sm,
    );
    return Tooltip(
      message: widget.onSearch == null
          ? item.name
          : '${item.name}\n长按左键搜索此片',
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
              excludeFromSemantics: true,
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
    final source = searchSiteGroupName(item);
    final score = item.score?.trim() ?? '';
    final cap = TextStyle(fontSize: AppType.caption, height: 1.5, color: p.t3);
    final caption = widget.searchResult ? source : score;
    final style = TextStyle(
      fontSize: AppType.title,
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
      if (hit.start > offset)
        decoratedName.add(
          TextSpan(text: item.name.substring(offset, hit.start)),
        );
      decoratedName.add(
        TextSpan(
          text: hit.group(0),
          style: TextStyle(color: p.ink),
        ),
      );
      offset = hit.end;
    }
    if (offset < item.name.length)
      decoratedName.add(TextSpan(text: item.name.substring(offset)));
    return DecoratedBox(
      key: ValueKey('catalog-result-${item.id}'),
      decoration: BoxDecoration(
        color: active ? p.s2 : p.s1,
        border: Border.all(color: active ? p.lineStrong : p.line),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(9, 9, 13, 9),
        child: Row(
          spacing: AppSpacing.lg,
          children: [
            SizedBox(
              key: ValueKey('catalog-poster-${item.id}'),
              width: VodGridMetrics._rowPosterSize.width,
              height: VodGridMetrics._rowPosterSize.height,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.xs),
                  boxShadow: AppShadows.level1(Theme.of(context).brightness),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.xs),
                  child: _image(context, thumbnail: true),
                ),
              ),
            ),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.xs,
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
                              bg: p.s3,
                              fg: p.t2,
                              icon: widget.searchResult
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
    final radius = BorderRadius.circular(AppRadii.sm);
    final score = item.score?.trim() ?? '';
    final badge = _badge;
    final details = _metadata([item.year, item.remarks ?? item.typeName]);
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
              foregroundPainter: active ? _PosterOutline(p.ink) : null,
              child: ClipRRect(
                borderRadius: radius,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedScale(
                      scale: active && !AppMotion.reduced(context)
                          ? VodGridMetrics._posterHoverScale
                          : 1,
                      duration: AppMotion.durationOf(
                        context,
                        active ? AppMotion.enter : AppMotion.exit,
                      ),
                      curve: AppMotion.ease,
                      child: _image(context),
                    ),
                    if (badge != null)
                      Positioned(
                        top: AppSpacing.sm,
                        left: AppSpacing.sm,
                        right: AppSpacing.sm,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: _Badge(
                            label: badge,
                            fg: AppOverlay.foreground,
                            bg: AppOverlay.chip,
                          ),
                        ),
                      ),
                    if (active) ...[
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
                      if (score.isNotEmpty)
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
                  ],
                ),
              ),
            ),
          ),
        ),
        SizedBox(
          height: widget.caption,
          child: Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: Text(
                    item.name,
                    maxLines: widget.titleLines,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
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
                      style: TextStyle(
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
      borderRadius: BorderRadius.circular(AppRadii.xs),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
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
                  fontSize: AppType.caption,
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
    final inset = AppFocus.ringWidth / 2;
    final rect = (Offset.zero & size).deflate(inset);
    if (rect.isEmpty) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(AppRadii.sm - inset)),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = AppFocus.ringWidth,
    );
  }

  @override
  bool shouldRepaint(_PosterOutline old) => old.color != color;
}
