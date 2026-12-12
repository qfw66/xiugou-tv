part of 'app.dart';

final _episodePreloadProvider = Provider<_EpisodePreloadCoordinator>((ref) {
  final coordinator = _EpisodePreloadCoordinator();
  ref.onDispose(coordinator.cancel);
  return coordinator;
});

final class _EpisodePreloadCoordinator {
  _EpisodePreloadJob? _job;

  void cancelIfObsolete() {
    final job = _job;
    if (job != null && !job.isCurrent()) cancel();
  }

  void cancel() {
    final job = _job;
    _job = null;
    job?.dispose();
  }

  void onProgress(WidgetRef ref, MpvPlayerEngine engine, MediaPlaySpec spec,
      PlaybackSession session, Duration position) {
    cancelIfObsolete();
    if (!engine.canPreloadNextEpisode) {
      if (_job?.warm?.ready != true) cancel();
      return;
    }
    if (_job != null || !session.hasNext) return;
    final repository = ref.read(settingsRepositoryProvider);
    final settings = repository.playerSettings;
    final duration = engine.duration;
    if (!settings.autoPlayNextEpisode || !settings.preloadNextEpisode ||
        duration <= Duration.zero || position >= duration ||
        position.inMilliseconds * 100 <
            duration.inMilliseconds * settings.nextEpisodePreloadProgressPercent) {
      return;
    }
    final index = session.index + 1;
    final episode = session.episodes[index];
    if (isMovieEpisodeName(episode.name) &&
        session.episodes.every((entry) => isMovieEpisodeName(entry.name))) return;
    if (episode.url.isEmpty || episode.url == session.episodes[session.index].url) {
      return;
    }
    final stale = _playbackRequestStaleGuard(ref);
    final quality = ref.read(playbackQualityPreferencesProvider)[session.site?.key];
    final network = repository.networkPreferences;
    final api = ref.read(siteApiProvider);
    final companionPort = session.site?.usesCompanion == true
        ? api.playbackCompanionPort : null;
    bool isCurrent() => !stale() &&
        identical(ref.read(activePlaybackSessionProvider), session) &&
        identical(ref.read(activePlaySpecProvider), spec) &&
        identical(engine.currentSpec, spec) &&
        !ref.read(playerRefreshBusyProvider) &&
        !ref.read(playerAutoSwitchBusyProvider) &&
        ref.read(playbackSourceChangeProvider) == null &&
        ref.read(playbackIntentProvider) == null &&
        !ref.read(settingsPageOpenProvider) &&
        repository.playerSettings == settings &&
        repository.networkPreferences == network &&
        ref.read(playbackQualityPreferencesProvider)[session.site?.key] == quality &&
        (session.site?.usesCompanion != true ||
            (companionPort != null && api.playbackCompanionPort == companionPort));
    if (!isCurrent()) return;
    final job = _job = _EpisodePreloadJob(engine, session, index, isCurrent);
    unawaited(_prepare(ref, job, episode, settings.nextEpisodePreloadBufferMiB));
  }

  Future<void> _prepare(WidgetRef ref, _EpisodePreloadJob job, VodEpisode episode,
      int bufferMiB) async {
    final session = job.session;
    final result = await _resolveEpisodeSpec(
      ref,
      site: session.site,
      sourceName: session.sourceName,
      episodeUrl: episode.url,
      budget: PlaybackResolutionBudget(const Duration(seconds: 12),
          owner: job.token, isCurrent: job.isCurrent, background: true),
    );
    final resolved = result.spec;
    if (resolved == null || resolved.isLive || !identical(_job, job) ||
        !job.isCurrent() || !job.engine.canPreloadNextEpisode) return;
    final start = _episodeStartAt(ref, session.item.id,
        _episodeResumeMatch(ref, session.item, session.episodes, job.index)?.record);
    try {
      job.warm = job.engine.preloadNextEpisode(resolved.copyWith(
        headers: resolved.headers ?? session.site?.header,
        subtitleGroupKey: _episodeSubtitleGroupKey(session.item, session.site),
        trackPreferenceKey: _episodeTrackPreferenceKey(
          session.item,
          session.sourceName,
          session.site,
        ),
        startPosition: start,
      ), bufferMiB);
    } catch (_) {
      // A failed background open has no effect on the foreground switch.
    }
  }

  MpvEpisodePreload? take(WidgetRef ref, PlaybackSession session,
      int sourceIndex, int index) {
    final job = _job;
    _job = null;
    if (job == null) return null;
    final warm = job.warm;
    if (warm != null && warm.ready && job.isCurrent() &&
        identical(job.session, session) && sourceIndex == session.sourceIndex &&
        job.index == index && warm.spec.startPosition == _episodeStartAt(
          ref, session.item.id,
          _episodeResumeMatch(ref, session.item, session.episodes, index)?.record,
        )) {
      job.token.cancel();
      return warm;
    }
    job.dispose();
    return null;
  }
}

final class _EpisodePreloadJob {
  _EpisodePreloadJob(this.engine, this.session, this.index, this.isCurrent);
  final MpvPlayerEngine engine;
  final PlaybackSession session;
  final int index;
  final bool Function() isCurrent;
  final token = SearchCancelToken();
  MpvEpisodePreload? warm;

  void dispose() {
    token.cancel();
    if (warm case final buffered?) engine.cancelNextEpisodePreload(buffered);
  }
}
