import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/api/models/vod_models.dart';
import '../../theme/app_appearance.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../library/emby_tag.dart';
import '../widgets/focus_ring.dart';
import 'catalog_poster_tags.dart';
import 'poster_image.dart';

/// v1.2.0 used the same fixed-ratio layout for the loading and populated grids.
class ClassicCatalogGrid extends StatelessWidget {
  const ClassicCatalogGrid({
    super.key,
    required this.items,
    required this.onItem,
    this.onItemSearch,
    this.controller,
    this.imageProviderFor,
    this.skeletonCount,
  });

  final List<VodItem> items;
  final ValueChanged<VodItem> onItem;
  final ValueChanged<VodItem>? onItemSearch;
  final ScrollController? controller;
  final ImageProvider? Function(VodItem)? imageProviderFor;
  final int? skeletonCount;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const padding = EdgeInsets.all(8);
      const spacing = 14.0;
      const aspect = .65;
      final columns = (constraints.maxWidth / 175).floor().clamp(3, 8);
      final width = math.max(
        1.0,
        (constraints.maxWidth - padding.horizontal - spacing * (columns - 1)) /
            columns,
      );
      final dpr = MediaQuery.devicePixelRatioOf(context);
      int tier(double value) =>
          math.max(1, (value * dpr * 1.02 / 32).ceil()) * 32;
      final tagsFor = posterTagsFor(items);
      final positions = <Key, int>{
        for (final (i, item) in items.indexed) ObjectKey(item): i,
      };
      return GridView.builder(
        key: const ValueKey('classic-catalog-grid'),
        controller: controller,
        primary: false,
        padding: padding,
        physics: skeletonCount != null
            ? const NeverScrollableScrollPhysics()
            : null,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: spacing,
          mainAxisSpacing: spacing,
          childAspectRatio: aspect,
        ),
        itemCount: skeletonCount ?? items.length,
        findChildIndexCallback: skeletonCount == null
            ? (key) => positions[key]
            : null,
        itemBuilder: (context, index) {
          if (skeletonCount != null) {
            return _ClassicSkeleton(
              key: ValueKey('classic-catalog-skeleton-$index'),
            );
          }
          final item = items[index];
          return _ClassicCatalogCard(
            key: ObjectKey(item),
            item: item,
            tags: tagsFor(item),
            image:
                imageProviderFor?.call(item) ??
                coverPosterImageProvider(
                  item.pic,
                  pixelWidth: tier(width),
                  pixelHeight: tier(width / aspect),
                  maxWidth: 512,
                ),
            onOpen: () => onItem(item),
            onSearch: onItemSearch != null &&
                    !item.isFolder &&
                    (item.action?.trim().isEmpty ?? true) &&
                    item.name.trim().isNotEmpty
                ? () => onItemSearch!(item)
                : null,
          );
        },
      );
    },
  );
}

const _radius = BorderRadius.all(Radius.circular(ClassicTokens.largeRadius));
const _mask = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  stops: [0, .45, .72, 1],
  colors: [
    Colors.transparent,
    Colors.transparent,
    Color(0xA6000000),
    Color(0xEB000000),
  ],
);

class _ClassicSkeleton extends StatelessWidget {
  const _ClassicSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: _radius,
        border: Border.all(color: context.glassBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(width: 42, height: 13, color: p.raised),
            const Spacer(),
            FractionallySizedBox(
              widthFactor: .65,
              child: Container(height: 12, color: p.raised),
            ),
            const SizedBox(height: 4),
            FractionallySizedBox(
              widthFactor: .3,
              child: Container(height: 10, color: p.raised),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClassicCatalogCard extends StatefulWidget {
  const _ClassicCatalogCard({
    super.key,
    required this.item,
    required this.tags,
    required this.image,
    required this.onOpen,
    this.onSearch,
  });
  final VodItem item;
  final Widget? tags;
  final ImageProvider? image;
  final VoidCallback onOpen;
  final VoidCallback? onSearch;

  @override
  State<_ClassicCatalogCard> createState() => _ClassicCatalogCardState();
}

class _ClassicCatalogCardState extends State<_ClassicCatalogCard> {
  bool _hover = false;

  String? get _badge {
    final item = widget.item;
    if (item.isFolder) {
      final kind = item.typeName?.trim() ?? '';
      if (item.sourceType == VodSourceType.emby && kind.isNotEmpty) {
        return kind;
      }
      return '目录';
    }
    if (item.tag case final tag?
        when item.sourceType == VodSourceType.site && tag.trim().isNotEmpty) {
      return tag;
    }
    final remarks = item.remarks ?? '';
    return const ['4K', '1080P', 'HD', '更新至', '完结', '超清'].any(remarks.contains)
        ? remarks
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final p = context.palette;
    final badge = _badge;
    final duration = AppMotion.durationOf(
      context,
      _hover ? AppMotion.enter : ClassicTokens.motionExit,
    );
    final fallback = ColoredBox(
      color: p.raised,
      child: Center(
        child: Icon(Icons.movie_creation_outlined, size: 40, color: p.textDim),
      ),
    );
    const scoreInk = Color(0xFFFFC107);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedScale(
        scale: _hover && !AppMotion.reduced(context) ? 1.02 : 1,
        duration: duration,
        curve: ClassicTokens.ease,
        child: FocusRing(
          onTap: widget.onOpen,
          semanticLabel: item.name,
          borderRadius: _radius,
          child: GestureDetector(
            onTap: widget.onOpen,
            onLongPress: widget.onSearch,
            excludeFromSemantics: item.sourceType != VodSourceType.emby,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: _hover ? 1.0 : 0.0),
              duration: duration,
              curve: ClassicTokens.ease,
              child: ClipRRect(
                borderRadius: _radius,
                child: Stack(
                  key: ValueKey('catalog-poster-${item.id}'),
                  fit: StackFit.expand,
                  children: [
                    if (widget.image case final image?)
                      Image(
                        image: image,
                        fit: BoxFit.cover,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => fallback,
                      )
                    else
                      fallback,
                    const DecoratedBox(
                      decoration: BoxDecoration(gradient: _mask),
                    ),
                    if (_hover)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              p.accentInk.withValues(alpha: .10),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    if (badge != null || widget.tags != null || item.embyFavorite)
                      Positioned(
                        left: 8,
                        top: 8,
                        right: 8,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 4,
                          children: [
                            ?widget.tags,
                            if (badge != null)
                              Flexible(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xB3121218),
                                    borderRadius: BorderRadius.circular(
                                      ClassicTokens.xsRadius,
                                    ),
                                    border: Border.all(
                                      color: const Color(0x33FFFFFF),
                                      width: .8,
                                    ),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x59000000),
                                        blurRadius: 4,
                                        offset: Offset(0, 1),
                                      ),
                                    ],
                                  ),
                                  child: Text(
                                    badge,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFF2F4F8),
                                      fontSize: ClassicTokens.body,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: .2,
                                    ),
                                  ),
                                ),
                              ),
                            if (item.embyFavorite) ...[
                              const Spacer(),
                              const EmbyFavoriteBadge(),
                            ],
                          ],
                        ),
                      ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Tooltip(
                              message: widget.onSearch == null
                                  ? item.name
                                  : '${item.name}\n长按左键搜索此片',
                              excludeFromSemantics: true,
                              child: Text(
                                item.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _hover
                                      ? Colors.white
                                      : const Color(0xFFF0F1F5),
                                  fontSize: ClassicTokens.label,
                                  letterSpacing: .2,
                                  fontWeight: _hover
                                      ? FontWeight.bold
                                      : FontWeight.w600,
                                  shadows: const [
                                    Shadow(
                                      color: Color(0xCC000000),
                                      blurRadius: 4,
                                      offset: Offset(0, 1),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (item.score case final score?
                                when score.trim().isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.star_rounded,
                                    size: 13,
                                    color: scoreInk,
                                  ),
                                  const SizedBox(width: 3),
                                  Flexible(
                                    child: Text(
                                      score,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: scoreInk,
                                        fontSize: ClassicTokens.body,
                                        fontWeight: FontWeight.bold,
                                        fontFeatures: AppType.numbers,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              builder: (_, t, child) => CustomPaint(
                foregroundPainter: _ClassicCardOutline(
                  Color.lerp(context.glassBorder, p.accentInk, t)!,
                  1 + .6 * t,
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ClassicCardOutline extends CustomPainter {
  const _ClassicCardOutline(this.color, this.width);
  final Color color;
  final double width;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(width / 2);
    if (rect.isEmpty) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect,
        Radius.circular(ClassicTokens.largeRadius - width / 2),
      ),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width,
    );
  }

  @override
  bool shouldRepaint(_ClassicCardOutline old) =>
      old.color != color || old.width != width;
}
