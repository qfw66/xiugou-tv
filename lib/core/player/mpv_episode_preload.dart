part of 'mpv_player_engine.dart';

/// A paused player whose decoded first frame and demux buffers can be adopted.
class MpvEpisodePreload {
  MpvEpisodePreload._(this._from, this.spec, this._settings, int bufferMiB)
    : _bytes =
          bufferMiB
              .clamp(
                PlayerSettings.minNextEpisodePreloadBufferMiB,
                PlayerSettings.maxNextEpisodePreloadBufferMiB,
              )
              .toInt() *
          1024 *
          1024 {
    _player = Player(
      configuration: PlayerConfiguration(
        pitch: false,
        libass: true,
        bufferSize: _bytes,
        logLevel: MPVLogLevel.warn,
        protocolWhitelist: mpvProtocolWhitelist,
      ),
    );
    _video = _playbackVideoController(_player, _settings);
    unawaited(_prepare());
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  final MediaPlaySpec _from;
  final MediaPlaySpec spec;
  final PlayerSettings _settings;
  final int _bytes;
  late final Player _player;
  late final VideoController _video;
  late final String _uri;
  late final Media _media;
  HlsPlaybackFile? _hlsFile;
  HlsAdReport? _adReport;
  bool _ready = false;
  bool _taken = false;
  Future<void>? _closing, _opening;
  DashManifestInput? _dashInput;
  DashMpv? _dashMpv;
  (int, String?)? _proxyAtOpen;

  bool get ready =>
      _ready &&
      _closing == null &&
      !_taken &&
      !_player.state.completed &&
      _player.state.buffer > _player.state.position;

  Future<void> _prepare() async {
    final native = _player.platform;
    if (native is! NativePlayer) {
      await _close();
      return;
    }
    bool active() => _closing == null && !_taken;
    final firstFrame = _video.waitUntilFirstFrameRendered.then<bool>(
      (_) => true,
      onError: (Object _, StackTrace __) => false,
    );
    Future<void> warm() async {
      final properties = <String, String>{
        ..._settings.toMpvProperties(),
        'cache': 'yes',
        'cache-on-disk': 'no',
        'demuxer-max-bytes': '$_bytes',
        'demuxer-max-back-bytes': '0',
        'network-timeout': '10',
        'stream-lavf-o': mpvVodManifestStreamOptions(spec.url),
        'curl-enabled': mpvVodManifestStreamOptions(spec.url).isEmpty
            ? 'yes'
            : 'no',
      };
      for (final entry in properties.entries) {
        if (!active()) return;
        await native.setProperty(entry.key, entry.value);
      }
      if (!active()) return;
      final proxy = _proxyAtOpen = _mpvProxyIdentity(spec.url);
      await _setMpvMediaProxy(
        native,
        proxy.$2,
        strict: HttpClientFactory.hasExplicitOutboundProxy,
      );
      if (!active()) return;
      await native.setVolume(0, synchronized: false);
      if (!active()) return;
      if (proxy != _mpvProxyIdentity(spec.url))
        throw StateError('Preload proxy changed');
      // Keep proxy-routed media remote so the selected route remains active.
      final prepared = proxy.$2?.isNotEmpty != true
          ? await DashManifestInput.prepare(
              spec.url,
              withBrowserHeaderFallbacks(
                    spec.headers,
                    spec.url,
                    enabled: _settings.browserHeaders,
                  ) ??
                  const {},
            )
          : null;
      if (!active()) {
        await prepared?.close();
        return;
      }
      _dashInput = prepared;
      if (prepared != null) {
        final dash = _dashMpv = DashMpv.forPlayer(native);
        await dash.configure(true);
        if (!active()) return;
      }
      var media = _mpvMedia(
        spec,
        browserHeaders: _settings.browserHeaders,
        preparedUrl: prepared?.uri.toString(),
      );
      if (_settings.hlsAdMode == HlsAdMode.autoSkip &&
          isHlsProbeCandidate(spec.url)) {
        final report = await const HlsAdAnalyzer().analyze(
          Uri.parse(spec.url),
          media.httpHeaders ?? const {},
          directOnly: proxy.$2 == '',
          adDomains: spec.adDomains,
          cancelled: () => !active(),
        );
        if (!active()) return;
        if (report.splice case final plan?) {
          final file = await HlsPlaybackFile.create(plan.playlist);
          if (!active()) {
            await file.close();
            return;
          }
          _hlsFile = file;
          media = Media(
            file.path,
            httpHeaders: media.httpHeaders,
            start: media.start,
          );
          // The manifest is now local. Keep native random access for its TS URLs.
          await native.setProperty('stream-lavf-o', '');
          if (!active()) return;
          await native.setProperty('curl-enabled', 'yes');
          if (!active()) return;
        }
        if (report.failure == null) _adReport = report;
      }
      if (proxy != _mpvProxyIdentity(spec.url))
        throw StateError('Preload proxy changed');
      _media = media;
      _uri = media.uri;
      // The private player must not queue foreground controls behind its open.
      Future<void> load() =>
          native.open(media, play: false, synchronized: false);
      final opening = _opening = _dashMpv?.open(_uri, load) ?? load();
      try {
        await opening;
      } finally {
        _opening = null;
      }
      if (!active()) return;
      if (!await firstFrame)
        throw StateError('Preload texture was not available');
      while (active()) {
        final state = _player.state;
        if (state.duration > Duration.zero &&
            !state.completed &&
            !state.buffering &&
            state.buffer > state.position &&
            state.position + const Duration(seconds: 1) >=
                (spec.startPosition ?? Duration.zero)) {
          _ready = true;
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }

    try {
      await warm().timeout(const Duration(seconds: 20));
    } catch (_) {
      await _close();
    }
  }

  bool _matches(
    MediaPlaySpec source,
    MediaPlaySpec target,
    PlayerSettings settings,
  ) =>
      ready &&
      _proxyAtOpen == _mpvProxyIdentity(target.url) &&
      identical(_from, source) &&
      _settings == settings &&
      !target.isLive &&
      target.url == spec.url &&
      target.startPosition == spec.startPosition &&
      listEquals(target.adDomains, spec.adDomains) &&
      target.subtitleGroupKey == spec.subtitleGroupKey &&
      target.trackPreferenceKey == spec.trackPreferenceKey &&
      mapEquals(target.headers, spec.headers);

  Future<void> _close() {
    if (_taken) return Future<void>.value();
    return _closing ??= _closePlayer();
  }

  Future<void> _closePlayer() async {
    try {
      await _opening;
    } catch (_) {
      // A rejected open still owns a native handle.
    }
    await _disposeInactivePlayer(_player, _dashMpv, _dashInput);
    _dashInput = null;
    await _hlsFile?.close();
  }
}

Future<void> _disposeInactivePlayer(
  Player player,
  DashMpv? dash,
  DashManifestInput? input,
) async {
  try {
    final native = player.platform;
    if (dash != null && native is NativePlayer) {
      await dash.release(() async {
        try {
          await native.dispose(synchronized: false);
        } finally {
          await input?.close();
        }
      });
    } else if (native is NativePlayer) {
      await native.dispose(synchronized: false);
    } else {
      await player.dispose();
    }
  } catch (_) {
    // A displaced player must not publish an error to its successor.
  }
}

Media _mpvMedia(
  MediaPlaySpec spec, {
  required bool browserHeaders,
  Duration? resumePosition,
  String? preparedUrl,
}) {
  final start = resumePosition ?? spec.startPosition;
  return Media(
    preparedUrl ?? spec.url,
    httpHeaders: withBrowserHeaderFallbacks(
      spec.headers,
      spec.url,
      enabled: browserHeaders,
    ),
    // media_kit serializes start in milliseconds; an explicit zero still seeks.
    start: spec.isLive || start?.inMilliseconds == 0 ? null : start,
  );
}

String? _mpvProxyFor(
  String url, {
  bool forceDirect = false,
  String? Function() systemProxy = DanmakuApi.systemProxy,
}) {
  final uri = Uri.tryParse(url);
  if (forceDirect ||
      uri == null ||
      !uri.isScheme('http') && !uri.isScheme('https'))
    return '';
  return HttpClientFactory.mediaProxyFor(
    uri,
    legacyProxy: () => systemProxy() ?? MpvProxyEnvironment.legacyProxy(uri),
  );
}

(int, String?) _mpvProxyIdentity(String url) =>
    (HttpClientFactory.outboundProxyRevision, _mpvProxyFor(url));

Future<bool> _setMpvMediaProxy(
  NativePlayer player,
  String? proxy, {
  required bool strict,
}) async {
  if (proxy == null) return false;
  final value = proxy.isEmpty || proxy.contains('://')
      ? proxy
      : 'http://$proxy';
  try {
    await player.setProperty('http-proxy', value);
    if (strict && await player.getProperty('http-proxy') != value) {
      throw StateError('mpv did not accept its outbound proxy policy');
    }
    return proxy.isNotEmpty;
  } catch (_) {
    if (strict || proxy.isEmpty) rethrow;
    return false;
  }
}

extension _MpvEpisodePreloadHandoff on MpvPlayerEngine {
  Future<void> _adoptEpisodePreload(
    MediaPlaySpec spec,
    MpvEpisodePreload warm,
    int epoch,
  ) async {
    final previous = _player;
    final previousDashInput = _dashInput;
    final previousDashMpv = _dashMpv;
    await previous.pause();
    if (!_isCurrentSession(epoch)) {
      _retireEpisodePreload(warm);
      return;
    }
    if (!warm.ready || warm._proxyAtOpen != _mpvProxyIdentity(spec.url)) {
      throw StateError('Preloaded media is no longer ready');
    }
    final volume = _volume;
    warm._taken = true;
    _hlsFile = warm._hlsFile;
    warm._hlsFile = null;
    for (final subscription in _subscriptions) {
      subscription.cancel().ignore();
    }
    _subscriptions.clear();
    final subtitle = _localSubtitles.pending;
    // A warm handoff is a new media open too. Invalidate subtitle dialogs and
    // native reads that still carry the previous player's open identifier.
    _openEpoch++;
    _clearCacheEvidence();
    _player = warm._player;
    _dashInput = warm._dashInput;
    _dashMpv = warm._dashMpv;
    warm._dashMpv = null;
    warm._dashInput = null;
    _videoController = warm._video;
    _bindNativeStreams();
    unawaited(_observeNativeSeekCompletion());
    final switchedFrame = SchedulerBinding.instance.endOfFrame;
    _keepRetiring(
      Future<void>.sync(() async {
        // The old texture stays alive until the view sees its replacement.
        await switchedFrame.timeout(
          const Duration(milliseconds: 700),
          onTimeout: () {},
        );
        try {
          await subtitle;
        } finally {
          await _disposeInactivePlayer(
            previous,
            previousDashInput == null ? null : previousDashMpv,
            previousDashInput,
          );
        }
      }),
    );
    _videoRevision.value++;

    await settingsApplication.replaceTarget(MpvSettingsTarget(_player));
    if (!_isCurrentSession(epoch)) return;
    await _applySessionStreamProperties(spec, epoch);
    if (!_isCurrentSession(epoch)) return;
    final native = _player.platform;
    if (native is NativePlayer) {
      await native.setProperty(
        'demuxer-max-back-bytes',
        '${MpvPlayerEngine.playerConfiguration.bufferSize}',
      );
      if (!_isCurrentSession(epoch)) return;
    }
    await _player.setVolume(volume);
    if (!_isCurrentSession(epoch)) return;
    _volumeNeedsSync = false;
    await _applySessionRate(spec);
    if (!_isCurrentSession(epoch)) return;

    final state = _player.state;
    if (warm._adReport case final report?) {
      hlsAds.adoptReport(report, directOnly: warm._proxyAtOpen?.$2 == '');
      hlsAds.useSplice(report.splice);
    } else {
      unawaited(hlsAds.prepareSplice());
    }
    _openedMediaUri = warm._uri;
    _timelineMedia = warm._media;
    unawaited(_publishTimelineThumbnail(warm._media, epoch, _openEpoch));
    _openingMedia = false;
    _publishDuration(state.duration);
    _publishPosition(state.position);
    _buffer = state.buffer;
    _bufferController.add(_buffer);
    _startCacheEvidence();
    _dimensions = VideoDimensions(
      width: state.width ?? 0,
      height: state.height ?? 0,
    );
    _dimensionsController.add(_dimensions);
    _publishNativeTracks(state.tracks);
    await _refreshSubtitleTracks();
    if (!_isCurrentSession(epoch)) return;
    _recentLogs.add('[preload] 已接管下一集的首帧与缓冲');
    if (!_pauseIntent) await _player.play();
  }

  void _keepRetiring(Future<void> retired) {
    final pending = _retiringPlayer;
    if (pending != null) {
      retired = Future.wait<void>([pending, retired]).then<void>((_) {});
    }
    _retiringPlayer = retired;
    retired.whenComplete(() {
      if (identical(_retiringPlayer, retired)) _retiringPlayer = null;
    }).ignore();
  }

  void _retireEpisodePreload(MpvEpisodePreload warm) =>
      _keepRetiring(warm._close());
}
