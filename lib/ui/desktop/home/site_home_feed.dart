import '../../../core/api/models/vod_models.dart';
import '../../../core/api/search_cancel_token.dart';
import '../../../core/api/site_api.dart';
import '../../../core/config/models/vod_config.dart';

class HomeCategoryPageState {
  const HomeCategoryPageState({
    required this.nextCursor,
    required this.hasMore,
    this.loadingMore = false,
  });

  /// 豆瓣首页为下次请求的 `start` 偏移；普通站源为下次请求的 `pg` 页码。
  final int nextCursor;
  final bool hasMore;
  final bool loadingMore;

  HomeCategoryPageState copyWith({
    int? nextCursor,
    bool? hasMore,
    bool? loadingMore,
  }) => HomeCategoryPageState(
    nextCursor: nextCursor ?? this.nextCursor,
    hasMore: hasMore ?? this.hasMore,
    loadingMore: loadingMore ?? this.loadingMore,
  );
}

class SiteHomeFeed {
  const SiteHomeFeed({
    this.rows = const {},
    this.categories = const [],
    this.recommendations,
    this.pagination = const {},
  });

  static const recommendation = VodCategory(id: '', name: '站源推荐');
  static const maxFallbackCategories = 2;

  final Map<String, List<VodItem>> rows;
  final List<VodCategory> categories;
  final List<VodItem>? recommendations;
  final Map<String, HomeCategoryPageState> pagination;

  bool get hasFeature => (recommendations ?? rows.values.expand((r) => r)).any(
    (item) => !item.isFolder && item.action == null,
  );

  /// 站源是否声明了下一页：`pageCount > 当前页`，或仅声明了 `total > 已展示数`。
  static bool declaresMorePages(VodPageResult page, int shown) {
    if (page.pageCount > page.page) return true;
    return page.pageCount <= 1 && page.total > shown;
  }

  SiteHomeFeed copyWith({
    Map<String, List<VodItem>>? rows,
    List<VodCategory>? categories,
    List<VodItem>? recommendations,
    Map<String, HomeCategoryPageState>? pagination,
  }) => SiteHomeFeed(
    rows: rows ?? this.rows,
    categories: categories ?? this.categories,
    recommendations: recommendations ?? this.recommendations,
    pagination: pagination ?? this.pagination,
  );
  static Future<void> collect({
    required Site site,
    required SiteApi api,
    required VodPageResult home,
    required SearchCancelToken cancellation,
    required void Function(SiteHomeFeed) publish,
  }) async {
    List<VodItem> identify(List<VodItem> items) => [
      for (final item in items)
        item.copyWith(siteKey: site.key, siteName: site.name),
    ];
    if (cancellation.isCancelled) return;
    if (home.list.isNotEmpty) {
      final items = identify(home.list);
      publish(
        SiteHomeFeed(
          categories: const [recommendation],
          rows: {recommendation.id: items},
          recommendations: items,
        ),
      );
      return;
    }

    final ids = <String>{};
    final categories = home.categories
        .where((c) => c.id.isNotEmpty && ids.add(c.id))
        .take(maxFallbackCategories)
        .toList(growable: false);
    final rows = <String, List<VodItem>>{};
    final pagination = <String, HomeCategoryPageState>{};
    final errors = <String, Object>{};
    Future<void> loadRow(VodCategory category) async {
      if (cancellation.isCancelled) return;
      try {
        final page = await api.fetchCategory(
          site,
          categoryId: category.id,
          cancelToken: cancellation,
        );
        if (cancellation.isCancelled) return;
        if (page.list.isEmpty) return;
        final items = identify(page.list);
        rows[category.id] = items;
        final currentPage = page.page < 1 ? 1 : page.page;
        pagination[category.id] = HomeCategoryPageState(
          nextCursor: currentPage + 1,
          hasMore: declaresMorePages(page, items.length),
        );
        publish(
          SiteHomeFeed(
            categories: categories,
            rows: Map.unmodifiable({
              for (final c in categories)
                if (rows[c.id] case final items?) c.id: items,
            }),
            pagination: Map.unmodifiable({
              for (final c in categories)
                if (pagination[c.id] case final state?) c.id: state,
            }),
          ),
        );
      } catch (error) {
        if (cancellation.isCancelled) return;
        errors[category.id] = error;
      }
    }

    if (!site.usesCompanion && (site.type == 0 || site.type == 1)) {
      await Future.wait(categories.map(loadRow));
    } else {
      for (final category in categories) {
        await loadRow(category);
      }
    }
    if (rows.isEmpty && !cancellation.isCancelled) {
      for (final category in categories) {
        if (errors[category.id] case final error?) throw error;
      }
      publish(const SiteHomeFeed());
    }
  }
}
