part of 'mpv_player_engine.dart';

typedef OsdMetricSelection = ({bool speed, bool codec, bool fps});
typedef OsdMediaMetrics = ({
  double? bytesPerSecond,
  bool viaProxy,
  String? codec,
  double? fps,
});
const OsdMediaMetrics _unknownOsdMetrics = (
  bytesPerSecond: null,
  viaProxy: false,
  codec: null,
  fps: null,
);

bool isOsdLocalFile(String url) {
  if (url.isEmpty) return false;
  final uri = Uri.tryParse(url);
  return uri?.isScheme('file') == true ||
      p.windows.isAbsolute(url) ||
      uri?.hasScheme == false;
}

/// `cache-speed` is libmpv's raw input bytes per second for this demuxer.
/// The separate weak client receives property events without blocking the UI on I/O.
class _OsdObserver {
  _OsdObserver(this.engine, this.selection);
  final MpvPlayerEngine engine;
  final OsdMetricSelection selection;
  late final _controller = StreamController<OsdMediaMetrics>(
    onListen: _start,
    onCancel: _stop,
  );
  Stream<OsdMediaMetrics> get stream => _controller.stream.distinct();
  MpvNativeObservation? _observation;
  Timer? _timer;
  bool _pending = false;
  (int, int)? _identity;

  void _start() {
    if (engine._disposed) {
      close();
      return;
    }
    engine._osdObservers.add(this);
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _poll());
    _poll();
  }

  Future<void> _poll() async {
    if (_pending) return;
    final expected = engine._openedMediaUri;
    final identity = engine.decodeSessionIdentity;
    final ready =
        engine._nativeCreated &&
        engine._acceptMediaEvents &&
        expected != null &&
        engine._status != PlaybackStatus.error &&
        engine._status != PlaybackStatus.idle;
    if (!ready || _identity != identity) {
      _observation?.close();
      _observation = null;
      _identity = identity;
      _controller.add(_unknownOsdMetrics);
    }
    if (!ready) return;
    final player = engine._player;
    if (player.platform is! NativePlayer) return;
    _pending = true;
    try {
      if (_observation == null) {
        final handle = await player.handle;
        if (_timer == null ||
            !engine._acceptMediaEvents ||
            engine.decodeSessionIdentity != identity ||
            !identical(player, engine._player)) {
          return;
        }
        _observation = MpvNativeObservation.properties(handle, 'xiugou-osd', [
          'path',
          if (selection.speed) ...['cache-speed', 'http-proxy'],
          if (selection.codec) 'video-format',
          if (selection.fps) 'container-fps',
        ]);
      }
      final sample = _observation!.read();
      final path = sample['path'];
      if (path == null ||
          !MpvPlayerEngine._sameSnapshotMediaPath(expected, path)) {
        _controller.add(_unknownOsdMetrics);
        return;
      }
      double? number(String key) {
        final value = double.tryParse(sample[key] ?? '');
        return value != null && value.isFinite && value >= 0 ? value : null;
      }

      final codec = sample['video-format'];
      final fps = number('container-fps');
      _controller.add((
        bytesPerSecond: number('cache-speed'),
        viaProxy: sample['http-proxy']?.isNotEmpty == true,
        codec: codec?.isNotEmpty == true ? codec : null,
        fps: fps != null && fps > 0 ? fps : null,
      ));
    } catch (_) {
      if (_timer != null) _controller.add(_unknownOsdMetrics);
    } finally {
      _pending = false;
    }
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _observation?.close();
    _observation = null;
    engine._osdObservers.remove(this);
  }

  void close() {
    _stop();
    unawaited(_controller.close());
  }
}
