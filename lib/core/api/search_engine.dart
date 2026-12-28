import 'dart:async';
import 'dart:developer' as developer;
import '../config/models/vod_config.dart';
import 'models/vod_models.dart';
import 'search_cancel_token.dart';
import 'search_result_ranking.dart';
import 'site_api.dart';

export 'search_result_ranking.dart' show RankedSearchResults, searchItemKey;

/// 部分站源不回显 page，翻页以实际请求的页码为准。total 是本站条数，
/// 与 SearchBatch.total（本轮站点数）无关。
class SearchPageInfo {
  const SearchPageInfo(this.requested, this.pageCount, this.total, {this.returned, this.hasNext});

  final int requested, pageCount, total;
  final bool? hasNext;
  /// 站源实际回显的页码；缺省为 1 的站源仍可依靠新增结果续页。
  final int? returned;

  /// total 是去重前的行数，不能拿界面显示的去重条数来比。
  bool hasMore(int received) =>
      hasNext ?? (pageCount > 1 ? requested < pageCount : received < total);
}

/// 单个站点的检索批次（增量搜索用）。
///
/// [completed] / [total] 用于 UI 显示「搜索中 k/N」；单站异常不会中断整条流，
/// 而是发一个 [items] 为空、[error] 非空的批次（与既有「单站失败不影响整体」语义一致）。
class SearchBatch {
  const SearchBatch({
    required this.site,
    required this.items,
    required this.completed,
    required this.total,
    this.page,
    this.error,
  });

  final Site site;
  final List<VodItem> items;
  final int completed;
  final int total;
  final SearchPageInfo? page;
  final Object? error;
}

/// 按 [searchItemKey] 去重后追加到 [target]；[seen] 由调用方跨批次持有。
void appendUniqueSearchItems(
  List<VodItem> target,
  Set<String> seen,
  Iterable<VodItem> incoming,
) {
  for (final item in incoming) {
    if (seen.add(searchItemKey(item))) target.add(item);
  }
}

/// 按 [searchItemKey] 合并去重，再沿用统一的稳定片名相关性排序。
/// [seen] 跨批持有，记录 [existing] 的键；没有新增条目时原样返回 [existing]。
List<VodItem> mergeRankedSearchItems(
  List<VodItem> existing,
  Set<String> seen,
  Iterable<VodItem> incoming,
  String query,
) {
  final added = <VodItem>[];
  appendUniqueSearchItems(added, seen, incoming);
  if (added.isEmpty) return existing;

  return SearchResultRanking(query).order([...existing, ...added]);
}

/// 跨站点并发聚合搜索调度引擎
///
/// 站源请求统一经过 [SiteApi]，使 Spider / JS 站源与 CMS 站源走同一条分派
/// 链路。此前的实现直接调用 CMS 客户端，Spider 站源会被当作 CMS 端点请求。
class SearchEngine {
  final SiteApi _siteApi;

  static const Duration siteTimeout = Duration(seconds: 20);
  // Includes lazy process startup (30s), the RPC (75s), and scheduling margin.
  static const Duration companionSiteTimeout = Duration(seconds: 110);

  /// 伴随（Spider）站源的并发上限。
  ///
  /// Java 侧无法中断正在执行的 spider 代码，所以「点叉即停」只能靠**不再启动**：
  /// CMS 站源可被 Dio 真正中止，保持一次性并发；Spider 站源排队，最多这么多
  /// 个在跑，取消后队列里一个都不再启动（§18 回归修复）。
  static const int companionConcurrency = 6;

  SearchEngine({SiteApi? siteApi}) : _siteApi = siteApi ?? SiteApi();

  void _log(String message) {
    developer.log(message, name: 'TVBox-Desktop::SearchEngine');
    // ignore: avoid_print
    print('[SearchEngine] $message');
  }

  /// 可检索站源：`searchable != 0` 且 api 非空（与 [searchAll] 同一判据）
  List<Site> _searchableSites(List<Site> sites) =>
      sites.where(supportsSearch).toList();

  /// 逐站增量检索：**任一站点完成即发一批**，不等待最慢站点。
  ///
  /// - 顺序：按完成先后（不保证与站源列表顺序一致）；
  /// - 单站异常：吞掉并发送空批次（`error` 非空），流不中断；
  /// - 空关键词 / 无可检索站源：立即结束，不发起请求；
  /// - [pages] 按站源 key 指定本轮页码，未指定的站源从第一页开始；
  /// - 取消：传 [cancelToken]，取消后不再发批次、丢弃在途结果，并把取消传到
  ///   站源请求（CMS 在途 HTTP 会被中止）。只取消订阅不传令牌时，底层请求仍会跑完。
  Stream<SearchBatch> searchAllIncremental(
      List<Site> sites, String keyword,
      {Map<String, int> pages = const {}, SearchCancelToken? cancelToken}) async* {
    final query = keyword.trim();
    if (query.isEmpty) return;

    final targetSites = _searchableSites(sites);
    _log('========== [聚合搜索启动] ==========');
    _log('待检索站源总数: ${targetSites.length}');

    if (targetSites.isEmpty) {
      _log('未找到可搜索的有效站源');
      return;
    }

    // 已经取消：一个请求都不必发（避免"点完叉才开始"的空跑）
    if (cancelToken?.isCancelled ?? false) {
      _log('搜索已被取消：未发起任何站源请求');
      return;
    }

    // CMS：可中止，保持一次性并发；Spider：排队 + 有上限。
    final immediate =
        targetSites.where((site) => !site.usesCompanion).toList();
    final queued = targetSites.where((site) => site.usesCompanion).toList();
    final pending = <Site, Future<_SiteSearchOutcome>>{};

    void start(Site site) {
      pending[site] = _searchSiteOutcome(site, query,
          page: pages[site.key] ?? 1, cancelToken: cancelToken);
    }

    for (final site in immediate) {
      start(site);
    }

    var companionActive = 0;
    void pumpCompanion() {
      while (companionActive < companionConcurrency &&
          queued.isNotEmpty &&
          !(cancelToken?.isCancelled ?? false)) {
        final site = queued.removeAt(0);
        companionActive++;
        start(site);
        pending[site] = pending[site]!.whenComplete(() => companionActive--);
      }
    }

    pumpCompanion();

    var completed = 0;
    while (pending.isNotEmpty) {
      final outcome = await Future.any(pending.values);
      pending.remove(outcome.site);
      if (cancelToken?.isCancelled ?? false) {
        _log('搜索已取消：丢弃在途结果，剩余 ${pending.length + queued.length} 个站源不再等待');
        return;
      }
      completed++;
      yield SearchBatch(
        site: outcome.site,
        items: outcome.items,
        completed: completed,
        total: targetSites.length,
        page: outcome.page,
        error: outcome.error,
      );
      pumpCompanion();
    }
  }

  Future<_SiteSearchOutcome> _searchSiteOutcome(Site site, String query,
      {required int page, SearchCancelToken? cancelToken}) async {
    final child = SearchCancelToken(
      allowJavaFirewallRecovery: cancelToken?.allowJavaFirewallRecovery ?? false);
    var finished = false;
    cancelToken?.onCancel(() { if (!finished) child.cancel(); });
    final budget = site.usesCompanion ? companionSiteTimeout : siteTimeout;
    try {
      Future<VodPageResult> search() => _siteApi
          .search(site, keyword: query, page: page, cancelToken: child)
          .timeout(budget, onTimeout: () {
            child.cancel();
            throw TimeoutException('站源搜索超时，请稍后重试', budget);
          });
      final res = child.allowJavaFirewallRecovery
          ? await _siteApi.runForegroundJavaRequest(site, search,
              operation: '搜索 ${site.name}', isCancelled: () => child.isCancelled)
          : await search();
      // 取消后结果不再使用：既不打标签也不上报，直接收尾
      if (cancelToken?.isCancelled ?? false) {
        return _SiteSearchOutcome(site: site, items: const <VodItem>[]);
      }
      // 为每个返回项打上站点标签
      final taggedList = res.list.map((item) {
        return item.copyWith(
          siteKey: site.key,
          siteName: site.name,
          tag: (item.tag != null && item.tag!.isNotEmpty)
              ? item.tag
              : site.name,
        );
      }).toList();
      _log('  -> 站源 [${site.name}] 检索完成: 返回 ${taggedList.length} 条数据');
      return _SiteSearchOutcome(site: site, items: taggedList,
          page: SearchPageInfo(page, res.pageCount, res.total,
              returned: res.page, hasNext: res.hasNext));
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) {
        return _SiteSearchOutcome(site: site, items: const <VodItem>[]);
      }
      _log('  -> 站源 [${site.name}] 检索异常: ${e.runtimeType}');
      return _SiteSearchOutcome(site: site, items: const <VodItem>[], error: e);
    } finally {
      finished = true;
    }
  }

  /// 对所有已开启搜索的站点并发检索关键词（一次性返回，供非 UI 调用方使用）
  ///
  /// 批次复用 [searchAllIncremental] 的打标与超时逻辑，结果按片名相关度合并去重。
  Future<List<VodItem>> searchAll(List<Site> sites, String keyword,
      {SearchCancelToken? cancelToken}) async {
    final results = RankedSearchResults(keyword);
    await for (final batch in searchAllIncremental(sites, keyword,
        cancelToken: cancelToken)) {
      results.addAll(batch.items);
    }
    final aggregated = results.items;
    final query = keyword.trim();
    if (query.isNotEmpty) {
      _log('========== [聚合搜索汇总] ==========');
      _log('合并去重后总计获得: ${aggregated.length} 部影片');
    }
    return aggregated;
  }

  /// 当前站源是否可被现有搜索路径检索：`searchable != 0` 且 api 非空。
  ///
  /// 具体能否返回结果由 [SiteApi] 在运行时决定；此处不做端点预判，避免把
  /// 走 Companion 的 Spider 站源误判为不可搜索。
  bool supportsSearch(Site site) => site.supportsSearch;

  /// 仅检索单个站源（聚合关闭时使用）
  Future<List<VodItem>> searchSite(Site site, String keyword,
          {SearchCancelToken? cancelToken}) =>
      searchAll([site], keyword, cancelToken: cancelToken);
}

class _SiteSearchOutcome {
  const _SiteSearchOutcome({
    required this.site,
    required this.items,
    this.page,
    this.error,
  });

  final Site site;
  final List<VodItem> items;
  final SearchPageInfo? page;
  final Object? error;
}
