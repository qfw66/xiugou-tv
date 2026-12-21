part of 'app.dart';

final playbackDetailSiteRequestProvider = StateProvider<int>((ref) => 0);
final playbackDetailSiteChangeProvider = StateProvider<SearchCancelToken?>((ref) => null);

class _DetailSiteCandidates {
  const _DetailSiteCandidates(
    this.configuration,
    this.target,
    this.result,
    this.allowedSiteKeys,
    this.cachedAt,
  );
  final VodConfig configuration;
  final VodItem target;
  final CrossSiteDetailSearchResult result;
  final Set<String> allowedSiteKeys;
  final DateTime cachedAt;
  List<CrossSiteDetailCandidate> get candidates => result.candidates;
}

void _stopPlayerForNavigation(WidgetRef ref) {
  cancelPlayPreparation(ref);
  ref.read(autoLineSwitchProvider).disarm();
  unawaited(ref.read(playbackHistoryTrackerProvider).stop());
  ref.read(danmakuControllerProvider).clear();
  unawaited(ref.read(playerEngineProvider).stop());
  ref.read(activePlaySpecProvider.notifier).state = null;
  ref.read(liveEntryLoadingProvider.notifier).state = false;
  ref.read(danmakuSessionOverrideProvider.notifier).state = null;
  ref.read(episodeBrowseSourceIndexProvider.notifier).state = null;
  _playbackSessionEpoch++;
  ref.read(activePlaybackSessionProvider.notifier).state = null;
}

extension _PlaybackDetailNavigation on _DesktopMainViewState {
  Future<void> _openRandomPlaybackSite() async {
    if (ref.read(playbackDetailSiteChangeProvider) != null) return;
    final session = ref.read(activePlaybackSessionProvider);
    final pending = ref.read(pendingPlayProvider);
    final target = session?.item ?? pending?.item;
    final site = session?.site ?? pending?.site;
    if (target == null || site == null) return;
    final repo = ref.read(configRepositoryProvider);
    final configuration = repo.currentVodConfig;
    final cached = _detailSiteChoices[(site.key, target.id)];
    if (cached == null || !identical(cached.configuration, configuration)) {
      showAppMessage('影片详情的其他站点尚未加载，请返回详情查看', type: AppMessageType.info);
      return;
    }
    final candidate = chooseDetailSite(cached.candidates,
      currentSiteKey: site.key, configuredSites: configuration.sites);
    if (candidate == null) {
      showAppMessage('影片详情暂无可跳转的其他站点', type: AppMessageType.info);
      return;
    }
    final token = SearchCancelToken();
    final owner = ref.read(playbackDetailSiteChangeProvider.notifier);
    owner.state = token;
    final epoch = _playbackSessionEpoch;
    final spec = ref.read(activePlaySpecProvider);
    final intent = ref.read(playbackIntentProvider);
    bool current() => mounted && !token.isCancelled &&
        epoch == _playbackSessionEpoch &&
        identical(configuration, repo.currentVodConfig) &&
        identical(session, ref.read(activePlaybackSessionProvider)) &&
        identical(spec, ref.read(activePlaySpecProvider)) &&
        identical(intent, ref.read(playbackIntentProvider));
    try {
      final detail = await CrossSiteSearchService(
        searchEngine: ref.read(searchEngineProvider), siteApi: ref.read(siteApiProvider),
      ).loadDetailCandidate(target: cached.target, candidate: candidate, cancelToken: token);
      if (!current()) return;
      if (detail == null) {
        showAppMessage('该站点未返回匹配的影片详情，请重试', type: AppMessageType.warning);
        return;
      }
      var returned = false;
      await _returnFromPlayer(ref, () {
        if (!current()) return;
        _playbackOriginDetail = null;
        _playbackOriginSite = null;
        _playbackOriginTmdbScope = null;
        _stopPlayerForNavigation(ref);
        returned = true;
      });
      if (!mounted || !returned) return;
      _leaveCatalogDetail();
      unawaited(_showDetailDialogWithCurrentEpisode(detail, candidate.site, null));
    } catch (_) {
      if (current()) showAppMessage('加载其他站点详情失败，请重试', type: AppMessageType.error);
    } finally {
      if (owner.mounted && identical(owner.state, token)) owner.state = null;
    }
  }
}
