import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/api/models/vod_models.dart';
import '../../theme/app_appearance.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../components/curtain_components.dart';
import '../widgets/app_motion.dart';
import '../widgets/desktop_config_loading.dart';
import '../widgets/horizontal_scroll_area.dart';
import '../widgets/focus_ring.dart';
import 'category_filter_bar.dart';
import 'classic_catalog_grid.dart';
import 'classic_filter_pill.dart';
import 'curtain_catalog_header.dart';
import 'search_site_bar.dart';
import 'search_site_groups.dart';
import 'vod_grid_skeleton.dart';
import 'vod_grid_view.dart';
import 'vod_list_view.dart';

part 'classic_catalog_page.dart';

class CurtainBrowsePage extends StatelessWidget {
  const CurtainBrowsePage({
    super.key,
    required this.sourceName,
    required this.categories,
    required this.categoryId,
    required this.onCategory,
    required this.categoryScroll,
    required this.filters,
    required this.selection,
    required this.filtersExpanded,
    required this.onToggleFilters,
    required this.onFilters,
    required this.results,
    required this.ratingPick,
    required this.onRefresh,
    this.onSource,
    this.sourceControl,
    this.beforeCategories,
    this.beforeResults,
    this.onBackToRecommendations,
  });
  final String? sourceName, categoryId;
  final List<VodCategory> categories;
  final ValueChanged<VodCategory> onCategory;
  final ScrollController categoryScroll;
  final List<VodFilter> filters;
  final Map<String, String> selection;
  final bool filtersExpanded;
  final VoidCallback onToggleFilters, onRefresh;
  final ValueChanged<BuildContext>? onSource;
  final VoidCallback? onBackToRecommendations;
  final ValueChanged<Map<String, String>> onFilters;
  final CurtainCatalogResults results;
  final Widget ratingPick;
  final Widget? sourceControl;
  final Widget? beforeCategories;
  final Widget? beforeResults;

  @override
  Widget build(BuildContext context) => AppAppearance.of(context).isClassic
      ? _buildClassicBrowse(context, this)
      : results.buildPage(
          context,
          showBackToTop: true,
          header: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CurtainCatalogHeader(
                sourceName: sourceName,
                onSource: onSource,
                list: results.list,
                onListChanged: results.onListChanged,
                ratingPick: ratingPick,
                sourceControl: sourceControl,
                onRefresh: results.loading ? null : onRefresh,
              ),
              if (beforeCategories case final topBanner?) topBanner,
              if (categories.isNotEmpty || filters.isNotEmpty)
                Column(
                  key: const ValueKey('category-filter-section'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (context.isGlass)
                      _glassCategories(context)
                    else
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: context.palette.line),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 1),
                        child: Row(
                          children: [
                            Expanded(
                              child: SizedBox(
                                height: 40,
                                child: HorizontalScrollArea(
                                  controller: categoryScroll,
                                  child: ListView.separated(
                                    key: const ValueKey('category-bar'),
                                    controller: categoryScroll,
                                    scrollDirection: Axis.horizontal,
                                    itemCount: categories.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(width: 28),
                                    itemBuilder: (context, index) {
                                      final category = categories[index];
                                      return CurtainTab(
                                        label: category.name,
                                        selected: category.id == categoryId,
                                        onPressed: () => onCategory(category),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                            if (filters.isNotEmpty && !filtersExpanded) ...[
                              const SizedBox(width: AppSpacing.sm),
                              CategoryFilterToggle(
                                filters: filters,
                                selection: selection,
                                expanded: false,
                                onToggle: onToggleFilters,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (filtersExpanded && filters.isNotEmpty) ...[
                      if (context.isGlass) const SizedBox(height: 16),
                      CategoryFilterBar(
                        filters: filters,
                        selection: selection,
                        onChanged: onFilters,
                        onCollapse: onToggleFilters,
                      ),
                      SizedBox(height: context.isGlass ? 24 : 20),
                    ] else
                      const SizedBox(height: 20),
                  ],
                ),
              if (beforeResults case final banner?) banner,
            ],
          ),
        );

  Widget _glassCategories(BuildContext context) => Row(
    spacing: 14,
    children: [
      Expanded(
        child: Align(
          alignment: Alignment.centerLeft,
          child: HorizontalScrollArea(
            controller: categoryScroll,
            child: SingleChildScrollView(
              key: const ValueKey('category-bar'),
              controller: categoryScroll,
              scrollDirection: Axis.horizontal,
              child: categories.isEmpty ? const SizedBox.shrink() : CurtainSegmented<VodCategory?>(
                options: [
                  for (final category in categories)
                    CurtainOption(value: category, label: category.name),
                ],
                value: categories.where((c) => c.id == categoryId).firstOrNull,
                onChanged: (category) {
                  if (category != null) onCategory(category);
                },
              ),
            ),
          ),
        ),
      ),
      if (filters.isNotEmpty && !filtersExpanded)
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width <= 575 ? MediaQuery.sizeOf(context).width * .42 : 320),
          child: CategoryFilterToggle(
            filters: filters,
            selection: selection,
            expanded: false,
            onToggle: onToggleFilters,
          ),
        ),
    ],
  );
}

class CurtainSearchPage extends StatelessWidget {
  const CurtainSearchPage({
    super.key,
    required this.query,
    required this.totalResults,
    required this.groups,
    required this.selectedSite,
    required this.onSite,
    required this.generation,
    required this.results,
    required this.aggregate,
    this.completed,
    this.total,
    this.onStop,
    this.notice,
    this.onRetry,
  });

  final String query;
  final int totalResults, generation;
  final bool aggregate;
  final List<SearchSiteGroup> groups;
  final String? selectedSite, notice;
  final ValueChanged<String?> onSite;
  final int? completed, total;
  final VoidCallback? onStop, onRetry;
  final CurtainCatalogResults results;

  @override
  Widget build(BuildContext context) {
    final onStop = this.onStop;
    final notice = this.notice;
    final glass = context.isGlass;
    final width = MediaQuery.sizeOf(context).width;
    final stacked = glass && (width < 720 || MediaQuery.textScalerOf(context).scale(14) > 21);
    final progress = onStop == null ? null : _SearchProgress(
      completed ?? 0,
      total ?? 0,
      onStop,
      aggregate: aggregate,
    );
    return results.buildPage(
      context,
      query: query,
      // 切换分组后立即重算滚动范围，不沿用上一组的末行；同组续页保留卡片状态。
      resultKey: ValueKey((generation, selectedSite)),
      showBackToTop: glass,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            key: const ValueKey('curtain-search-heading'),
            padding: glass
                ? EdgeInsets.only(top: width <= 575 ? 16 : 26, bottom: 20)
                : const EdgeInsets.only(top: 20, bottom: AppSpacing.lg),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: AppSpacing.lg,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: glass ? 6 : 0,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          '“$query” 的搜索结果',
                          style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                            fontSize: glass ? width <= 575 ? 23 : width <= 720 ? 26 : width <= 1180 ? 30 : width < 1600 ? 34 : 40 : null,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        '${aggregate ? '聚合搜索' : '站内搜索'} · 已返回 $totalResults 条',
                        style: TextStyle(
                          fontSize: AppType.label,
                          height: 1.4,
                          color: context.palette.t2,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!stacked && progress != null) progress,
              ],
            ),
          ),
          if (stacked && progress != null)
            Padding(padding: const EdgeInsets.only(bottom: 12), child: progress),
          if (groups.isNotEmpty && results.error == null)
            Padding(
              padding: EdgeInsets.only(bottom: glass ? 20 : AppSpacing.lg),
              child: SearchSiteBar(
                key: ValueKey('search-sites-$generation'),
                groups: groups,
                totalCount: totalResults,
                selectedKey: selectedSite,
                onSelected: onSite,
              ),
            ),
        ],
      ),
      bottomNotice: notice != null && results.items.isNotEmpty
          ? _SearchNoticeBar(
              key: const ValueKey('curtain-search-notice'),
              message: notice,
              onRetry: onRetry,
            )
          : null,
    );
  }
}

/// The header and results share one scroll position. Search feedback stays outside it.
class CurtainCatalogResults {
  const CurtainCatalogResults({
    required this.items,
    required this.onItem,
    required this.loading,
    required this.emptyTitle,
    required this.emptyIcon,
    required this.emptyAction,
    required this.onEmptyAction,
    required this.onRetry,
    this.onItemSearch,
    this.list = false,
    this.search = false,
    this.loadingMore = false,
    this.switchingSite = false,
    this.error,
    this.emptyBody,
    this.scrollController,
    this.onScroll,
    this.onListChanged,
    this.imageProviderFor,
  });

  final List<VodItem> items;
  final ValueChanged<VodItem> onItem;
  final ValueChanged<VodItem>? onItemSearch;
  final bool loading, list, search, loadingMore;
  final bool switchingSite;
  final IconData emptyIcon;
  final String emptyTitle;
  final String? emptyAction;
  final String? error, emptyBody;
  final VoidCallback onEmptyAction, onRetry;
  final ScrollController? scrollController;
  final NotificationListenerCallback<ScrollNotification>? onScroll;
  final ValueChanged<bool>? onListChanged;
  final ImageProvider? Function(VodItem)? imageProviderFor;

  Widget buildPage(
    BuildContext context, {
    required Widget header,
    Widget? bottomNotice,
    bool showBackToTop = false,
    String? query,
    Key? resultKey,
  }) {
    return LayoutBuilder(
      builder: (context, bounds) {
        final glass = context.isGlass;
        final inset = glass
            ? GlassTokens.gutter(bounds.maxWidth)
            : VodGridMetrics.gutter(bounds.maxWidth);
        SliverPadding padded(Widget child) => SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          sliver: SliverToBoxAdapter(child: child),
        );
        final content = CustomScrollView(
          key: ValueKey(
            search ? 'curtain-search-scroll' : 'curtain-browse-scroll',
          ),
          controller: scrollController,
          primary: false,
          slivers: [
            padded(header),
            if (loading && switchingSite && !search)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: DesktopConfigLoading(label: '正在切换站源…')),
              )
            else if (loading && !search)
              VodGridSkeleton(asSliver: true, horizontal: list)
            else if (loading || error != null || items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: true,
                child: error != null
                    ? CurtainStatusPanel(
                        title: '暂时无法加载',
                        icon: Icons.error_outline_rounded,
                        message: error,
                        actionLabel: '重试',
                        onAction: onRetry,
                      )
                    : loading
                    ? const CurtainStatusPanel(title: '正在搜索…', loading: true)
                    : CurtainStatusPanel(
                        title: emptyTitle,
                        icon: emptyIcon,
                        message: emptyBody,
                        actionLabel: emptyAction,
                        onAction: onEmptyAction,
                      ),
              )
            else if (list && search)
              VodListView(
                key: resultKey,
                items: items,
                onItemTap: onItem,
                onItemSearch: onItemSearch,
                asSliver: true,
                gutter: inset,
              )
            else
              VodGridView(
                key: resultKey,
                imageProviderFor: imageProviderFor,
                items: items,
                onItemTap: onItem,
                onItemSearch: onItemSearch,
                asSliver: true,
                searchResults: search,
                horizontalRows: list || search,
                searchQuery: query,
              ),
            if (!loading && error == null && items.isNotEmpty)
              SliverToBoxAdapter(child: SizedBox(height: glass ? 54 : 40)),
          ],
        );
        final viewport = Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              container: true,
              explicitChildNodes: true,
              liveRegion: loading && !search && !switchingSite,
              label: loading && !search && !switchingSite ? '正在加载站点…' : null,
              child: onScroll == null
                  ? content
                  : NotificationListener<ScrollNotification>(
                      onNotification: onScroll!,
                      child: content,
                    ),
            ),
            if (loadingMore)
              const Positioned(
                left: AppSpacing.xl,
                right: AppSpacing.xl,
                bottom: AppSpacing.sm,
                child: IgnorePointer(
                  child: Center(child: CurtainBusyLabel(label: '正在加载更多…')),
                ),
              ),
            if (scrollController case final controller?
                when showBackToTop &&
                    !loading &&
                    error == null &&
                    items.isNotEmpty)
              PositionedDirectional(
                end: glass ? 24 : AppSpacing.xl,
                bottom: glass ? 24 : AppSpacing.lg,
                child: _CatalogBackToTop(controller: controller),
              ),
          ],
        );
        final body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: viewport),
            if (bottomNotice != null)
              SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(
                  AppSpacing.sm,
                  AppSpacing.sm,
                  AppSpacing.sm,
                  AppSpacing.md,
                ),
                child: bottomNotice,
              ),
          ],
        );
        return body;
      },
    );
  }
}

class _CatalogBackToTop extends StatefulWidget {
  const _CatalogBackToTop({required this.controller});

  final ScrollController controller;

  @override
  State<_CatalogBackToTop> createState() => _CatalogBackToTopState();
}

class _CatalogBackToTopState extends State<_CatalogBackToTop> {
  bool _visible = false;

  ScrollPosition? get _position => widget.controller.positions.singleOrNull;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncVisibility);
    _readAfterLayout();
  }

  @override
  void didUpdateWidget(_CatalogBackToTop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncVisibility);
      widget.controller.addListener(_syncVisibility);
      _visible = false;
    }
    _readAfterLayout();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncVisibility);
    super.dispose();
  }

  void _readAfterLayout() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _syncVisibility();
  });

  void _syncVisibility() {
    final position = _position;
    final show =
        position != null &&
        position.hasPixels &&
        position.hasContentDimensions &&
        position.viewportDimension > 0 &&
        position.extentBefore >= position.viewportDimension;
    if (show != _visible) setState(() => _visible = show);
  }

  Future<void> _backToTop() async {
    final position = _position;
    if (position == null || !position.hasContentDimensions) return;
    final top = position.minScrollExtent;
    if (AppMotion.reduced(context)) {
      position.jumpTo(top);
    } else {
      await position.animateTo(
        top,
        duration: AppMotion.rowScroll,
        curve: AppMotion.ease,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final p = context.palette;
    final glass = context.isGlass;
    final button = FocusOutline(
      radius: AppRadii.pill,
      color: p.focus,
      child: IconButton(
        key: const ValueKey('catalog-back-to-top'),
        tooltip: '回到顶部',
        onPressed: _backToTop,
        icon: const Icon(Icons.arrow_upward_rounded, size: 20),
        style: ButtonStyle(
          animationDuration: AppMotion.hover,
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          fixedSize: const WidgetStatePropertyAll(Size.square(44)),
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          shape: const WidgetStatePropertyAll(CircleBorder()),
          side: WidgetStatePropertyAll(BorderSide(color: p.ctl)),
          foregroundColor: WidgetStatePropertyAll(p.ink),
          backgroundColor: WidgetStateProperty.fromMap({
            WidgetState.pressed: p.wash,
            WidgetState.hovered: p.s3,
            WidgetState.any: glass ? Colors.transparent : p.pop,
          }),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: WidgetStatePropertyAll(glass ? 0 : 2),
          shadowColor: WidgetStatePropertyAll(
            AppShadows.level1(Theme.of(context).brightness).first.color,
          ),
        ),
      ),
    );
    return glass ? LiquidGlass(interactive: true, child: button) : button;
  }
}

class _SearchNoticeBar extends StatelessWidget {
  const _SearchNoticeBar({super.key, required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark
        ? const Color(0xFF2C2920)
        : Color.alphaBlend(palette.warning.withValues(alpha: .08), palette.s1);
    final outline = dark
        ? const Color(0xFF756133)
        : Color.alphaBlend(palette.warning.withValues(alpha: .46), background);
    final separator = message.indexOf('；');
    final title = separator < 0 ? message : message.substring(0, separator);
    final detail = separator < 0
        ? null
        : message.substring(separator + 1).trim();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        border: Border.all(color: outline),
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 42),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          child: Row(
            spacing: AppSpacing.sm,
            children: [
              ExcludeSemantics(
                child: Icon(
                  Icons.warning_amber_rounded,
                  color: palette.warning,
                  size: 16,
                ),
              ),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Tooltip(
                    message: message,
                    excludeFromSemantics: true,
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: title,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (detail != null && detail.isNotEmpty)
                            TextSpan(
                              text: ' · $detail',
                              style: TextStyle(color: palette.t2),
                            ),
                        ],
                      ),
                      style: Theme.of(
                        context,
                      ).textTheme.labelMedium?.copyWith(color: palette.t1),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              if (onRetry != null)
                CurtainButton(
                  label: '重试',
                  icon: Icons.refresh_rounded,
                  onPressed: onRetry,
                  variant: CurtainButtonVariant.text,
                  size: CurtainButtonSize.small,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchProgress extends StatelessWidget {
  const _SearchProgress(
    this.completed,
    this.total,
    this.onStop, {
    required this.aggregate,
  });
  final int completed, total;
  final VoidCallback onStop;
  final bool aggregate;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final reduced = AppMotion.reduced(context);
    final label = total > 0 ? '搜索中 $completed/$total' : '搜索中…';
    final compact = MediaQuery.sizeOf(context).width < 1040;
    final status = Semantics(
      liveRegion: true,
      child: Text(
        label,
        maxLines: context.isGlass ? 2 : null,
        overflow: context.isGlass ? TextOverflow.ellipsis : null,
        style: const TextStyle(
          fontSize: AppType.label,
          fontFeatures: AppType.numbers,
        ),
      ),
    );
    return ConstrainedBox(
      key: aggregate ? const ValueKey('search-progress-pill') : null,
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: AppSpacing.md,
        children: [
          if (aggregate) ...[
            ExcludeSemantics(
              child: SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: p.ink,
                  value: reduced ? .75 : null,
                ),
              ),
            ),
            if (context.isGlass) Flexible(child: status) else status,
            SizedBox(
              width: compact ? 80 : 160,
              child: LinearProgressIndicator(
                value: total > 0
                    ? (completed / total).clamp(0.0, 1.0)
                    : reduced
                    ? .35
                    : null,
                minHeight: 4,
                borderRadius: BorderRadius.circular(AppRadii.pill),
                color: p.ink,
                backgroundColor: p.s3,
                stopIndicatorRadius: 0,
              ),
            ),
          ],
          Tooltip(
            message: '停止搜索',
            excludeFromSemantics: true,
            child: CurtainButton(
              label: '停止',
              onPressed: onStop,
              variant: CurtainButtonVariant.secondary,
              size: CurtainButtonSize.small,
            ),
          ),
        ],
      ),
    );
  }
}
