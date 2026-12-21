import 'package:flutter/material.dart';
import '../../../core/api/models/vod_models.dart';
import '../../theme/app_palette.dart';
import '../widgets/focus_ring.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import 'catalog_poster_tags.dart';

/// 桌面端搜索结果文字列表视图（搜索显示 = 文字列表时使用）。
///
/// 仅负责渲染非空结果行；空态（含聚合开 / 关文案）由搜索结果区统一呈现。
class VodListView extends StatelessWidget {
  final List<VodItem> items;
  final ValueChanged<VodItem> onItemTap;
  final ValueChanged<VodItem>? onItemSearch;
  final ScrollController? controller;
  final bool asSliver;
  final double gutter;

  const VodListView({
    super.key,
    required this.items,
    required this.onItemTap,
    this.onItemSearch,
    this.controller,
    this.asSliver = false,
    this.gutter = AppSpacing.lg,
  });

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final tagsFor = posterTagsFor(items);
    final itemIndexes = {
      for (final (index, item) in items.indexed) ObjectKey(item): index,
    };
    int? findItemIndex(Key key) => itemIndexes[key];
    Widget row(BuildContext context, int index) {
      final item = items[index];
      return _VodListRow(
        key: ObjectKey(item),
        item: item,
        tags: tagsFor(item),
        onTap: () => onItemTap(item),
        onSearch:
            onItemSearch != null &&
                !item.isFolder &&
                (item.action?.trim().isEmpty ?? true) &&
                item.name.trim().isNotEmpty
            ? () => onItemSearch!(item)
            : null,
      );
    }

    Widget separator(BuildContext context, int index) => context.isGlass
        ? const SizedBox(height: 14)
        : Divider(height: 1, thickness: .6, color: palette.divider);
    if (asSliver) {
      return SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        sliver: SliverList.separated(
          itemCount: items.length,
          itemBuilder: row,
          separatorBuilder: separator,
          findItemIndexCallback: findItemIndex,
        ),
      );
    }
    return ListView.separated(
      controller: controller,
      padding: EdgeInsets.symmetric(
        horizontal: gutter,
        vertical: AppSpacing.md,
      ),
      itemCount: items.length,
      separatorBuilder: separator,
      itemBuilder: row,
      findItemIndexCallback: findItemIndex,
    );
  }
}

class _VodListRow extends StatefulWidget {
  final VodItem item;
  final Widget? tags;
  final VoidCallback onTap;
  final VoidCallback? onSearch;

  const _VodListRow({
    super.key,
    required this.item,
    required this.tags,
    required this.onTap,
    this.onSearch,
  });

  @override
  State<_VodListRow> createState() => _VodListRowState();
}

class _VodListRowState extends State<_VodListRow> {
  bool _isHovered = false;
  bool _isPressed = false;
  late final FocusNode _focusNode = FocusNode()
    ..addListener(_handleFocusChange);

  void _handleFocusChange() => setState(() {});

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  /// 悬停节奏（D2）：进 200ms / 出 140ms。
  Duration get _hoverMotion => AppMotion.durationOf(
    context,
    _isHovered || _isPressed || _focusNode.hasFocus
        ? AppMotion.enter
        : AppMotion.exit,
  );

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final item = widget.item;
    final selected = _focusNode.hasFocus || _isPressed;
    final glass = context.isGlass;
    final radius = BorderRadius.circular(glass ? 21 : AppRadii.md);
    final siteName = item.siteName?.trim() ?? '';
    final source = siteName.isNotEmpty
        ? siteName
        : (item.tag?.trim().isNotEmpty ?? false ? item.tag! : '未知来源');
    final score = item.score?.trim() ?? '';
    final hasScore = score.isNotEmpty;
    final remarks = item.remarks?.trim() ?? '';
    final year = item.year?.trim() ?? '';
    final hasMetas = hasScore || remarks.isNotEmpty || year.isNotEmpty;

    final metadata = <Widget>[
      ?widget.tags,
      if (item.sourceType == VodSourceType.site)
        Tooltip(
          message: source,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: glass ? GlassTokens.wash(context) : palette.card,
              borderRadius: BorderRadius.circular(AppRadii.sm),
              border: Border.all(color: palette.divider, width: 1),
            ),
            child: Text(
              source,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppType.caption,
                fontWeight: FontWeight.w500,
                color: palette.textSub,
              ),
            ),
          ),
        ),
      if (hasMetas)
        Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (hasScore)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.star_rounded, size: 12, color: palette.warning),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                      score,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppType.body,
                        color: palette.textBody,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            if (remarks.isNotEmpty)
              Tooltip(
                message: remarks,
                child: Text(
                  remarks,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppType.body,
                    color: palette.textSub,
                  ),
                ),
              ),
            if (year.isNotEmpty)
              Text(
                '$year年',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppType.body,
                  color: palette.textSub,
                ),
              ),
          ],
        ),
    ];

    return FocusRing(
      focusNode: _focusNode,
      onTap: widget.onTap,
      semanticLabel: item.name,
      borderRadius: radius,
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onSearch,
        canRequestFocus: false,
        borderRadius: radius,
        hoverColor: Colors.transparent,
        highlightColor: Colors.transparent,
        splashFactory: AppMotion.reduced(context)
            ? NoSplash.splashFactory
            : Theme.of(context).splashFactory,
        onHover: (hovering) => setState(() => _isHovered = hovering),
        onHighlightChanged: (pressed) => setState(() => _isPressed = pressed),
        child: AnimatedContainer(
          duration: _hoverMotion,
          curve: AppMotion.ease,
          decoration: glass
              ? GlassTokens.decoration(
                  context,
                  selected: selected || _isHovered,
                )
              : BoxDecoration(
                  color: selected
                      ? palette.selectionFill
                      : _isHovered
                      ? palette.hover
                      : Colors.transparent,
                  borderRadius: radius,
                ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                Expanded(
                  child: AnimatedDefaultTextStyle(
                    duration: _hoverMotion,
                    curve: AppMotion.ease,
                    style: DefaultTextStyle.of(context).style.copyWith(
                      fontSize: AppType.title,
                      color: selected
                          ? palette.selectionInk
                          : _isHovered
                          ? palette.textTitle
                          : palette.textMain,
                      fontWeight: FontWeight.w600,
                    ),
                    child: Tooltip(
                      message: widget.onSearch == null
                          ? item.name
                          : '${item.name}\n长按左键搜索此片',
                      excludeFromSemantics: true,
                      child: Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth / 2,
                  ),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: metadata,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
