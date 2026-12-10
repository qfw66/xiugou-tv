import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'decode_diagnostics.dart';
import 'dash_manifest_input.dart';
import 'embedded_playback.dart';
import 'live_stream_tuning.dart';
import 'local_subtitle_files.dart';
import 'models/player_settings.dart';
import 'models/player_state.dart';
import 'models/track_info.dart';
import 'playback_diagnostics.dart';
import 'playback_error_gate.dart';
import 'playback_error_text.dart';
import 'playback_http_headers.dart';
import 'paused_resume_watchdog.dart';
import 'playback_source_loader.dart' show isExpiredPlaybackUrl;
import 'player_engine.dart';
import 'player_track_capabilities.dart';
import 'player_settings_application.dart';
import 'mpv_settings_target.dart';
import 'seek_recovery_controller.dart';
import '../danmaku/danmaku_api.dart';
import '../net/http_client_factory.dart';

part 'mpv_embedded_routing.dart';
part 'mpv_episode_preload.dart';
part 'mpv_paused_resume.dart';

/// 基于 media_kit (libmpv) 的 Windows 平台硬件加速播放引擎实现
class MpvPlayerEngine
    implements
        PlayerEngine,
        VideoTrackCapable,
        SubtitleTrackCapable,
        SeekRecoveryCapable {
  MpvPlayerEngine() : _systemProxy = DanmakuApi.systemProxy;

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
  MpvPlayerEngine.withPlayer(Player player, {
    String? Function()? systemProxy,
  }) : _systemProxy = systemProxy ?? DanmakuApi.systemProxy {
    _player = player;
    _nativeCreated = true;
    _initialization = Future<void>.value();
    _bindNativeStreams();
    unawaited(_observeNativeSeekCompletion());
  }

  late Player _player;
  final String? Function() _systemProxy;
  late VideoController _videoController;
  bool _hasVideoController = false;
  final _videoRevision = ValueNotifier<int>(0);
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
  bool _subtitleAutoFallback = false;

  /// ④ 诊断闭环：mpv 最近日志环形缓冲（40 条），供错误面板展示与「复制诊断」。
  final RecentLogBuffer _recentLogs = RecentLogBuffer();

  final _statusController = StreamController<PlaybackStatus>.broadcast();
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration>.broadcast();
  final _bufferController = StreamController<Duration>.broadcast();
  final _volumeController = StreamController<double>.broadcast();
  final _rateController = StreamController<double>.broadcast();
  final _dimensionsController = StreamController<VideoDimensions>.broadcast();
  final _errorController = StreamController<String?>.broadcast();
  final _audioTracksController = StreamController<List<TrackInfo>>.broadcast();
  final _subtitleTracksController =
      StreamController<List<TrackInfo>>.broadcast();
  final _videoTracksController = StreamController<List<TrackInfo>>.broadcast();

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
  Player get nativePlayer => _player;
  VideoController get videoController => _videoController;
  ValueListenable<int> get videoRevision => _videoRevision;

  bool get canPreloadNextEpisode =>
      _hasVideoController && _acceptMediaEvents && !_awaitingOpenPosition &&
      !_hasPendingSeek && _status == PlaybackStatus.playing &&
      _currentSpec?.isLive == false && _retiringPlayer == null;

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
      _player = Player(configuration: playerConfiguration);
      _nativeCreated = true;
      _videoController = VideoController(_player);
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

  /// §50 读取实际解码状态（hwdec-current / 编码 / 分辨率）。
  ///
  /// 只读诊断；引擎未初始化或回读失败时返回 null（界面不显示该行，不猜值）。
  Future<DecodeDiagnostics?> readDecodeDiagnostics() async {
    if (!_mpvOwnsPlayback) return null;
    final epoch = _sessionEpoch;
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
      return _isCurrentSession(epoch) ? diagnostics : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> applyPlaybackSettings(PlayerSettings settings) =>
      settingsApplication.update(settings);

  void _bindNativeStreams() {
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
        unawaited(_refreshSubtitleTracks());
      }),
    );

    _subscriptions.add(
      _player.stream.log.listen((log) {
        if (_disposed || !_mpvOwnsPlayback) return;
        _recentLogs.add('[${log.level}] ${log.text}');
        _observeProxyTlsFailure(log.text);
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
    unawaited(_refreshSubtitleTracks());
    _videoTracks = tracks.video.where((track) => track.id != 'auto' &&
        track.id != 'no').map((track) => TrackInfo(
      id: track.id, type: TrackType.video, title: track.title,
      language: track.language,
      isSelected: track.id == _player.state.track.video.id,
    )).toList();
    _videoTracksController.add(_videoTracks);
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
    if (!_nativeBuffering && _status != PlaybackStatus.error) {
      _updateStatus(_pauseIntent ? PlaybackStatus.paused : PlaybackStatus.playing);
    }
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
    if (_proxyTlsFailure && _canRetryDirectAfterProxyTlsFailure(spec)) {
      _directProxyRetrySpec = spec;
      final epoch = _sessionEpoch;
      _recentLogs.add('[proxy-fallback] 系统代理 TLS 连接失败，同一地址直连重试一次');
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
    _currentError = err;
    _errorController.add(err);
    _updateStatus(PlaybackStatus.error);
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

  /// 按会话类型写入网络缓冲参数（见 [sessionStreamProperties]）；须在 open 前生效。
  /// 把「系统代理」下发给 mpv。
  ///
  /// mpv/ffmpeg 只认进程环境变量（`HTTP_PROXY`/`HTTPS_PROXY`），读不到 Windows 的
  /// 「系统代理」设置（Clash 等的默认模式）。于是开着系统代理时：弹幕/伴随服务能联网，
  /// **播放器却在直连** —— HLS 子清单/分片走不通，表现就是时长只认出几秒、越播越长、
  /// 快到底再加载（§58 记录的同款症状，另一种成因）。
  ///
  /// 两条约束：① 回环地址（本机网盘代理）必须显式直连，否则会被塞进代理；
  /// ② 没有系统代理时**不动**，避免把用环境变量代理的用户清掉。
  Future<bool> _applyPlaybackProxy(String url) async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return false;
    _usingSystemProxy = await _setMpvMediaProxy(platform, url,
        systemProxy: _systemProxy,
        forceDirect: identical(_directProxyRetrySpec, _currentSpec) &&
            _directProxyRetrySpec != null &&
            !HttpClientFactory.hasExplicitOutboundProxy);
    return _usingSystemProxy;
  }

  Future<void> _applySessionStreamProperties(MediaPlaySpec spec, int epoch) async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    final properties = sessionStreamProperties(isLive: spec.isLive, url: spec.url);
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
    _proxyTlsFailure = false;
    _proxyHttpFailure = false;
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
    _resetMediaEvidence();
    if (resumePosition != null) _vodOpenStart = resumePosition;
    late final String openedUri;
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
      await _applySessionStreamProperties(spec, epoch);
      if (!_isCurrentSession(epoch) || openEpoch != _openEpoch) return;
      final usingProxy = await _applyPlaybackProxy(spec.url);
      if (!_isCurrentSession(epoch) || openEpoch != _openEpoch) return;
      final prepared = !usingProxy && !spec.isLive && _player.platform is NativePlayer
          ? await DashManifestInput.prepare(spec.url, withBrowserHeaderFallbacks(
              spec.headers, spec.url, enabled: playbackSettings.browserHeaders) ?? const {})
          : null;
      if (!_isCurrentSession(epoch) || openEpoch != _openEpoch) {
        await prepared?.close();
        return;
      }
      final previousInput = _dashInput;
      _dashInput = prepared;
      final media = _mpvMedia(spec, browserHeaders: playbackSettings.browserHeaders,
          resumePosition: resumePosition, preparedUrl: prepared?.uri.toString());
      if (previousInput != null) unawaited(previousInput.close());
      final platform = _player.platform;
      if (media.start == null && platform is NativePlayer) {
        // media_kit only writes non-null start values; mpv retains the previous one.
        await platform.setProperty('start', 'none');
        if (!_isCurrentSession(epoch) || openEpoch != _openEpoch) return;
      }
      openedUri = media.uri;
      _openedMediaUri = openedUri;
      // A VOD retry follows user intent at dispatch, even if it changed during
      // preparation. Live reconnect retains its existing autoplay behavior.
      await _player.open(media, play: play ?? (spec.isLive || !_pauseIntent));
      if (_resumeOpen != null && _pauseIntent && _isCurrentSession(epoch) &&
          openEpoch == _openEpoch) {
        await _player.pause();
      }
    } finally {
      if (_isCurrentSession(epoch) && openEpoch == _openEpoch) {
        // invariant: open's synthetic playing event is not loaded-media evidence.
        _openingMedia = false;
      }
    }
    await _readOpenedMediaEvidence(epoch, openEpoch, openedUri);
    if (_isCurrentSession(epoch) && openEpoch == _openEpoch) {
      // 本地媒体可能在 open 返回前就发出了唯一一次轨道列表。
      await _refreshSubtitleTracks();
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
      if (!isCurrent() || path != expectedUri) return;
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
    _beginSubtitleSequence(spec, previousSpec: previous);
    _softRetrySpec = null;
    _directProxyRetrySpec = null;
    _currentError = null;
    _errorController.add(null);
    _resetMediaEvidence();
    // 每次新播放会话重置诊断日志，避免上一部片的日志混进本次错误诊断。
    _recentLogs.clear();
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
    _recentLogs.add('[source-switch] 保留倍速、音量和暂停状态');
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
    await _player.pause();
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
    }
    _pauseIntent = false;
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
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _clearPausedResume();
    cancelNextEpisodePreload();
    final epoch = ++_sessionEpoch;
    _openEpoch++;
    final dashInput = _dashInput;
    _dashInput = null;
    await dashInput?.close();
    if (!_isCurrentSession(epoch)) return;
    final closing = _retireEmbedded();
    _cancelLiveReconnect();
    _cancelErrorConfirm();
    cancelSeekRecovery();
    _currentSpec = null;
    _clearSubtitleSelection();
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
    await _player.stop();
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
    if (!_mpvOwnsPlayback) return _embeddedSeek(position);
    await _seekTo(position, originalPosition: _position);
  }

  Future<void> _seekTo(Duration position,
      {required Duration originalPosition}) async {
    if (_disposed || _currentSpec == null || _openingMedia) return;
    _clearPausedResume();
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
      await _player.seek(target);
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
    final clamped = volume.clamp(0.0, 100.0);
    if (!_mpvOwnsPlayback) return _embeddedVolume(clamped);
    await _player.setVolume(clamped);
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
    if (!_mpvOwnsPlayback) return;
    final nativeAudio = _player.state.tracks.audio.firstWhere(
      (a) => a.id == track.id,
      orElse: () => AudioTrack(track.id, track.title, track.language),
    );
    await _player.setAudioTrack(nativeAudio);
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
    _pendingSubtitleSelection = null;
    final epoch = _sessionEpoch;
    bool current() => session == subtitleSession && _isCurrentSession(epoch) && choice == _subtitleChoice;
    final bool loaded;
    try {
      loaded = await _localSubtitles.load(platform, path, current);
      final id = loaded ? await platform.getProperty('current-tracks/sub/id') : '';
      if (loaded && current()) {
        _subtitleSelection = _MpvSubtitleSelection(localPath: path);
        _subtitleAutoFallback = false;
        if (id.isNotEmpty) _localSubtitlePaths[id] = path;
      }
    } finally {
      if (current()) await _refreshSubtitleTracks();
    }
    return loaded && current();
  }

  @override
  Future<void> selectSubtitleTrack(TrackInfo track) async {
    final choice = ++_subtitleChoice;
    _pendingSubtitleSelection = null;
    final epoch = _openEpoch;
    final spec = _currentSpec;
    bool current() => _acceptMediaEvents &&
        choice == _subtitleChoice &&
        epoch == _openEpoch;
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
            _player.state.tracks.subtitle.map((t) => t.id).toSet();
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
        return;
      }
      id = existing;
    }
    final nativeSub = switch (id) {
      'auto' => SubtitleTrack.auto(),
      'no' => SubtitleTrack.no(),
      _ => _player.state.tracks.subtitle.firstWhere((s) => s.id == id),
    };
    await _player.setSubtitleTrack(nativeSub);
    if (!current()) return;
    final selected = await _refreshSubtitleTracks();
    if (current() && id != 'auto' && id != 'no' && selected != id) {
      throw UnsupportedError('播放器未能启用这条字幕，请换一条字幕轨');
    }
    if (current()) {
      _subtitleSelection = _MpvSubtitleSelection(
        track: sourceIndex == null ? nativeSub : _sourceSubtitleTracks[sourceIndex],
        localPath: _localSubtitlePaths[id],
        sourceIndex: sourceIndex,
        sourceName: sourceIndex == null ? null : spec.subtitles[sourceIndex].name,
      );
      _subtitleAutoFallback = false;
      await _refreshSubtitleTracks();
    }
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
        .toList();
    final title = wanted.title?.trim().toLowerCase();
    final language = wanted.language?.trim().toLowerCase();
    List<SubtitleTrack> matching(bool Function(SubtitleTrack) predicate) =>
        candidates.where(predicate).toList();
    SubtitleTrack? unique(List<SubtitleTrack> matches) =>
        matches.length == 1 ? matches.single : null;

    if (title != null && title.isNotEmpty &&
        language != null && language.isNotEmpty) {
      final exact = unique(matching((track) =>
          track.title?.trim().toLowerCase() == title &&
          track.language?.trim().toLowerCase() == language));
      if (exact != null) return exact;
    }
    if (title != null && title.isNotEmpty) {
      final sameTitle = unique(matching(
        (track) => track.title?.trim().toLowerCase() == title,
      ));
      if (sameTitle != null) return sameTitle;
    }
    if (language != null && language.isNotEmpty) {
      final sameLanguage = unique(matching(
        (track) => track.language?.trim().toLowerCase() == language,
      ));
      if (sameLanguage != null) return sameLanguage;
    }
    if ((title == null || title.isEmpty) &&
        (language == null || language.isEmpty)) {
      return unique(matching((track) => track.id == wanted.id &&
          (track.title?.trim().isEmpty ?? true) &&
          (track.language?.trim().isEmpty ?? true)));
    }
    return null;
  }

  @override
  Future<void> disableSubtitle() async {
    if (!_mpvOwnsPlayback) return;
    final choice = ++_subtitleChoice;
    _pendingSubtitleSelection = null;
    _subtitleSelection = _MpvSubtitleSelection(track: SubtitleTrack.no());
    _subtitleAutoFallback = false;
    final epoch = _openEpoch;
    final attaching = _localSubtitles.pending;
    if (attaching != null) {
      await attaching;
      if (!_acceptMediaEvents || epoch != _openEpoch || choice != _subtitleChoice) return;
    }
    await _player.setSubtitleTrack(SubtitleTrack.no());
    await _refreshSubtitleTracks();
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
        if (await platform.getProperty('path') != _openedMediaUri || !current()) {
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
    if (!_mpvOwnsPlayback) return;
    final VideoTrack native;
    if (track.id == 'auto') {
      native = VideoTrack.auto();
    } else if (track.id == 'no') {
      native = VideoTrack.no();
    } else {
      native = _player.state.tracks.video.firstWhere(
        (v) => v.id == track.id,
        orElse: () => VideoTrack(track.id, track.title, track.language),
      );
    }
    await _player.setVideoTrack(native);
  }

  void _updateStatus(PlaybackStatus newStatus) {
    if (_status != newStatus) {
      _status = newStatus;
      _statusController.add(newStatus);
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _clearPausedResume();
    cancelNextEpisodePreload();
    _disposed = true;
    _sessionEpoch++;
    _openEpoch++;
    final dashInput = _dashInput;
    _dashInput = null;
    await dashInput?.close();
    final closing = _retireEmbedded();
    _embeddedTexture.dispose();
    _videoRevision.dispose();
    _seekEvidenceGeneration = null;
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
    if (_nativeCreated) await _player.dispose();
    await _retiringPlayer;
    await _statusController.close();
    await _positionController.close();
    await _durationController.close();
    await _bufferController.close();
    await _volumeController.close();
    await _rateController.close();
    await _dimensionsController.close();
    await _errorController.close();
    await _audioTracksController.close();
    await _subtitleTracksController.close();
    await _videoTracksController.close();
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
  double get volume => _volume;
  @override
  double get rate => _mpvOwnsPlayback ? _rate : 1.0;
  @override
  VideoDimensions get dimensions => _dimensions;
  @override
  String? get currentError => _currentError;
  @override
  MediaPlaySpec? get currentSpec => _currentSpec;

  /// 最近 40 条引擎日志（④ 诊断闭环；只读快照，供错误面板展示与复制）。
  List<String> get recentPlayerLogs => _mpvOwnsPlayback ? _recentLogs.entries : const [];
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
