part of 'app.dart';

enum PlaybackSourceChangeKind { quality, source, external }

class PlaybackSourceChange {
  const PlaybackSourceChange(this.kind, this.cancelToken, this.statusText);
  final PlaybackSourceChangeKind kind;
  final SearchCancelToken cancelToken;
  final String statusText;
}

final playbackSourceChangeProvider =
    StateProvider<PlaybackSourceChange?>((ref) => null);

final _sourceRecoverySnapshotProvider =
    StateProvider<_SourcePlaybackSnapshot?>((ref) {
  ref.watch(activePlaySpecProvider);
  return null;
});

/// Preferences live only as long as the current configuration, keyed by site.
final playbackQualityPreferencesProvider =
    StateProvider<Map<String, String>>((ref) {
  ref.watch(vodConfigProvider);
  return const {};
});

final switchPlaybackQualityProvider = Provider<Future<void> Function(int)>(
    (ref) => (index) => _switchPlaybackQuality(ref, index));

final switchLiveLineProvider = Provider<Future<void> Function(int)>(
    (ref) => (index) => _switchLiveLine(ref, index));

typedef PlaybackSourceChooser = Future<CrossSiteCandidate?> Function(
    List<CrossSiteCandidate> candidates);

final switchPlaybackSourceProvider =
    Provider<Future<void> Function(PlaybackSourceChooser)>(
        (ref) => (choose) => _switchPlaybackSource(ref, choose));

bool _autoCrossSiteEnabled(Ref ref) {
  final settings = ref.read(settingsRepositoryProvider).playerSettings;
  return settings.autoLineSwitch && settings.autoCrossSiteSwitch;
}

typedef _CrossSiteVisit = ({String? previousSiteKey, bool attempted});

const _autoCrossSiteFailureNotice = '自动换源未成功，请重试或手动换源';

final _crossSiteVisitProvider = StateProvider<_CrossSiteVisit>((ref) {
  ref.watch(vodConfigProvider);
  ref.watch(activePlaybackSessionProvider.select((session) {
    if (session == null ||
        session.index < 0 ||
        session.index >= session.episodes.length) {
      return null;
    }
    return (
      session.site?.key,
      session.item.id,
      normalizeEpisodeName(session.episodes[session.index].name),
    );
  }));
  return (previousSiteKey: null, attempted: false);
});

/// Attach to [AutoLineSwitchController.onSameSiteExhausted].
final autoCrossSiteRecoveryProvider = Provider<AutoSwitchExhausted>((ref) {
  SearchCancelToken? pending;
  ref.onDispose(() => pending?.cancel());
  return (epoch, position) {
    if (epoch != _playbackSessionEpoch ||
        !_autoCrossSiteEnabled(ref) ||
        ref.read(settingsPageOpenProvider) ||
        _sourceChangeBlocked(ref) ||
        ref.read(playbackIntentProvider) != null) {
      return false;
    }
    final spec = ref.read(activePlaySpecProvider);
    final session = ref.read(activePlaybackSessionProvider);
    final site = session?.site;
    if (spec == null ||
        _isLivePage(spec, ref.read(liveRuntimeProvider)) ||
        session == null ||
        site == null ||
        isBuiltinSite(site) ||
        session.index < 0 ||
        session.index >= session.episodes.length ||
        !_isAutomaticRecoveryItem(session.item)) {
      return false;
    }
    final episodeName = session.episodes[session.index].name;
    if (!_hasUniqueRecoveryEpisode(session.episodes, episodeName) ||
        containsCrossSiteContentMarker(episodeName)) {
      return false;
    }

    final config = ref.read(configRepositoryProvider);
    final settings = ref.read(settingsRepositoryProvider);
    final preferences = settings.searchPreferences;
    if (!preferences.aggregate || settings.searchReadFailed) return false;
    final configured = config.currentVodConfig;
    final siteIdentity = HomeSitePreference.requestIdentity(site);
    if (!configured.sites.any((current) =>
        current.key == site.key &&
        HomeSitePreference.requestIdentity(current) == siteIdentity)) {
      return false;
    }
    final visit = ref.read(_crossSiteVisitProvider);
    if (visit.attempted) return false;
    final previousSite = visit.previousSiteKey;
    final visited = <String>{if (previousSite != null) previousSite};
    final allowed = preferences.aggregateSitesFor(config.currentConfigIdentity);
    final distinct = <String>{};
    final searchScope = [
      for (final candidate in configured.sites)
        if ((candidate.key == site.key ||
                allowed == null ||
                allowed.contains(candidate.key)) &&
            candidate.key.trim().isNotEmpty &&
            !isBuiltinSite(candidate) &&
            distinct.add(candidate.key))
          candidate,
    ];
    final sites = buildCrossSiteSiteList(
      sites: searchScope,
      currentSiteKey: site.key,
      visitedSiteKeys: visited,
      automatic: true,
      companionRunning: searchScope.any((s) => s.key != site.key && s.usesCompanion) &&
          ref.read(siteApiProvider).companionManager.isRunning,
    );
    if (sites.isEmpty) return false;

    final token = SearchCancelToken();
    pending?.cancel();
    pending = token;
    ref.read(_crossSiteVisitProvider.notifier).state =
        (previousSiteKey: visit.previousSiteKey, attempted: true);
    unawaited(_recoverCrossSitePlayback(ref, session, spec,
        epoch: epoch, position: position, sites: sites, token: token)
        .whenComplete(() {
      if (identical(pending, token)) pending = null;
    }));
    return true;
  };
});

bool _isAutomaticRecoveryItem(VodItem item) =>
    item.id.trim().isNotEmpty && item.action == null && !item.isFolder &&
    localConfigCenterUrlOf(item.content) == null &&
    parseCrossSiteTitle(item.name).isValid &&
    !containsCrossSiteContentMarker(item.name);

bool _hasUniqueRecoveryEpisode(List<VodEpisode> episodes, String name) {
  final normalized = normalizeEpisodeName(name);
  return normalized.isNotEmpty && episodes
      .where((episode) => normalizeEpisodeName(episode.name) == normalized)
      .take(2).length == 1;
}

bool _isSourceCancellation(Object error) =>
    error is PlaybackSourceCancelled || error is PlaybackResolutionCancelled;

Future<void> _recoverCrossSitePlayback(
  Ref ref,
  PlaybackSession session,
  MediaPlaySpec spec, {
  required int epoch,
  required Duration position,
  required List<Site> sites,
  required SearchCancelToken token,
}) async {
  final config = ref.read(configRepositoryProvider);
  final settings = ref.read(settingsRepositoryProvider);
  final configuration = config.currentVodConfig;
  final configId = config.currentConfigIdentity;
  final selectedSite = config.selectedSite?.key;
  final allowed = settings.searchPreferences.aggregateSitesFor(configId);
  _SourceChangeOwner? owner;

  bool ownsOriginal() => identical(ref.read(activePlaybackSessionProvider), session) &&
      identical(ref.read(activePlaySpecProvider), spec);
  bool canContinue() => !token.isCancelled &&
      (owner?.epoch ?? epoch) == _playbackSessionEpoch && ownsOriginal() &&
      identical(config.currentVodConfig, configuration) &&
      config.currentConfigIdentity == configId &&
      config.selectedSite?.key == selectedSite &&
      !ref.read(settingsPageOpenProvider) &&
      ref.read(playbackIntentProvider) == null &&
      !_isLivePage(spec, ref.read(liveRuntimeProvider)) &&
      _autoCrossSiteEnabled(ref) && !settings.searchReadFailed &&
      settings.searchPreferences.aggregate &&
      settings.searchPreferences.aggregateSitesFor(configId) == allowed &&
      (owner?.isCurrent ?? !_sourceChangeBlocked(ref));

  final playerSettings = settings.playerSettingsStream.listen((next) {
    if (!next.autoLineSwitch || !next.autoCrossSiteSwitch) token.cancel();
  });
  final searchPreferences = settings.searchPreferencesStream.listen((next) {
    if (!next.aggregate || next.aggregateSitesFor(configId) != allowed) {
      token.cancel();
    }
  });
  final configChanges = ref.listen(vodConfigProvider, (_, next) {
    if (!identical(next, configuration)) token.cancel();
  });
  final siteChanges = ref.listen(currentSiteProvider, (_, next) {
    if (next?.key != selectedSite) token.cancel();
  });
  final settingsPage = ref.listen(settingsPageOpenProvider, (_, next) {
    if (next) token.cancel();
  });
  final timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
    if (!canContinue()) token.cancel();
  });
  var switched = false;
  try {
    if (!canContinue()) return;
    ref.read(lineSwitchNoticeProvider.notifier).state = '正在其他站点查找同片同集…';
    final api = ref.read(siteApiProvider);
    final target = _crossSiteTargetFor(session);
    final sourceId = VodItem.validDoubanId(session.item.doubanId);
    final expected = sites.map((site) => site.key).toSet();
    final completed = <String>{};
    final search = ref.read(searchEngineProvider);
    final result = await CrossSiteSearchService.withLoaders(
      search: (sites, keyword, {cancelToken}) => search
          .searchAllIncremental(sites, keyword, cancelToken: cancelToken)
          .map((batch) {
        if (batch.error == null) completed.add(batch.site.key);
        return batch;
      }),
      detail: (site, {required vodId}) async {
        final detail = await api.fetchDetail(site, vodId: vodId);
        if (detail == null ||
            detail.item.id != vodId ||
            (detail.item.siteKey != null && detail.item.siteKey != site.key) ||
            !_isAutomaticRecoveryItem(detail.item)) {
          return null;
        }
        final targetId = VodItem.validDoubanId(detail.item.doubanId);
        return sourceId != null && targetId != null && sourceId != targetId
            ? null
            : detail;
      },
    ).search(target: target, sites: [session.site!, ...sites], cancelToken: token);
    // A single result cannot establish uniqueness if search was partial or
    // other same-title hits were dropped by the detail budget.
    if (!canContinue() ||
        result.status != CrossSiteSearchStatus.completed ||
        result.searchErrorCount != 0 ||
        result.detailErrorCount != 0 ||
        !completed.containsAll(expected) ||
        result.detailProbeCount != 1 ||
        result.candidates.length != 1) {
      return;
    }
    final candidate = result.candidates.single;
    if (candidate.confidence != CrossSiteConfidence.high ||
        !candidate.episodeMatch.unique ||
        !_hasUniqueRecoveryEpisode(
            candidate.source.episodes, candidate.episodeName) ||
        containsCrossSiteContentMarker(candidate.episodeName) ||
        candidate.episodeMatch.episode.url.trim().isEmpty) {
      return;
    }
    final resolved = await _resolveCrossSitePlayback(
        ref, configuration, candidate, token);
    if (!canContinue() ||
        resolved.isLive ||
        resolved.url.trim().isEmpty ||
        resolved.url == spec.url) {
      return;
    }

    // Search and resolution can be superseded by the user. Only the native
    // open holds the same exclusive transaction as a manual source change.
    final transaction = _SourceChangeOwner(ref, PlaybackSourceChangeKind.source, token: token);
    owner = transaction;
    switched = await _openCrossSitePlayback(ref, transaction, session,
        candidate, resolved, autoPosition: position, canContinue: canContinue,
        ownsOriginal: ownsOriginal);
  } on PlaybackSourceCancelled {
    // The current user action owns any subsequent playback or notice.
  } catch (error) {
    debugPrint('Automatic cross-site recovery failed: ${error.runtimeType}');
  } finally {
    timer.cancel();
    configChanges.close();
    siteChanges.close();
    settingsPage.close();
    unawaited(playerSettings.cancel());
    unawaited(searchPreferences.cancel());
    if (!switched && canContinue() &&
        ref.read(_sourceRecoverySnapshotProvider) == null) {
      ref.read(lineSwitchNoticeProvider.notifier).state = _autoCrossSiteFailureNotice;
    }
    owner?.dispose(rearm: switched);
  }
}

bool _sourceChangeBlocked(Ref ref) =>
    ref.read(playbackSourceChangeProvider) != null ||
    ref.read(playerRefreshBusyProvider) ||
    ref.read(playerAutoSwitchBusyProvider) ||
    (ref.read(activePlaybackSessionProvider)?.switching ?? false);

class _SourceChangeOwner {
  _SourceChangeOwner(this.ref, this.kind, {SearchCancelToken? token})
      : epoch = ++_playbackSessionEpoch,
        config = ref.read(configRepositoryProvider).currentVodConfig,
        siteKey = ref.read(configRepositoryProvider).selectedSite?.key,
        cancelToken = token ?? SearchCancelToken() {
    ref.read(playbackSourceChangeProvider.notifier).state =
        PlaybackSourceChange(kind, cancelToken, '正在查找…');
    final autoLine = ref.read(autoLineSwitchProvider);
    if (kind == PlaybackSourceChangeKind.external) {
      // invariant: external launch preserves the existing early-error window and timer.
      autoLine.rebindEpoch(epoch);
    } else {
      autoLine.disarm();
    }
    _configSubscription = ref.listen(vodConfigProvider, (_, next) {
      if (!identical(config, next)) cancelToken.cancel();
    });
    _siteSubscription = ref.listen(currentSiteProvider, (_, next) {
      if (next?.key != siteKey) cancelToken.cancel();
    });
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!isCurrent) cancelToken.cancel();
    });
    ref.onDispose(() {
      if (_disposed) return;
      _disposed = true;
      _closeSubscriptions();
      cancelToken.cancel();
    });
  }

  final Ref ref;
  final PlaybackSourceChangeKind kind;
  final int epoch;
  final VodConfig config;
  final String? siteKey;
  final SearchCancelToken cancelToken;
  late final Timer _timer;
  late final ProviderSubscription<VodConfig> _configSubscription;
  late final ProviderSubscription<Site?> _siteSubscription;

  bool _disposed = false;

  // invariant: context cancellation still permits rollback until new playback owns the engine.
  bool get ownsPlayback =>
      !_disposed &&
      epoch == _playbackSessionEpoch &&
      identical(
          ref.read(playbackSourceChangeProvider)?.cancelToken, cancelToken);
  bool get isCurrent =>
      ownsPlayback &&
      !cancelToken.isCancelled &&
      identical(config, ref.read(configRepositoryProvider).currentVodConfig) &&
      siteKey == ref.read(configRepositoryProvider).selectedSite?.key;

  void status(String text) {
    final current = ref.read(playbackSourceChangeProvider);
    if (identical(current?.cancelToken, cancelToken)) {
      ref.read(playbackSourceChangeProvider.notifier).state =
          PlaybackSourceChange(current!.kind, cancelToken, text);
    }
  }

  Future<T> wait<T>(Future<T> future) async {
    final cancelled = Completer<T>();
    final removeListener = cancelToken.onCancel(() {
      cancelled.completeError(const PlaybackSourceCancelled());
    });
    try {
      return await Future.any([future, cancelled.future]);
    } finally {
      removeListener();
    }
  }

  void _closeSubscriptions() {
    _timer.cancel();
    _configSubscription.close();
    _siteSubscription.close();
  }

  void dispose({bool rearm = true}) {
    if (_disposed) return;
    final owned = ownsPlayback;
    _closeSubscriptions();
    if (identical(
        ref.read(playbackSourceChangeProvider)?.cancelToken, cancelToken)) {
      ref.read(playbackSourceChangeProvider.notifier).state = null;
    }
    _disposed = true;
    if (owned && rearm && ref.read(_sourceRecoverySnapshotProvider) == null) {
      if (kind == PlaybackSourceChangeKind.external) {
        ref.read(autoLineSwitchProvider).resumePendingAttempt();
      } else {
        _armSourceSession(ref);
      }
    }
  }
}

void _armSourceSession(Ref ref) {
  final session = ref.read(activePlaybackSessionProvider);
  if (session == null ||
      session.episodes.isEmpty ||
      ref.read(activePlaySpecProvider)?.isLive != false) {
    return;
  }
  ref.read(autoLineSwitchProvider).arm(
        sources: session.sources,
        currentSourceIndex: session.sourceIndex,
        currentSourceName: session.sourceName,
        episodeIndex: session.index,
        currentEpisodeUrl: session.episodes[session.index].url,
        tried: session.triedLines,
        epoch: _playbackSessionEpoch,
        startPosition: ref.read(playerEngineProvider).position,
      );
}

/// Snapshotted immediately before replacing the source, after a search ends.
class _SourcePlaybackSnapshot {
  factory _SourcePlaybackSnapshot(Ref ref, {Duration? resumePosition}) =>
      ref.read(_sourceRecoverySnapshotProvider) ??
      _SourcePlaybackSnapshot._(ref, resumePosition);

  _SourcePlaybackSnapshot._(Ref ref, Duration? resumePosition)
      : spec = ref.read(activePlaySpecProvider),
        liveCatalog = _LiveCatalogPlaybackSnapshot(
            ref.read(activePlaySpecProvider), ref.read(liveRuntimeProvider)),
        recordId = ref.read(playbackHistoryTrackerProvider).activeRecordId,
        snapshotOwner = ref.read(playbackHistoryTrackerProvider).snapshotOwner,
        position = resumePosition ?? ref.read(playerEngineProvider).position,
        rate = ref.read(playerEngineProvider).rate,
        volume = ref.read(playerEngineProvider).volume,
        paused = _sourceIsPaused(ref.read(playerEngineProvider));

  final MediaPlaySpec? spec;
  final _LiveCatalogPlaybackSnapshot liveCatalog;
  final String? recordId;
  final String? snapshotOwner;
  final Duration position;
  final double rate;
  final double volume;
  final bool paused;

  Future<void> open(MpvPlayerEngine engine, MediaPlaySpec target,
      {required bool Function() ownsPlayback}) async {
    if (!ownsPlayback()) throw const PlaybackSourceCancelled();
    if (engine.runtimeType == MpvPlayerEngine) {
      await engine.switchSource(target);
    } else {
      // Tests and alternate adapters retain the base PlayerEngine contract.
      await engine.play(target);
    }
    bool ownsTarget() =>
        ownsPlayback() && identical(engine.currentSpec, target);
    if (!ownsTarget()) return;
    await engine.setRate(rate);
    if (!ownsTarget()) return;
    await engine.setVolume(volume);
    if (!ownsTarget()) return;
    if (paused) await engine.pause();
  }

  Future<void> restore(Ref ref, _SourceChangeOwner owner,
      {bool Function()? stillOwnsSession}) async {
    bool isCurrent() => owner.ownsPlayback && (stillOwnsSession?.call() ?? true);
    if (!isCurrent()) return;
    owner.status('正在恢复原播放…');
    final engine = ref.read(playerEngineProvider);
    final original = spec;
    if (original == null) {
      await engine.stop();
      return;
    }
    final rollback = original.copyWith(
        startPosition: original.isLive ? Duration.zero : position);
    try {
      await PlaybackSourceLoader(
              engine: engine,
              open: (spec) => open(engine, spec, ownsPlayback: isCurrent))
          .load(rollback, isCurrent: isCurrent);
      if (!isCurrent()) return;
      final committed = liveCatalog.rebase(rollback, ref.read(liveRuntimeProvider));
      ref.read(liveRuntimeProvider.notifier).state = committed.runtime;
      ref.read(activePlaySpecProvider.notifier).state = committed.spec;
      resumeTracking(ref, rollback, committed.spec);
    } catch (_) {
      if (isCurrent()) {
        // invariant: failed media cannot write progress; refresh retains the saved record and position.
        ref.read(_sourceRecoverySnapshotProvider.notifier).state = this;
        ref.read(lineSwitchNoticeProvider.notifier).state =
            '原播放也未能恢复，请刷新或重新选择来源';
      }
    }
  }

  void resumeTracking(Ref ref, MediaPlaySpec opened, MediaPlaySpec shown) {
    final tracker = ref.read(playbackHistoryTrackerProvider);
    tracker.track(recordId, flushPrevious: false, waitForSnapshotCommit: true,
        baseline: position, floor: position > Duration.zero ? position : null);
    tracker.bindSnapshot(snapshotOwner, opened, shown);
  }
}

bool _sourceIsPaused(MpvPlayerEngine engine) =>
    engine.runtimeType == MpvPlayerEngine
        ? engine.isPlaybackPaused
        : engine.status == PlaybackStatus.paused;

Future<void> _switchLiveLine(Ref ref, int index) async {
  final previous = ref.read(activePlaySpecProvider);
  final runtime = ref.read(liveRuntimeProvider);
  final session = ref.read(activePlaybackSessionProvider);
  if (_sourceChangeBlocked(ref) || previous == null ||
      index < 0 || index >= previous.qualities.length ||
      index == previous.qualityIndex) {
    return;
  }
  final scriptedRoom = previous.isLive &&
      previous.liveDanmakuSources.isNotEmpty && session != null;
  if (!scriptedRoom && _livePlayingIndex(previous, runtime) < 0) return;
  final owner = _SourceChangeOwner(ref, PlaybackSourceChangeKind.quality);
  final selected = previous.qualities[index];
  _SourcePlaybackSnapshot? snapshot;
  var opened = false;
  try {
    owner.status('正在切换到${selected.name}…');
    var target = scriptedRoom
        ? await PlaybackResolutionBudget(const Duration(seconds: 20),
                owner: owner.cancelToken)
            .resolve((request) => ref.read(siteApiProvider).resolveQuality(previous,
                index: index, flag: session.sourceName,
                parseEngine: ref.read(parseEngineProvider),
                parses: owner.config.parsesFor(session.site), request: request))
        : previous.copyWith(
            url: selected.url,
            headers: selected.headers,
            qualityIndex: index,
          );
    if (!owner.isCurrent) return;
    snapshot = _SourcePlaybackSnapshot(ref);
    target = target.copyWith(
        startPosition: target.isLive ? Duration.zero : snapshot.position);
    final engine = ref.read(playerEngineProvider);
    opened = true;
    await PlaybackSourceLoader(
      engine: engine,
      open: (spec) => snapshot!.open(engine, spec,
          ownsPlayback: () => owner.ownsPlayback),
    ).load(target, isCurrent: () => owner.isCurrent);
    if (!owner.isCurrent) throw const PlaybackSourceCancelled();
    final committed = snapshot.liveCatalog.rebase(target, ref.read(liveRuntimeProvider));
    ref.read(liveRuntimeProvider.notifier).state = committed.runtime;
    ref.read(activePlaySpecProvider.notifier).state = committed.spec;
    ref.read(lineSwitchNoticeProvider.notifier).state = '已切换到${selected.name}';
  } catch (error) {
    if (owner.ownsPlayback) {
      ref.read(lineSwitchNoticeProvider.notifier).state =
          _isSourceCancellation(error) ? '已取消切换' : '直播线路切换失败';
      if (opened && snapshot != null) await snapshot.restore(ref, owner);
    }
  } finally {
    owner.dispose(rearm: false);
  }
}

Future<void> _switchPlaybackQuality(Ref ref, int index) async {
  final previous = ref.read(activePlaySpecProvider);
  if (previous?.embyId != null) {
    return _switchEmbyVersion(ref, previous!, index);
  }
  final session = ref.read(activePlaybackSessionProvider);
  if (_sourceChangeBlocked(ref) ||
      previous == null ||
      session == null ||
      previous.isLive ||
      index < 0 ||
      index >= previous.qualities.length ||
      index == previous.qualityIndex) {
    return;
  }
  final owner = _SourceChangeOwner(ref, PlaybackSourceChangeKind.quality);
  final name = previous.qualities[index].name;
  final api = ref.read(siteApiProvider);
  final budget = PlaybackResolutionBudget(PlaybackResolutionBudget.multipleLines,
      owner: owner.cancelToken);
  _SourcePlaybackSnapshot? snapshot;
  var opened = false;
  try {
    owner.status('正在切换到$name…');
    var target = await budget.resolve((request) async {
      final resolved = await api.resolveQuality(previous, index: index, flag: session.sourceName,
          parseEngine: ref.read(parseEngineProvider), parses: owner.config.parsesFor(session.site),
          request: request);
      if (historyPushShare(session.item.id) != null) await checkPushMedia(resolved, request);
      return resolved;
    }, attemptLimit: const Duration(seconds: 20));
    if (!owner.isCurrent) return;
    snapshot = _SourcePlaybackSnapshot(ref);
    final tracker = ref.read(playbackHistoryTrackerProvider);
    await tracker.flush();
    if (!owner.isCurrent) return;
    tracker.track(null, flushPrevious: false);
    target = target.copyWith(startPosition: snapshot.position);
    final engine = ref.read(playerEngineProvider);
    final loader = PlaybackSourceLoader(
        engine: engine,
        open: (s) =>
            snapshot!.open(engine, s, ownsPlayback: () => owner.ownsPlayback));
    opened = true;
    try {
      await loader.load(target, isCurrent: () => owner.isCurrent);
    } catch (error) {
      if (!owner.isCurrent || !isExpiredPlaybackUrl(error)) rethrow;
      owner.status('地址已过期，正在刷新$name…');
      target = await budget.resolve((request) => api.resolvePlayback(session.site,
          id: session.episodes[session.index].url, flag: session.sourceName,
          preferredQualityName: name, parseEngine: ref.read(parseEngineProvider),
          parses: owner.config.parsesFor(session.site), request: request),
          attemptLimit: const Duration(seconds: 20));
      // A removed quality must not silently become a different selection.
      if (target.qualities.isEmpty ||
          target.qualities[target.qualityIndex].name != name) {
        throw const PlaybackSourceFailure('原清晰度已不可用');
      }
      if (!owner.isCurrent) throw const PlaybackSourceCancelled();
      target = target.copyWith(
          introMedia: target.isLive ? null : previous.introMedia,
          title: previous.title, startPosition: snapshot.position);
      await loader.load(target, isCurrent: () => owner.isCurrent);
    }
    if (!owner.isCurrent) throw const PlaybackSourceCancelled();
    ref.read(activePlaySpecProvider.notifier).state = target;
    snapshot.resumeTracking(ref, target, target);
    final siteKey = session.site?.key;
    if (siteKey != null) {
      ref.read(playbackQualityPreferencesProvider.notifier).state = {
        ...ref.read(playbackQualityPreferencesProvider),
        siteKey: name,
      };
    }
    final recordId = snapshot.recordId;
    if (recordId != null) {
      unawaited(ref.read(configRepositoryProvider).updateHistorySource(recordId,
          sourceName: session.sourceName,
          playUrl: target.url,
          episodeUrl: session.episodes[session.index].url));
    }
    ref.read(lineSwitchNoticeProvider.notifier).state = '已切换到$name';
  } catch (error) {
    if (owner.ownsPlayback) {
      ref.read(lineSwitchNoticeProvider.notifier).state =
          _isSourceCancellation(error) ? '已取消切换' : '清晰度切换失败';
      if (opened && snapshot != null) await snapshot.restore(ref, owner);
    }
  } finally {
    owner.dispose();
  }
}

CrossSiteTarget _crossSiteTargetFor(PlaybackSession session) => CrossSiteTarget(
      item: session.item,
      episodeName: session.episodes[session.index].name,
      episodeNumber: session.episodeNumber,
      episodeCount: session.episodes.length,
      siteKey: session.site?.key,
    );

/// Cross-site search entry: the play that failed to start, or the live session.
class _SourceSearchTarget {
  const _SourceSearchTarget(this.session,
      {this.resumePosition, this.isLive = false});

  final PlaybackSession session;

  /// Breakpoint the interrupted start-up asked for; null starts from the top.
  final Duration? resumePosition;

  /// The playing session is live: channel/line switching owns that screen.
  final bool isLive;
}

_SourceSearchTarget? _sourceSearchContext(Ref ref) {
  final pending = ref.read(pendingPlayProvider);
  if (ref.read(playbackIntentProvider)?.isFailed == true && pending != null) {
    final selection = pending.selection;
    // A stale selection cannot be used as same-episode evidence.
    if (selection.episodes.isEmpty ||
        selection.index < 0 ||
        selection.index >= selection.episodes.length) {
      return null;
    }
    return _SourceSearchTarget(
      PlaybackSession(
          item: pending.item,
          sourceName: selection.sourceName,
          episodes: selection.episodes,
          index: selection.index,
          site: pending.site ?? ref.read(configRepositoryProvider).selectedSite,
          sources: selection.sources,
          sourceIndex: selection.sourceIndex),
      resumePosition: _pendingResumePosition(ref, pending.item, selection),
    );
  }
  final active = ref.read(activePlaybackSessionProvider);
  if (active == null) return null;
  final runtime = ref.read(liveRuntimeProvider);
  return _SourceSearchTarget(active,
      isLive: _isLivePage(ref.read(activePlaySpecProvider), runtime));
}

/// Breakpoint the failed start-up was going to use: same evidence order as
/// [_prepareEpisodePlayback] (explicit history record first, then the latest).
Duration? _pendingResumePosition(
    Ref ref, VodItem item, EpisodeSelection selection) {
  final episode = selection.episodes[selection.index];
  final repo = ref.read(configRepositoryProvider);
  final record = selection.resumeRecord ??
      repo
          .findLatestResumeCandidate(
            vodId: item.id,
            siteKey: item.siteKey,
            vodName: item.name,
            episodeName: episode.name,
            singleEpisode: selection.episodes.length == 1 ||
                selection.episodes.every((e) => isMovieEpisodeName(e.name)),
          )
          ?.record;
  return record?.resumePosition;
}

Future<void> _switchPlaybackSource(
    Ref ref, PlaybackSourceChooser choose) async {
  if (_sourceChangeBlocked(ref)) {
    ref.read(lineSwitchNoticeProvider.notifier).state = '正在切换，请稍候…';
    return;
  }
  final target = _sourceSearchContext(ref);
  if (target == null) {
    ref.read(lineSwitchNoticeProvider.notifier).state =
        '当前没有可换源的播放信息，请返回后重试';
    return;
  }
  // Live screens switch channel or line; a cross-site VOD search does not apply.
  if (target.isLive) return;
  final session = target.session;
  if (session.site == null ||
      session.index < 0 || session.index >= session.episodes.length) {
    ref.read(lineSwitchNoticeProvider.notifier).state =
        '当前没有可换源的播放信息，请返回后重试';
    return;
  }
  final owner = _SourceChangeOwner(ref, PlaybackSourceChangeKind.source);
  _SourcePlaybackSnapshot? snapshot;
  var switched = false;
  String? failure;
  try {
    owner.status('正在其他站点查找同片同集…');
    final result = await CrossSiteSearchService(
            searchEngine: ref.read(searchEngineProvider),
            siteApi: ref.read(siteApiProvider))
        .search(
            target: _crossSiteTargetFor(session),
            sites: owner.config.sites,
            cancelToken: owner.cancelToken);
    if (!owner.isCurrent) return;
    final candidates = result.candidates;
    if (candidates.isEmpty) {
      ref.read(lineSwitchNoticeProvider.notifier).state =
          result.status == CrossSiteSearchStatus.timedOut
              ? '查找超时，当前播放已保留，请稍后重试'
              : result.status == CrossSiteSearchStatus.failed
                  ? '站点查找失败，当前播放已保留'
                  : '没有找到可信的同片同集，当前播放已保留';
      return;
    }
    final remaining = [...candidates];
    while (remaining.isNotEmpty && owner.isCurrent) {
      final CrossSiteCandidate? candidate;
      if (remaining.length == 1 &&
          remaining.single.confidence == CrossSiteConfidence.high) {
        candidate = remaining.single;
      } else {
        owner.status('请选择播放来源');
        candidate = await owner.wait(choose(List.unmodifiable(remaining)));
      }
      if (!owner.isCurrent || candidate == null || !remaining.remove(candidate)) return;
      owner.status('正在解析${candidate.site.name}…');
      final MediaPlaySpec resolved;
      try {
        resolved = await _resolveCrossSitePlayback(ref, owner.config,
            candidate, owner.cancelToken);
      } catch (error) {
        if (_isSourceCancellation(error) || !owner.isCurrent) rethrow;
        failure = '候选均无法播放，当前会话已保留';
        continue;
      }
      if (!owner.isCurrent) return;
      if (snapshot == null) {
        final tracker = ref.read(playbackHistoryTrackerProvider);
        await tracker.flush();
        if (!owner.isCurrent) return;
        snapshot = _SourcePlaybackSnapshot(ref);
        tracker.track(null, flushPrevious: false);
      }
      switched = await _openCrossSitePlayback(ref, owner, session, candidate, resolved,
          pendingPosition: target.resumePosition, manualSnapshot: snapshot);
      if (switched) return;
      failure = '候选均无法播放，当前会话已保留';
    }
  } catch (error) {
    failure = _isSourceCancellation(error) ? '已取消换源' : '换源失败，当前会话已保留';
  } finally {
    try {
      if (!switched && owner.ownsPlayback && snapshot != null) {
        await snapshot.restore(ref, owner);
      }
      if (owner.ownsPlayback && !switched &&
          ref.read(_sourceRecoverySnapshotProvider) == null) {
        final notice = owner.cancelToken.isCancelled ? '已取消换源' : failure;
        if (notice != null) ref.read(lineSwitchNoticeProvider.notifier).state = notice;
      }
    } finally {
      owner.dispose();
    }
  }
}

Future<MediaPlaySpec> _resolveCrossSitePlayback(Ref ref, VodConfig config,
    CrossSiteCandidate candidate, SearchCancelToken token) =>
    PlaybackResolutionBudget(PlaybackResolutionBudget.singleLine, owner: token)
        .resolve((request) => ref.read(siteApiProvider).resolvePlayback(candidate.site,
            id: candidate.episodeMatch.episode.url, flag: candidate.source.name,
            preferredQualityName: ref
                .read(playbackQualityPreferencesProvider)[candidate.site.key],
            parseEngine: ref.read(parseEngineProvider), parses: config.parsesFor(candidate.site),
            request: request));

Future<bool> _openCrossSitePlayback(Ref ref, _SourceChangeOwner owner,
    PlaybackSession session, CrossSiteCandidate candidate, MediaPlaySpec resolved,
    {Duration? autoPosition,
    Duration? pendingPosition,
    _SourcePlaybackSnapshot? manualSnapshot,
    bool Function()? canContinue,
    bool Function()? ownsOriginal}) async {
  bool isCurrent() => owner.isCurrent && (canContinue?.call() ?? true);
  if (!isCurrent()) return false;
  final snapshot = manualSnapshot ?? _SourcePlaybackSnapshot(ref, resumePosition: autoPosition);
  // An initial preparation error may still have unrelated media behind it.
  final continuing = identical(session, ref.read(activePlaybackSessionProvider));
  // A failed start-up left no playhead of its own: keep the breakpoint it was
  // asked to resume from instead of restarting the new site from zero.
  final position = autoPosition ??
      (continuing ? snapshot.position : (pendingPosition ?? Duration.zero));
  // Cross-site matching only picks a stream; it does not verify a TMDB ID.
  final intro = resolved.isLive ? null : _cachedTvBoxIntro(
      ref.read(tmdbRepositoryProvider),
      ref.read(settingsRepositoryProvider).appearancePreferences.tmdb,
      candidate.item, candidate.site, sources: [candidate.source]);
  final target = resolved.copyWith(
      introMedia: intro?.forEpisode(candidate.item.name, candidate.source.name,
          candidate.source.episodes, candidate.episodeMatch.episode),
      title: '${candidate.item.name} - ${candidate.episodeName} (${candidate.source.name})',
      startPosition: position);
  final tracker = ref.read(playbackHistoryTrackerProvider);
  if (manualSnapshot == null) {
    tracker.track(null, flushPrevious: false);
  }
  owner.status('正在启动${candidate.site.name}…');
  final engine = ref.read(playerEngineProvider);
  try {
    await PlaybackSourceLoader(
      engine: engine,
      open: (spec) => snapshot.open(engine, spec,
          ownsPlayback: () => owner.ownsPlayback && (ownsOriginal?.call() ?? true)),
    ).load(target, isCurrent: isCurrent);
    if (!isCurrent()) throw const PlaybackSourceCancelled();
    if (!identical(engine.currentSpec, target) ||
        engine.status == PlaybackStatus.error) {
      throw const PlaybackSourceFailure('新线路在确认播放前失败');
    }
  } catch (error) {
    if (manualSnapshot == null &&
        owner.ownsPlayback && (ownsOriginal?.call() ?? true)) {
      await snapshot.restore(ref, owner, stillOwnsSession: ownsOriginal);
      if (autoPosition != null && owner.ownsPlayback &&
          identical(session, ref.read(activePlaybackSessionProvider)) &&
          ref.read(_sourceRecoverySnapshotProvider) == null) {
        ref.read(lineSwitchNoticeProvider.notifier).state = _autoCrossSiteFailureNotice;
      }
    }
    return false;
  }

  final item = candidate.item;
  final configIdentity = ref.read(configRepositoryProvider).currentConfigIdentity;
  final recordId = HistoryRecord.scopedId(
    configIdentity, candidate.site.key, item.id, candidate.episodeName,
  );
  final record = HistoryRecord(
      id: recordId,
      configIdentity: configIdentity,
      vodId: item.id,
      vodName: item.name,
      vodPic: item.pic,
      episodeName: candidate.episodeName,
      sourceName: candidate.source.name,
      playUrl: target.url,
      episodeUrl: candidate.episodeMatch.episode.url,
      siteKey: candidate.site.key,
      siteName: candidate.site.name,
      timestamp: DateTime.now().millisecondsSinceEpoch,
      positionMs: position.inMilliseconds,
      durationMs: engine.duration.inMilliseconds);
  // addHistory updates memory synchronously; disk failure cannot undo playback.
  unawaited(ref.read(configRepositoryProvider).addHistory(record)
      .catchError((Object _) {}));
  ref.read(activePlaySpecProvider.notifier).state = target;
  ref.read(activePlaybackSessionProvider.notifier).state = PlaybackSession(
      item: item,
      tvBoxIntro: intro,
      sourceName: candidate.source.name,
      episodes: candidate.source.episodes,
      index: candidate.episodeMatch.episodeIndex,
      episodeNumber: session.episodeNumber,
      site: candidate.site,
      sources: candidate.detail.sources,
      sourceIndex: candidate.sourceIndex,
      triedLines: {lineSwitchKey(candidate.sourceIndex, candidate.source.name)});
  ref.read(_crossSiteVisitProvider.notifier).state =
      (previousSiteKey: session.site?.key, attempted: autoPosition != null);
  ref.read(episodeBrowseSourceIndexProvider.notifier).state = null;
  final snapshotOwner = tracker.track(recordId,
      flushPrevious: false, waitForSnapshotCommit: true,
      baseline: position,
      floor: position > Duration.zero ? position : null);
  tracker.bindSnapshot(snapshotOwner, target, target);
  _playPreparationEpoch++;
  ref.read(pendingPlayProvider.notifier).state = null;
  ref.read(playbackIntentProvider.notifier).state = null;
  ref.read(lineSwitchNoticeProvider.notifier).state =
      '已换到「${candidate.site.name}」 · ${candidate.episodeName}';
  return true;
}
