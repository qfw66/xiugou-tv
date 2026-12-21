part of 'app.dart';

final detachedPlaybackExecutableProvider = Provider<String>((ref) => Platform.resolvedExecutable);

/// Enabled only by Debug integration tests; ordinary launches discard output.
final detachedPlaybackDebugOutputProvider = Provider<void Function(String)?>((ref) => null);

final detachedPlaybackClientProvider = Provider<DetachedPlaybackClient?>((ref) => null);
final detachedPlaybackSummaryProvider = ChangeNotifierProvider<DetachedPlaybackSummaries>(
  (ref) => DetachedPlaybackSummaries(),
);
final detachedPlaybackCoordinatorProvider = Provider<DetachedPlaybackCoordinator>((ref) {
  final coordinator = DetachedPlaybackCoordinator(ref);
  ref.onDispose(coordinator.dispose);
  return coordinator;
});

class DetachedPlaybackSummary extends ChangeNotifier {
  String? configIdentity, siteKey, vodId, session;
  PlaybackStatus status = PlaybackStatus.idle;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  int videoWidth = 0, videoHeight = 0;
  bool firstFrameRendered = false;
  bool get active => session != null;
  bool matches(String? config, String? site, String vod) => active &&
      configIdentity == config && siteKey == site && vodId == vod;

  void update({required String? config, required String? site, required String? vod,
      required String? owner, PlaybackStatus state = PlaybackStatus.buffering,
      int positionMs = 0, int durationMs = 0, int width = 0, int height = 0,
      bool firstFrame = false}) {
    configIdentity = config;
    siteKey = site;
    vodId = vod;
    session = owner;
    status = state;
    position = Duration(milliseconds: positionMs);
    duration = Duration(milliseconds: durationMs);
    videoWidth = width;
    videoHeight = height;
    firstFrameRendered = firstFrame;
    notifyListeners();
  }

  void clear() => update(config: null, site: null, vod: null, owner: null,
      state: PlaybackStatus.idle);
}

class DetachedPlaybackSummaries extends ChangeNotifier {
  final _items = <DetachedPlaybackSummary>[];
  bool get active => _items.any((item) => item.active);
  DetachedPlaybackSummary? matching(String? config, String? site, String vod) =>
      _items.where((item) => item.matches(config, site, vod)).firstOrNull;

  void add(DetachedPlaybackSummary item) {
    _items.add(item);
    item.addListener(notifyListeners);
    notifyListeners();
  }

  void remove(DetachedPlaybackSummary item) {
    item.removeListener(notifyListeners);
    _items.remove(item);
    notifyListeners();
  }

  @override
  void dispose() {
    for (final item in _items) { item.removeListener(notifyListeners); }
    super.dispose();
  }
}

/// Route main-window actions while keeping each child's transport and owners private.
class DetachedPlaybackCoordinator {
  DetachedPlaybackCoordinator(this.ref) : summaries = ref.read(detachedPlaybackSummaryProvider);
  final Ref ref;
  final DetachedPlaybackSummaries summaries;
  final _windows = <_PlaybackWindow>[];
  Future<void> _launchTail = Future.value();
  int _epoch = 0;
  bool _disposed = false, _resetDeferred = false;
  _PlaybackWindow? get _current => _windows.reversed.where((w) => w.active).firstOrNull;
  DetachedPlaybackSummary? get currentSummary => _current?.summary;
  int? get processId => _current?.processId;
  bool get active => _current != null;

  bool deferSourceReset() {
    if (_windows.isEmpty) return false;
    return _resetDeferred = true;
  }

  _PlaybackWindow? _matching(String? config, String? site, String vod) => _windows.reversed
      .where((w) => w.active && w.summary.matches(config, site, vod)).firstOrNull;

  Future<bool> focusMatching(String? config, String? site, String vod) async {
    final window = _matching(config, site, vod);
    if (window == null) return false;
    await window.focus();
    if (!window.active || !_windows.remove(window)) return false;
    _windows.add(window);
    return true;
  }

  Future<void> open(MediaPlaySpec spec, {required PlaybackSession? playbackSession,
      required String? historyRecordId, LivePlaybackRuntime? liveRuntime,
      bool Function()? isStale}) {
    final repo = ref.read(configRepositoryProvider);
    final config = repo.currentVodConfig;
    final identity = repo.currentConfigIdentity;
    final record = repo.findHistoryById(historyRecordId ?? '');
    final site = playbackSession?.site?.key ?? record?.siteKey;
    final vod = playbackSession?.item.id ?? record?.vodId;
    final multiple = ref.read(settingsRepositoryProvider).playerSettings.multiplePlaybackWindows;
    final epoch = _epoch;
    bool stale() => _disposed || epoch != _epoch || (isStale?.call() ?? false);
    final result = _launchTail.then((_) async {
      if (stale()) throw StateError('播放请求已取消');
      if (multiple && spec.embyId == null && vod != null && await focusMatching(identity, site, vod)) return;
      final window = (multiple ? null : _current) ?? _PlaybackWindow(ref, _remove);
      if (!_windows.contains(window)) {
        _windows.add(window);
        summaries.add(window.summary);
      }
      try {
        await window.open(spec, config: config, identity: identity, playbackSession: playbackSession,
          historyRecordId: historyRecordId, liveRuntime: liveRuntime, isStale: stale);
      } catch (_) {
        await window.shutdown();
        rethrow;
      }
    });
    _launchTail = result.catchError((Object _) {});
    return result;
  }

  void _remove(_PlaybackWindow window) {
    if (!_windows.remove(window)) return;
    if (!_disposed) summaries.remove(window.summary);
    if (!_disposed && _resetDeferred && _windows.isEmpty) {
      _resetDeferred = false;
      _launchTail = _launchTail.then((_) async {
        if (_disposed || deferSourceReset()) return;
        final api = ref.read(siteApiProvider);
        await api.resetCompanionSpiders();
        if (_disposed) return;
        ref.read(liveRepositoryProvider).notifyScriptReset();
        await api.prewarmCompanionJars(ref.read(configRepositoryProvider).currentVodConfig.sites);
      }).catchError((Object _) {});
    }
  }

  Future<void> control(DesktopControlAction action) async => _current?.control(action);
  Future<void> synchronizeSearch() => Future.wait([for (final w in _windows) w.synchronizeSearch()]);
  Future<void> synchronizePreferences() => Future.wait([for (final w in _windows) w.synchronizePreferences()]);

  Future<void> shutdown() async {
    ++_epoch;
    await _launchTail;
    await Future.wait([for (final w in _windows.toList()) w.shutdown()]);
  }

  void dispose() {
    _disposed = true;
    unawaited(shutdown());
  }
}

class _PlaybackWindow {
  _PlaybackWindow(this.ref, this.onClosed);
  final Ref ref;
  final void Function(_PlaybackWindow) onClosed;
  final summary = DetachedPlaybackSummary();
  Directory? _cache;
  HttpServer? _server;
  Process? _process;
  PlaybackRpcPeer? _peer;
  Future<void>? _closeTask;
  Future<void> _preferenceTail = Future.value();
  final _random = Random.secure();
  String _token = '', _session = '';
  String? _embyId;
  String? _pendingEmbyId;
  int _generation = 0;
  VodConfig? _contextConfig;
  String? _configIdentity;
  CompanionLease? _lease;
  bool _shuttingDown = false, _expectedClose = false, _disposed = false;
  final _statusOwner = PlaybackMessageOwner();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  SearchHistoryRepository? _searchHistory;
  final _historyOwners = <String, HistoryRecord>{};
  final _resolutionRequests = <int, SearchCancelToken>{};
  ValueListenable<int?>? _companionPort;
  bool get active => _session.isNotEmpty && _peer?.connected == true;
  int? get processId => _process?.pid;

  void _observeChanges() {
    if (_subscriptions.isNotEmpty) return;
    final settings = ref.read(settingsRepositoryProvider);
    for (final stream in <Stream<dynamic>>[
      settings.playerSettingsStream, settings.appearancePreferencesStream,
      settings.activeThemePreferencesStream,
      settings.historyPreferencesStream, settings.networkPreferencesStream,
      settings.playSkipPreferencesStream, settings.searchPreferencesStream,
      settings.desktopControlsPreferencesStream,
    ]) {
      _subscriptions.add(stream.skip(1).listen((_) {
        if (_disposed) return;
        _preferenceTail = _preferenceTail.catchError((Object _) {}).then((_) async {
          await synchronizePreferences();
          await synchronizeSearch();
        }).catchError((Object _) {});
      }));
    }
    _searchHistory = ref.read(searchHistoryRepositoryProvider);
    _searchHistory?.addListener(_onSearchHistoryChanged);
    _companionPort = ref.read(siteApiProvider).companionManager.readyPort;
    _companionPort!.addListener(_onCompanionChanged);
  }

  void _onCompanionChanged() {
    if (!_disposed) unawaited(synchronizePreferences().catchError((Object _) {}));
  }

  void _onSearchHistoryChanged() {
    if (!_disposed) unawaited(synchronizeSearch().catchError((Object _) {}));
  }

  Map<String, dynamic> _preferences() {
    final settings = ref.read(settingsRepositoryProvider);
    return {
      'player': settings.playerSettings.toJson(),
      'appearance': DetachedSettingsStorage.appearanceSnapshot(settings),
      'historyPreferences': settings.historyPreferences.toJson(),
      'network': settings.networkPreferences.toJson(),
      'playSkip': settings.playSkipPreferences.copyWith(
        introDbEnabled: !settings.historyReadFailed && !settings.playSkipReadFailed &&
            settings.playSkipPreferences.introDbEnabled,
      ).toJson(),
      'searchPreferences': settings.searchPreferences.toJson(),
      'desktopControls': settings.desktopControlsPreferences.toJson(),
      'companionPort': ref.read(siteApiProvider).playbackCompanionPort,
    };
  }

  Map<String, dynamic> _snapshot() {
    final repo = ref.read(configRepositoryProvider);
    return {..._preferences(),
      'config': (_contextConfig ?? repo.currentVodConfig).toJson(),
      'configIdentity': _configIdentity,
      'history': [for (final row in repo.historyRecords) row.toJson()],
      'historyText': ref.read(searchHistoryRepositoryProvider)?.entries ?? const <String>[],
      'searchText': ref.read(homeSearchBridgeProvider).searchController?.text ?? '',
    };
  }

  Future<PlaybackRpcPeer> _ensureWindow() async {
    if (_peer?.connected == true) return _peer!;
    if (_disposed) throw StateError('应用正在退出');
    await _server?.close(force: true);
    _shuttingDown = false;
    _expectedClose = false;
    _token = base64Url.encode(List<int>.generate(32, (_) => _random.nextInt(256)));
    final connection = Completer<PlaybackRpcPeer>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen((request) async {
      if (request.uri.path != '/playback' ||
          request.headers.value('x-xiugou-playback') != _token || _peer?.connected == true) {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
        return;
      }
      try {
        final socket = await WebSocketTransformer.upgrade(request);
        final peer = PlaybackRpcPeer(socket, handle: _handle);
        _peer = peer;
        if (!connection.isCompleted) connection.complete(peer);
        unawaited(peer.done.then((_) => _onDisconnected(peer)));
      } catch (_) {
        // A failed upgrade does not consume the single authenticated connection.
      }
    });
    try {
      final executable = ref.read(detachedPlaybackExecutableProvider);
      _cache = await Directory.systemTemp.createTemp('xiugou-playback-');
      final process = await Process.start(executable,
        ['--xiugou-playback', '${server.port}'],
        environment: {'XIUGOU_PLAYBACK_TOKEN': _token, 'XIUGOU_PLAYBACK_CACHE': _cache!.path},
        workingDirectory: File(executable).parent.path);
      _process = process;
      await ProcessJob.adopt(process.pid);
      void Function(String)? debugOutput;
      assert(() { debugOutput = ref.read(detachedPlaybackDebugOutputProvider); return true; }());
      if (debugOutput == null) {
        unawaited(process.stdout.drain<void>());
      } else {
        process.stdout.transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter()).listen(debugOutput);
      }
      unawaited(process.stderr.drain<void>());
      unawaited(process.exitCode.then((_) {
        if (!connection.isCompleted) connection.completeError(StateError('播放窗口启动失败'));
        if (identical(_process, process)) unawaited(shutdown());
      }));
      final peer = await connection.future.timeout(const Duration(seconds: 20));
      await peer.call('ready', {}, const Duration(seconds: 20));
      _observeChanges();
      return peer;
    } catch (_) {
      await shutdown();
      rethrow;
    }
  }

  Future<void> open(MediaPlaySpec spec, {required VodConfig config, required String? identity,
      required PlaybackSession? playbackSession, required String? historyRecordId,
      LivePlaybackRuntime? liveRuntime, required bool Function() isStale}) async {
    bool stale() => _disposed || _shuttingDown || isStale();
    if (stale()) throw StateError('播放请求已取消');
    final repo = ref.read(configRepositoryProvider);
    final peer = await _ensureWindow();
    if (stale()) throw StateError('播放请求已取消');
    if (active) {
      await peer.call('finish');
      _clearSession();
    }
    if (stale()) throw StateError('播放请求已取消');
    _contextConfig = config;
    _configIdentity = identity;
    _session = '$pid-${++_generation}-${_random.nextInt(1 << 32)}';
    _embyId = spec.embyId;
    _lease = ref.read(siteApiProvider).companionManager.acquireLease('detached-playback');
    final record = repo.findHistoryById(historyRecordId ?? '');
    if (record != null) _historyOwners[record.id] = record;
    summary.update(config: identity, site: playbackSession?.site?.key ?? record?.siteKey,
      vod: playbackSession?.item.id ?? record?.vodId, owner: _session);
    await peer.call('open', {
      'session': _session, 'generation': _generation,
      'snapshot': _snapshot(), 'spec': encodePlaybackSpec(spec),
      'playbackSession': _encodeSession(playbackSession),
      'liveRuntime': _encodeLiveRuntime(liveRuntime), 'historyId': historyRecordId,
    });
    if (stale()) throw StateError('播放请求已取消');
  }

  Future<void> control(DesktopControlAction action) async {
    if (active) await _peer!.call('control', {'action': action.name});
  }

  Future<void> focus() async {
    if (_peer?.connected == true) await _peer!.call('focus');
  }

  Future<void> synchronizePreferences() async {
    if (!_disposed && _peer?.connected == true) {
      await _peer!.call('preferences', _preferences());
    }
  }

  Future<void> synchronizeSearch() async {
    if (_disposed || _peer?.connected != true) return;
    await _peer!.call('search.sync', {
      'text': ref.read(homeSearchBridgeProvider).searchController?.text ?? '',
      'history': ref.read(searchHistoryRepositoryProvider)?.entries ?? const <String>[],
      'sitesUnavailableReason': aggregateSearchSitesUnavailableReason(
        ref.read(configRepositoryProvider), ref.read(settingsRepositoryProvider)),
    });
  }

  Site? _site(Map<String, dynamic> args) => (_contextConfig?.sites ?? const <Site>[])
      .where((site) => site.key == args['siteKey']).firstOrNull;

  Future<Object?> _handle(String method, Map<String, dynamic> args) async {
    if (method == 'bootstrap') return _snapshot();
    if (method == 'heartbeat') return true;
    final owner = _session;
    final generation = _generation;
    bool current() => !_disposed && owner.isNotEmpty &&
        owner == _session && generation == _generation &&
        _resolutionRequests[args['requestId']]?.isCancelled != true;
    if (!current() || args['session'] != owner || args['generation'] != generation) {
      throw StateError('播放会话已更新');
    }
    if (method == 'watch.thumbnail') {
      final repo = ref.read(configRepositoryProvider);
      final emby = _embyId;
      final history = _historyOwners[args['historyId']];
      String? keyForOwner() {
        if (!current() || repo.historyIncognito || _embyId != emby) return null;
        if (emby != null) {
          if (args['key'] != emby) return null;
          return _embySnapshotKey(ref.read(embyPlaybackProvider), emby);
        }
        if (history == null || repo.currentConfigIdentity != _configIdentity) return null;
        final latest = repo.findHistoryById(history.id);
        final key = WatchSnapshotStore.keyFor(_configIdentity, history);
        if (key != args['key'] || latest == null ||
            WatchSnapshotStore.keyFor(_configIdentity, latest) != key) return null;
        return key;
      }
      final key = keyForOwner();
      if (key == null) return false;
      return ref.read(watchSnapshotStoreProvider).receiveThumbnail(key,
          args['thumbnail'], isCurrent: () => keyForOwner() == key);
    }
    if (method == 'emby.episode') {
      final id = _embyId;
      if (id == null || args['id'] != id || args['index'] is! int) return null;
      final playback = ref.read(embyPlaybackProvider);
      final next = await playback.episode(id, args['index'] as int);
      if (!current() || _embyId != id) {
        await playback.end(next.embyId!);
        return null;
      }
      if (_pendingEmbyId case final abandoned?) unawaited(playback.end(abandoned));
      _pendingEmbyId = next.embyId;
      return encodePlaybackSpec(next);
    }
    if (method == 'emby.switchVersion') {
      final id = _embyId;
      if (id == null ||
          args['id'] != id ||
          args['index'] is! int ||
          args['at'] is! int) {
        return null;
      }
      final playback = ref.read(embyPlaybackProvider);
      final next = await playback.switchVersion(
        id,
        args['index'] as int,
        Duration(milliseconds: args['at'] as int),
      );
      if (!current() || _embyId != id) {
        await playback.end(next.embyId!);
        return null;
      }
      if (_pendingEmbyId case final abandoned?) unawaited(playback.end(abandoned));
      _pendingEmbyId = next.embyId;
      return encodePlaybackSpec(next);
    }
    if (method == 'emby.commitEpisode' ||
        method == 'emby.cancelEpisode' ||
        method == 'emby.commitVersion' ||
        method == 'emby.cancelVersion') {
      final next = _pendingEmbyId;
      if (next == null || args['next'] != next) return false;
      final old = _embyId;
      final commit =
          (method == 'emby.commitEpisode' || method == 'emby.commitVersion') &&
          old != null &&
          old == args['id'];
      _pendingEmbyId = null;
      if (commit) {
        _embyId = next;
        if (method == 'emby.commitVersion') {
          final owner = ref.read(embyPlaybackProvider).versionOwner(next);
          if (owner != null) {
            _rememberEmbyVersion(ref.read, owner.item, owner.source);
          }
        }
      }
      unawaited(ref.read(embyPlaybackProvider).end(commit ? old : next));
      return commit;
    }
    if (method == 'emby.reopen') {
      final id = _embyId;
      if (id == null || args['id'] != id) return null;
      final playback = ref.read(embyPlaybackProvider);
      final next = await playback.reopen(id, Duration(milliseconds: args['at'] as int));
      if (!current() || _embyId != id) {
        await playback.end(next.embyId!);
        return null;
      }
      _embyId = next.embyId;
      unawaited(playback.end(id));
      return encodePlaybackSpec(next);
    }
    if (method == 'app.quit') {
      // Acknowledge before the owner's shutdown hook calls back into this peer.
      final manager = ref.read(windowManagerProvider);
      Timer.run(() {
        if (!current()) return;
        unawaited(manager.close().catchError((Object _) {
          manager.showCloseError?.call('退出失败，请重试');
        }));
      });
      return true;
    }
    if (method == 'emby.event') {
      final id = args['id'];
      if (id is! String || id != _embyId && id != _pendingEmbyId) return false;
      final event = playbackMap(args['data']);
      // Retain the opaque id for replay. end() removes the session exactly once.
      return ref.read(embyPlaybackProvider).event(id, event);
    }
    if (method.startsWith('tracks.')) {
      return DetachedTrackPreferenceStore.handle(
        ref.read(trackPreferenceStoreProvider), method, args,
      );
    }
    final repo = ref.read(configRepositoryProvider);
    final api = ref.read(siteApiProvider);
    final settings = ref.read(settingsRepositoryProvider);
    final site = _site(args);
    Future<T> foreground<T>(Future<T> Function() action, String operation) =>
        site == null || args['background'] == true ? action() :
        api.runForegroundJavaRequest(site, action, operation: operation,
          isCancelled: () => !current());
    if (method == 'request.cancel') {
      _resolutionRequests[args['requestId']]?.cancel();
      return true;
    }
    final requestId = args['requestId'] as int?;
    final token = requestId == null ? null : (_resolutionRequests[requestId] = SearchCancelToken());
    final limit = Duration(milliseconds: (args['remainingMs'] as int? ?? 60000).clamp(1, 60000));
    final budget = PlaybackResolutionBudget(limit, owner: token,
      isCurrent: current, background: args['background'] == true);
    final parsers = args['parses'] is List
        ? [for (final parse in args['parses'] as List) Parse.fromJson(playbackMap(parse))]
        : _contextConfig?.parsesFor(site) ?? const <Parse>[];
    try {
    switch (method) {
      case 'window.closing':
        _expectedClose = true;
        return true;
      case 'status':
        if (_statusOwner.accept(owner, generation, args['sequence'] as int)) {
          summary.update(config: _configIdentity,
            site: args['siteKey'] as String? ?? summary.siteKey,
            vod: args['vodId'] as String? ?? summary.vodId, owner: owner,
            state: PlaybackStatus.values.firstWhere((state) => state.name == args['status'],
              orElse: () => PlaybackStatus.idle),
            positionMs: args['positionMs'] as int? ?? 0,
            durationMs: args['durationMs'] as int? ?? 0,
            width: args['width'] as int? ?? 0, height: args['height'] as int? ?? 0,
            firstFrame: args['firstFrame'] == true);
        }
        return true;
      case 'history.add':
        final record = HistoryRecord.fromJson(playbackMap(args['record']));
        // A config switch may leave the same history ID owned by another source.
        final existing = repo.findHistoryById(record.id);
        if (repo.currentConfigIdentity != _configIdentity && existing != null &&
            (existing.siteKey != record.siteKey || existing.vodId != record.vodId)) return false;
        await repo.addHistory(record);
        if (!current()) return false;
        _historyOwners[record.id] = record;
        summary.update(config: _configIdentity, site: record.siteKey,
          vod: record.vodId, owner: owner, state: summary.status);
        return true;
      case 'history.progress':
        final record = repo.findHistoryById(args['id'] as String);
        final owned = _historyOwners[args['id']];
        if (record == null || owned == null || record.siteKey != owned.siteKey ||
            record.vodId != owned.vodId || record.timestamp != owned.timestamp ||
            record.episodeUrl != owned.episodeUrl) return false;
        return await repo.updateHistoryProgress(record.id,
          positionMs: args['positionMs'] as int, durationMs: args['durationMs'] as int);
      case 'history.source':
        final id = args['id'] as String;
        final record = repo.findHistoryById(id);
        final owned = _historyOwners[id];
        if (record == null || owned == null || record.timestamp != owned.timestamp ||
            record.siteKey != owned.siteKey || record.vodId != owned.vodId) return false;
        await repo.updateHistorySource(id, sourceName: args['sourceName'] as String,
          playUrl: args['playUrl'] as String, episodeUrl: args['episodeUrl'] as String,
          siteKey: args['siteKey'] as String?, siteName: args['siteName'] as String?);
        if (!current()) return false;
        final updated = repo.findHistoryById(id);
        if (updated != null) _historyOwners[id] = updated;
        return true;
      case 'settings.player':
        await settings.updatePlayerSettings(applyDetachedPlayerPatch(
          settings.playerSettings, playbackMap(args['patch'])));
        return true;
      case 'settings.danmakuWord':
        try {
          await settings.editDanmakuWord(previous: args['previous'] as String?,
            wasEnabled: args['wasEnabled'] as bool?, word: args['word'] as String?,
            enabled: args['enabled'] as bool);
        } on FormatException catch (error) {
          return error.message;
        }
        return true;
      case 'settings.introDb':
        await settings.updateIntroDb(args['selected'] as bool, category: args['category'] as String?);
        return true;
      case 'settings.playSkip':
        // The child edits local markers, not the owner's external lookup consent.
        final owner = settings.playSkipPreferences;
        final incoming = PlaySkipPreferences.fromJson(playbackMap(args['value']));
        await settings.updatePlaySkipPreferences(incoming.copyWith(
          introDbEnabled: owner.introDbEnabled, introDbAuto: owner.introDbAuto,
        ));
        return true;
      case 'search.clear':
        ref.read(homeSearchBridgeProvider).onClear?.call();
        await synchronizeSearch();
        return true;
      case 'search.submit':
        await windowManager.show();
        await windowManager.focus();
        final bridge = ref.read(homeSearchBridgeProvider);
        bridge.searchController?.text = args['text'] as String;
        bridge.onSearch?.call(args['text'] as String);
        await synchronizeSearch();
        return true;
      case 'search.history.record':
        if (!settings.historyPreferences.incognito) {
          await ref.read(searchHistoryRepositoryProvider)?.record(args['text'] as String);
        }
        return true;
      case 'search.history.remove':
        await ref.read(searchHistoryRepositoryProvider)?.remove(args['text'] as String);
        return true;
      case 'search.history.clear':
        await ref.read(searchHistoryRepositoryProvider)?.clear();
        return true;
      case 'search.sites':
        await windowManager.show();
        await windowManager.focus();
        final context = desktopCloseNavigatorKey.currentState?.overlay?.context;
        if (context != null && context.mounted) {
          await chooseAggregateSearchSites(context: context,
            configRepository: repo, settingsRepository: settings);
        }
        return true;
      case 'main.settings':
        ref.read(settingsPageOpenProvider.notifier).state = true;
        await windowManager.show();
        await windowManager.focus();
        return true;
      case 'site.prepare':
        if (site != null) await foreground(() => api.prepareHistorySite(site), '准备 ${site.name}');
        return true;
      case 'site.detail':
        if (site == null) throw StateError('播放站源已不可用');
        final detail = await foreground(() => api.fetchDetail(site,
          vodId: args['vodId'] as String), '加载 ${site.name} 详情');
        if (!current()) throw StateError('播放会话已更新');
        return detail == null ? null : encodePlaybackDetail(detail);
      case 'site.search':
        if (site == null) throw StateError('播放站源已不可用');
        final page = await foreground(() => api.search(site, keyword: args['keyword'] as String,
          page: args['page'] as int, quick: args['quick'] == true), '搜索 ${site.name}');
        if (!current()) throw StateError('播放会话已更新');
        return encodePlaybackPage(page);
      case 'site.resolve':
        final value = await foreground(() => budget.resolve((resolution) => api.resolvePlayback(site,
          id: args['id'] as String, flag: args['flag'] as String,
          parseEngine: ref.read(parseEngineProvider), parses: parsers,
          preferredQualityName: args['preferredQualityName'] as String?, request: resolution)), '解析播放地址');
        if (!current()) throw StateError('播放会话已更新');
        return encodePlaybackSpec(value);
      case 'site.quality':
        final value = await foreground(() => budget.resolve((resolution) => api.resolveQuality(decodePlaybackSpec(args['spec']),
          index: args['index'] as int, flag: args['flag'] as String,
          parseEngine: ref.read(parseEngineProvider), parses: parsers, request: resolution)), '切换清晰度');
        if (!current()) throw StateError('播放会话已更新');
        return encodePlaybackSpec(value);
      case 'site.action':
        if (site == null) throw StateError('播放站源已不可用');
        return await foreground(() => api.performAction(site, args['action'] as String), '执行站源操作');
      default:
        throw UnsupportedError('未知播放请求：$method');
    }
    } finally {
      if (requestId != null) _resolutionRequests.remove(requestId);
    }
  }

  void _clearSession() {
    final emby = _embyId;
    _embyId = null;
    final pending = _pendingEmbyId;
    _pendingEmbyId = null;
    if (pending != null) unawaited(ref.read(embyPlaybackProvider).end(pending));
    if (emby != null) unawaited(ref.read(embyPlaybackProvider).end(emby));
    _session = '';
    _lease?.release();
    _lease = null;
    _historyOwners.clear();
    for (final token in _resolutionRequests.values) { token.cancel(); }
    _resolutionRequests.clear();
    if (!_disposed) summary.clear();
  }

  void _onDisconnected(PlaybackRpcPeer peer) {
    if (!identical(_peer, peer)) return;
    _peer = null;
    _clearSession();
    if (!_shuttingDown && !_expectedClose && !_disposed) {
      showAppMessage('独立播放窗口意外关闭，可从继续观看重新打开', type: AppMessageType.warning);
    }
    unawaited(shutdown());
  }

  Future<void> shutdown() => _closeTask ??= _close();

  Future<void> _close() async {
    _shuttingDown = true;
    _expectedClose = true;
    final peer = _peer;
    if (peer?.connected == true) {
      try { await peer!.call('close', {}, const Duration(seconds: 3)); } catch (_) {}
    }
    final process = _process;
    if (process != null) {
      try { await process.exitCode.timeout(const Duration(seconds: 3)); }
      catch (_) { process.kill(); await process.exitCode; }
    }
    await peer?.close();
    _peer = null;
    await _server?.close(force: true);
    _server = null;
    _process = null;
    _clearSession();
    _disposed = true;
    _searchHistory?.removeListener(_onSearchHistoryChanged);
    _companionPort?.removeListener(_onCompanionChanged);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    final cache = _cache;
    if (cache != null) {
      try { await cache.delete(recursive: true); } on FileSystemException { /* Already removed or busy. */ }
    }
    onClosed(this);
  }
}

Map<String, dynamic>? _encodeSession(PlaybackSession? session) => session == null ? null : {
  'item': session.item.toJson(), 'sourceName': session.sourceName,
  'sources': encodePlaybackSources(session.sources),
  if (session.tvBoxIntro case final intro?) 'tvBoxIntro': intro.toJson(),
  'episodes': [for (final episode in session.episodes) {'name': episode.name, 'url': episode.url}],
  'index': session.index, 'episodeNumber': session.episodeNumber,
  'siteKey': session.site?.key, 'sourceIndex': session.sourceIndex,
  'triedLines': session.triedLines.toList(), 'failedLines': session.failedLines.toList(),
};

PlaybackSession? _decodeSession(Object? raw, VodConfig config) {
  if (raw == null) return null;
  final value = playbackMap(raw);
  return PlaybackSession(item: VodItem.fromJson(playbackMap(value['item'])),
    sourceName: value['sourceName'] as String,
    tvBoxIntro: TvBoxIntro.fromJson(value['tvBoxIntro']),
    episodes: [for (final row in value['episodes'] as List)
      VodEpisode(name: playbackMap(row)['name'] as String, url: playbackMap(row)['url'] as String)],
    index: value['index'] as int, episodeNumber: value['episodeNumber'] as int,
    site: config.sites.where((site) => site.key == value['siteKey']).firstOrNull,
    sources: decodePlaybackSources(value['sources']), sourceIndex: value['sourceIndex'] as int,
    triedLines: (value['triedLines'] as List).cast<String>().toSet(),
    failedLines: (value['failedLines'] as List).cast<String>().toSet());
}

Map<String, dynamic>? _encodeLiveRuntime(LivePlaybackRuntime? runtime) => runtime == null ? null : {
  'channels': [for (final channel in runtime.channels) channel.toJson()],
  'index': runtime.index, 'sourceLocation': runtime.sourceLocation,
};

LivePlaybackRuntime? _decodeLiveRuntime(Object? raw) {
  if (raw == null) return null;
  final value = playbackMap(raw);
  return LivePlaybackRuntime(
    channels: [for (final channel in value['channels'] as List) Live.fromJson(playbackMap(channel))],
    index: value['index'] as int, sourceLocation: value['sourceLocation'] as String?);
}

class DetachedPlaybackClient {
  late PlaybackRpcPeer peer;
  ProviderContainer? scope;
  WidgetRef? viewRef;
  late Future<void> engineReady;
  late DetachedConfigRepository config;
  late SettingsRepository settings;
  late DetachedSettingsStorage storage;
  late DetachedSearchHistory history;
  String session = '';
  int generation = 0, _sequence = 0;
  Timer? _statusTimer, _watchdog;
  bool _closing = false;
  bool _firstFrameRendered = false;
  String? mainSearchSitesUnavailableReason;
  int? companionPort;
  final ready = Completer<void>();
  Future<Object?> request(String method, Map<String, dynamic> args) => peer.call(method,
    {...args, 'session': session, 'generation': generation});

  Future<bool> sendThumbnail(String key, String encoded) async {
    final tracker = scope?.read(playbackHistoryTrackerProvider);
    if (tracker == null || tracker.snapshotOwner != key) return false;
    return await request('watch.thumbnail', {
      'key': key, 'historyId': tracker.activeRecordId, 'thumbnail': encoded,
    }) == true;
  }

  Future<void> finish() async {
    final container = scope!;
    _playbackSessionEpoch++;
    _playPreparationEpoch++;
    container.read(playbackSourceChangeProvider)?.cancelToken.cancel();
    container.read(playbackDetailSiteChangeProvider)?.cancel();
    container.read(autoLineSwitchProvider).disarm();
    container.read(_episodePreloadProvider).cancel();
    await container.read(embyObserverProvider).stop();
    final tracker = container.read(playbackHistoryTrackerProvider);
    final spec = container.read(activePlaySpecProvider);
    if (spec != null && !spec.isLive && spec.embyId == null) {
      await tracker.captureExitSnapshot(spec);
    }
    await tracker.stop();
    await container.read(playerEngineProvider).stop();
    container.read(activePlaySpecProvider.notifier).state = null;
    container.read(activePlaybackSessionProvider.notifier).state = null;
    container.read(playbackIntentProvider.notifier).state = null;
    container.read(pendingPlayProvider.notifier).state = null;
    container.read(danmakuControllerProvider).clear();
    container.read(danmakuSessionOverrideProvider.notifier).state = null;
  }

  Future<Object?> handle(String method, Map<String, dynamic> args) async {
    await ready.future;
    final container = scope!;
    switch (method) {
      case 'ready':
        await engineReady;
        return true;
      case 'finish':
        await finish();
        return true;
      case 'open':
        await engineReady;
        session = args['session'] as String;
        generation = args['generation'] as int;
        _sequence = 0;
        _playbackSessionEpoch++;
        _playPreparationEpoch++;
        final snapshot = playbackMap(args['snapshot']);
        config.snapshot..clear()..addAll(snapshot);
        await config.initialize(refreshSubscription: false);
        await _preferences(snapshot);
        final playbackSession = _decodeSession(args['playbackSession'], config.currentVodConfig);
        if (playbackSession?.site != null) config.selectSite(playbackSession!.site!);
        container.read(activePlaybackSessionProvider.notifier).state = playbackSession;
        container.read(episodeBrowseSourceIndexProvider.notifier).state = null;
        final runtime = _decodeLiveRuntime(args['liveRuntime']);
        container.read(liveRuntimeProvider.notifier).state = runtime;
        final spec = decodePlaybackSpec(args['spec']);
        final view = viewRef;
        if (view == null || !view.context.mounted) throw StateError('播放窗口尚未就绪');
        final liveChannel = runtime != null && runtime.index >= 0 && runtime.index < runtime.channels.length
            ? runtime.channels[runtime.index] : null;
        await _launchPlayback(view, spec, historyRecordId: args['historyId'] as String?,
          liveCatalog: _LiveCatalogPlaybackSnapshot.forChannel(spec, liveChannel));
        final engine = container.read(playerEngineProvider);
        unawaited(engine.videoController.waitUntilFirstFrameRendered.then((_) {
          _firstFrameRendered = true;
        }));
        if (playbackSession != null && spec.embyId == null && !spec.isLive && playbackSession.episodes.isNotEmpty) {
          final episode = playbackSession.episodes[playbackSession.index];
          container.read(autoLineSwitchProvider).arm(
            sources: playbackSession.sources, currentSourceIndex: playbackSession.sourceIndex,
            currentSourceName: playbackSession.sourceName, episodeIndex: playbackSession.index,
            currentEpisodeUrl: episode.url, tried: playbackSession.triedLines,
            epoch: _playbackSessionEpoch, startPosition: spec.startPosition ?? Duration.zero);
        }
        history.synchronize((snapshot['historyText'] as List? ?? const []).cast<String>());
        _synchronizeText(snapshot['searchText'] as String? ?? '');
        await windowManager.setTitle(spec.title == null ? '修狗TV · 播放' : '${spec.title} · 修狗TV');
        await windowManager.show();
        await windowManager.focus();
        await _publishStatus();
        return true;
      case 'control':
        final view = viewRef;
        final action = DesktopControlAction.values.where((action) => action.name == args['action']).firstOrNull;
        if (view != null && view.context.mounted && action != null) {
          await _handleDesktopPlaybackAction(view, action);
        }
        return true;
      case 'focus':
        await windowManager.show();
        await windowManager.focus();
        return true;
      case 'preferences':
        await _preferences(args);
        return true;
      case 'search.sync':
        history.synchronize((args['history'] as List).cast<String>());
        mainSearchSitesUnavailableReason = args['sitesUnavailableReason'] as String?;
        _synchronizeText(args['text'] as String);
        return true;
      case 'close':
        unawaited(close());
        return true;
      default:
        throw UnsupportedError('未知播放窗口命令：$method');
    }
  }

  void _synchronizeText(String text) {
    final controller = scope?.read(homeSearchBridgeProvider).searchController;
    if (controller != null && !controller.value.composing.isValid && controller.text != text) {
      controller.text = text;
    }
  }

  Future<void> _preferences(Map<String, dynamic> value) async {
    storage.snapshot = Map<String, dynamic>.from(value);
    storage.synchronizing = true;
    try { await settings.initialize(); }
    finally { storage.synchronizing = false; }
    config.setHistoryIncognito(settings.historyPreferences.incognito);
    companionPort = value['companionPort'] as int?;
    HttpClientFactory.configureOutboundProxy(settings.networkPreferences);
    HttpClientFactory.configureDoh(settings.networkPreferences.endpoint);
  }

  void startObserving() {
    _statusTimer = Timer.periodic(const Duration(milliseconds: 750), (_) {
      unawaited(_publishStatus().catchError((Object _) {}));
    });
    _watchdog = Timer.periodic(const Duration(seconds: 3), (_) async {
      try { await peer.call('heartbeat', {}, const Duration(seconds: 3)); }
      catch (_) { await close(); }
    });
    unawaited(peer.done.then((_) => close()));
  }

  Future<void> _publishStatus() async {
    if (session.isEmpty || _closing || scope == null) return;
    final engine = scope!.read(playerEngineProvider);
    final playbackSession = scope!.read(activePlaybackSessionProvider);
    await request('status', {'sequence': ++_sequence, 'status': engine.status.name,
      'positionMs': engine.position.inMilliseconds, 'durationMs': engine.duration.inMilliseconds,
      'width': engine.dimensions.width, 'height': engine.dimensions.height,
      'firstFrame': _firstFrameRendered,
      'siteKey': playbackSession?.site?.key, 'vodId': playbackSession?.item.id});
  }

  Future<void> close() async {
    if (_closing) return;
    _closing = true;
    await scope?.read(windowManagerProvider).close();
  }

  Future<void> beforeClose() async {
    _closing = true;
    _statusTimer?.cancel();
    _watchdog?.cancel();
    try { await finish(); } catch (_) {
      await scope?.read(playerEngineProvider).stop();
    }
    try { await request('window.closing', {}); } catch (_) {}
    await peer.close();
  }
}

/// This role is dispatched before the main process opens profile files or Java.
Future<void> runDetachedPlaybackProcess(List<String> arguments,
    {void Function(DetachedPlaybackClient client)? onReady}) async {
  WidgetsFlutterBinding.ensureInitialized();
  final token = Platform.environment['XIUGOU_PLAYBACK_TOKEN'];
  final port = arguments.length == 2 ? int.tryParse(arguments[1]) : null;
  if (token == null || port == null) return;
  final cachePath = Platform.environment['XIUGOU_PLAYBACK_CACHE'];
  final cacheDirectory = cachePath == null ? await Directory.systemTemp.createTemp('xiugou-playback-$pid-') : Directory(cachePath);
  await DataDirectoryManager.initialize(defaultDirectory: cacheDirectory.path,
    installDirectory: cacheDirectory.path, legacyDirectory: cacheDirectory.path);
  final client = DetachedPlaybackClient();
  final socket = await WebSocket.connect('ws://127.0.0.1:$port/playback',
    headers: {'x-xiugou-playback': token});
  client.peer = PlaybackRpcPeer(socket, handle: client.handle);
  final snapshot = playbackMap(await client.peer.call('bootstrap'));
  client.config = DetachedConfigRepository(snapshot, client.request);
  await client.config.initialize(refreshSubscription: false);
  client.storage = DetachedSettingsStorage(snapshot, client.request);
  client.settings = DetachedSettingsRepository(client.storage);
  await client.settings.initialize();
  await client._preferences(snapshot);
  HttpClientFactory.installGlobalOverrides();
  client.config.setHistoryIncognito(client.settings.historyPreferences.incognito);
  client.history = DetachedSearchHistory(client.request)
    ..synchronize((snapshot['historyText'] as List? ?? const []).cast<String>());
  final engine = MpvPlayerEngine(
    trackPreferenceStore: DetachedTrackPreferenceStore(client.request),
  );
  final controls = DesktopControlsController(settings: client.settings,
    integration: MethodChannelDesktopIntegration());
  final manager = DesktopWindowManager(configRepository: client.config,
    beforeClose: client.beforeClose);
  manager.attachDesktopControls(controls);
  await manager.initialize();
  unawaited(engine.applyPlaybackSettings(client.settings.playerSettings));
  unawaited(controls.initialize().catchError((Object _) {}));
  client.settings.playerSettingsStream.skip(1).listen(engine.applyPlaybackSettings);
  runApp(ProviderScope(overrides: [
    detachedPlaybackClientProvider.overrideWithValue(client),
    configRepositoryProvider.overrideWithValue(client.config),
    settingsRepositoryProvider.overrideWithValue(client.settings),
    searchHistoryRepositoryProvider.overrideWithValue(client.history),
    playerEngineProvider.overrideWithValue(engine),
    windowManagerProvider.overrideWithValue(manager),
    desktopControlsProvider.overrideWithValue(controls),
    siteApiProvider.overrideWithValue(DetachedSiteApi(client.request, companionPort: () => client.companionPort)),
  ], child: Builder(builder: (context) {
    client.scope ??= ProviderScope.containerOf(context, listen: false);
    if (!client.ready.isCompleted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!client.ready.isCompleted) {
          client.ready.complete();
          client.startObserving();
          onReady?.call(client);
        }
      });
    }
    return const XiugouTvApp();
  })));
  client.engineReady = engine.initialize();
}
