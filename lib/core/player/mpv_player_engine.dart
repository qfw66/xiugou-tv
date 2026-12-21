import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, FileSystemException, Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'decode_diagnostics.dart';
import 'dash_manifest_input.dart';
import 'dash_mpv.dart';
import 'embedded_playback.dart';
import 'hls_ad_session.dart';
import 'hls_ad_analysis.dart';
import 'hls_playback_file.dart';
import 'hls_playlist_probe.dart' show isHlsProbeCandidate;
import 'live_stream_tuning.dart';
import 'local_subtitle_files.dart';
import 'mpv_native_observation.dart';
import 'mpv_pause_cache.dart';
import 'models/player_settings.dart';
import 'models/player_state.dart';
import 'models/track_info.dart';
import 'playback_diagnostics.dart';
import 'playback_cache.dart';
import 'playback_error_gate.dart';
import 'playback_error_text.dart';
import 'playback_http_headers.dart';
import 'paused_resume_watchdog.dart';
import 'playback_source_loader.dart' show isExpiredPlaybackUrl;
import 'player_engine.dart';
import 'player_track_capabilities.dart';
import 'player_settings_application.dart';
import 'mpv_settings_target.dart';
import '../segments/intro_media.dart';
import 'seek_recovery_controller.dart';
import 'timeline_thumbnail.dart';
import '../danmaku/danmaku_api.dart';
import '../net/http_client_factory.dart';
import 'track_selection_preference.dart';
import 'track_selection_preference_store.dart';

part 'mpv_embedded_routing.dart';
part 'mpv_episode_preload.dart';
part 'mpv_paused_resume.dart';
part 'mpv_cache_evidence.dart';
part 'mpv_hls_playback.dart';
part 'mpv_osd_metrics.dart';
part 'mpv_timeline_thumbnail.dart';

part 'mpv_track_preferences.dart';

// media_kit_video 在创建纹理时会先写 hwdec，Windows 首播和预加载应使用相同策略。
VideoController _playbackVideoController(Player player, PlayerSettings settings) =>
    VideoController(
      player,
      configuration: VideoControllerConfiguration(
        hwdec: Platform.isWindows ? settings.mpvHwdec : null,
      ),
    );

/// 基于 media_kit (libmpv) 的 Windows 平台硬件加速播放引擎实现
class MpvPlayerEngine
    implements
        PlayerEngine,
        VideoTrackCapable,
        SubtitleTrackCapable,
        SeekRecoveryCapable,
        PlaybackCacheRanges,
        TimelineThumbnailSourceProvider {
  MpvPlayerEngine({TrackSelectionPreferenceStore? trackPreferenceStore})
      : _systemProxy = DanmakuApi.systemProxy,
        _trackPreferenceStore =
            trackPreferenceStore ?? MemoryTrackSelectionPreferenceStore();

  @visibleForTesting
  static const playerConfiguration = PlayerConfiguration(
    // Independent pitch control uses an audio-only scaletempo path which
    // media_kit warns can desynchronize video. Standard speed keeps A/V synced.
    pitch: false,
    // ASS 的排版和矢量绘图不能由 Flutter 的纯文字字幕层还原。
    libass: true,
    // 播放缓冲 16MB，1080p 约 6~10 秒余量，视码率而定。
    bufferSize: 16 * 1024 * 1024,
    logLevel: MPVLogLevel.warn,
    protocolWhitelist: mpvProtocolWhitelist,
  );

  /// Connects the real engine event handling to an injected media_kit adapter.
  @visibleForTesting
  MpvPlayerEngine.withPlayer(
    Player player, {
    String? Function()? systemProxy,
    HlsAdAnalyzer adAnalyzer = const HlsAdAnalyzer(),
    TrackSelectionPreferenceStore? trackPreferenceStore,
  }) : _systemProxy = systemProxy ?? DanmakuApi.systemProxy,
       _trackPreferenceStore =
           trackPreferenceStore ?? MemoryTrackSelectionPreferenceStore() {
    _player = player;
    _adAnalyzer = adAnalyzer;
    _nativeCreated = true;
    _initialization = Future<void>.value();
    _bindNativeStreams();
    unawaited(_observeNativeSeekCompletion());
  }

  late Player _player;
  final String? Function() _systemProxy;
  final TrackSelectionPreferenceStore _trackPreferenceStore;
  late VideoController _videoController;

  /// 当前播放视频流的动态范围与色彩元数据（由 mpv `video-params/*` 实时更新）。
  final ValueNotifier<VideoColorInfo?> videoColorInfoNotifier =
      ValueNotifier<VideoColorInfo?>(null);

  /// 当前会话的画面旋转角度（0 / 90 / 180 / 270）。
  final ValueNotifier<int> videoRotateNotifier = ValueNotifier<int>(0);

  /// 当前会话是否开启水平镜像（mpv `@xiugou_mirror:hflip`）。
  final ValueNotifier<bool> videoMirrorNotifier = ValueNotifier<bool>(false);

  /// 双字幕次字幕轨道 ID（`no` 表示关闭）。
  final ValueNotifier<String> secondarySubtitleIdNotifier =
      ValueNotifier<String>('no');

  /// 当前会话的字幕延迟偏移（毫秒，-10000 ~ +10000；切换片源或停止时归零，不跨片持久化）。
  final ValueNotifier<int> subtitleDelayMsNotifier = ValueNotifier<int>(0);
  /// 当「定时关闭 → 播完当前集」激活时，抑制自动连播下一集。
  bool suppressAutoNextEpisode = false;
  Media? _timelineMedia;
  HlsPlaybackFile? _hlsFile;
  HlsAdAnalyzer _adAnalyzer = const HlsAdAnalyzer();
  bool _hlsRefreshPending = false;
  bool _hasVideoController = false;
  final _videoRevision = ValueNotifier<int>(0);
  final _timelineThumbnailSource = ValueNotifier<TimelineThumbnailSource?>(null);

  @override
  ValueListenable<TimelineThumbnailSource?> get timelineThumbnailSource =>
      _timelineThumbnailSource;
  MpvEpisodePreload? _episodePreload;
  Future<void>? _retiringPlayer;

  final _embeddedTexture = ValueNotifier<EmbeddedPlaybackSession?>(null);
  _EmbeddedRoute? _route;
  Future<Duration?>? _embeddedClosing;
  Duration? _parkedPosition;
  bool _volumeNeedsSync = false;
  VideoDimensions _parkedDimensions = const VideoDimensions();

  ValueListenable<EmbeddedPlaybackSession?> get embeddedSession => _embeddedTexture;

  Future<bool> selectPlaybackBackend(NativePlaybackBackend? backend,
      {EmbeddedPlaybackChannel channel = const EmbeddedPlaybackChannel()}) =>
      _selectBackend(backend, channel);

  bool get _mpvOwnsPlayback => _route == null && _embeddedClosing == null;

  PlaybackStatus _status = PlaybackStatus.idle;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffer = Duration.zero;
  List<PlaybackCacheRange> _cacheRanges = const [];
  int _cacheEpoch = 0;
  int? _cacheAttemptEpoch;
  Timer? _cachePoll;
  MpvNativeObservation? _cacheObservation;
  MpvPauseCache? _pauseCache;
  final _osdObservers = <_OsdObserver>{};
  int _cacheBudget = vodCacheByteBudget(cacheSecs: 30);
  double _volume = 100.0;
  double _rate = 1.0;
  VideoDimensions _dimensions = const VideoDimensions();
  String? _currentError;
  MediaPlaySpec? _currentSpec;
  /// 已经为这次会话做过「同一地址自动重开」的 spec；同一会话只重试一次。
  MediaPlaySpec? _softRetrySpec;
  MediaPlaySpec? _directProxyRetrySpec;
  bool _usingSystemProxy = false;
  bool _proxyTlsFailure = false;
  bool _proxyHttpFailure = false;
  bool _usingOutboundProxy = false;
  int? _startupHttpStatus;
  List<TrackInfo> _audioTracks = [];
  List<TrackInfo> _subtitleTracks = [];
  int _subtitleRead = 0;
  int _subtitleChoice = 0;
  double _subtitleScale = 1;
  Future<void> _brightnessWrites = Future<void>.value();
  final _localSubtitles = LocalSubtitleFiles();
  String? _subtitleCodec;
  final _sourceSubtitleIds = <int, String>{};
  _MpvSubtitleSelection? _subtitleSelection;
  _MpvSubtitleSelection? _pendingSubtitleSelection;
  final _sourceSubtitleTracks = <int, SubtitleTrack>{};
  final _localSubtitlePaths = <String, String>{};
  Future<void>? _restoringSubtitle;
  List<TrackInfo> _videoTracks = [];
  bool _subtitleRestoreAgain = false;
  String? _subtitleGroupKey;
  TrackSelectionPreferences? _trackSelectionPreferences;
  final Set<TrackType> _restoredTrackTypes = <TrackType>{};
  Future<void>? _restoringTrackPreferences;
  bool _restoreTrackPreferencesAgain = false;
  int _trackPreferenceChoiceRevision = 0;
  bool _subtitleAutoFallback = false;

  /// ④ 诊断闭环：mpv 最近日志环形缓冲（40 条），供错误面板展示与「复制诊断」。
  final RecentLogBuffer _recentLogs = RecentLogBuffer();

  final _statusController = StreamController<PlaybackStatus>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _userSeeks = StreamController<Duration>.broadcast();
  Stream<Duration> get userSeeks => _userSeeks.stream;
  final _durationController = StreamController<Duration>.broadcast();
  final _bufferController = StreamController<Duration>.broadcast();
  final _cacheRangesController = StreamController<List<PlaybackCacheRange>>.broadcast();
  final _volumeController = StreamController<double>.broadcast();
  final _rateController = StreamController<double>.broadcast();
  final _dimensionsController = StreamController<VideoDimensions>.broadcast();
  final _errorController = StreamController<String?>.broadcast();
  final _audioTracksController = StreamController<List<TrackInfo>>.broadcast();
  final _subtitleTracksController =
      StreamController<List<TrackInfo>>.broadcast();
  final _videoTracksController = StreamController<List<TrackInfo>>.broadcast();
  final _specUpdatesController = StreamController<MediaPlaySpec?>.broadcast();

  final List<StreamSubscription> _subscriptions = [];

  /// 直播断流重连：退避计数 + 待执行的重开定时器；[_sessionEpoch] 用于作废
  /// 换台 / 停止之后才到期的旧重连。
  final LiveReconnectPolicy _liveReconnect = LiveReconnectPolicy();
  Timer? _reconnectTimer;
  int _sessionEpoch = 0;

  /// §56 错误致命性判定：mpv 的 error 级日志先待定，到期看位置有没有推进再决定。
  final PlaybackErrorGate _errorGate = PlaybackErrorGate();
  Timer? _errorConfirmTimer;

  final settingsApplication = PlayerSettingsApplication();
  Future<void>? _initialization;
  bool _nativeCreated = false;
  bool _disposed = false;
  bool _pauseIntent = false;
  bool _externalPlaybackPaused = false;
  bool _openingMedia = false;
  bool _awaitingOpenPosition = false;
  bool _sawOpenPosition = false;
  bool _hasOpenLiveFrame = false;
  static const _maxVodTailStep = Duration(seconds: 10);
  Duration _vodOpenStart = Duration.zero;
  Duration? _unconfirmedVodJump;
  bool _sawVodProgress = false;
  bool _nativeBuffering = false;
  final _pausedResume = PausedResumeWatchdog();
  String? _pausedTransportError;
  bool _resumeEarlyEof = false;
  _PausedResumeOpen? _resumeOpen;
  Timer? _resumeOpenDeadline;
  int _openEpoch = 0;
  String? _openedMediaUri;
  int? _seekEvidenceGeneration;
  final _seekRecovery = SeekRecoveryController();
  DashManifestInput? _dashInput;
  DashMpv? _dashMpv;

  Future<bool> _seekNative(Duration target, bool Function() current) async {
    final player = _player;
    final dash = _dashInput == null ? null : _dashMpv;
    if (dash == null) {
      await player.seek(target);
      return true;
    }
    final native = player.platform as NativePlayer;
    return dash.seek(
      () => native.seek(target, synchronized: false),
      current: () => identical(player, _player) && current(),
    );
  }

  @override
  ValueListenable<SeekRecoveryState> get seekRecovery => _seekRecovery;

  bool get isRecoveringPausedResume => _pausedResume.isArmed ||
      (_resumeOpen != null && !_resumeOpen!.failed);

  Duration? get failedPausedResumePosition {
    final recovery = _resumeOpen;
    return _status == PlaybackStatus.error && recovery != null &&
        recovery.failed && identical(_currentSpec, recovery.spec)
        ? recovery.position : null;
  }
  /// User pause intent survives buffering and source replacement.
  bool get isPlaybackPaused => _pauseIntent;

  bool get isExternalPlaybackPaused => _externalPlaybackPaused;

  bool get _acceptMediaEvents =>
      !_disposed &&
      _mpvOwnsPlayback &&
      _currentSpec != null &&
      !_openingMedia &&
      _resumeOpen?.failed != true &&
      !_externalPlaybackPaused;

  bool get _hasPendingSeek =>
      _seekRecovery.value.phase != SeekRecoveryPhase.idle;

  bool get _awaitingPausedLiveOpen =>
      _awaitingOpenPosition && _pauseIntent && _currentSpec?.isLive == true;

  // A paused live stream may never advance time or expose a positive duration.
  // Only native evidence for the opened path may certify its decoded frame.
  void _readPendingLiveEvidence() {
    final uri = _openedMediaUri;
    if (!_acceptMediaEvents || !_awaitingPausedLiveOpen || uri == null) return;
    unawaited(_readOpenedMediaEvidence(_sessionEpoch, _openEpoch, uri));
  }

  bool _isCurrentSession(int epoch) => !_disposed && epoch == _sessionEpoch;

  PlayerSettings get playbackSettings => settingsApplication.settings;

  late final hlsAds = HlsAdSession(
    analyzer: _adAnalyzer,
    position: () => _position,
    duration: () => _duration,
    ready: () => _adPlaybackReady && !_hasPendingSeek &&
        (_status == PlaybackStatus.playing || _status == PlaybackStatus.paused),
    canReturn: () => _adPlaybackReady,
    playing: () => !_pauseIntent && _status == PlaybackStatus.playing,
    isHls: () async => (await _adMediaProperty('file-format')).split(',').contains('hls'),
    seekable: () async => await _adMediaProperty('seekable') == 'yes',
    seek: _seekAdInterval,
  );

  // Both texture routes play the same opened VOD. While the alternate renderer
  // owns commands, mpv stays parked on that media and retains its demuxer facts.
  bool get _adPlaybackReady => !_disposed && !_externalPlaybackPaused &&
      !_awaitingOpenPosition && (_acceptMediaEvents || _route?.ready == true);

  Future<String> _adMediaProperty(String name) async {
    if (!_nativeCreated || !_adPlaybackReady) return '';
    final platform = _player.platform;
    if (platform is! NativePlayer) return '';
    final epoch = _sessionEpoch, open = _openEpoch;
    try {
      final value = await platform.getProperty(name).timeout(const Duration(seconds: 1));
      return _isCurrentSession(epoch) && open == _openEpoch ? value : '';
    } catch (_) {
      return '';
    }
  }
  Player get nativePlayer => _player;
  VideoController get videoController => _videoController;
  ValueListenable<int> get videoRevision => _videoRevision;

  bool get nextEpisodePreloadReady => _episodePreload?.ready == true;
  bool get nextEpisodePreloadPending => _episodePreload != null;

  bool get canPreloadNextEpisode =>
      _hasVideoController && _acceptMediaEvents && !_awaitingOpenPosition &&
      !_hasPendingSeek && _status == PlaybackStatus.playing &&
      _currentSpec?.isLive == false && _retiringPlayer == null && _preloadHasReserve;

  MpvEpisodePreload? preloadNextEpisode(MediaPlaySpec spec, int bufferMiB) {
    final from = _currentSpec;
    if (from == null || !canPreloadNextEpisode || _episodePreload != null ||
        spec.isLive || spec.url == from.url) return null;
    final uri = Uri.tryParse(spec.url);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) ||
        uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    return _episodePreload = MpvEpisodePreload._(
      from, spec, playbackSettings, bufferMiB,
    );
  }

  void cancelNextEpisodePreload([MpvEpisodePreload? owner]) {
    final warm = _episodePreload;
    if (warm == null || (owner != null && !identical(owner, warm))) return;
    _episodePreload = null;
    _retireEpisodePreload(warm);
  }

  bool get _watchSnapshotReady =>
      _nativeCreated &&
      _acceptMediaEvents &&
      _currentSpec?.isLive == false &&
      !_awaitingOpenPosition &&
      !_hasPendingSeek &&
      (_status == PlaybackStatus.playing || _status == PlaybackStatus.paused ||
          _status == PlaybackStatus.buffering || _status == PlaybackStatus.completed) &&
      !isVideoDisabled;

  /// Writes only the active mpv video plane, never the window, UI or subtitles.
  Future<bool> writeWatchSnapshot(String filePath, bool Function() ownsRecord) async {
    final uri = _openedMediaUri;
    if (!_watchSnapshotReady || uri == null) {
      return false;
    }
    final platform = _player.platform;
    if (platform is! NativePlayer) return false;
    final session = _sessionEpoch;
    final open = _openEpoch;
    final seek = _seekRecovery.value.generation;
    bool current() =>
        ownsRecord() && _watchSnapshotReady &&
        _isCurrentSession(session) &&
        open == _openEpoch &&
        seek == _seekRecovery.value.generation;

    return _writeWatchSnapshot(platform, uri, filePath, current);
  }

  static Future<bool> _writeWatchSnapshot(
    NativePlayer native,
    String uri,
    String filePath,
    bool Function() current,
  ) async {
    Future<String> read(String name) =>
        native.getProperty(name, waitForInitialization: false);
    try {
      if (!_sameSnapshotMediaPath(uri, await read('path')) || !current()) {
        return false;
      }
      if (await read('seeking') != 'no' || !current()) return false;
      // Width/height stream events can arrive during open and be discarded.
      // Read the current decoder, not the dimensions cached by those events.
      if ((int.tryParse(await read('width')) ?? 0) <= 0 || !current()) {
        return false;
      }
      if (await read('current-tracks/video/albumart') == 'yes' || !current() ||
          await read('current-tracks/video/image') == 'yes' || !current()) {
        return false;
      }
      // Encode the video plane in mpv rather than converting full-resolution
      // pixels in Dart while the exit is waiting.
      await native.command(['screenshot-to-file', filePath, 'video'],
          waitForInitialization: false);
      return current();
    } catch (_) {
      return false;
    }
  }

  static bool _sameSnapshotMediaPath(String expected, String actual) {
    if (expected == actual) return true;
    if (!Platform.isWindows) return false;

    // libmpv may return an extended-length Windows path even when Media.uri
    // has normalized the same local file to a slash-separated drive path.
    String localPath(String value) {
      final path = value.replaceAll('/', r'\');
      if (path.startsWith(r'\\?\UNC\')) return r'\\' + path.substring(8);
      return path.startsWith(r'\\?\') ? path.substring(4) : path;
    }

    final a = localPath(expected);
    final b = localPath(actual);
    return p.windows.isAbsolute(a) &&
        p.windows.isAbsolute(b) &&
        !p.windows.isRootRelative(a) &&
        !p.windows.isRootRelative(b) &&
        p.windows.equals(a, b);
  }

  /// 当前是否关闭视频输出（mpv `vid=no`）；引擎未初始化或回读失败时为 false。
  bool get isVideoDisabled {
    if (!_nativeCreated || !_mpvOwnsPlayback) return false;
    try {
      return _player.state.track.video.id == 'no';
    } catch (_) {
      return false;
    }
  }

  NativePlayer? get _videoBrightnessTarget {
    if (!_nativeCreated ||
        !_acceptMediaEvents ||
        _status == PlaybackStatus.error ||
        _dimensions.width <= 0 ||
        _dimensions.height <= 0 ||
        isVideoDisabled) {
      return null;
    }
    final platform = _player.platform;
    return platform is NativePlayer ? platform : null;
  }

  static Future<double?> _readMpvBrightness(NativePlayer native) async {
    final value = double.tryParse(await native.getProperty(
      'brightness',
      waitForInitialization: false,
    ));
    return value != null &&
            value.isFinite &&
            value >= PlayerSettings.minPicture &&
            value <= PlayerSettings.maxPicture
        ? value
        : null;
  }

  bool _canAdjustVideoBrightness(int session, int open) =>
      _isCurrentSession(session) &&
      open == _openEpoch &&
      _videoBrightnessTarget != null;

  /// Reads the active mpv video adjustment, not the saved preference.
  Future<int?> readVideoBrightness() async {
    final native = _videoBrightnessTarget;
    if (native == null) return null;
    final session = _sessionEpoch;
    final open = _openEpoch;
    try {
      final value = await _readMpvBrightness(native);
      return _canAdjustVideoBrightness(session, open) ? value?.round() : null;
    } catch (error) {
      if (_canAdjustVideoBrightness(session, open)) {
        _recentLogs.add('[video-brightness] $error');
      }
      return null;
    }
  }

  /// Sets only the runtime mpv video property. Returns its confirmed value.
  Future<int?> setVideoBrightness(int value) =>
      _updateVideoBrightness((_) => value);

  Future<int?> stepVideoBrightness(int delta) =>
      _updateVideoBrightness((value) => value + delta);

  Future<int?> _updateVideoBrightness(int Function(int) update) {
    final native = _videoBrightnessTarget;
    if (native == null) return Future.value(null);
    final session = _sessionEpoch;
    final open = _openEpoch;
    bool current() => _canAdjustVideoBrightness(session, open);

    final result = _brightnessWrites.then((_) async {
      if (!current()) return null;
      try {
        final previous = await _readMpvBrightness(native);
        if (previous == null || !current()) return null;
        final desired = update(previous.round())
            .clamp(PlayerSettings.minPicture, PlayerSettings.maxPicture);
        if (desired == previous) return desired;
        await native.setProperty(
          'brightness',
          '$desired',
          waitForInitialization: false,
        );
        // media_kit does not surface mpv's write return code.
        final actual = await _readMpvBrightness(native);
        if (!current()) return null;
        if (actual == desired) return desired;
        _recentLogs.add('[video-brightness] expected $desired, read $actual');
      } catch (error) {
        if (current()) _recentLogs.add('[video-brightness] $error');
      }
      return null;
    });
    _brightnessWrites = result.then<void>((_) {});
    return result;
  }

  /// 读取引擎（mpv）版本字符串，用于关于页的运行环境展示。
  ///
  /// 只读诊断信息；引擎未初始化或回读失败时返回 null（调用方显示不可用，不猜值）。
  Future<String?> readEngineVersion() async {
    if (!_mpvOwnsPlayback) return null;
    final epoch = _sessionEpoch;
    try {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        final version = await platform.getProperty('mpv-version');
        return _isCurrentSession(epoch) ? version : null;
      }
    } catch (_) {
      // 引擎未初始化（late 字段未赋值）或原生回读失败：返回 null
    }
    return null;
  }

  @override
  Future<void> initialize() {
    if (_disposed) return Future<void>.error(StateError('播放器已关闭'));
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      MediaKit.ensureInitialized();
      MpvProxyEnvironment.prepare();
      _player = Player(configuration: playerConfiguration);
      _nativeCreated = true;
      _videoController = _playbackVideoController(_player, playbackSettings);
      _hasVideoController = true;
      _bindNativeStreams();
      await _observeNativeSeekCompletion();
      await settingsApplication.attach(MpvSettingsTarget(_player));
      // ④：显式钉住网络连接超时（mpv 默认即 60s）——直播源失联时保证约 60s
      // 内进入错误态并可诊断，而不是无限等待；个别发行版 / 配置可能覆写该值。
      try {
        final platform = _player.platform;
        if (platform is NativePlayer) {
          await platform.setProperty('network-timeout', '60');
        }
      } catch (_) {
        // 属性不可用时不影响播放主链路。
      }
    } catch (_) {
      settingsApplication.initializationFailed();
      rethrow;
    }
  }

  /// Changes for a new media session or a real reopen, never for buffering.
  (int, int) get decodeSessionIdentity => (_sessionEpoch, _openEpoch);

  Stream<OsdMediaMetrics> watchOsdMetrics(OsdMetricSelection selection) =>
      _OsdObserver(this, selection).stream;

  /// §50 读取实际解码状态（hwdec-current / 编码 / 分辨率）。
  ///
  /// Unavailable properties are unknown, not evidence of software decoding.
  Future<DecodeDiagnostics?> readDecodeDiagnostics() async {
    if (!_mpvOwnsPlayback || _disposed || isVideoDisabled) return null;
    final identity = decodeSessionIdentity;
    try {
      final platform = _player.platform;
      if (platform is! NativePlayer) return null;
      final diagnostics = DecodeDiagnostics(
        requested: playbackSettings.hwdec,
        current: (await platform.getProperty('hwdec-current')).trim(),
        codec: (await platform.getProperty('video-codec')).trim(),
        width: int.tryParse(await platform.getProperty('width')) ?? 0,
        height: int.tryParse(await platform.getProperty('height')) ?? 0,
      );
      return !_disposed &&
              _mpvOwnsPlayback &&
              !isVideoDisabled &&
              identity == decodeSessionIdentity
          ? diagnostics
          : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> applyPlaybackSettings(PlayerSettings settings) {
    final previous = playbackSettings;
    final applied = settingsApplication.update(settings);
    if (_disposed) return applied;
    final prevNeedsUpscale = previous.videoEnhancement.requiresUpscaledOutput(previous.anime4k);
    final nextNeedsUpscale = playbackSettings.videoEnhancement.requiresUpscaledOutput(playbackSettings.anime4k);
    final shaderChanged = previous.anime4k != playbackSettings.anime4k ||
        previous.videoEnhancement.superResolution != playbackSettings.videoEnhancement.superResolution ||
        !listEquals(previous.videoEnhancement.customShaderPaths, playbackSettings.videoEnhancement.customShaderPaths);
    if ((prevNeedsUpscale != nextNeedsUpscale || (nextNeedsUpscale && shaderChanged)) &&
        _hasVideoController) {
      unawaited(applied.then((_) => _syncAnimeOutput()));
    }
    final hadSplice = _hlsFile != null;
    hlsAds.configure(playbackSettings);
    final modeChanged = previous.hlsAdMode != playbackSettings.hlsAdMode;
    if ((modeChanged || hadSplice && previous.browserHeaders != playbackSettings.browserHeaders) &&
        _currentSpec != null && !_currentSpec!.isLive && isHlsProbeCandidate(_currentSpec!.url)) {
      _hlsRefreshPending = hadSplice || playbackSettings.hlsAdMode == HlsAdMode.autoSkip;
      return applied.then((_) => _applyPendingHlsMode());
    }
    return applied;
  }

  // media_kit_video sets its surface to the stream size on videoParams changes.
  // Apply our override after that update, including on a warm player handoff.
  Future<void> _syncAnimeOutput() async {
    if ((!Platform.isWindows && !Platform.isMacOS) ||
        !_hasVideoController ||
        _disposed) {
      return;
    }
    final controller = _videoController;
    try {
      await Future<void>.delayed(Duration.zero);
      if (_disposed || controller != _videoController) return;
      final params = _player.state.videoParams;
      final rotated = params.rotate == 90 || params.rotate == 270;
      final needsUpscale = playbackSettings.videoEnhancement
          .requiresUpscaledOutput(playbackSettings.anime4k);
      final size = !needsUpscale ||
              settingsApplication.state.failures.containsKey('glsl-shaders')
          ? null
          : animeOutputSize((rotated ? params.dh : params.dw) ?? 0,
              (rotated ? params.dw : params.dh) ?? 0);
      await controller.setSize(width: size?.$1, height: size?.$2);
    } catch (_) {
      if (!_disposed) _recentLogs.add('[video] 超分输出尺寸调整失败');
    }
  }

  Future<void> _refreshVideoColorInfo() async {
    if (_disposed || !_nativeCreated) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) {
      final params = _player.state.videoParams;
      final parsed = VideoColorInfo.fromMpvParams(
        colormatrix: params.colormatrix,
        pixelFormat: params.pixelformat,
      );
      if (!_disposed && videoColorInfoNotifier.value != parsed) {
        videoColorInfoNotifier.value = parsed;
      }
      return;
    }
    try {
      final values = await Future.wait<String>([
        platform.getProperty('video-params/primaries').catchError((_) => ''),
        platform.getProperty('video-params/gamma').catchError((_) => ''),
        platform.getProperty('video-params/colormatrix').catchError((_) => ''),
        platform.getProperty('video-params/sig-peak').catchError((_) => ''),
        platform.getProperty('video-params/pixelformat').catchError((_) => ''),
        platform.getProperty('video-codec').catchError((_) => ''),
      ]);
      if (_disposed) return;
      final parsed = VideoColorInfo.fromMpvParams(
        primaries: values[0],
        gamma: values[1],
        colormatrix: values[2],
        sigPeak: values[3],
        pixelFormat: values[4],
        codecName: values[5],
      );
      if (videoColorInfoNotifier.value != parsed) {
        videoColorInfoNotifier.value = parsed;
      }
    } catch (_) {}
  }

  void _bindNativeStreams() {
    _subscriptions.add(_player.stream.videoParams.listen((_) {
      if ((Platform.isWindows || Platform.isMacOS) &&
          _hasVideoController &&
          playbackSettings.videoEnhancement
              .requiresUpscaledOutput(playbackSettings.anime4k)) {
        unawaited(_syncAnimeOutput());
      }
      unawaited(_refreshVideoColorInfo());
    }));
    if ((Platform.isWindows || Platform.isMacOS) &&
        _hasVideoController &&
        playbackSettings.videoEnhancement
            .requiresUpscaledOutput(playbackSettings.anime4k)) {
      unawaited(_syncAnimeOutput());
    }
    _subscriptions.add(
      _player.stream.playing.listen((playing) {
        if (!_acceptMediaEvents || _awaitingOpenPosition) return;
        if (_status != PlaybackStatus.error && (!_nativeBuffering || _pauseIntent)) {
          _updateStatus(playing && !_pauseIntent
              ? PlaybackStatus.playing : PlaybackStatus.paused);
        }
      }),
    );

    _subscriptions.add(
      _player.stream.buffering.listen((buffering) {
        if (!_acceptMediaEvents) return;
        _nativeBuffering = buffering;
        if (buffering && _status != PlaybackStatus.error && !_pauseIntent) {
          _updateStatus(PlaybackStatus.buffering);
        } else if (!buffering &&
            !_awaitingOpenPosition &&
            _status == PlaybackStatus.buffering) {
          _updateStatus(_pauseIntent
              ? PlaybackStatus.paused
              : PlaybackStatus.playing);
        }
        if (!buffering) _confirmOpenPosition();
        if (!buffering && _pauseIntent) {
          unawaited(_readSettledSeekPosition());
          _readPendingLiveEvidence();
        }
      }),
    );

    _subscriptions.add(
      _player.stream.completed.listen((completed) {
        if (!_acceptMediaEvents || _hasPendingSeek) return;
        if (completed) {
          if (_deferPrematureResumeEof()) return;
          if (_resumeOpen != null) return; // wait for recovery evidence/deadline
          _clearPausedResume();
          // 直播没有「播完」：EOF 即断流，优先自动重连。
          if (_scheduleLiveReconnect()) return;
          if (_currentSpec?.isLive == false) {
            if (_status == PlaybackStatus.error) return;
            if (!_canCompleteVod) {
              final reason = _errorGate.pending ??
                  'VOD ended before playback reached the end';
              _cancelErrorConfirm();
              _commitError(reason);
              return;
            }
          }
          _updateStatus(PlaybackStatus.completed);
        }
      }),
    );

    _subscriptions.add(
      _player.stream.position.listen(_publishPosition),
    );

    _subscriptions.add(
      _player.stream.duration.listen(_publishDuration),
    );

    _subscriptions.add(
      _player.stream.buffer.listen((buf) {
        if (!_acceptMediaEvents) return;
        _buffer = buf;
        _pausedResume.observe(position: _position, buffer: buf);
        _bufferController.add(buf);
        _cancelPreloadWithoutReserve();
      }),
    );

    _subscriptions.add(
      _player.stream.volume.listen((vol) {
        if (_disposed || !_mpvOwnsPlayback) return;
        _volume = vol;
        _volumeController.add(vol);
      }),
    );

    _subscriptions.add(
      _player.stream.rate.listen((r) {
        if (_disposed || !_mpvOwnsPlayback) return;
        _rate = r;
        _rateController.add(r);
      }),
    );

    _subscriptions.add(
      _player.stream.width.listen((w) {
        if (!_acceptMediaEvents) return;
        if (_awaitingPausedLiveOpen) {
          // Player.state may still contain the other dimension of the old file.
          _readPendingLiveEvidence();
          return;
        }
        _dimensions =
            VideoDimensions(width: w ?? 0, height: _player.state.height ?? 0);
        _dimensionsController.add(_dimensions);
      }),
    );

    _subscriptions.add(
      _player.stream.height.listen((h) {
        if (!_acceptMediaEvents) return;
        if (_awaitingPausedLiveOpen) {
          // Player.state may still contain the other dimension of the old file.
          _readPendingLiveEvidence();
          return;
        }
        _dimensions =
            VideoDimensions(width: _player.state.width ?? 0, height: h ?? 0);
        _dimensionsController.add(_dimensions);
      }),
    );

    _subscriptions.add(
      _player.stream.tracks.listen(_publishNativeTracks),
    );

    _subscriptions.add(
      _player.stream.track.listen((track) {
        if (!_acceptMediaEvents) return;
        _audioTracks = markTrackSelection(_audioTracks, track.audio.id);
        _audioTracksController.add(_audioTracks);
        unawaited(() async {
          try {
            await _refreshSubtitleTracks();
            await _restoreTrackPreferences();
          } catch (_) {
            _recentLogs.add('[track-preference] 恢复轨道偏好失败');
          }
        }());
      }),
    );

    _subscriptions.add(
      _player.stream.log.listen((log) {
        if (_disposed || !_mpvOwnsPlayback) return;
        _recentLogs.add('[${log.level}] ${log.text}');
        _observeProxyTlsFailure(log.text);
        _observeStartupHttpFailure(log.text);
      }),
    );

    _subscriptions.add(
      _player.stream.error.listen((err) {
        if (_disposed ||
            !_mpvOwnsPlayback ||
            _externalPlaybackPaused ||
            _currentSpec == null ||
            err.isEmpty) {
          return;
        }
        if (_hasPendingSeek) {
          _recentLogs.add('[seek-error] $err');
          return;
        }
        // 解码器/缓存降级：mpv 会自动回退继续播放，不能当播放失败（否则「报错但视频正常」）。
        if (isBenignPlaybackError(err)) {
          _recentLogs.add('[benign] 解码/缓存降级，mpv 自动回退，不视为播放失败：$err');
          return;
        }
        _recentLogs.add('[error] $err');
        if (_status == PlaybackStatus.error || _reconnectTimer != null) return;
        _observeProxyTlsFailure(err);
        _observeStartupHttpFailure(err);
        final wait = _errorGate.onError(err,
            position: _position,
            mediaOpened: _duration > Duration.zero || _dimensions.width > 0);
        if (wait == null) return;
        final epoch = _sessionEpoch;
        _errorConfirmTimer?.cancel();
        _errorConfirmTimer = Timer(wait, () {
          _errorConfirmTimer = null;
          if (_disposed || epoch != _sessionEpoch) return;
          final fatal = _errorGate.resolve(position: _position);
          if (fatal == null) {
            _recentLogs.add('[nonfatal] 报错后播放仍在推进，按可恢复处理：$err');
            return;
          }
          _commitError(fatal);
        });
      }),
    );
  }

  void _publishNativeTracks(Tracks tracks) {
    if (!_acceptMediaEvents) return;
    _audioTracks = tracks.audio.map((track) => TrackInfo(
      id: track.id, type: TrackType.audio, title: track.title,
      language: track.language,
      isSelected: track.id == _player.state.track.audio.id,
    )).toList();
    _audioTracksController.add(_audioTracks);
    _videoTracks = tracks.video.where((track) => track.id != 'auto' &&
        track.id != 'no').map((track) => TrackInfo(
      id: track.id, type: TrackType.video, title: track.title,
      language: track.language,
      isSelected: track.id == _player.state.track.video.id,
    )).toList();
    _videoTracksController.add(_videoTracks);
    unawaited(_refreshSubtitleTracks()
        .then((_) => _restoreTrackPreferences())
        .catchError((Object _) {
      _recentLogs.add('[track-preference] 恢复轨道偏好失败');
    }));
  }

  Duration get _vodTail => _duration - Duration(
      milliseconds: (_duration.inMilliseconds ~/ 20).clamp(250, 4000));

  bool get _canCompleteVod => !_awaitingOpenPosition && _sawVodProgress &&
      (_duration <= Duration.zero || _position >= _vodTail);

  bool _acceptVodPosition(Duration position) {
    final previous = _awaitingOpenPosition && _position < _vodOpenStart
        ? _vodOpenStart : _position;
    final seek = _hasPendingSeek ? _seekRecovery.value.targetPosition : null;
    final requested = seek != null &&
        (position - seek).abs() <= const Duration(seconds: 4);
    if (!requested && position - previous > _maxVodTailStep) {
      if (_duration > Duration.zero && position >= _vodTail) return false;
      if (_duration <= Duration.zero) {
        final jump = _unconfirmedVodJump;
        if (jump == null || position <= jump ||
            position - jump > _maxVodTailStep) {
          _unconfirmedVodJump = position;
          return false;
        }
      }
    }
    _unconfirmedVodJump = null;
    if (position > previous) _sawVodProgress = true;
    return true;
  }

  void _publishPosition(Duration position) {
    if (!_acceptMediaEvents) return;
    final resume = _resumeOpen;
    if (resume != null && position < resume.position) return;
    if (_currentSpec?.isLive == false && !_acceptVodPosition(position)) return;
    _pausedResume.observe(position: position, buffer: _buffer);
    _position = position;
    _sawOpenPosition = true;
    _confirmOpenPosition();
    _readPendingLiveEvidence();
    final generation = _seekEvidenceGeneration;
    if (generation != null) {
      if (_pauseIntent && _player.platform is NativePlayer) {
        // A paused time-pos preview is not proof that native seeking settled.
        unawaited(_readSettledSeekPosition());
      } else {
        _seekRecovery.onPosition(position,
            generation: generation,
            isPaused: _pauseIntent,
            isBuffering: _nativeBuffering);
      }
    }
    _liveReconnect.onPosition(position);
    _errorGate.onPosition(position);
    _positionController.add(position);
    if (!_pauseIntent) hlsAds.onPosition();
    if (_hlsRefreshPending) _resumeHlsModeChange();
    _startCacheEvidence();
    _cancelPreloadWithoutReserve();
    if (_status == PlaybackStatus.error && _errorGate.recovered(position)) {
      _recentLogs.add('[recover] 错误后播放继续推进，已解除错误态');
      _currentError = null;
      _errorController.add(null);
      _updateStatus(_pauseIntent ? PlaybackStatus.paused : PlaybackStatus.playing);
    }
  }

  void _publishDuration(Duration duration) {
    if (!_acceptMediaEvents) return;
    _duration = duration;
    _durationController.add(duration);
    final jump = _unconfirmedVodJump;
    if (duration > Duration.zero && jump != null) {
      _unconfirmedVodJump = null;
      _publishPosition(jump);
    }
    _confirmOpenPosition();
  }

  void _confirmOpenPosition() {
    final hasMedia = _duration > Duration.zero ||
        (_awaitingPausedLiveOpen
            ? _hasOpenLiveFrame
            : _position > Duration.zero);
    if (!_awaitingOpenPosition || !_sawOpenPosition || !hasMedia) return;
    if (_resumeOpen case final resume?) {
      if (_nativeBuffering || (!_pauseIntent &&
          _position - resume.position < const Duration(milliseconds: 200))) return;
      _clearPausedResume();
      if (_pauseIntent) _pausedResume.paused();
    }
    _awaitingOpenPosition = false;
    if (_hlsRefreshPending) _resumeHlsModeChange();
    _refreshTimelineThumbnail();
    if (!_nativeBuffering && _status != PlaybackStatus.error) {
      _updateStatus(_pauseIntent ? PlaybackStatus.paused : PlaybackStatus.playing);
    }
    _startCacheEvidence();
  }

  /// 确认致命错误：直播先走断流重连，其余锁存为错误态（错误面板 / 自动换线据此工作）。
  void _commitError(String err) {
    final spec = _currentSpec;
    if (_disposed ||
        !_mpvOwnsPlayback ||
        _externalPlaybackPaused ||
        _hasPendingSeek ||
        spec == null) {
      return;
    }
    if (_resumeOpen case final resume?) {
      if (!resume.failed) _failPausedResume(resume, err);
      return;
    }
    if (_deferPausedTransportError(spec, err)) return;
    if (_pausedResume.isArmed && _canMonitorPausedVod(spec) &&
        _isPausedTransportError(err)) {
      // An error during the resume window is corroboration, not a second retry.
      _pausedTransportError = err;
      return;
    }
    if (_scheduleLiveReconnect()) return;
    final retryHttp = _canRetryDirectAfterProxyHttpFailure(spec, err)
        ? _startupHttpStatus : null;
    if (retryHttp != null ||
        _proxyTlsFailure && _canRetryDirectAfterProxyTlsFailure(spec)) {
      _directProxyRetrySpec = spec;
      final epoch = _sessionEpoch;
      _recentLogs.add(retryHttp == null
          ? '[proxy-fallback] 系统代理 TLS 连接失败，同一地址直连重试一次'
          : '[proxy-fallback] 沿用原策略的代理起播返回 HTTP $retryHttp，同一地址直连重试一次');
      unawaited(_open(spec, sessionEpoch: epoch).catchError((Object error) {
        if (!_isCurrentSession(epoch)) return;
        _currentError = '$error';
        _errorController.add(_currentError);
        _updateStatus(PlaybackStatus.error);
      }));
      return;
    }
    // 传输中断（清单/分段没读全）多为瞬时问题：同一地址先自动重开一次，再判失败。
    if (_shouldSoftRetry(spec, err)) {
      _softRetrySpec = spec;
      // Snapshot before _open clears media evidence. Keep the original start
      // if this session never confirmed a position.
      final resumePosition =
          !spec.isLive && !_awaitingOpenPosition && !_position.isNegative
              ? _position
              : null;
      final epoch = _sessionEpoch;
      _recentLogs.add('[retry] 传输中断，同一地址自动重开一次：$err');
      final reopening =
          _open(spec, resumePosition: resumePosition, sessionEpoch: epoch);
      unawaited(reopening.catchError((Object error) {
        if (!_isCurrentSession(epoch)) return;
        _currentError = '$error';
        _errorController.add(_currentError);
        _updateStatus(PlaybackStatus.error);
      }));
      return;
    }
    final httpStatus = _startupHttpStatus;
    final openFailure = err.toLowerCase();
    if (_unopenedVod && httpStatus != null &&
        (openFailure.contains('failed to open') ||
            openFailure.contains('could not open')) &&
        (!err.contains('://') || err.contains(spec.url))) {
      err = 'HTTP $httpStatus${_usingOutboundProxy ? '（代理线路）' : ''}: $err';
    }
    _currentError = err;
    _errorController.add(err);
    _updateStatus(PlaybackStatus.error);
  }

  bool get _unopenedVod => _currentSpec?.isLive == false &&
      _awaitingOpenPosition && _duration == Duration.zero &&
      _position == Duration.zero &&
      _dimensions.width == 0 && _dimensions.height == 0;

  void _observeStartupHttpFailure(String message) {
    if (!_unopenedVod || _externalPlaybackPaused || _hasPendingSeek) return;
    final text = message.replaceAll(RegExp(r'https?://\S+'), '');
    final match = RegExp(
      r'\bHTTP(?: error|/\d(?:\.\d+)?)?\s+([45]\d\d)\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (match != null) _startupHttpStatus = int.parse(match.group(1)!);
  }

  void _observeProxyTlsFailure(String message) {
    final spec = _currentSpec;
    if (spec == null || !_canRetryDirectAfterProxyTlsFailure(spec)) return;
    if (RegExp(r'\bHTTP(?: error|/\d(?:\.\d)?)\s+[45]\d\d\b',
            caseSensitive: false).hasMatch(message)) {
      _proxyHttpFailure = true;
      return;
    }
    // Some builds log the handshake failure as a warning, then emit only a
    // generic open error. A warning alone must never reopen healthy playback.
    if (shouldRetryDirectAfterSystemProxyTlsFailure(
      error: message,
      isHttps: true,
      hasSystemProxy: _usingSystemProxy,
      explicitProxy: HttpClientFactory.hasExplicitOutboundProxy,
    )) {
      _proxyTlsFailure = true;
    }
  }

  bool _canRetryDirectAfterProxyTlsFailure(MediaPlaySpec spec) {
    final uri = Uri.tryParse(spec.url);
    return !spec.isLive &&
        _usingSystemProxy &&
        !_proxyHttpFailure &&
        !HttpClientFactory.hasExplicitOutboundProxy &&
        !identical(_directProxyRetrySpec, spec) &&
        _duration == Duration.zero && _dimensions.width == 0 &&
        _position == Duration.zero &&
        uri?.isScheme('https') == true &&
        uri!.path.toLowerCase().endsWith('.m3u8');
  }

  bool _canRetryDirectAfterProxyHttpFailure(MediaPlaySpec spec, String error) {
    final status = _startupHttpStatus;
    final retryableStatus = status == 403 || status == 404 ||
        status != null && status >= 500 && status <= 599;
    if (!retryableStatus || !_unopenedVod || !_usingOutboundProxy ||
        HttpClientFactory.hasExplicitOutboundProxy ||
        identical(_directProxyRetrySpec, spec)) {
      return false;
    }
    final uri = Uri.tryParse(spec.url);
    if (uri?.isScheme('https') != true ||
        !uri!.path.toLowerCase().endsWith('.m3u8')) {
      return false;
    }
    if (error.contains('://') && !error.contains(spec.url)) {
      return false;
    }
    final text = error.toLowerCase().replaceAll(RegExp(r'https?://\S+'), '');
    return text.contains('failed to open') || text.contains('could not open') ||
        RegExp(r'\bhttp(?: error|/\d(?:\.\d+)?)?\s+[45]\d\d\b').hasMatch(text);
  }

  /// 是否值得「同一地址再开一次」：只针对传输中断，且每个会话只做一次。
  bool _shouldSoftRetry(MediaPlaySpec spec, String err) {
    if (identical(_softRetrySpec, spec)) return false;
    final text = err.toLowerCase();
    return text.contains('stream ends prematurely') || text.contains('ffurl_read');
  }

  void _cancelErrorConfirm() {
    _errorConfirmTimer?.cancel();
    _errorConfirmTimer = null;
    _errorGate.reset();
  }

  /// 直播会话断流时按退避策略安排重开；返回 false 表示非直播或重试已用尽。
  bool _scheduleLiveReconnect() {
    final spec = _currentSpec;
    if (_disposed || _externalPlaybackPaused || spec == null || !spec.isLive) {
      return false;
    }
    if (_reconnectTimer != null) return true;
    final delay = _liveReconnect.nextDelay();
    if (delay == null) return false;
    final epoch = _sessionEpoch;
    _recentLogs.add('[reconnect] 直播断流，${delay.inSeconds}s 后第 '
        '${_liveReconnect.attempts} 次重连');
    _updateStatus(PlaybackStatus.buffering);
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      if (_disposed || epoch != _sessionEpoch || _currentSpec != spec) return;
      unawaited(_open(spec).catchError((Object error) {
        if (epoch != _sessionEpoch) return;
        if (!_scheduleLiveReconnect()) {
          _currentError = '$error';
          _errorController.add(_currentError);
          _updateStatus(PlaybackStatus.error);
        }
      }));
    });
    return true;
  }

  void _cancelLiveReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _liveReconnect.reset();
  }

  Future<void> _applyPlaybackProxy(String url, bool Function() current) async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    while (current()) {
      final revision = HttpClientFactory.outboundProxyRevision;
      final explicit = HttpClientFactory.hasExplicitOutboundProxy;
      final system = explicit ? null : _systemProxy();
      final proxy = _mpvProxyFor(url, systemProxy: () => system,
          forceDirect: !explicit && _directProxyRetrySpec != null &&
              identical(_directProxyRetrySpec, _currentSpec));
      final applied = await _setMpvMediaProxy(platform, proxy, strict: explicit);
      if (!current()) return;
      if (revision != HttpClientFactory.outboundProxyRevision) continue;
      _usingSystemProxy = applied && system?.isNotEmpty == true;
      _usingOutboundProxy = applied;
      hlsAds.setDirectRoute(!explicit && proxy?.isEmpty == true);
      _recentLogs.add('[network] ${applied ? '代理' : proxy?.isEmpty == true ? '直连' : '原生默认'}');
      return;
    }
  }

  Future<void> _applySessionStreamProperties(MediaPlaySpec spec, int epoch) async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    final properties = sessionStreamProperties(
      isLive: spec.isLive, url: _hlsFile?.path ?? spec.url,
      cacheSecs: playbackSettings.cacheSecs,
    );
    _cacheBudget = int.parse(properties['demuxer-max-bytes']!);
    for (final entry in properties.entries) {
      if (!_isCurrentSession(epoch)) return;
      try {
        await platform.setProperty(entry.key, entry.value);
      } catch (_) {
        // 个别 mpv 构建不支持某属性：保持默认，不影响播放主链路。
      }
    }
  }

  void _resetMediaEvidence() {
    _clearTimelineThumbnail();
    _timelineMedia = null;
    _hlsRefreshPending = false;
    _retirePlaylist();
    hlsAds.useSplice(null);
    _clearCacheEvidence();
    _proxyTlsFailure = false;
    _proxyHttpFailure = false;
    _usingOutboundProxy = false;
    _startupHttpStatus = null;
    cancelSeekRecovery();
    _subtitleChoice++;
    _subtitleAutoFallback = false;
    _sourceSubtitleIds.clear();
    _localSubtitlePaths.clear();
    _subtitleCodec = null;
    _openingMedia = true;
    _awaitingOpenPosition = true;
    _sawOpenPosition = false;
    _hasOpenLiveFrame = false;
    _openedMediaUri = null;
    _unconfirmedVodJump = null;
    _sawVodProgress = false;
    _vodOpenStart =
        _resumeOpen?.position ?? _currentSpec?.startPosition ?? Duration.zero;
    _nativeBuffering = false;
    _position = _resumeOpen?.position ?? Duration.zero;
    _duration = _resumeOpen?.duration ?? Duration.zero;
    _buffer = Duration.zero;
    _dimensions = const VideoDimensions();
    _audioTracks = [];
    _subtitleTracks = [];
    _videoTracks = [];
    _positionController.add(_position);
    _durationController.add(_duration);
    _bufferController.add(_buffer);
    _dimensionsController.add(_dimensions);
    _audioTracksController.add(_audioTracks);
    _subtitleTracksController.add(_subtitleTracks);
    _videoTracksController.add(_videoTracks);
    _updateStatus(PlaybackStatus.buffering);
  }

  Future<void> _open(
    MediaPlaySpec spec, {
    Duration? resumePosition,
    bool? play,
    int? sessionEpoch,
  }) async {
    final epoch = sessionEpoch ?? _sessionEpoch;
    if (!_isCurrentSession(epoch) || !_mpvOwnsPlayback || _externalPlaybackPaused) return;
    final openEpoch = ++_openEpoch;
    _pendingSubtitleSelection = _subtitleSelection;
    _cancelErrorConfirm();
    _restoredTrackTypes.clear();
    _resetMediaEvidence();
    if (resumePosition != null) _vodOpenStart = resumePosition;
    late final String openedUri;
    DashManifestInput? prepared;
    bool current() => _isCurrentSession(epoch) && openEpoch == _openEpoch &&
        _mpvOwnsPlayback && !_externalPlaybackPaused;
    try {
      final attaching = _localSubtitles.pending;
      if (attaching != null) {
        await attaching;
        if (!_isCurrentSession(epoch) || openEpoch != _openEpoch) return;
      }
      if (_volumeNeedsSync) {
        await _player.setVolume(_volume);
        if (!_isCurrentSession(epoch) || openEpoch != _openEpoch) return;
        _volumeNeedsSync = false;
      }
      _usingSystemProxy = false;
      final start = resumePosition ?? spec.startPosition;
      final platform = _player.platform;
      if ((spec.isLive || start == null || start.inMilliseconds == 0) &&
          platform is NativePlayer) {
        // media_kit only writes non-null start values; mpv retains the previous one.
        await platform.setProperty('start', 'none');
        if (!_isCurrentSession(epoch) || openEpoch != _openEpoch) return;
      }
      await _applyPlaybackProxy(spec.url,
          () => _isCurrentSession(epoch) && openEpoch == _openEpoch);
      if (!_isCurrentSession(epoch) || openEpoch != _openEpoch) return;
      var media = await _prepareHlsMedia(spec, resumePosition, epoch, openEpoch);
      if (media == null || !_isCurrentSession(epoch) || openEpoch != _openEpoch) return;
      if (!_usingOutboundProxy && !HttpClientFactory.hasExplicitOutboundProxy &&
          platform is NativePlayer && !spec.isLive && _hlsFile == null &&
          DashManifestInput.candidate(spec.url)) {
        prepared = await DashManifestInput.prepare(
            spec.url, media.httpHeaders ?? const {});
        if (!current()) return;
        if (prepared != null) {
          _dashMpv ??= DashMpv.forPlayer(platform);
          media = Media(prepared.uri.toString(),
              httpHeaders: media.httpHeaders, start: media.start);
        }
      }
      final dash = _dashMpv;
      if (_dashInput != null) {
        await dash!.drain();
        if (!current()) return;
      }
      if (dash != null) {
        await dash.configure(prepared != null);
        if (!current()) return;
      }
      await _applySessionStreamProperties(spec, epoch);
      if (!current()) return;
      final previous = _dashInput;
      final input = _dashInput = prepared;
      prepared = null;
      if (previous != null) unawaited(previous.close());
      openedUri = media.uri;
      _timelineMedia = media;
      _openedMediaUri = openedUri;
      // A VOD retry follows user intent at dispatch, even if it changed during
      // preparation. Live reconnect retains its existing autoplay behavior.
      if (input == null) {
        await _player.open(media, play: spec.isLive ? (play ?? true) : !_pauseIntent);
      } else {
        final native = platform as NativePlayer;
        final opened = media;
        try {
          await dash!.open(openedUri, () async {
            if (current()) {
              await native.open(opened, play: !_pauseIntent, synchronized: false);
            }
          });
        } catch (_) {
          if (identical(_dashInput, input)) _dashInput = null;
          await input.close();
          rethrow;
        }
      }
      if (_isCurrentSession(epoch) && openEpoch == _openEpoch) {
        unawaited(_publishTimelineThumbnail(media, epoch, openEpoch));
      }
      if (_resumeOpen != null && _pauseIntent && _isCurrentSession(epoch) &&
          openEpoch == _openEpoch) {
        await _player.pause();
      }
    } finally {
      if (prepared != null) await prepared.close();
      if (_isCurrentSession(epoch) && openEpoch == _openEpoch) {
        // invariant: open's synthetic playing event is not loaded-media evidence.
        _openingMedia = false;
      }
    }
    await _readOpenedMediaEvidence(epoch, openEpoch, openedUri);
    if (!_isCurrentSession(epoch) || openEpoch != _openEpoch) return;
    final platform = _player.platform;
    final pathMatches = platform is! NativePlayer ||
        await platform.getProperty('path') == openedUri;
    if (!_isCurrentSession(epoch) || openEpoch != _openEpoch || !pathMatches) {
      return;
    }
    _publishNativeTracks(_player.state.tracks);
    await _refreshSubtitleTracks();
    if (_isCurrentSession(epoch) && openEpoch == _openEpoch) {
      await _restoreTrackPreferences();
    }
  }

  Future<void> _readOpenedMediaEvidence(
      int epoch, int openEpoch, String expectedUri) async {
    final platform = _player.platform;
    bool isCurrent() =>
        _isCurrentSession(epoch) &&
        openEpoch == _openEpoch &&
        _awaitingOpenPosition &&
        _acceptMediaEvents &&
        _openedMediaUri == expectedUri;
    if (platform is! NativePlayer || !isCurrent()) return;
    try {
      // Read mpv itself: Player.state can still describe the previous file.
      // Paused media may have emitted its only position while open was pending.
      final path = await platform.getProperty('path');
      if (!isCurrent() || !_sameSnapshotMediaPath(expectedUri, path)) return;
      if (await platform.getProperty('seeking') != 'no' || !isCurrent()) return;
      final duration = double.tryParse(await platform.getProperty('duration'));
      if (!isCurrent()) return;
      final position = double.tryParse(await platform.getProperty('time-pos'));
      if (!isCurrent()) return;
      final buffering = await platform.getProperty('paused-for-cache');
      if (!isCurrent() ||
          position == null ||
          !position.isFinite ||
          position < 0 ||
          buffering != 'no') {
        return;
      }
      final positiveDuration =
          duration != null && duration.isFinite && duration > 0 ? duration : null;
      VideoDimensions? decoded;
      if (positiveDuration == null) {
        if (!_awaitingPausedLiveOpen ||
            (duration != null && (!duration.isFinite || duration < 0))) {
          return;
        }
        if (await platform.getProperty('pause') != 'yes' || !isCurrent()) return;
        final width = int.tryParse(await platform.getProperty('video-dec-params/w'));
        if (!isCurrent()) return;
        final height = int.tryParse(await platform.getProperty('video-dec-params/h'));
        if (!isCurrent() || width == null || height == null || width <= 0 || height <= 0) {
          return;
        }
        if (await platform.getProperty('path') != expectedUri ||
            !isCurrent() || !_awaitingPausedLiveOpen) {
          return;
        }
        decoded = VideoDimensions(width: width, height: height);
      }
      _nativeBuffering = false;
      _publishDuration(positiveDuration == null
          ? Duration.zero
          : Duration(microseconds: (positiveDuration * Duration.microsecondsPerSecond).round()));
      if (decoded != null) {
        _hasOpenLiveFrame = true;
        _dimensions = decoded;
        _dimensionsController.add(decoded);
      }
      _publishPosition(Duration(
          microseconds: (position * Duration.microsecondsPerSecond).round()));
    } catch (error) {
      if (isCurrent()) _recentLogs.add('[source-evidence] $error');
    }
  }

  @override
  Future<void> play(MediaPlaySpec spec) => _playSpec(spec);

  Future<void> playPreloaded(MediaPlaySpec spec, MpvEpisodePreload warm) =>
      _playSpec(spec, preloaded: warm);

  Future<void> _playSpec(MediaPlaySpec spec, {MpvEpisodePreload? preloaded}) async {
    if (_disposed) throw StateError('播放器已关闭');
    _clearPausedResume();
    final previous = _currentSpec;
    final warm = previous != null && _mpvOwnsPlayback &&
        !_externalPlaybackPaused && identical(_episodePreload, preloaded) &&
        preloaded != null && preloaded._matches(previous, spec, playbackSettings)
        ? preloaded : null;
    if (warm == null) {
      cancelNextEpisodePreload();
    } else {
      _episodePreload = null;
    }
    final epoch = ++_sessionEpoch;
    final closing = _retireEmbedded();
    _cancelLiveReconnect();
    _cancelErrorConfirm();
    _pauseIntent = false;
    _externalPlaybackPaused = false;
    _currentSpec = spec;
    _resetSessionSubtitleOverrides(applyToMpv: warm == null);
    _beginSubtitleSequence(spec, previousSpec: previous);
    _softRetrySpec = null;
    _directProxyRetrySpec = null;
    _currentError = null;
    _errorController.add(null);
    _resetMediaEvidence();
    // 每次新播放会话重置诊断日志，避免上一部片的日志混进本次错误诊断。
    _recentLogs.clear();
    await _loadTrackPreferences(spec, epoch);
    if (!_isCurrentSession(epoch)) return;
    // 播放模式与来源 / 依据（探测结果、回退原因）写进诊断日志：
    // 「复制诊断」里能直接看到本次为什么按点播 / 直播起播。
    _recentLogs.add('[mode] ${spec.isLive ? '直播' : '点播'}'
        '（来源: ${playbackModeSourceLabel(spec.modeSource)}'
        '${spec.modeDetail == null ? '' : '；依据: ${spec.modeDetail}'}）');
    if (closing != null) {
      await closing;
      if (!_isCurrentSession(epoch)) return;
    }
    if (warm != null) {
      try {
        await _adoptEpisodePreload(spec, warm, epoch);
        return;
      } catch (_) {
        if (!warm._taken) _retireEpisodePreload(warm);
        if (!_isCurrentSession(epoch)) return;
      }
    }
    await _applySessionRate(spec);
    if (!_isCurrentSession(epoch)) return;
    await _open(spec, play: !_pauseIntent, sessionEpoch: epoch);
  }

  /// Replaces media while keeping user playback controls and diagnostics.
  /// Completion only acknowledges open; callers must wait for fresh evidence.
  Future<void> switchSource(MediaPlaySpec spec) async {
    if (_disposed) throw StateError('播放器已关闭');
    _clearPausedResume();
    cancelNextEpisodePreload();
    final savedRate = _rate;
    final savedVolume = _volume;
    final epoch = ++_sessionEpoch;
    final closing = _retireEmbedded();
    _externalPlaybackPaused = false;
    _cancelLiveReconnect();
    _cancelErrorConfirm();
    final previousSpec = _currentSpec;
    _currentSpec = spec;
    _beginSubtitleSequence(spec, previousSpec: previousSpec);
    _softRetrySpec = null;
    _directProxyRetrySpec = null;
    _currentError = null;
    _errorController.add(null);
    _resetMediaEvidence();
    hlsAds.open(spec, playbackSettings, deferAnalysis: true);
    _recentLogs.add('[source-switch] 保留倍速、音量和暂停状态');
    await _loadTrackPreferences(spec, epoch);
    if (!_isCurrentSession(epoch)) return;
    if (closing != null) {
      await closing;
      if (!_isCurrentSession(epoch)) return;
    }
    final wasPaused = _pauseIntent;
    await _open(spec, play: !wasPaused, sessionEpoch: epoch);
    if (!_isCurrentSession(epoch)) return;
    await setRate(savedRate);
    if (!_isCurrentSession(epoch)) return;
    await setVolume(closing != null ? _volume : savedVolume);
    if (!_isCurrentSession(epoch)) return;
    if (_pauseIntent != wasPaused) {
      if (_pauseIntent) {
        await _player.pause();
      } else {
        await _player.play();
      }
    }
  }

  /// 验收 C1：「默认倍速」每次起播都生效（以前只在播放器初始化时应用一次，
  /// 改设置后重新起播仍是旧倍速；mpv 的 speed 跨文件保留，上一部片手动调的倍速也会带过来）。
  /// 直播固定 1x：实时流加速只会追到直播边缘后反复缓冲。
  Future<void> _applySessionRate(MediaPlaySpec spec) async {
    final target = sessionPlaybackRate(
        isLive: spec.isLive, defaultRate: playbackSettings.defaultRate);
    try {
      await setRate(target);
    } catch (_) {
      // 倍速写入失败不阻断起播。
    }
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    if (_canMonitorPausedVod(_currentSpec)) _pausedResume.paused();
    _pauseIntent = true;
    if (!_mpvOwnsPlayback) return _embeddedPause(true);
    final epoch = _cacheEpoch;
    await _player.pause();
    if (Platform.isWindows && !_disposed && _pauseIntent && _cacheEpoch == epoch &&
        _canObserveCache && _cacheObservation != null && _hlsFile == null &&
        _dashInput == null && playbackSettings.cacheSecs > PlayerSettings.defaults.cacheSecs &&
        (_pauseCache?.closed ?? true) && MpvPauseCache.matchesSource(
            _openedMediaUri!, trackPreferenceSource(_currentSpec?.trackPreferenceKey))) {
      final native = _player.platform;
      if (native is NativePlayer) _pauseCache = MpvPauseCache(native);
    }
    if (!_disposed) {
      await _readSettledSeekPosition();
      final path = _openedMediaUri;
      if (path != null && _resumeOpen != null) {
        await _readOpenedMediaEvidence(_sessionEpoch, _openEpoch, path);
      }
      _readPendingLiveEvidence();
    }
  }

  /// Pauses a handed-off session without allowing background recovery to reopen
  /// it. The media and controls stay available for an explicit return to playback.
  Future<void> pauseForExternalPlayback() async {
    if (_disposed || _currentSpec == null) return;
    _clearPausedResume();
    cancelNextEpisodePreload();
    if (_route != null) {
      _pauseIntent = true;
      final restore = selectPlaybackBackend(null);
      final epoch = _sessionEpoch;
      if (!await restore || !_isCurrentSession(epoch) || !_pauseIntent) return;
    }
    final epoch = ++_sessionEpoch;
    _openEpoch++;
    _externalPlaybackPaused = true;
    _clearTimelineThumbnail();
    _clearCacheEvidence();
    _pauseIntent = true;
    _cancelLiveReconnect();
    _cancelErrorConfirm();
    cancelSeekRecovery();
    // An invalidated open no longer owns its finally block. Retire its evidence
    // flags here, while the handoff gate keeps late native events from publishing.
    _openingMedia = false;
    _awaitingOpenPosition = false;
    _nativeBuffering = false;
    await _player.pause();
    if (!_isCurrentSession(epoch) || !_externalPlaybackPaused) return;
    _updateStatus(PlaybackStatus.paused);
  }

  @override
  Future<void> resume() async {
    if (_disposed) return;
    final wasPaused = _pauseIntent;
    if (_externalPlaybackPaused) {
      // A pending handoff pause must not publish after an explicit resume.
      _sessionEpoch++;
      _externalPlaybackPaused = false;
      _refreshTimelineThumbnail();
    }
    _pauseIntent = false;
    _pauseCache?.resume();
    if (!_mpvOwnsPlayback) return _embeddedPause(false);
    final spec = _currentSpec;
    final recovery = _resumeOpen;
    if (recovery != null && recovery.failed) {
      _failPausedResume(recovery, _pausedTransportError ?? '暂停后媒体连接未恢复');
      return;
    }
    if (wasPaused && spec != null) {
      if (_canMonitorPausedVod(spec) &&
          (_resumeEarlyEof || (_player.state.completed &&
              _duration - _position > const Duration(seconds: 3)))) {
        await _recoverPausedResume(spec);
        return;
      }
      if (_canMonitorPausedVod(spec)) _armPausedResume(spec);
      if (_pausedResume.isArmed && _nativeBuffering) {
        _updateStatus(PlaybackStatus.buffering);
      }
    }
    await _player.play();
    _startCacheEvidence();
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _clearTimelineThumbnail();
    _timelineMedia = null;
    _hlsRefreshPending = false;
    _retirePlaylist();
    _clearPausedResume();
    cancelNextEpisodePreload();
    final epoch = ++_sessionEpoch;
    _openEpoch++;
    _clearCacheEvidence();
    final dashInput = _dashInput;
    final closing = _retireEmbedded();
    _cancelLiveReconnect();
    _cancelErrorConfirm();
    cancelSeekRecovery();
    _currentSpec = null;
    videoColorInfoNotifier.value = null;
    _resetSessionSubtitleOverrides(applyToMpv: true);
    if (videoRotateNotifier.value != 0) {
      videoRotateNotifier.value = 0;
      final platform = _player.platform;
      if (platform is NativePlayer) {
        unawaited(platform.setProperty('video-rotate', '0').catchError((_) {}));
      }
    }
    if (videoMirrorNotifier.value) {
      videoMirrorNotifier.value = false;
      final platform = _player.platform;
      if (platform is NativePlayer) {
        unawaited(
          platform
              .command(['vf', 'remove', '@xiugou_mirror'],
                  waitForInitialization: false)
              .catchError((_) {}),
        );
      }
    }
    hlsAds.open(null, playbackSettings);
    _pauseIntent = false;
    _externalPlaybackPaused = false;
    _openingMedia = false;
    _awaitingOpenPosition = false;
    if (closing != null) {
      await closing;
      if (!_isCurrentSession(epoch)) return;
    }
    final attaching = _localSubtitles.pending;
    if (attaching != null) {
      await attaching;
      if (!_isCurrentSession(epoch)) return;
    }
    final dash = _dashMpv;
    if (dashInput == null || dash == null) {
      await _player.stop();
    } else {
      final native = _player.platform as NativePlayer;
      native.pause(synchronized: false).ignore();
      var dispatched = false;
      try {
        await dash.release(() {
          dispatched = true;
          return native.stop(synchronized: false);
        }, current: () => _isCurrentSession(epoch));
      } finally {
        if (dispatched && identical(_dashInput, dashInput)) {
          _dashInput = null;
          await dashInput.close();
        }
      }
    }
    if (!_isCurrentSession(epoch)) return;
    _updateStatus(PlaybackStatus.idle);
  }

  @override
  Future<void> seek(Duration position) async {
    // 直播兜底拒绝：即使将来 UI 新增了 seek 入口（画中画 / 遥控 / 脚本），
    // 也不把直播推进「seek → 流错误 → 断流重连 → 从头播」的坑。
    if (_currentSpec?.isLive == true) {
      _recentLogs.add(
          '[seek-rejected] 直播会话忽略 seek 到 ${position.inMilliseconds}ms');
      return;
    }
    hlsAds.userSeek(position);
    final spec = _currentSpec;
    if (!_mpvOwnsPlayback) {
      await _embeddedSeek(position);
    } else {
      await _seekTo(position, originalPosition: _position);
    }
    if (!_disposed && spec?.embyId != null && identical(spec, _currentSpec)) {
      _userSeeks.add(position);
    }
  }

  Future<void> _seekTo(Duration position,
      {required Duration originalPosition}) async {
    if (_disposed || _currentSpec == null || _openingMedia) return;
    _clearPausedResume();
    _clearCacheEvidence();
    cancelNextEpisodePreload();
    final target = position < Duration.zero
        ? Duration.zero
        : _duration > Duration.zero && position > _duration
            ? _duration
            : position;
    final epoch = _sessionEpoch;
    _cancelErrorConfirm();
    _seekEvidenceGeneration = null;
    final generation = _seekRecovery.begin(
        originalPosition: originalPosition, targetPosition: target);
    try {
      final sent = await _seekNative(
        target,
        () =>
            _isCurrentSession(epoch) &&
            _seekRecovery.value.generation == generation &&
            _seekRecovery.value.phase == SeekRecoveryPhase.seeking,
      );
      if (!sent) return;
      if (!_isCurrentSession(epoch) ||
          _seekRecovery.value.generation != generation) {
        return;
      }
      _seekEvidenceGeneration = generation;
      await _readSettledSeekPosition();
    } catch (error) {
      if (!_isCurrentSession(epoch) ||
          _seekRecovery.value.generation != generation) {
        return;
      }
      _recentLogs.add('[seek-command-error] $error');
      _seekRecovery.fail(generation);
    }
  }

  @override
  Future<void> retrySeek() async {
    final recovery = _seekRecovery.value;
    if (!recovery.isRecoverable) return;
    await _seekTo(recovery.targetPosition!,
        originalPosition: recovery.originalPosition!);
  }

  @override
  Future<void> returnToPreSeekPosition() async {
    final recovery = _seekRecovery.value;
    if (!recovery.isRecoverable) return;
    await _seekTo(recovery.originalPosition!,
        originalPosition: recovery.originalPosition!);
  }

  @override
  void cancelSeekRecovery() {
    _seekEvidenceGeneration = null;
    _seekRecovery.cancel();
    if (_hlsRefreshPending) _resumeHlsModeChange();
  }

  Future<void> _observeNativeSeekCompletion() async {
    final player = _player;
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.observeProperty('seeking', (value) async {
        if (value == 'no' && !_disposed && identical(player, _player)) {
          await _readSettledSeekPosition();
          _readPendingLiveEvidence();
        }
      });
    } catch (error) {
      _recentLogs.add('[seek-observer] $error');
    }
  }

  Future<void> _readSettledSeekPosition() async {
    final generation = _seekEvidenceGeneration;
    if (generation == null || !_hasPendingSeek || !_acceptMediaEvents) return;
    final epoch = _sessionEpoch;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      if (await platform.getProperty('seeking') != 'no') return;
      if (!_isCurrentSession(epoch) ||
          _seekRecovery.value.generation != generation) {
        return;
      }
      final seconds = double.tryParse(await platform.getProperty('time-pos'));
      if (!_isCurrentSession(epoch) ||
          _seekRecovery.value.generation != generation) {
        return;
      }
      final buffering = await platform.getProperty('paused-for-cache');
      if (!_isCurrentSession(epoch) ||
          _seekRecovery.value.generation != generation ||
          seconds == null ||
          !seconds.isFinite ||
          buffering != 'no') {
        return;
      }
      _seekRecovery.onPosition(
        Duration(microseconds: (seconds * Duration.microsecondsPerSecond).round()),
        generation: generation,
        isPaused: _pauseIntent,
        isBuffering: false,
      );
      if (_hlsRefreshPending) _resumeHlsModeChange();
      _startCacheEvidence();
    } catch (error) {
      if (_isCurrentSession(epoch) &&
          _seekRecovery.value.generation == generation) {
        _recentLogs.add('[seek-evidence] $error');
      }
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    if (_disposed) return;
    final maxVol = playbackSettings.maxVolume.toDouble().clamp(100.0, 200.0);
    final clamped = volume.clamp(0.0, maxVol);
    if (!_mpvOwnsPlayback) return _embeddedVolume(clamped.clamp(0.0, 100.0));
    await _player.setVolume(clamped);
  }

  /// 截取当前播放帧并保存为 PNG 文件（优先保存到系统图片目录 `Pictures/XiugouTV`）。
  /// 返回保存成功的完整文件路径，失败返回 `null`。
  Future<String?> captureUserScreenshot({String? targetDirectory}) async {
    if (_disposed || !_mpvOwnsPlayback) return null;
    final platform = _player.platform;
    if (platform is! NativePlayer) return null;
    try {
      final home = Platform.environment['USERPROFILE'] ??
          Platform.environment['HOME'] ??
          '';
      final dirPath = targetDirectory ??
          (home.isNotEmpty
              ? p.join(home, 'Pictures', 'XiugouTV')
              : p.join(Directory.systemTemp.path, 'XiugouTV'));
      await Directory(dirPath).create(recursive: true);
      final now = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      String three(int n) => n.toString().padLeft(3, '0');
      final name =
          'xiugou_${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}${two(now.second)}_${three(now.millisecond)}.png';
      final filePath = p.join(dirPath, name);
      await platform.command(
        ['screenshot-to-file', filePath, 'subtitles'],
        waitForInitialization: false,
      );
      final outFile = File(filePath);
      for (var i = 0; i < 6; i++) {
        if (outFile.existsSync() && outFile.lengthSync() > 0) {
          return filePath;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      return (outFile.existsSync() && outFile.lengthSync() > 0)
          ? filePath
          : null;
    } catch (_) {
      return null;
    }
  }

  /// 逐帧步进（`back = true` 为上一帧，默认下一帧；仅点播有效）。
  Future<bool> frameStep({bool back = false}) async {
    if (_disposed || !_mpvOwnsPlayback || _currentSpec?.isLive == true) {
      return false;
    }
    final platform = _player.platform;
    if (platform is! NativePlayer) return false;
    try {
      // mpv 的 frame-step / frame-back-step 会将播放置入暂停态，需同步 _pauseIntent 防止恢复链路误续播。
      _pauseIntent = true;
      await platform.command(
        [back ? 'frame-back-step' : 'frame-step'],
        waitForInitialization: false,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 旋转播放画面（0° / 90° / 180° / 270°）。
  Future<void> setVideoRotate(int degrees) async {
    if (_disposed) return;
    final normalized = (((degrees % 360) + 360) % 360 ~/ 90) * 90;
    videoRotateNotifier.value = normalized;
    if (!_mpvOwnsPlayback) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty('video-rotate', '$normalized');
    } catch (_) {}
  }

  /// 切换水平镜像（带标签滤镜 `@xiugou_mirror:hflip`，不干扰其他滤镜）。
  Future<void> setHorizontalMirror(bool mirrored) async {
    if (_disposed) return;
    videoMirrorNotifier.value = mirrored;
    if (!_mpvOwnsPlayback) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.command(
        ['vf', mirrored ? 'add' : 'remove', '@xiugou_mirror:hflip'],
        waitForInitialization: false,
      );
    } catch (_) {}
  }

  /// 调整当前会话的字幕同步延迟（mpv `sub-delay`，单位毫秒，不持久化）。
  Future<void> setSubtitleDelayMs(int delayMs) async {
    if (_disposed) return;
    final clamped = delayMs.clamp(
      SubtitleStyleSettings.minDelayMs,
      SubtitleStyleSettings.maxDelayMs,
    );
    subtitleDelayMsNotifier.value = clamped;
    if (!_mpvOwnsPlayback) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty(
        'sub-delay',
        (clamped / 1000).toStringAsFixed(2),
      );
    } catch (_) {}
  }

  void _resetSessionSubtitleOverrides({required bool applyToMpv}) {
    final hadSecondary = secondarySubtitleIdNotifier.value != 'no';
    final hadDelay = subtitleDelayMsNotifier.value != 0;
    secondarySubtitleIdNotifier.value = 'no';
    subtitleDelayMsNotifier.value = 0;
    if (!applyToMpv) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    if (hadSecondary) {
      unawaited(platform.setProperty('secondary-sid', 'no').catchError((_) {}));
    }
    if (hadDelay) {
      unawaited(platform.setProperty('sub-delay', '0.00').catchError((_) {}));
    }
  }

  /// 选择双字幕次字幕轨（mpv `secondary-sid`，传 `'no'` 关闭）。
  Future<void> selectSecondarySubtitleTrack(String id) async {
    if (_disposed) return;
    final normalized = id.trim().isEmpty ? 'no' : id.trim();
    if (normalized == 'auto' || normalized.startsWith('source:')) {
      return;
    }
    if (normalized != 'no') {
      final primarySelected = _subtitleTracks.any(
        (t) => t.isSelected && t.id == normalized,
      );
      if (primarySelected) return;
    }
    secondarySubtitleIdNotifier.value = normalized;
    if (!_mpvOwnsPlayback) return;
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty('secondary-sid', normalized);
    } catch (_) {}
  }
  @override
  Future<void> setRate(double rate) async {
    if (!_mpvOwnsPlayback) return;
    final clamped = rate.clamp(0.25, 4.0);
    // 立刻更新缓存而不等播放器事件回传：长按松开后紧接着切集时，
    // 起播链路要读到恢复后的倍速，不能读到回传前的临时倍率。
    _rate = clamped;
    await _player.setRate(clamped);
  }

  @override
  Future<void> setHardwareDecoding(String mode) async {
    if (!_mpvOwnsPlayback) return;
    await applyPlaybackSettings(
        playbackSettings.copyWith(hwdec: PlayerSettings.normalizeHwdec(mode)));
  }

  @override
  Future<void> selectAudioTrack(TrackInfo track) async {
    if (!_mpvOwnsPlayback || track.type != TrackType.audio) return;
    final session = _sessionEpoch;
    final open = _openEpoch;
    final key = _currentSpec?.trackPreferenceKey;
    final choice = ++_trackPreferenceChoiceRevision;
    _restoredTrackTypes.add(TrackType.audio);
    final nativeAudio = switch (track.id) {
      'auto' => AudioTrack.auto(),
      'no' => AudioTrack.no(),
      _ => _player.state.tracks.audio.firstWhere(
          (audio) => audio.id == track.id,
        ),
    };
    await _player.setAudioTrack(nativeAudio);
    if (!_isCurrentSession(session) ||
        open != _openEpoch ||
        choice != _trackPreferenceChoiceRevision) {
      return;
    }
    _saveTrackPreference(
      TrackType.audio,
      TrackSelectionIntent.fromSelection(track, _audioTracks),
      key: key,
      session: session,
      open: open,
      choice: choice,
    );
  }

  int? get subtitleSession => _nativeCreated && _acceptMediaEvents &&
          _openedMediaUri != null && _player.platform is NativePlayer
      ? _openEpoch
      : null;

  double get subtitleScale => _subtitleScale;

  static const _textSubtitleCodecs = {
    'subrip', 'srt', 'ass', 'ssa', 'webvtt', 'mov_text', 'text', 'ttml',
    'microdvd', 'sami', 'subviewer', 'subviewer1', 'mpl2', 'jacosub',
  };

  bool get canScaleSubtitle =>
      subtitleSession != null && _textSubtitleCodecs.contains(_subtitleCodec);

  Future<bool> setSubtitleScale(double factor) async {
    final session = subtitleSession;
    if (session == null) return false;
    if (!factor.isFinite || factor < 0.5 || factor > 2) {
      throw ArgumentError.value(factor, 'factor', '字幕缩放应在 0.5 到 2 之间');
    }
    final native = _player.platform as NativePlayer;
    final codec = await native.getProperty('current-tracks/sub/codec');
    if (session != subtitleSession) return false;
    if (!_textSubtitleCodecs.contains(codec)) {
      throw UnsupportedError('当前字幕轨不支持调整字号');
    }
    await native.setProperty('sub-scale', '$factor', waitForInitialization: false);
    final actual = double.tryParse(await native.getProperty('sub-scale'));
    if (session != subtitleSession) return false;
    if (actual == null || !actual.isFinite || (actual - factor).abs() > 0.001) {
      throw UnsupportedError('播放器未能调整字幕大小');
    }
    _subtitleScale = actual;
    return true;
  }

  Future<bool> loadLocalSubtitle(String path, {required int session}) async {
    if (session != subtitleSession) return false;
    final platform = _player.platform as NativePlayer;
    final choice = ++_subtitleChoice;
    final sessionEpoch = _sessionEpoch;
    final open = _openEpoch;
    final preferenceChoice = ++_trackPreferenceChoiceRevision;
    _restoredTrackTypes.add(TrackType.subtitle);
    final key = _currentSpec?.trackPreferenceKey;
    _pendingSubtitleSelection = null;
    bool current() =>
        session == subtitleSession &&
        _isCurrentSession(sessionEpoch) &&
        open == _openEpoch &&
        choice == _subtitleChoice &&
        preferenceChoice == _trackPreferenceChoiceRevision;
    final bool loaded;
    try {
      loaded = await _localSubtitles.load(platform, path, current);
      final id = loaded ? await platform.getProperty('current-tracks/sub/id') : '';
      if (loaded && current()) {
        _subtitleSelection = _MpvSubtitleSelection(localPath: path);
        _subtitleAutoFallback = false;
        if (id.isNotEmpty) _localSubtitlePaths[id] = path;
        _saveTrackPreference(
          TrackType.subtitle,
          null,
          key: key,
          session: sessionEpoch,
          open: open,
          choice: preferenceChoice,
        );
      }
    } finally {
      if (current()) await _refreshSubtitleTracks();
    }
    return loaded && current();
  }

  @override
  Future<void> selectSubtitleTrack(TrackInfo track) =>
      _selectSubtitleTrack(track, persistPreference: true);

  Future<void> _selectSubtitleTrack(
    TrackInfo track, {
    required bool persistPreference,
  }) async {
    if (track.type != TrackType.subtitle) return;
    final choice = ++_subtitleChoice;
    final session = _sessionEpoch;
    final epoch = _openEpoch;
    final preferenceChoice = persistPreference
        ? ++_trackPreferenceChoiceRevision
        : _trackPreferenceChoiceRevision;
    if (persistPreference) _restoredTrackTypes.add(TrackType.subtitle);
    final key = _currentSpec?.trackPreferenceKey;
    _pendingSubtitleSelection = null;
    final spec = _currentSpec;
    bool current() => _isCurrentSession(session) &&
        _acceptMediaEvents &&
        choice == _subtitleChoice &&
        epoch == _openEpoch &&
        (!persistPreference ||
            preferenceChoice == _trackPreferenceChoiceRevision);
    final attaching = _localSubtitles.pending;
    if (attaching != null) await attaching;
    if (spec == null || !current()) return;
    final sourceIndex = spec.subtitles.asMap().keys
        .where((i) => track.id == 'source:$epoch:$i')
        .firstOrNull;
    var id = track.id;
    if (sourceIndex != null) {
      final existing = _sourceSubtitleIds[sourceIndex];
      if (existing == null) {
        final source = spec.subtitles[sourceIndex];
        final platform = _player.platform;
        if (platform is! NativePlayer) {
          throw UnsupportedError('当前播放器不支持站源外挂字幕');
        }
        String text;
        try {
          text = await source.readText(
            mediaUrl: spec.url,
            headers: spec.headers,
            proxy: DanmakuApi.systemProxy,
          );
        } catch (_) {
          throw UnsupportedError('站源字幕下载失败或格式不支持');
        }
        if (!current()) return;
        final previousIds =
            _player.state.tracks.subtitle.map((subtitle) => subtitle.id).toSet();
        final selectedTrack = SubtitleTrack.data(text, title: source.name);
        await _player.setSubtitleTrack(selectedTrack);
        if (!current()) return;
        final added = await platform.getProperty('current-tracks/sub/id');
        final title = await platform.getProperty('current-tracks/sub/title');
        if (!current()) return;
        if (added.isEmpty || previousIds.contains(added) || title != source.name) {
          throw UnsupportedError('播放器未能启用这条站源字幕');
        }
        _sourceSubtitleIds[sourceIndex] = added;
        _sourceSubtitleTracks[sourceIndex] = selectedTrack;
        _subtitleSelection = _MpvSubtitleSelection(
          track: selectedTrack,
          sourceIndex: sourceIndex,
          sourceName: source.name,
        );
        _subtitleAutoFallback = false;
        await _refreshSubtitleTracks();
        if (!current()) return;
        if (persistPreference) {
          _saveTrackPreference(
            TrackType.subtitle,
            TrackSelectionIntent(
              mode: TrackSelectionMode.selected,
              title: source.name,
              origin: TrackSelectionOrigin.source,
            ),
            key: key,
            session: session,
            open: epoch,
            choice: preferenceChoice,
          );
        }
        return;
      }
      id = existing;
    }
    final nativeSub = switch (id) {
      'auto' => SubtitleTrack.auto(),
      'no' => SubtitleTrack.no(),
      _ => _player.state.tracks.subtitle.firstWhere(
          (subtitle) => subtitle.id == id,
        ),
    };
    await _player.setSubtitleTrack(nativeSub);
    if (!current()) return;
    final selected = await _refreshSubtitleTracks();
    if (current() && id != 'auto' && id != 'no' && selected != id) {
      throw UnsupportedError('播放器未能启用这条字幕，请换一条字幕轨');
    }
    if (!current()) return;
    _subtitleSelection = _MpvSubtitleSelection(
      track: sourceIndex == null ? nativeSub : _sourceSubtitleTracks[sourceIndex],
      localPath: _localSubtitlePaths[id],
      sourceIndex: sourceIndex,
      sourceName: sourceIndex == null ? null : spec.subtitles[sourceIndex].name,
    );
    _subtitleAutoFallback = false;
    await _refreshSubtitleTracks();
    if (!current() || !persistPreference) return;
    final embeddedCandidates = _player.state.tracks.subtitle
        .where(
          (candidate) =>
              candidate.id != 'auto' &&
              candidate.id != 'no' &&
              !candidate.data &&
              !candidate.uri,
        )
        .map(
          (candidate) => TrackInfo(
            id: candidate.id,
            type: TrackType.subtitle,
            title: candidate.title,
            language: candidate.language,
          ),
        )
        .toList(growable: false);
    final intent = sourceIndex == null
        ? TrackSelectionIntent.fromSelection(track, embeddedCandidates)
        : TrackSelectionIntent(
            mode: TrackSelectionMode.selected,
            title: spec.subtitles[sourceIndex].name,
            origin: TrackSelectionOrigin.source,
          );
    _saveTrackPreference(
      TrackType.subtitle,
      intent,
      key: key,
      session: session,
      open: epoch,
      choice: preferenceChoice,
    );
  }

  Future<String?> _refreshSubtitleTracks() async {
    if (!_acceptMediaEvents) return null;
    await _restoreSubtitleSelection();
    if (!_acceptMediaEvents) return null;
    final epoch = _openEpoch;
    final read = ++_subtitleRead;
    final platform = _player.platform;
    // media_kit 的 track 字段是请求值（含 auto 或未能解码的轨道），不是 mpv 的实际选择。
    String? selected;
    String? codec;
    try {
      selected = platform is NativePlayer
          ? await platform.getProperty('current-tracks/sub/id')
          : _player.state.track.subtitle.id;
      if (platform is NativePlayer && selected.isNotEmpty) {
        codec = await platform.getProperty('current-tracks/sub/codec');
      }
    } catch (error) {
      // 字幕状态不可读也不能让打开媒体失败，或留下上一部片的勾选。
      if (_acceptMediaEvents && epoch == _openEpoch) {
        _recentLogs.add('[subtitle] 无法读取当前字幕轨：$error');
      }
    }
    if (!_acceptMediaEvents || epoch != _openEpoch || read != _subtitleRead) return selected;
    _subtitleCodec = codec;
    final tracks = _player.state.tracks.subtitle;
    final sources = _currentSpec!.subtitles;
    final selection = _subtitleSelection;
    final usingAuto = selection?.track?.id == 'auto' || _subtitleAutoFallback;
    final explicitNo = selection?.track?.id == 'no';
    _subtitleTracks = [
      if (tracks.any((t) => t.id != 'auto' && t.id != 'no') || sources.isNotEmpty)
        TrackInfo(
          id: 'auto',
          type: TrackType.subtitle,
          title: '自动选择',
          isSelected: usingAuto,
        ),
      for (final t in tracks)
        if (t.id != 'auto' &&
            t.id != 'no' &&
            !_sourceSubtitleIds.containsValue(t.id))
          TrackInfo(
            id: t.id,
            type: TrackType.subtitle,
            title: t.title,
            language: t.language,
            isSelected: !usingAuto && !explicitNo && t.id == selected,
          ),
      for (var i = 0; i < sources.length; i++)
        TrackInfo(
          id: 'source:$epoch:$i',
          type: TrackType.subtitle,
          title: sources[i].name,
          isSelected: !usingAuto && !explicitNo &&
              selected != null && _sourceSubtitleIds[i] == selected,
        ),
    ];
    _subtitleTracksController.add(_subtitleTracks);
    return selected;
  }

  SubtitleTrack? _matchingSubtitleTrack(
    SubtitleTrack wanted,
    List<SubtitleTrack> available,
  ) {
    if (wanted.id == 'auto') return SubtitleTrack.auto();
    if (wanted.id == 'no') return SubtitleTrack.no();
    final candidates = available
        .where((track) => track.id != 'auto' && track.id != 'no')
        .toList(growable: false);
    final title = wanted.title?.trim().toLowerCase();
    final language = wanted.language?.trim().toLowerCase();
    if ((title == null || title.isEmpty) &&
        (language == null || language.isEmpty)) {
      return null;
    }
    final matches = candidates.where((track) {
      final sameTitle = title == null || title.isEmpty ||
          track.title?.trim().toLowerCase() == title;
      final sameLanguage = language == null || language.isEmpty ||
          track.language?.trim().toLowerCase() == language;
      return sameTitle && sameLanguage;
    }).toList(growable: false);
    return matches.length == 1 ? matches.single : null;
  }

  @override
  Future<void> disableSubtitle() async {
    if (!_mpvOwnsPlayback) return;
    final choice = ++_subtitleChoice;
    final preferenceChoice = ++_trackPreferenceChoiceRevision;
    _restoredTrackTypes.add(TrackType.subtitle);
    _pendingSubtitleSelection = null;
    _subtitleSelection = _MpvSubtitleSelection(track: SubtitleTrack.no());
    _subtitleAutoFallback = false;
    final session = _sessionEpoch;
    final open = _openEpoch;
    final key = _currentSpec?.trackPreferenceKey;
    bool current() => _isCurrentSession(session) &&
        _acceptMediaEvents &&
        open == _openEpoch &&
        choice == _subtitleChoice &&
        preferenceChoice == _trackPreferenceChoiceRevision;
    final attaching = _localSubtitles.pending;
    if (attaching != null) {
      await attaching;
      if (!current()) return;
    }
    await _player.setSubtitleTrack(SubtitleTrack.no());
    if (!current()) return;
    await _refreshSubtitleTracks();
    if (!current()) return;
    _saveTrackPreference(
      TrackType.subtitle,
      TrackSelectionIntent.fromTrack(
        const TrackInfo(id: 'no', type: TrackType.subtitle),
      ),
      key: key,
      session: session,
      open: open,
      choice: preferenceChoice,
    );
  }

  void _clearSubtitleSelection() {
    _subtitleSelection = null;
    _pendingSubtitleSelection = null;
    _sourceSubtitleTracks.clear();
    _subtitleGroupKey = null;
  }

  void _beginSubtitleSequence(
    MediaPlaySpec spec, {
    MediaPlaySpec? previousSpec,
  }) {
    final key = spec.isLive ? null : spec.subtitleGroupKey;
    final sameSequence = key != null && key == _subtitleGroupKey;
    final previous = sameSequence ? _subtitleSelection : null;
    _clearSubtitleSelection();
    _subtitleGroupKey = key;
    if (previous?.sourceIndex case final index?) {
      _subtitleSelection = _MpvSubtitleSelection(
        sourceIndex: index,
        sourceName: previous!.sourceName,
      );
    } else if (previous?.localPath != null && previousSpec?.url != spec.url) {
      _subtitleSelection = _MpvSubtitleSelection(track: SubtitleTrack.auto());
    } else if (previous != null) {
      _subtitleSelection = _MpvSubtitleSelection(
        track: previous.track,
        localPath: previous.localPath,
      );
    } else {
      _subtitleSelection = _MpvSubtitleSelection(track: SubtitleTrack.auto());
    }
    _pendingSubtitleSelection = _subtitleSelection;
  }

  Future<void> _restoreSubtitleSelection() async {
    final pending = _pendingSubtitleSelection;
    if (pending == null || !_acceptMediaEvents) return;
    final restoring = _restoringSubtitle;
    if (restoring != null) {
      _subtitleRestoreAgain = true;
      await restoring;
      if (_acceptMediaEvents &&
          !identical(pending, _pendingSubtitleSelection)) {
        await _restoreSubtitleSelection();
      }
      return;
    }
    final player = _player;
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    if ((pending.localPath != null || pending.sourceIndex != null) &&
        ![...player.state.tracks.video, ...player.state.tracks.audio]
            .any((track) => track.id != 'auto' && track.id != 'no')) {
      return;
    }
    final epoch = _openEpoch;
    final choice = _subtitleChoice;
    bool current() =>
        _acceptMediaEvents &&
        epoch == _openEpoch &&
        choice == _subtitleChoice &&
        identical(player, _player) &&
        identical(pending, _pendingSubtitleSelection);
    Future<void> restore() async {
      var attempted = false;
      var clearPending = false;
      try {
        final expected = _openedMediaUri;
        if (expected == null || !_sameSnapshotMediaPath(expected,
            await platform.getProperty('path')) || !current()) {
          return;
        }
        if (pending.localPath case final path?) {
          attempted = true;
          final loaded = await _localSubtitles.load(platform, path, current);
          if (!current()) return;
          if (!loaded) {
            clearPending = true;
            return;
          }
          final id = await platform.getProperty('current-tracks/sub/id');
          if (current() && id.isNotEmpty) _localSubtitlePaths[id] = path;
          clearPending = true;
        } else if (pending.sourceIndex case final previousIndex?) {
          attempted = true;
          final spec = _currentSpec;
          if (spec == null) return;
          final named = spec.subtitles.asMap().entries
              .where((entry) =>
                  pending.sourceName != null &&
                  entry.value.name == pending.sourceName)
              .toList();
          final int? index = named.length == 1
              ? named.single.key
              : previousIndex < spec.subtitles.length &&
                      (pending.sourceName == null ||
                          spec.subtitles[previousIndex].name == pending.sourceName)
                  ? previousIndex
                  : null;
          if (index == null) {
            _subtitleAutoFallback = true;
            await player.setSubtitleTrack(SubtitleTrack.auto());
            clearPending = true;
          } else {
            final source = spec.subtitles[index];
            final cached = pending.track?.data == true;
            final text = cached
                ? pending.track!.id
                : await source.readText(
                    mediaUrl: spec.url,
                    headers: spec.headers,
                    proxy: DanmakuApi.systemProxy,
                  );
            if (!current()) return;
            final track = cached
                ? pending.track!
                : SubtitleTrack.data(text, title: source.name);
            await player.setSubtitleTrack(track);
            if (!current()) return;
            final id = await platform.getProperty('current-tracks/sub/id');
            final title = await platform.getProperty('current-tracks/sub/title');
            if (!current()) return;
            if (id.isEmpty || title != source.name) {
              throw StateError('Subtitle was not restored');
            }
            _sourceSubtitleIds[index] = id;
            _sourceSubtitleTracks[index] = track;
            _subtitleSelection = _MpvSubtitleSelection(
              track: track,
              sourceIndex: index,
              sourceName: source.name,
            );
            _subtitleAutoFallback = false;
            clearPending = true;
          }
        } else if (pending.track case final wanted?) {
          attempted = true;
          if (wanted.id == 'auto' || wanted.id == 'no') {
            await player.setSubtitleTrack(wanted);
            clearPending = true;
          } else {
            final track = _matchingSubtitleTrack(
              wanted,
              player.state.tracks.subtitle,
            );
            if (track == null) {
              if (!_subtitleAutoFallback) {
                _subtitleAutoFallback = true;
                await player.setSubtitleTrack(SubtitleTrack.auto());
              }
            } else {
              await player.setSubtitleTrack(track);
              if (!current()) return;
              _subtitleAutoFallback = false;
              _subtitleSelection = _MpvSubtitleSelection(track: track);
              clearPending = true;
            }
          }
          if (!current()) return;
        }
      } catch (_) {
        if (current()) {
          _recentLogs.add('[subtitle] 连续播放后字幕选择恢复失败');
          if (pending.track?.id != 'no') {
            _subtitleAutoFallback = true;
            try { await player.setSubtitleTrack(SubtitleTrack.auto()); } catch (_) {}
          }
        }
        clearPending = attempted;
      } finally {
        if (clearPending && current()) _pendingSubtitleSelection = null;
      }
    }
    final work = restore();
    late final Future<void> tracked;
    tracked = work.whenComplete(() {
      if (!identical(_restoringSubtitle, tracked)) return;
      _restoringSubtitle = null;
      if (_subtitleRestoreAgain && _acceptMediaEvents) {
        _subtitleRestoreAgain = false;
        unawaited(_restoreSubtitleSelection());
      }
    });
    _restoringSubtitle = tracked;
    await tracked;
  }

  @override
  Future<void> selectVideoTrack(TrackInfo track) async {
    if (!_mpvOwnsPlayback || track.type != TrackType.video) return;
    final session = _sessionEpoch;
    final open = _openEpoch;
    final key = _currentSpec?.trackPreferenceKey;
    final choice = ++_trackPreferenceChoiceRevision;
    _restoredTrackTypes.add(TrackType.video);
    final VideoTrack native;
    if (track.id == 'auto') {
      native = VideoTrack.auto();
    } else if (track.id == 'no') {
      native = VideoTrack.no();
    } else {
      native = _player.state.tracks.video.firstWhere(
        (video) => video.id == track.id,
      );
    }
    await _player.setVideoTrack(native);
    if (!_isCurrentSession(session) ||
        open != _openEpoch ||
        choice != _trackPreferenceChoiceRevision) {
      return;
    }
    _saveTrackPreference(
      TrackType.video,
      TrackSelectionIntent.fromSelection(track, _videoTracks),
      key: key,
      session: session,
      open: open,
      choice: choice,
    );
  }

  void _updateStatus(PlaybackStatus newStatus) {
    if (_status != newStatus) {
      _status = newStatus;
      _statusController.add(newStatus);
      if (newStatus == PlaybackStatus.completed || newStatus == PlaybackStatus.error) {
        _clearCacheEvidence();
      }
      _cancelPreloadWithoutReserve();
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _clearTimelineThumbnail();
    _timelineMedia = null;
    _clearPausedResume();
    cancelNextEpisodePreload();
    _disposed = true;
    hlsAds.dispose();
    for (final observer in _osdObservers.toList()) {
      observer.close();
    }
    _clearCacheEvidence();
    _sessionEpoch++;
    _openEpoch++;
    final dashInput = _dashInput;
    _dashInput = null;
    final closing = _retireEmbedded();
    _embeddedTexture.dispose();
    _videoRevision.dispose();
    videoColorInfoNotifier.dispose();
    videoRotateNotifier.dispose();
    videoMirrorNotifier.dispose();
    secondarySubtitleIdNotifier.dispose();
    subtitleDelayMsNotifier.dispose();
    _timelineThumbnailSource.dispose();
    _seekRecovery.dispose();
    _cancelLiveReconnect();
    _cancelErrorConfirm();
    await settingsApplication.dispose();
    if (closing != null) {
      try {
        await closing;
      } catch (_) {
        // A failed native release must not leak the mpv player or its streams.
      }
    }
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    final attaching = _localSubtitles.pending;
    if (attaching != null) await attaching;
    if (_nativeCreated) {
      if (_dashMpv != null && dashInput != null) {
        await _disposeInactivePlayer(_player, _dashMpv, dashInput);
      } else {
        await _player.dispose();
      }
    }
    _retirePlaylist();
    await _retiringPlayer;
    try {
      await _trackPreferenceStore.flush();
    } catch (_) {
      // Persistence failure must not block player shutdown.
    }
    await _statusController.close();
    await _positionController.close();
    await _userSeeks.close();
    await _durationController.close();
    await _bufferController.close();
    await _cacheRangesController.close();
    await _volumeController.close();
    await _rateController.close();
    await _dimensionsController.close();
    await _errorController.close();
    await _audioTracksController.close();
    await _subtitleTracksController.close();
    await _videoTracksController.close();
    await _specUpdatesController.close();
  }

  // --- 快照属性 ---
  @override
  PlaybackStatus get status => _status;
  @override
  Duration get position => _position;
  @override
  Duration get duration => _duration;
  @override
  Duration get buffer => _mpvOwnsPlayback ? _buffer : Duration.zero;
  @override
  List<PlaybackCacheRange> get cachedRanges => _cacheRanges;
  @override
  Stream<List<PlaybackCacheRange>> get cachedRangesStream => _cacheRangesController.stream;
  @override
  double get volume => _volume;
  @override
  double get rate => _mpvOwnsPlayback ? _rate : 1.0;
  @override
  VideoDimensions get dimensions => _dimensions;
  @override
  String? get currentError => _currentError;
  @override
  MediaPlaySpec? get currentSpec => _currentSpec;

  /// 当前活跃播放会话的 [MediaPlaySpec] 变更流（如后台异步补齐 TheIntroDB 身份）。
  Stream<MediaPlaySpec?> get specUpdates => _specUpdatesController.stream;

  /// 为当前正在播放的同一 [MediaPlaySpec] 补充 TheIntroDB 身份（不重启播放）。
  void attachIntroMedia(MediaPlaySpec target, IntroMedia introMedia) {
    if (_disposed ||
        !identical(_currentSpec, target) ||
        target.isLive ||
        target.introMedia != null) {
      return;
    }
    _currentSpec = target.copyWith(introMedia: introMedia);
    if (!_specUpdatesController.isClosed) {
      _specUpdatesController.add(_currentSpec);
    }
  }

  /// 最近 40 条引擎日志（④ 诊断闭环；只读快照，供错误面板展示与复制）。
  List<String> get recentPlayerLogs => _mpvOwnsPlayback ? _recentLogs.entries : const [];

  void recordEmbyFailure(String id, String description) {
    if (_disposed || _currentSpec?.embyId != id) return;
    _recentLogs.add('[Emby] $description');
  }
  @override
  List<TrackInfo> get audioTracks => _mpvOwnsPlayback ? _audioTracks : const [];
  @override
  List<TrackInfo> get subtitleTracks => _mpvOwnsPlayback ? _subtitleTracks : const [];
  @override
  List<TrackInfo> get videoTracks => _mpvOwnsPlayback ? _videoTracks : const [];

  // --- 状态流 ---
  @override
  Stream<PlaybackStatus> get statusStream => _statusController.stream;
  @override
  Stream<Duration> get positionStream => _positionController.stream;
  @override
  Stream<Duration> get durationStream => _durationController.stream;
  @override
  Stream<Duration> get bufferStream => _bufferController.stream;
  @override
  Stream<double> get volumeStream => _volumeController.stream;
  @override
  Stream<double> get rateStream => _rateController.stream;
  @override
  Stream<VideoDimensions> get dimensionsStream => _dimensionsController.stream;
  @override
  Stream<String?> get errorStream => _errorController.stream;
  @override
  Stream<List<TrackInfo>> get audioTracksStream =>
      _audioTracksController.stream;
  @override
  Stream<List<TrackInfo>> get subtitleTracksStream =>
      _subtitleTracksController.stream;
  @override
  Stream<List<TrackInfo>> get videoTracksStream =>
      _videoTracksController.stream;
}

class _MpvSubtitleSelection {
  const _MpvSubtitleSelection({
    this.track,
    this.localPath,
    this.sourceIndex,
    this.sourceName,
  });

  final SubtitleTrack? track;
  final String? localPath;
  final int? sourceIndex;
  final String? sourceName;
}
