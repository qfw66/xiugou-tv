part of 'app.dart';

final embyRepositoryProvider = ChangeNotifierProvider<EmbyRepository>((ref) {
  return EmbyRepository();
});

final _embyConnectedProvider = Provider<bool>(
  (ref) => ref.watch(
    embyRepositoryProvider.select((repo) => repo.current?.loggedIn == true),
  ),
);

final _embyActivityRequest = FutureProvider<EmbyActivitySnapshot>((ref) {
  ref.watch(
    embyRepositoryProvider.select((repo) => (repo.current, repo.revision)),
  );
  final repo = ref.read(embyRepositoryProvider);
  if (repo.current?.loggedIn != true) return EmbyActivitySnapshot.empty;
  var disposed = false;
  Timer? timer;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  return loadEmbyActivity(repo).whenComplete(() {
    if (!disposed) {
      timer = Timer(const Duration(seconds: 45), ref.invalidateSelf);
    }
  });
});

final _embyActivityProvider = Provider<EmbyActivitySnapshot>((ref) {
  ref.watch(_embyActivityRequest);
  ref.watch(
    embyRepositoryProvider.select(
      (repo) => (repo.current, repo.library.version),
    ),
  );
  return cachedEmbyActivity(ref.read(embyRepositoryProvider));
});

final embyPlaybackProvider = Provider<EmbyPlayback>((ref) {
  final settings = ref.read(settingsRepositoryProvider);
  final playback = EmbyPlayback(
    ref.read(embyRepositoryProvider),
    () => settings.historyPreferences.incognito,
    notice: (text) => showAppMessage(text, type: AppMessageType.warning),
  );
  ref.listen(playbackIntentProvider, (previous, next) {
    if (previous != null && previous != next) playback.cancelPreparation();
  });
  ref.onDispose(playback.cancelPreparation);
  return playback;
});
final _embyOpenProvider = StateProvider<int>((ref) => 0);
final _tvBoxCatalogOpenProvider = StateProvider<int>((ref) => 0);
final _embyCatalogActiveProvider = StateProvider<bool>((ref) => false);
final _embyRetryProvider = StateProvider<Future<void> Function()?>((ref) => null);
final _embySelectedVersionsProvider = StateProvider<Map<String, String>>(
  (ref) => const {},
);

void _rememberEmbyVersion(
  T Function<T>(ProviderListenable<T>) read,
  String itemId,
  String sourceId,
) {
  if (itemId.isEmpty || sourceId.isEmpty) return;
  final next = Map<String, String>.of(read(_embySelectedVersionsProvider));
  next.remove(itemId);
  next[itemId] = sourceId;
  while (next.length > 64) {
    next.remove(next.keys.first);
  }
  read(_embySelectedVersionsProvider.notifier).state = next;
}

EmbySourceNav _buildEmbySourceNav(WidgetRef ref) {
  final repo = ref.watch(embyRepositoryProvider);
  final active = ref.watch(_embyCatalogActiveProvider);
  final hasTvBoxSites = ref.watch(vodConfigProvider).sites.isNotEmpty;
  final current = repo.current;
  final loggedIn = repo.accounts.where((e) => e.loggedIn).toList();
  return EmbySourceNav(
    active: active && current?.loggedIn == true,
    label: current?.loggedIn == true ? current!.name : '未连接',
    options: [
      for (final entry in loggedIn)
        EmbySourceOption(
          key: entry.key,
          label: entry.name,
          subtitle: entry.username,
          selected: entry.key == current?.key,
        ),
    ],
    onSelectAccount: (key) {
      if (repo.current?.key != key) {
        repo.select(key);
      }
      ref.read(_embyOpenProvider.notifier).state++;
    },
    onOpenCatalog: loggedIn.isEmpty
        ? null
        : () => ref.read(_embyOpenProvider.notifier).state++,
    onReturnToTvBox: hasTvBoxSites
        ? () => ref.read(_tvBoxCatalogOpenProvider.notifier).state++
        : null,
    onManage: () => openSettingsPage(ref, section: SettingsSection.emby),
  );
}

class _EmbyEntry extends ConsumerWidget {
  const _EmbyEntry({required this.compact, required this.onOpen});
  final bool compact;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(embyRepositoryProvider).current;
    if (compact) {
      return IconButton(
        tooltip: 'Emby 媒体库',
        onPressed: onOpen,
        icon: const Icon(Icons.video_library_outlined),
      );
    }
    final p = context.palette;
    final glass = context.isGlass;
    final connected = account?.loggedIn == true;
    final label = connected
        ? 'Emby · ${account!.name} · ${account.username}'
        : '连接 Emby 服务器';
    final actionLabel = connected ? '打开媒体库' : '管理账号';
    final radius = BorderRadius.circular(glass ? 14 : AppRadii.md);
    return DecoratedBox(
      decoration: glass
          ? GlassTokens.decoration(context, radius: 14)
          : BoxDecoration(
              color: p.s1,
              borderRadius: radius,
              border: Border.all(color: p.line),
            ),
      child: Material(
        key: const ValueKey('my-emby-library'),
        type: MaterialType.transparency,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          hoverColor: p.hover,
          focusColor: p.wash,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: connected ? const Color(0xFF22C55E) : p.t3,
                  ),
                ),
                const SizedBox(width: 9),
                Icon(
                  Icons.video_library_outlined,
                  size: 16,
                  color: connected ? p.ink : p.t2,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppType.label,
                      fontWeight: FontWeight.w500,
                      color: p.t1,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  actionLabel,
                  style: TextStyle(fontSize: AppType.caption, color: p.t2),
                ),
                const SizedBox(width: 2),
                Icon(Icons.chevron_right_rounded, size: 17, color: p.t3),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String? _embySnapshotKey(EmbyPlayback playback, String id) {
  final owner = playback.snapshotOwner(id);
  return owner == null ? null : WatchSnapshotStore.embyKeyFor(owner.account, owner.item);
}

class EmbyObserver {
  EmbyPlaybackReporter? reporter;
  Future<void> Function()? captureExit;

  // A window close shuts down the relay before the generic history flush.
  // Read the frame while the decoder and the Emby session are still bound.
  Future<void> stop({bool capture = true}) async {
    final previous = reporter;
    final snapshot = captureExit;
    reporter = null;
    captureExit = null;
    if (capture && snapshot != null) await snapshot();
    await previous?.stop();
  }
}

final embyObserverProvider = Provider<EmbyObserver>((ref) {
  final observer = EmbyObserver();
  ref.listen(activePlaySpecProvider, (before, after) {
    if (before?.embyId != null && before?.embyId != after?.embyId) {
      unawaited(observer.stop(capture: false));
    }
  });
  ref.onDispose(() => unawaited(observer.stop(capture: false)));
  return observer;
});
void _observeEmby(WidgetRef ref, MediaPlaySpec spec, MediaPlaySpec shown) =>
    _observeEmbyRead(ref.read, spec, shown);

void _observeEmbyRead(
  T Function<T>(ProviderListenable<T>) read,
  MediaPlaySpec spec,
  MediaPlaySpec shown,
) {
  final id = spec.embyId;
  if (id == null) return;
  final observer = read(embyObserverProvider);
  unawaited(observer.stop(capture: false));
  final engine = read(playerEngineProvider);
  final child = read(detachedPlaybackClientProvider);
  final transport = child == null ? read(embyPlaybackProvider) : null;
  final tracker = read(playbackHistoryTrackerProvider);
  // The child knows only the opaque session ID. The parent resolves the
  // account and episode again when it receives the thumbnail.
  tracker.bindEmbySnapshot(spec, shown, (session) =>
      child != null ? session : _embySnapshotKey(transport!, session));
  observer.captureExit = () => tracker.captureExitSnapshot(shown);
  observer.reporter = EmbyPlaybackReporter(engine, (data) async {
    final result = child != null
        ? await child.request('emby.event', {'id': id, 'data': data})
        : await transport!.event(id, data);
    if (result is String && data['failed'] == true) {
      engine.recordEmbyFailure(id, result);
    }
  }, seeks: engine.userSeeks);
}

Future<void> _playEmby(
  WidgetRef ref,
  EmbyVideo item,
  EmbySource? source,
  bool fromStart,
  List<EmbyVideo> queue,
) async {
  final epoch = ++_playPreparationEpoch;
  final session = ++_playbackSessionEpoch;
  final repo = ref.read(embyRepositoryProvider);
  final account = repo.current;
  final playback = ref.read(embyPlaybackProvider);
  bool stale() =>
      !ref.context.mounted ||
      epoch != _playPreparationEpoch ||
      session != _playbackSessionEpoch;
  ref.read(playbackSourceChangeProvider)?.cancelToken.cancel();
  ref.read(_embyRetryProvider.notifier).state = null;
  ref.read(pendingPlayProvider.notifier).state = null;
  ref.read(activePlaybackSessionProvider.notifier).state = null;
  final intent = PlaybackIntent(
    title: item.displayTitle,
    subtitle: 'Emby · ${source?.label ?? '正在连接服务器'}',
  );
  ref.read(playbackIntentProvider.notifier).state = intent;
  MediaPlaySpec? spec;
  try {
    final effectiveQueue = queue.any((v) => v.id == item.id)
        ? queue
        : <EmbyVideo>[item];
    final index = effectiveQueue.indexWhere((v) => v.id == item.id);
    final navigation = index < 0 || account == null
        ? null
        : PlaybackSession(
            item: VodItem(
              id: 'emby:${account.key}:${item.rootId}',
              name: item.rootName,
              pic: '',
              year: item.year,
              siteKey: 'emby:${account.key}',
              sourceType: VodSourceType.emby,
            ),
            sourceName: 'Emby',
            episodes: [
              for (final v in effectiveQueue)
                VodEpisode(
                  name: effectiveQueue.length == 1 &&
                          v.episodeLabel.isEmpty &&
                          v.title == item.rootName
                      ? '正片'
                      : [
                          v.episodeLabel,
                          v.title,
                        ].where((s) => s.isNotEmpty).join(' · '),
                  url: 'emby:${Uri.encodeComponent(v.id)}',
                ),
            ],
            index: index,
            site: null,
          );
    spec = await playback.prepare(
      item,
      source,
      fromStart,
      episodeIds: List.unmodifiable(queue.map((v) => v.id)),
    );
    if (stale() || repo.current != account) {
      unawaited(playback.end(spec.embyId!));
      if (!stale()) cancelPlayPreparation(ref);
      return;
    }
    await _launchPlayback(
      ref,
      spec,
      isStale: stale,
      detachedSession: navigation,
    );
    if (stale()) {
      unawaited(playback.end(spec.embyId!));
      return;
    }
    if (ref.read(activePlaySpecProvider)?.embyId == spec.embyId) {
      ref.read(activePlaybackSessionProvider.notifier).state = navigation;
      ref.read(episodeBrowseSourceIndexProvider.notifier).state = null;
    }
    ref.read(playbackIntentProvider.notifier).state = null;
  } catch (error) {
    if (spec != null) unawaited(playback.end(spec.embyId!));
    if (stale()) return;
    ref.read(_embyRetryProvider.notifier).state = () async {
      if (repo.current != account) {
        cancelPlayPreparation(ref);
        return;
      }
      await _playEmby(ref, item, source, fromStart, queue);
    };
    ref.read(playbackIntentProvider.notifier).state = intent.copyWith(
      status: PlaybackPrepareStatus.failed,
      error: embyMessage(error),
    );
  }
}

Future<String?> _switchEmbyEpisode(
  WidgetRef ref,
  PlaybackSession session,
  String id,
  int index,
  PlaybackInteractionOrigin origin,
) async {
  final child = ref.read(detachedPlaybackClientProvider);
  final transport = child == null ? ref.read(embyPlaybackProvider) : null;
  final epoch = ++_playbackSessionEpoch;
  final busy = session.copyWith(switching: true);
  ref.read(activePlaybackSessionProvider.notifier).state = busy;
  bool stale() =>
      !ref.context.mounted ||
      epoch != _playbackSessionEpoch ||
      !identical(ref.read(activePlaybackSessionProvider), busy);
  MediaPlaySpec? next;
  var committed = false;
  try {
    next = child == null
        ? await transport!.episode(id, index)
        : decodePlaybackSpec(
            await child.request('emby.episode', {'id': id, 'index': index}),
          );
    if (stale() || ref.read(activePlaySpecProvider)?.embyId != id) return null;
    await _launchPlayback(
      ref,
      next,
      isStale: stale,
      preserveRate: true,
      interactionOrigin: origin,
      keepSettingsOpen: origin == PlaybackInteractionOrigin.background,
    );
    if (stale()) return null;
    if (child != null) {
      final accepted = await child.request('emby.commitEpisode', {
        'id': id,
        'next': next.embyId,
      });
      if (stale()) return null;
      if (accepted != true) throw const EmbyException('独立窗口的播放会话已更新。');
    }
    committed = true;
    ref.read(activePlaybackSessionProvider.notifier).state = session.copyWith(
      index: index,
    );
    ref.read(episodeBrowseSourceIndexProvider.notifier).state = null;
    return null;
  } catch (error) {
    return stale() ? null : 'Emby 切集失败：${embyMessage(error)}';
  } finally {
    if (!committed) {
      if (!stale()) {
        ref.read(activePlaybackSessionProvider.notifier).state = session;
      }
      if (next?.embyId case final failed?) {
        if (child == null) {
          unawaited(transport!.end(failed));
        } else {
          child.request('emby.cancelEpisode', {'next': failed}).ignore();
        }
      }
    }
  }
}

Future<({String? error, bool refreshed})> _refreshEmby(
  WidgetRef ref,
  String id,
  Duration position,
  bool Function() stale,
) async {
  final child = ref.read(detachedPlaybackClientProvider);
  final transport = child == null ? ref.read(embyPlaybackProvider) : null;
  MediaPlaySpec? next;
  try {
    next = child == null
        ? await transport!.reopen(id, position)
        : decodePlaybackSpec(
            await child.request('emby.reopen', {
              'id': id,
              'at': position.inMilliseconds,
            }),
          );
    if (!stale()) {
      await _launchPlayback(ref, next, isStale: stale, preserveRate: true);
      if (!stale()) return (error: null, refreshed: true);
    }
  } catch (_) {
    // Keep the existing error overlay and allow a retry from the detail page.
  }
  if (next?.embyId case final failed?) {
    if (child == null) {
      await transport!.end(failed);
    } else {
      child.request('emby.event', {
        'id': failed,
        'data': {'event': 'stop', 'failed': true},
      }).ignore();
    }
  }
  return (error: stale() ? null : 'Emby 刷新失败，请返回详情重新播放。', refreshed: false);
}

Future<void> _switchEmbyVersion(
  Ref ref,
  MediaPlaySpec previous,
  int index,
) async {
  final id = previous.embyId;
  if (_sourceChangeBlocked(ref) ||
      id == null ||
      previous.isLive ||
      index < 0 ||
      index >= previous.qualities.length ||
      index == previous.qualityIndex) {
    return;
  }
  final child = ref.read(detachedPlaybackClientProvider);
  final transport = child == null ? ref.read(embyPlaybackProvider) : null;
  final owner = _SourceChangeOwner(ref, PlaybackSourceChangeKind.quality);
  final name = previous.qualities[index].name;
  _SourcePlaybackSnapshot? snapshot;
  MediaPlaySpec? next;
  var opened = false;
  var committed = false;
  try {
    owner.status('正在切换到$name…');
    final position = ref.read(playerEngineProvider).position;
    next = child == null
        ? await owner.wait(transport!.switchVersion(id, index, position))
        : decodePlaybackSpec(
            await owner.wait(
              child.request('emby.switchVersion', {
                'id': id,
                'index': index,
                'at': position.inMilliseconds,
              }),
            ),
          );
    if (!owner.isCurrent || ref.read(activePlaySpecProvider)?.embyId != id) {
      return;
    }
    snapshot = _SourcePlaybackSnapshot(ref, resumePosition: position);
    final target = next!.copyWith(startPosition: snapshot.position);
    next = target;
    final engine = ref.read(playerEngineProvider);
    final loader = PlaybackSourceLoader(
      engine: engine,
      open: (s) =>
          snapshot!.open(engine, s, ownsPlayback: () => owner.ownsPlayback),
    );
    opened = true;
    await loader.load(target, isCurrent: () => owner.isCurrent);
    if (!owner.isCurrent) throw const PlaybackSourceCancelled();
    if (child != null) {
      final accepted = await child.request('emby.commitVersion', {
        'id': id,
        'next': target.embyId,
      });
      if (!owner.isCurrent) throw const PlaybackSourceCancelled();
      if (accepted != true) throw const EmbyException('独立窗口的播放会话已更新。');
    }
    committed = true;
    ref.read(activePlaySpecProvider.notifier).state = target;
    _observeEmbyRead(ref.read, target, target);
    if (child == null) {
      final versionOwner = transport!.versionOwner(target.embyId!);
      if (versionOwner != null) {
        _rememberEmbyVersion(ref.read, versionOwner.item, versionOwner.source);
      }
      unawaited(transport.end(id));
    }
    ref.read(lineSwitchNoticeProvider.notifier).state = '已切换到$name';
  } catch (error) {
    if (owner.ownsPlayback) {
      ref.read(lineSwitchNoticeProvider.notifier).state =
          _isSourceCancellation(error) ? '已取消切换' : '版本切换失败';
      if (opened && snapshot != null) await snapshot.restore(ref, owner);
    }
  } finally {
    if (!committed) {
      if (next?.embyId case final failed?) {
        if (child == null) {
          unawaited(transport!.end(failed));
        } else {
          child.request('emby.cancelVersion', {'next': failed}).ignore();
        }
      }
    }
    owner.dispose(rearm: false);
  }
}
