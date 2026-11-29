import '../../../core/api/models/vod_models.dart';
import '../../../core/api/search_cancel_token.dart';
import '../../../core/api/site_api.dart';
import '../../../core/config/models/vod_config.dart';

class SiteHomeFeed {
  const SiteHomeFeed({
    this.rows = const {},
    this.categories = const [],
    this.recommendations,
  });

  static const recommendation = VodCategory(id: '', name: '站源推荐');
  static const maxFallbackCategories = 2;

  final Map<String, List<VodItem>> rows;
  final List<VodCategory> categories;
  final List<VodItem>? recommendations;

  bool get hasFeature => (recommendations ?? rows.values.expand((r) => r)).any(
    (item) => !item.isFolder && item.action == null,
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
    Object? firstFailure;
    for (final category in categories) {
      if (cancellation.isCancelled) return;
      try {
        final page = await api.fetchCategory(
          site,
          categoryId: category.id,
          cancelToken: cancellation,
        );
        if (cancellation.isCancelled) return;
        if (page.list.isEmpty) continue;
        rows[category.id] = identify(page.list);
        publish(
          SiteHomeFeed(categories: categories, rows: Map.unmodifiable(rows)),
        );
      } catch (error) {
        if (cancellation.isCancelled) return;
        firstFailure ??= error;
      }
    }
    if (rows.isEmpty && !cancellation.isCancelled) {
      if (firstFailure != null) throw firstFailure;
      publish(const SiteHomeFeed());
    }
  }
}
