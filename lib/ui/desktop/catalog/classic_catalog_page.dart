part of 'curtain_catalog_page.dart';

/// The v1.2.0 category and search controls stay above the scrolling results.
Widget _buildClassicBrowse(BuildContext context, CurtainBrowsePage page) {
  final results = page.results;
  final count = page.categories.length;
  final back = page.onBackToRecommendations;
  final listChanged = results.onListChanged;
  final height = math.max(
    38.0,
    MediaQuery.textScalerOf(context).scale(ClassicTokens.body) * 1.5 + 16,
  );
  return results._buildClassic(
    context,
    showBackToTop: true,
    floatingAction: page.ratingPick,
    header: Padding(
      key: const ValueKey('category-filter-section'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (count > 0 ||
              back != null ||
              page.filters.isNotEmpty ||
              listChanged != null)
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: height,
                    child: HorizontalScrollArea(
                      controller: page.categoryScroll,
                      child: ListView.separated(
                        key: const ValueKey('category-bar'),
                        controller: page.categoryScroll,
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        itemCount: count + (back == null ? 0 : 1),
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, index) {
                          if (back != null && index == 0) {
                            return ClassicFilterPill(
                              label: '◀ 返回推荐大厅',
                              selected: false,
                              onTap: back,
                            );
                          }
                          final category =
                              page.categories[index - (back == null ? 0 : 1)];
                          return ClassicFilterPill(
                            label: category.name,
                            selected: page.categoryId == category.id,
                            onTap: () => page.onCategory(category),
                          );
                        },
                      ),
                    ),
                  ),
                ),
                if (page.filters.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: CategoryFilterToggle(
                      filters: page.filters,
                      selection: page.selection,
                      expanded: page.filtersExpanded,
                      onToggle: page.onToggleFilters,
                    ),
                  ),
                  if (page.selection.isNotEmpty)
                    FocusOutline(
                      child: IconButton(
                        tooltip: '清除筛选',
                        onPressed: () => page.onFilters(const {}),
                        icon: const Icon(Icons.close_rounded, size: 16),
                        constraints: const BoxConstraints.tightFor(
                          width: 34,
                          height: 34,
                        ),
                        padding: EdgeInsets.zero,
                      ),
                    ),
                ],
                if (listChanged != null)
                  FocusOutline(
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 34,
                        height: 34,
                      ),
                      tooltip: results.list ? '海报网格' : '列表视图',
                      onPressed: () => listChanged(!results.list),
                      icon: Icon(
                        results.list
                            ? Icons.grid_view_rounded
                            : Icons.view_list_rounded,
                        size: 16,
                      ),
                    ),
                  ),
              ],
            ),
          if (page.filters.isNotEmpty && page.filtersExpanded) ...[
            const SizedBox(height: 6),
            CategoryFilterBar(
              filters: page.filters,
              selection: page.selection,
              onChanged: page.onFilters,
            ),
          ],
        ],
      ),
    ),
  );
}

Widget _buildClassicSearch(BuildContext context, CurtainSearchPage page) {
  final results = page.results;
  final p = context.palette;
  return results._buildClassic(
    context,
    header: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if ((!results.loading &&
                results.error == null &&
                page.groups.isNotEmpty) ||
            page.onStop != null) ...[
          Row(
            children: [
              Expanded(
                child: SearchSiteBar(
                  key: ValueKey('search-sites-${page.generation}'),
                  groups: page.groups,
                  totalCount: page.totalResults,
                  selectedKey: page.selectedSite,
                  onSelected: page.onSite,
                  progress: page.completed == null
                      ? null
                      : _ClassicSearchProgress(
                          page.completed!,
                          page.total ?? 0,
                        ),
                ),
              ),
              if (page.onStop case final stop?)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: FocusOutline(
                    child: IconButton(
                      tooltip: '停止搜索',
                      onPressed: stop,
                      icon: const Icon(Icons.stop_circle_outlined, size: 19),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        if (page.notice case final notice? when results.items.isNotEmpty)
          Padding(
            key: const ValueKey('curtain-search-notice'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      notice,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.danger,
                        fontSize: ClassicTokens.body,
                      ),
                    ),
                  ),
                ),
                if (page.onRetry case final retry?)
                  TextButton(onPressed: retry, child: const Text('重试')),
              ],
            ),
          ),
      ],
    ),
  );
}

extension on CurtainCatalogResults {
  Widget _buildClassic(
    BuildContext context, {
    required Widget header,
    Widget? floatingAction,
    bool showBackToTop = false,
  }) {
    final p = context.palette;
    final icon = emptyIcon == Icons.inbox_outlined
        ? Icons.inbox_rounded
        : emptyIcon;
    Widget content;
    if (loading) {
      content = switch ((search, switchingSite)) {
        (true, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: p.accentInk),
              const SizedBox(height: 12),
              Text(
                '正在搜索…',
                style: TextStyle(
                  color: p.textSub,
                  fontSize: ClassicTokens.body,
                ),
              ),
            ],
          ),
        ),
        (false, true) => const Center(
          child: DesktopConfigLoading(label: '正在切换站源…'),
        ),
        _ => ClassicCatalogGrid(
          items: const [],
          onItem: onItem,
          skeletonCount: 12,
        ),
      };
    } else if (error != null || items.isEmpty) {
      final failed = error != null;
      final action = failed ? '重试' : emptyAction;
      content = AppEmptyState(
        icon: failed ? Icons.error_outline_rounded : icon,
        title: failed ? '暂时无法加载' : emptyTitle,
        message: error ?? emptyBody,
        action: action == null
            ? null
            : FilledButton.icon(
                onPressed: failed ? onRetry : onEmptyAction,
                icon: Icon(
                  search && !failed && action != '重试' || action == '清除筛选'
                      ? Icons.clear_rounded
                      : Icons.refresh_rounded,
                  size: 16,
                ),
                label: Text(action),
              ),
      );
    } else {
      content = list
          ? VodListView(
              items: items,
              onItemTap: onItem,
              onItemSearch: onItemSearch,
              controller: scrollController,
            )
          : ClassicCatalogGrid(
              items: items,
              onItem: onItem,
              onItemSearch: onItemSearch,
              controller: scrollController,
            );
      if (onScroll case final callback?) {
        content = NotificationListener<ScrollNotification>(
          onNotification: callback,
          child: content,
        );
      }
    }
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight * .55),
            child: SingleChildScrollView(primary: false, child: header),
          ),
          Expanded(
            child: Stack(
              key: ValueKey(
                search ? 'curtain-search-scroll' : 'curtain-browse-scroll',
              ),
              fit: StackFit.expand,
              children: [
                Semantics(
                  container: true,
                  explicitChildNodes: true,
                  liveRegion: loading && !search && !switchingSite,
                  label: loading && !search && !switchingSite
                      ? '正在加载站点…'
                      : null,
                  child: content,
                ),
                if (loadingMore)
                  const Positioned(
                    left: 0,
                    right: 0,
                    bottom: 14,
                    child: IgnorePointer(
                      child: Center(
                        child: _ClassicSearchProgress(0, 0, label: '正在加载更多…'),
                      ),
                    ),
                  ),
                PositionedDirectional(
                  end: 24,
                  bottom: 24,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: 8,
                    children: [
                      if (scrollController case final controller?
                          when showBackToTop &&
                              !loading &&
                              error == null &&
                              items.isNotEmpty)
                        _CatalogBackToTop(controller: controller),
                      if (floatingAction != null) floatingAction,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ClassicSearchProgress extends StatelessWidget {
  const _ClassicSearchProgress(this.completed, this.total, {this.label});
  final int completed, total;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      key: label == null ? const ValueKey('search-progress-pill') : null,
      padding: EdgeInsets.symmetric(
        horizontal: 14,
        vertical: label == null ? 5 : 8,
      ),
      decoration: BoxDecoration(
        color: label == null ? p.card : p.raised.withValues(alpha: .92),
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(
          color: label == null ? p.accentInk.withValues(alpha: .35) : p.border,
        ),
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 12,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: p.accentInk,
              value: total > 0
                  ? (completed / total).clamp(0.0, 1.0)
                  : AppMotion.reduced(context)
                  ? .5
                  : null,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            label ?? (total > 0 ? '搜索中 $completed/$total' : '搜索中…'),
            style: TextStyle(
              color: label == null ? p.accentInk : p.textSub,
              fontSize: ClassicTokens.body,
              fontWeight: FontWeight.w600,
              fontFeatures: AppType.numbers,
            ),
          ),
        ],
      ),
    );
  }
}
