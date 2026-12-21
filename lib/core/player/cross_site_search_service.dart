import 'dart:async';
import 'dart:developer' as developer;

import '../api/detail_lookup_title.dart';
import '../api/models/vod_models.dart';
import '../api/search_cancel_token.dart';
import '../api/search_engine.dart';
import '../api/site_api.dart';
import '../companion/companion_spider_api.dart';
import '../config/models/vod_config.dart';
import 'cross_site_failover_planner.dart';

/// Matches [SearchEngine.searchAllIncremental], including request cancellation.
typedef CrossSiteSearchLoader =
    Stream<SearchBatch> Function(
      List<Site> sites,
      String keyword, {
      SearchCancelToken? cancelToken,
    });

/// Matches [SiteApi.fetchDetail]; its in-flight I/O cannot currently be cancelled.
typedef CrossSiteDetailLoader =
    Future<VodDetail?> Function(Site site, {required String vodId});

enum CrossSiteSearchStatus { completed, cancelled, timedOut, failed }

/// A timeout may retain verified candidates. Cancellation always discards them.
class CrossSiteSearchResult {
  CrossSiteSearchResult({
    required this.status,
    List<CrossSiteCandidate> candidates = const <CrossSiteCandidate>[],
    this.searchedSiteCount = 0,
    this.detailProbeCount = 0,
    this.searchTimedOut = false,
    this.detailTimeoutCount = 0,
    this.searchErrorCount = 0,
    this.detailErrorCount = 0,
  }) : candidates = List<CrossSiteCandidate>.unmodifiable(candidates);

  final CrossSiteSearchStatus status;
  final List<CrossSiteCandidate> candidates;

  /// Sites handed to the search engine; queued requests may never start.
  final int searchedSiteCount;
  final int detailProbeCount;
  final bool searchTimedOut;
  final int detailTimeoutCount;
  final int searchErrorCount;
  final int detailErrorCount;
}

/// A possible match for the detail page, not a playable source or episode.
class CrossSiteDetailCandidate {
  const CrossSiteDetailCandidate({required this.site, required this.item});

  final Site site;
  final VodItem item;
}

class CrossSiteDetailSearchResult {
  CrossSiteDetailSearchResult({
    required this.status,
    Iterable<CrossSiteDetailCandidate> candidates = const [],
    this.searchedSiteCount = 0,
    this.searchErrorCount = 0,
  }) : candidates = List<CrossSiteDetailCandidate>.unmodifiable(candidates);

  final CrossSiteSearchStatus status;
  final List<CrossSiteDetailCandidate> candidates;
  final int searchedSiteCount;
  final int searchErrorCount;
}

/// Cross-site lookup with no playback, history, or application-state side effects.
/// Construction performs no I/O.
class CrossSiteSearchService {
  CrossSiteSearchService({
    required SearchEngine searchEngine,
    required SiteApi siteApi,
  }) : this.withLoaders(
         search: searchEngine.searchAllIncremental,
         detail: siteApi.fetchDetail,
       );

  CrossSiteSearchService.withLoaders({
    required CrossSiteSearchLoader search,
    required CrossSiteDetailLoader detail,
  }) : _search = search,
       _detail = detail;

  static const Duration searchBudget = SearchEngine.siteTimeout;
  static const Duration detailTimeout = SearchEngine.siteTimeout;

  static Duration _searchBudgetFor(List<Site> sites) {
    final companionCount = sites.where((site) => site.usesCompanion).length;
    if (companionCount == 0) return searchBudget;
    final waves = (companionCount + SearchEngine.companionConcurrency - 1) ~/
        SearchEngine.companionConcurrency;
    return SearchEngine.companionSiteTimeout * waves;
  }

  static Duration _detailBudgetFor(Site site) => site.usesCompanion
      ? CompanionSpiderApi.rpcReceiveTimeout
      : detailTimeout;
  static const Duration detailCandidateSearchBudget = Duration(seconds: 12);

  final CrossSiteSearchLoader _search;
  final CrossSiteDetailLoader _detail;

  /// Searches up to eight configured sites, then probes at most three details
  /// concurrently. Missing current-site/title/episode context performs no I/O.
  Future<CrossSiteSearchResult> search({
    required CrossSiteTarget target,
    required List<Site> sites,
    required SearchCancelToken cancelToken,
    Set<String> visitedSiteKeys = const <String>{},
  }) async {
    if (cancelToken.isCancelled) {
      return CrossSiteSearchResult(status: CrossSiteSearchStatus.cancelled);
    }
    final currentSiteKey = target.siteKey ?? target.item.siteKey;
    if (currentSiteKey == null ||
        currentSiteKey.trim().isEmpty ||
        !target.identity.isValid ||
        target.episodeNumber <= 0) {
      return CrossSiteSearchResult(status: CrossSiteSearchStatus.completed);
    }

    final configured = List<Site>.of(sites);
    final visited = Set<String>.of(visitedSiteKeys);
    final configIndices = <String, int>{};
    final distinctSites = <Site>[];
    for (var index = 0; index < configured.length; index++) {
      final site = configured[index];
      if (site.key.trim().isEmpty || configIndices.containsKey(site.key)) {
        continue;
      }
      configIndices[site.key] = index;
      distinctSites.add(site);
    }
    final selected = buildCrossSiteSiteList(
      sites: distinctSites,
      currentSiteKey: currentSiteKey,
      visitedSiteKeys: visited,
    );
    if (selected.isEmpty) {
      return CrossSiteSearchResult(status: CrossSiteSearchStatus.completed);
    }

    final cancellation = _watchCancellation(cancelToken);
    try {
      final collected = await _collectSearch(
        keyword: crossSitePlaybackKeyword(target.item.name),
        scoreItem: (_, item) => _matchesSearchItem(target.item, item)
            ? scoreCrossSiteMatch(
                target: target.item,
                candidate: item,
                targetEpisodeName: target.episodeName,
                targetEpisodeCount: target.episodeCount,
                candidateEpisodeCount: 0,
              ).score
            : null,
        sites: selected,
        configIndices: configIndices,
        cancelToken: cancelToken,
        cancellation: cancellation.future,
        budget: _searchBudgetFor(selected),
      );
      final hits = collected.hits;
      hits.sort(_compareHits);
      final shortlist = hits.take(maxCrossSiteCandidateCount).toList();
      final probes = <Future<_DetailOutcome>>[];
      for (final hit in shortlist) {
        if (cancelToken.isCancelled) break;
        probes.add(_probeDetail(hit.site, hit.item.id, cancellation.future));
      }
      final outcomes = await Future.wait(probes);
      final candidates = <CrossSiteCandidate>[];
      var detailTimeoutCount = 0;
      var detailErrorCount = 0;
      for (var index = 0; index < outcomes.length; index++) {
        final outcome = outcomes[index];
        if (outcome.timedOut) detailTimeoutCount++;
        if (outcome.failed) detailErrorCount++;
        if (cancelToken.isCancelled || outcome.detail == null) continue;
        final hit = shortlist[index];
        final detail = outcome.detail!;
        if (detail.item.id.trim().isEmpty ||
            (detail.item.action?.trim().isNotEmpty ?? false)) {
          continue;
        }
        final candidate = planCrossSiteCandidate(
          target: target,
          site: hit.site,
          detail: VodDetail(
            item: detail.item.copyWith(
              siteKey: hit.site.key,
              siteName: hit.site.name,
            ),
            sources: detail.sources,
            siteCardPic: detail.siteCardPic,
            siteShareTexts: detail.siteShareTexts,
          ),
          configIndex: hit.configIndex,
          currentSiteKey: currentSiteKey,
          visitedSiteKeys: visited,
        );
        if (candidate != null) candidates.add(candidate);
      }
      final status = cancelToken.isCancelled
          ? CrossSiteSearchStatus.cancelled
          : collected.timedOut || detailTimeoutCount > 0
          ? CrossSiteSearchStatus.timedOut
          : candidates.isEmpty &&
                (collected.errorCount > 0 || detailErrorCount > 0)
          ? CrossSiteSearchStatus.failed
          : CrossSiteSearchStatus.completed;
      return CrossSiteSearchResult(
        status: status,
        candidates: cancelToken.isCancelled
            ? const <CrossSiteCandidate>[]
            : rankCrossSiteCandidates(candidates),
        searchedSiteCount: selected.length,
        detailProbeCount: probes.length,
        searchTimedOut: collected.timedOut,
        detailTimeoutCount: detailTimeoutCount,
        searchErrorCount: collected.errorCount,
        detailErrorCount: detailErrorCount,
      );
    } finally {
      if (!cancellation.isCompleted) cancellation.complete();
    }
  }

  /// Searches by title across the host's allowed, searchable sites. No
  /// candidate details are fetched until the user chooses one.
  Future<CrossSiteDetailSearchResult> searchDetailCandidates({
    required VodItem target,
    required List<Site> configuredSites,
    required Set<String> allowedSiteKeys,
    required SearchCancelToken cancelToken,
    bool excludeCurrentSiteKey = true,
    Duration budget = detailCandidateSearchBudget,
    bool? companionRunning, // Compatibility; the host's allowlist controls I/O.
  }) async {
    if (cancelToken.isCancelled) {
      return CrossSiteDetailSearchResult(
        status: CrossSiteSearchStatus.cancelled,
      );
    }
    final currentSiteKey = target.siteKey;
    final title = _detailTitle(target);
    if ((excludeCurrentSiteKey &&
            (currentSiteKey == null || currentSiteKey.trim().isEmpty)) ||
        !_isDetailTitleItem(target) ||
        title == null) {
      return CrossSiteDetailSearchResult(
        status: CrossSiteSearchStatus.completed,
      );
    }

    final configIndices = <String, int>{};
    final selected = <Site>[];
    for (final (index, site) in configuredSites.indexed) {
      if (site.key.trim().isEmpty || configIndices.containsKey(site.key)) {
        continue;
      }
      configIndices[site.key] = index;
      if ((!excludeCurrentSiteKey || site.key != currentSiteKey) &&
          allowedSiteKeys.contains(site.key) &&
          site.supportsSearch &&
          !site.isUnsupportedSource) {
        selected.add(site);
      }
    }
    if (selected.isEmpty) {
      return CrossSiteDetailSearchResult(
        status: CrossSiteSearchStatus.completed,
      );
    }
    final reference = _DetailReference(target, title);
    final cancellation = _watchCancellation(cancelToken);
    try {
      final collected = await _collectSearch(
        keyword: title.keyword,
        scoreItem: (site, item) => _detailTitleScore(reference, site, item),
        sites: selected,
        configIndices: configIndices,
        cancelToken: cancelToken,
        cancellation: cancellation.future,
        budget: budget,
      );
      if (cancelToken.isCancelled) {
        return CrossSiteDetailSearchResult(
          status: CrossSiteSearchStatus.cancelled,
          searchedSiteCount: selected.length,
        );
      }
      final hits = collected.hits..sort(_compareHits);
      return CrossSiteDetailSearchResult(
        status: collected.timedOut
            ? CrossSiteSearchStatus.timedOut
            : hits.isEmpty && collected.errorCount > 0
            ? CrossSiteSearchStatus.failed
            : CrossSiteSearchStatus.completed,
        searchedSiteCount: selected.length,
        searchErrorCount: collected.errorCount,
        candidates: hits.map(
          (hit) => CrossSiteDetailCandidate(
            site: hit.site,
            item: hit.item.copyWith(siteKey: hit.site.key, siteName: hit.site.name),
          ),
        ),
      );
    } finally {
      if (!cancellation.isCompleted) cancellation.complete();
    }
  }

  /// Fetches only the selected site's own ID and rechecks the returned identity.
  Future<VodDetail?> loadDetailCandidate({
    required VodItem target,
    required CrossSiteDetailCandidate candidate,
    required SearchCancelToken cancelToken,
    bool excludeCurrentSiteKey = true,
  }) async {
    final site = candidate.site;
    final summary = candidate.item;
    final reference = _DetailReference(target);
    if (cancelToken.isCancelled ||
        (excludeCurrentSiteKey &&
            (target.siteKey?.trim().isEmpty ?? true)) ||
        !_isDetailTitleItem(target) ||
        site.key.trim().isEmpty ||
        (excludeCurrentSiteKey && site.key == target.siteKey) ||
        !site.supportsSearch ||
        site.isUnsupportedSource ||
        _detailTitleScore(reference, site, summary) == null) {
      return null;
    }
    final cancellation = _watchCancellation(cancelToken);
    try {
      final outcome = await _probeDetail(site, summary.id, cancellation.future);
      if (cancelToken.isCancelled) return null;
      if (outcome.timedOut) throw TimeoutException('加载站点详情超时', _detailBudgetFor(site));
      if (outcome.failed) throw StateError('加载站点详情失败');
      final detail = outcome.detail;
      if (detail == null ||
          detail.item.id != summary.id ||
          !_isDetailTitleItem(detail.item) ||
          !_belongsToSite(detail.item, site) ||
          (detail.item.name.trim().isEmpty && detail.sources.isEmpty)) {
        return null;
      }
      final verified = detail.withCardFallbacks(summary);
      if (_detailTitleScore(reference, site, verified.item) == null ||
          _detailTitleScore(_DetailReference(summary), site, verified.item) == null) {
        return null;
      }
      return VodDetail(
        item: verified.item.copyWith(siteKey: site.key, siteName: site.name),
        sources: verified.sources,
        siteCardPic: verified.siteCardPic,
        siteShareTexts: verified.siteShareTexts,
      );
    } finally {
      if (!cancellation.isCompleted) cancellation.complete();
    }
  }

  Future<_SearchCollection> _collectSearch({
    required String keyword,
    required int? Function(Site, VodItem) scoreItem,
    required List<Site> sites,
    required Map<String, int> configIndices,
    required SearchCancelToken cancelToken,
    required Future<void> cancellation,
    Duration budget = searchBudget,
  }) {
    final completion = Completer<_SearchCollection>();
    final stopwatch = Stopwatch()..start();
    final childToken = SearchCancelToken();
    final byKey = {for (final site in sites) site.key: site};
    final hits = <(String, String), _SearchHit>{};
    var order = 0;
    var errorCount = 0;
    Timer? timer;
    StreamSubscription<SearchBatch>? subscription;

    void finish({bool timedOut = false}) {
      if (completion.isCompleted) return;
      timer?.cancel();
      stopwatch.stop();
      completion.complete(
        _SearchCollection(
          hits.values.toList(),
          timedOut: timedOut || stopwatch.elapsed >= budget,
          errorCount: errorCount,
        ),
      );
      try {
        childToken.cancel();
      } catch (error, stack) {
        _reportCleanupError(error, stack);
      }
      final active = subscription;
      if (active != null) unawaited(_cancelSubscription(active));
    }

    cancellation.then((_) => finish());
    timer = Timer(budget, () => finish(timedOut: true));
    if (cancelToken.isCancelled) {
      finish();
      return completion.future;
    }
    try {
      final stream = _search(sites, keyword, cancelToken: childToken);
      if (cancelToken.isCancelled) {
        finish();
        return completion.future;
      }
      subscription = stream.listen(
        (batch) {
          if (completion.isCompleted) return;
          if (cancelToken.isCancelled || stopwatch.elapsed >= budget) {
            finish();
            return;
          }
          final site = byKey[batch.site.key];
          if (site == null) return;
          if (batch.error != null) {
            errorCount++;
            return;
          }
          for (final item in batch.items) {
            if (stopwatch.elapsed >= budget) {
              finish();
              return;
            }
            final score = scoreItem(site, item);
            if (score == null) continue;
            if (stopwatch.elapsed >= budget) {
              finish();
              return;
            }
            final key = (site.key, item.id);
            final previous = hits[key];
            if (previous != null && previous.score >= score) continue;
            hits[key] = _SearchHit(
              site: site,
              item: item,
              configIndex: configIndices[site.key]!,
              score: score,
              order: previous?.order ?? order++,
            );
          }
        },
        onError: (Object error, StackTrace stack) {
          if (completion.isCompleted) return;
          if (stopwatch.elapsed < budget) errorCount++;
          finish();
        },
        onDone: finish,
      );
      final active = subscription;
      if (completion.isCompleted) {
        unawaited(_cancelSubscription(active));
      }
    } catch (_) {
      if (!completion.isCompleted) {
        if (stopwatch.elapsed < budget) errorCount++;
        finish();
      }
    }
    return completion.future;
  }

  Future<_DetailOutcome> _probeDetail(
    Site site,
    String vodId,
    Future<void> cancellation,
  ) {
    final completion = Completer<_DetailOutcome>();
    final budget = _detailBudgetFor(site);
    final stopwatch = Stopwatch()..start();
    late final Timer timer;
    void finish(_DetailOutcome outcome) {
      if (completion.isCompleted) return;
      timer.cancel();
      stopwatch.stop();
      // Futures can run before an overdue timer when the event loop was busy.
      completion.complete(
        stopwatch.elapsed >= budget
            ? const _DetailOutcome(timedOut: true)
            : outcome,
      );
    }

    timer = Timer(budget, () {
      finish(const _DetailOutcome(timedOut: true));
    });
    cancellation.then((_) => finish(const _DetailOutcome()));
    Future<VodDetail?>.sync(() => _detail(site, vodId: vodId)).then(
      (detail) => finish(_DetailOutcome(detail: detail)),
      onError: (Object error, StackTrace stack) {
        finish(const _DetailOutcome(failed: true));
      },
    );
    return completion.future;
  }
}

bool _matchesSearchItem(VodItem target, VodItem item) {
  if (item.id.trim().isEmpty ||
      (item.action?.trim().isNotEmpty ?? false) ||
      containsCrossSiteContentMarker(item.name) ||
      !parseCrossSiteTitle(
        item.name,
      ).matches(parseCrossSiteTitle(target.name))) {
    return false;
  }
  final year = parseCrossSiteYear(item.year);
  final targetYear = parseCrossSiteYear(target.year);
  if (targetYear != null && year != null && targetYear != year) return false;
  final type = inferCrossSiteCoarseType(item.typeName);
  final targetType = inferCrossSiteCoarseType(target.typeName);
  return targetType == null || type == null || targetType == type;
}

final _detailBrackets = RegExp(r'[（(\[［【]([^（）()\[\]［］【】]+)[）)\]］】]');
const _versionLabel =
    r'(?:(?:超清|高清|蓝光|修复|重制|未删减|完整版|导演剪辑|加长|国语|普通话|粤语|中字|双语|配音|原声|网盘)(?:版)?|'
    r'4k(?:修复版?)?|8k|(?:2160|1080|720)p|hd|hdr(?:10)?|uhd|blu[ -]?ray|'
    r'web[ -]?(?:dl|rip)|remaster(?:ed)?|extended(?: cut)?|director.s cut)';
final _detailVersionGroup = RegExp(
  '^$_versionLabel(?:[\\s /、+·_-]+$_versionLabel)*' r'$',
  caseSensitive: false,
);
final _detailVersionTail = RegExp(
  '(?:[\\s·_-]+$_versionLabel|'
  r'(?<=[\u3400-\u9fff》])(?:修复|重制|未删减|导演剪辑|加长|国语|普通话|粤语|双语|配音)版)$',
  caseSensitive: false,
);
final _detailYearGroup = RegExp(r'^((?:18|19|20)\d{2})\s*年?$');
final _detailSeasonTail = RegExp(
  r'\s*(?:第\s*[零〇一二两三四五六七八九十0-9]+\s*季|'
  r'(?:\b|(?<=[\u3400-\u9fff]))s(?:eason)?\s*0*[0-9]{1,3})$',
  caseSensitive: false,
);
final _detailExtraLabel = RegExp(
  r'^(?:(?:hd|bd|更新至|仅有?|只含)\s*)?'
  r'(?:先导|预告(?:片|视频)?|花絮|幕后(?:花絮)?|电影解说|解说|正片片段|片段|混剪|速看|盘点|特辑|'
  r'trailer|teaser|behind the scenes|recap)(?:\s*(?:专辑|合集|集锦|版|已出|[0-9]+))?$',
  caseSensitive: false,
);

bool _isDetailTitleItem(VodItem item) {
  if (item.isFolder || (item.action?.trim().isNotEmpty ?? false)) return false;
  // An exact extra label is meaningful; “正片含花絮” is not an extra label.
  return ![item.remarks, item.typeName]
          .whereType<String>()
          .any((text) => _detailExtraLabel.hasMatch(text.trim())) &&
      !_detailBrackets.allMatches(item.name).any(
        (match) => _detailExtraLabel.hasMatch(match[1]!.trim()),
      );
}

typedef _DetailTitle = ({String keyword, CrossSiteTitleIdentity identity, int? year});

_DetailTitle? _detailTitle(VodItem item) {
  final raw = String.fromCharCodes(item.name.runes.map((rune) {
    if (rune == 0x3000) return 0x20;
    return rune >= 0xff01 && rune <= 0xff5e ? rune - 0xfee0 : rune;
  })).trim();
  final lookup = detailLookupTitle(raw, '');
  if (lookup == null) return null;
  int? titleYear;
  // Strip packaging, not an unknown parenthetical subtitle (it may be a spin-off).
  final title = _stripDetailVersion(raw.replaceAllMapped(_detailBrackets, (match) {
    final label = match[1]!.trim();
    final year = _detailYearGroup.firstMatch(label);
    if (year != null) titleYear ??= int.parse(year[1]!);
    if (_detailVersionGroup.hasMatch(label) || year != null ||
        label.startsWith('又名:') || label.startsWith('别名:')) {
      return ' ';
    }
    return _detailSeasonTail.hasMatch(label) ? ' $label ' : match[0]!;
  }).trim());
  final identity = parseCrossSiteTitle(title);
  if (!identity.isValid) return null;
  final query = _stripDetailVersion(lookup.keyword);
  final baseQuery = _stripDetailVersion(query.replaceFirst(_detailSeasonTail, '').trim());
  final keyword = baseQuery.isEmpty ? query : baseQuery;
  return (
    keyword: detailLookupTitle(keyword, '')?.keyword ?? keyword,
    identity: identity,
    year: titleYear ?? parseCrossSiteYear(item.year),
  );
}

String _stripDetailVersion(String title) {
  while (_detailVersionTail.hasMatch(title)) {
    title = title.replaceFirst(_detailVersionTail, '').trimRight();
  }
  return title;
}

bool _belongsToSite(VodItem item, Site site) =>
    (item.siteKey?.trim().isEmpty ?? true) || item.siteKey == site.key;

final _detailCreditSeparator = RegExp(r'[,，、;；/／|｜]+');
const _missingCredits = {'未知', '暂无', '不详', '无', '内详', '-', 'unknown'};

Set<String> _detailCredits(String? value) => (value ?? '')
    .replaceAll(RegExp(r'\bn/a\b', caseSensitive: false), '')
    .toLowerCase()
    .split(_detailCreditSeparator)
    .map((name) => name.trim().replaceAll(RegExp(r'[\s·・•]+'), ''))
    .where((name) => name.isNotEmpty && !_missingCredits.contains(name))
    .toSet();

/// Scoped to a single lookup. Most unrelated hits never need credit parsing.
class _DetailReference {
  _DetailReference(this.item, [this._knownTitle]);

  final VodItem item;
  final _DetailTitle? _knownTitle;
  late final title = _knownTitle ?? _detailTitle(item);
  late final directors = _detailCredits(item.director);
  late final actors = _detailCredits(item.actor);
  late final type = inferCrossSiteCoarseType(item.typeName);
}

int? _detailTitleScore(_DetailReference target, Site site, VodItem item) {
  if (item.id.trim().isEmpty || !_isDetailTitleItem(item) || !_belongsToSite(item, site)) {
    return null;
  }
  final wanted = target.title;
  final hit = _detailTitle(item);
  if (wanted == null || hit == null || !wanted.identity.matches(hit.identity)) {
    return null;
  }
  final yearKnown = wanted.year != null && hit.year != null;
  if (yearKnown && wanted.year != hit.year) return null;

  final directors = target.directors;
  final otherDirectors = _detailCredits(item.director);
  final actors = target.actors;
  final otherActors = _detailCredits(item.actor);
  final sameDirector = directors.any(otherDirectors.contains);
  final sharedActors = actors.where(otherActors.contains).length;
  if ((directors.isNotEmpty && otherDirectors.isNotEmpty &&
          !sameDirector && sharedActors == 0) ||
      (actors.length >= 2 && otherActors.length >= 2 &&
          sharedActors == 0 && !sameDirector)) {
    return null;
  }

  final type = inferCrossSiteCoarseType(item.typeName);
  final targetType = target.type;
  final filmSeriesConflict =
      (type == CrossSiteCoarseType.movie && targetType == CrossSiteCoarseType.series) ||
      (type == CrossSiteCoarseType.series && targetType == CrossSiteCoarseType.movie);
  if (filmSeriesConflict && !sameDirector && sharedActors == 0) return null;

  return (sameDirector ? 8 : 0) +
      (sharedActors > 2 ? 6 : sharedActors * 3) +
      (yearKnown ? 4 : 0) +
      (type != null && type == targetType ? 2 : 0) +
      (item.name.trim() == target.item.name.trim() ? 1 : 0);
}

int _compareHits(_SearchHit left, _SearchHit right) {
  final score = right.score.compareTo(left.score);
  if (score != 0) return score;
  final config = left.configIndex.compareTo(right.configIndex);
  return config != 0 ? config : left.order.compareTo(right.order);
}

Completer<void> _watchCancellation(SearchCancelToken token) {
  final cancellation = Completer<void>();
  token.onCancel(() {
    if (!cancellation.isCompleted) cancellation.complete();
  });
  return cancellation;
}

Future<void> _cancelSubscription(
  StreamSubscription<SearchBatch> subscription,
) async {
  try {
    await subscription.cancel();
  } catch (error, stack) {
    _reportCleanupError(error, stack);
  }
}

void _reportCleanupError(Object error, StackTrace stack) {
  developer.log(
    'Cross-site search cleanup failed',
    name: 'CrossSiteSearchService',
    error: error,
    stackTrace: stack,
  );
}

class _SearchHit {
  const _SearchHit({
    required this.site,
    required this.item,
    required this.configIndex,
    required this.score,
    required this.order,
  });

  final Site site;
  final VodItem item;
  final int configIndex;
  final int score;
  final int order;
}

class _SearchCollection {
  const _SearchCollection(
    this.hits, {
    required this.timedOut,
    required this.errorCount,
  });

  final List<_SearchHit> hits;
  final bool timedOut;
  final int errorCount;
}

class _DetailOutcome {
  const _DetailOutcome({
    this.detail,
    this.timedOut = false,
    this.failed = false,
  });

  final VodDetail? detail;
  final bool timedOut;
  final bool failed;
}
