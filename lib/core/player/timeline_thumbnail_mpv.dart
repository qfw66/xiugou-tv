import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

import '../net/http_client_factory.dart';
import 'dash_mpv.dart';
import 'hls_ad_analysis.dart' show HlsThumbnailSegment;
import 'hls_playlist_probe.dart' show hlsManifestHeaders;
import 'live_stream_tuning.dart';
import 'timeline_thumbnail.dart';

part 'timeline_thumbnail_segment.dart';

/// Thumbnail decoding needs random access to the HLS timeline. The foreground
/// sequential-manifest workaround must not select its non-seeking AVIO path.
/// Request headers and the explicit proxy are still taken from the same source.
Map<String, String> timelineThumbnailStreamProperties(
  TimelineThumbnailSource source,
) {
  final uri = Uri.tryParse(source.url);
  final sequentialHls =
      uri != null &&
      (uri.isScheme('http') || uri.isScheme('https')) &&
      RegExp(r'\.m3u8?$', caseSensitive: false).hasMatch(uri.path) &&
      source.streamLavfOptions == 'seekable=0' &&
      !source.curlEnabled;
  return {
    'http-proxy': source.httpProxy,
    'stream-lavf-o': sequentialHls ? '' : source.streamLavfOptions,
    'curl-enabled': sequentialHls || source.curlEnabled ? 'yes' : 'no',
  };
}

/// Low-quality, keyframe-first decoder and JPEG screenshot properties for hover
/// thumbnails. Avoids full-GOP software decoding and PNG compression overhead.
Map<String, String> timelineThumbnailDecoderProperties(
  TimelineThumbnailSource source,
) => {
  'ao': 'null',
  'vid': 'auto',
  'aid': 'no',
  'sid': 'no',
  'audio-display': 'no',
  'sub-auto': 'no',
  'autoload-files': 'no',
  'hwdec': 'no',
  'vf': 'scale=240:-2:flags=fast_bilinear',
  'sws-scaler': 'fast-bilinear',
  'sws-fast': 'yes',
  'hr-seek': 'no',
  'vd-lavc-fast': 'yes',
  'vd-lavc-skiploopfilter': 'all',
  'vd-lavc-threads': '4',
  'demuxer-lavf-probesize': '${1024 * 1024}',
  'demuxer-lavf-analyzeduration': '1.0',
  'cache': 'no',
  'cache-on-disk': 'no',
  'demuxer-readahead-secs': '0',
  'demuxer-max-bytes': '${2 * 1024 * 1024}',
  'demuxer-max-back-bytes': '0',
  'network-timeout': '5',
  'screenshot-format': 'jpeg',
  'screenshot-jpeg-quality': '70',
  'screenshot-high-bit-depth': 'no',
  'screenshot-tag-colorspace': 'no',
  ...timelineThumbnailStreamProperties(source),
};

bool _isHlsUrl(String url) {
  final uri = Uri.tryParse(url);
  final path = uri?.path ?? url;
  return RegExp(r'\.m3u8?$', caseSensitive: false).hasMatch(path);
}

/// Uses the shipped libmpv runtime with its own silent, windowless decoder.
/// The foreground player and its command queue are never passed to this class.
class TimelineThumbnailMpvSession implements InterruptibleThumbnailSession {
  TimelineThumbnailMpvSession(this.source);

  static const _hlsInPlaceTimeout = Duration(milliseconds: 1800);
  static const _sameKeyframeGrace = Duration(milliseconds: 110);

  final TimelineThumbnailSource source;
  Player? _player;
  DashMpv? _dashMpv;
  Directory? _directory;
  Future<Uint8List?>? _operation;
  Future<void>? _closing;
  late final _segments = _ThumbnailSegments(source);
  var _cancelled = Completer<void>();
  bool _closed = false;
  bool _opened = false;
  bool _mediaVerified = false;
  bool _hlsForceReopen = false;
  bool _observingSeeking = false;
  bool _unsupported = false;
  String? _openedPath;
  int _captureId = 0;
  void Function(bool seeking)? _onSeekingChange;
  @override
  Future<Uint8List?> capture(Duration position) {
    if (_closed || _unsupported) return Future.value();
    if (_operation != null) {
      throw StateError('A preview capture is already running');
    }
    _cancelled = Completer<void>();
    final operation = _capture(position);
    _operation = operation;
    operation.whenComplete(() {
      if (identical(_operation, operation)) _operation = null;
    }).ignore();
    return operation;
  }

  Future<NativePlayer?> _prepare() async {
    if (_closed) return null;
    final player = _player ??= Player(
      configuration: const PlayerConfiguration(
        vo: 'null',
        muted: true,
        pitch: false,
        libass: false,
        bufferSize: 2 * 1024 * 1024,
        logLevel: MPVLogLevel.error,
        protocolWhitelist: mpvProtocolWhitelist,
      ),
    );
    final native = player.platform;
    if (native is! NativePlayer) {
      _unsupported = true;
      return null;
    }
    if (_directory == null) {
      _directory = await Directory.systemTemp.createTemp('xiugou-timeline-');
      final properties = timelineThumbnailDecoderProperties(source);
      await Future.wait([
        for (final property in properties.entries)
          native.setProperty(property.key, property.value),
      ]);
      if (_closed) return null;
      // media_kit property setters do not report native rejection. Verify the
      // effective route rather than silently fetching via a different exit.
      if (await native.getProperty('http-proxy') != source.httpProxy) {
        throw StateError('The preview transport could not be applied');
      }
      await native.observeProperty('seeking', (value) async {
        if (_closed) return;
        _onSeekingChange?.call(value == 'yes');
      });
      _observingSeeking = true;
    }
    return _closed ? null : native;
  }

  @override
  void cancelCapture() {
    if (_cancelled.isCompleted) return;
    _cancelled.complete();
    _segments.cancel();
  }

  Future<Uint8List?> _capture(Duration position) async {
    final deadline = DateTime.now().add(const Duration(seconds: 12));
    final segment = source.segments?.at(position);
    final download = segment == null ? null : _segments.load(segment);
    final native = await _prepare();
    if (native == null || _cancelled.isCompleted) return null;
    if (segment != null && download != null) {
      final bytes = await download;
      if (_cancelled.isCompleted) return null;
      if (bytes != null) {
        try {
          final path = await _segments.playlist(_directory!, segment, bytes);
          if (_cancelled.isCompleted) return null;
          final frame = await _decode(native, position - segment.start,
              DateTime.now().add(const Duration(milliseconds: 1500)),
              segmentPath: path);
          if (frame != null) return frame;
        } catch (_) {
          // A segment may depend on the previous GOP. Retry on the full timeline.
        }
      }
    }
    if (_cancelled.isCompleted) return null;
    return _decode(native, position, deadline);
  }

  Future<Uint8List?> _decode(
    NativePlayer native,
    Duration position,
    DateTime deadline, {
    String? segmentPath,
    bool forceReopen = false,
  }) async {
    final targetPath = segmentPath ?? source.url;
    final sameMedia = _opened && _openedPath == targetPath;
    final isHls = segmentPath == null && _isHlsUrl(source.url);
    final inPlace =
        !forceReopen &&
        sameMedia &&
        (_dashMpv != null || !isHls || !_hlsForceReopen);

    Future<void> seek() => native.command([
      'seek',
      (position.inMicroseconds / Duration.microsecondsPerSecond)
          .toStringAsFixed(6),
      'absolute+keyframes',
    ]);

    var seenSeeking = false;
    var seekSettled = false;
    Completer<void>? seekDone;
    double? previousTime;
    final seekStart = Stopwatch();

    if (_dashMpv case final dash?) {
      final sent = await dash.seek(
        seek,
        current: () => !_closed && !_cancelled.isCompleted,
      );
      if (!sent) return null;
      seenSeeking = true;
      seekSettled = true;
    } else if (!inPlace) {
      _mediaVerified = false;
      final media = Media(
        targetPath,
        httpHeaders: segmentPath == null ? source.httpHeaders : null,
        start: position == Duration.zero ? null : position,
      );
      Future<void> load() => native.open(media, play: false, synchronized: false);
      if (source.convertedDash) {
        final dash = DashMpv.forPlayer(native);
        await dash.configure(true);
        if (_cancelled.isCompleted) return null;
        _dashMpv = dash;
        try {
          await dash.open(media.uri, load);
        } catch (_) {
          _unsupported = true;
          rethrow;
        }
      } else {
        await load();
      }
      if (_cancelled.isCompleted) return null;
      _opened = true;
      _openedPath = targetPath;
      seenSeeking = true;
    } else {
      final before = await Future.wait([
        native.getProperty('time-pos'),
        native.getProperty('seeking'),
      ]);
      if (_closed || _cancelled.isCompleted) return null;
      previousTime = double.tryParse(before[0]);
      if (before[1] == 'yes') seenSeeking = true;
      seekDone = Completer<void>();
      _onSeekingChange = (seeking) {
        if (seeking) {
          seenSeeking = true;
        } else if (seenSeeking) {
          seekSettled = true;
          if (!seekDone!.isCompleted) seekDone.complete();
        }
      };
      seekStart.start();
      await seek();
    }

    final file = File(p.join(_directory!.path, 'frame-${_captureId++}.jpg'));
    final waitDeadline = inPlace && isHls
        ? _earlier(deadline, DateTime.now().add(_hlsInPlaceTimeout))
        : deadline;
    try {
      while (!_cancelled.isCompleted && DateTime.now().isBefore(waitDeadline)) {
        if (!_mediaVerified) {
          if (source.segments != null || segmentPath != null) {
            final path = await native.getProperty('path');
            if (path.isEmpty ||
                path != targetPath && Media(path).uri != Media(targetPath).uri) {
              await Future<void>.delayed(const Duration(milliseconds: 12));
              continue;
            }
          }
          final meta = await Future.wait([
            native.getProperty('seekable'),
            native.getProperty('current-tracks/video/id'),
            native.getProperty('current-tracks/video/image'),
            native.getProperty('current-tracks/video/albumart'),
            native.getProperty('width'),
          ]);
          if (_closed || _cancelled.isCompleted) return null;
          if (meta[0] == 'no') {
            if (segmentPath == null) _unsupported = true;
            return null;
          }
          if (meta[2] == 'yes' || meta[3] == 'yes') {
            if (segmentPath == null) _unsupported = true;
            return null;
          }
          final width = int.tryParse(meta[4]) ?? 0;
          if (meta[1].isEmpty || width <= 0) {
            await Future<void>.delayed(const Duration(milliseconds: 12));
            continue;
          }
          _mediaVerified = true;
        }

        final state = await Future.wait([
          native.getProperty('seeking'),
          native.getProperty('time-pos'),
        ]);
        if (_closed || _cancelled.isCompleted) return null;
        final seeking = state[0];
        if (seeking == 'yes') seenSeeking = true;
        final time = double.tryParse(state[1]);
        final target = position.inMicroseconds / Duration.microsecondsPerSecond;

        bool ready;
        if (!inPlace || _dashMpv != null) {
          ready = seeking == 'no' && time != null;
        } else if (seeking != 'no' || time == null) {
          ready = false;
        } else if (seekSettled || seenSeeking) {
          ready = true;
        } else {
          // Same-keyframe seek may never flip `seeking` to yes. Wait briefly
          // so mpv has time to enter seeking if a real jump is queued.
          final elapsed = seekStart.elapsed;
          final sameSpot =
              previousTime != null && (time - previousTime).abs() < 0.05;
          ready =
              elapsed >= _sameKeyframeGrace &&
              sameSpot &&
              (time - target).abs() <= 12.0;
        }

        if (ready) {
          await native.command(['screenshot-to-file', file.path, 'video']);
          if (_closed || _cancelled.isCompleted) return null;
          if (await file.exists()) {
            final length = await file.length();
            if (_closed || _cancelled.isCompleted) return null;
            if (length > 0 && length <= 1024 * 1024) {
              final bytes = await file.readAsBytes();
              return _closed || _cancelled.isCompleted ? null : bytes;
            }
            return null;
          }
        }

        const step = Duration(milliseconds: 12);
        if (seekDone != null && !seekDone.isCompleted) {
          await Future.any<void>([
            seekDone.future,
            _cancelled.future,
            Future<void>.delayed(step),
          ]);
        } else {
          await Future.any<void>([
            _cancelled.future,
            Future<void>.delayed(step),
          ]);
        }
      }

      if (!_cancelled.isCompleted && inPlace && isHls && DateTime.now().isBefore(deadline)) {
        // Some HLS demuxers never finish a paused in-place seek. Fall back to
        // reopening at the target position for this session.
        _hlsForceReopen = true;
        _onSeekingChange = null;
        return await _decode(
          native,
          position,
          deadline,
          segmentPath: segmentPath,
          forceReopen: true,
        );
      }
      if (!_cancelled.isCompleted) {
        throw TimeoutException('The preview frame was not ready');
      }
      return null;
    } finally {
      _onSeekingChange = null;
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // The session directory is removed again on close.
      }
    }
  }

  static DateTime _earlier(DateTime a, DateTime b) => a.isBefore(b) ? a : b;

  @override
  Future<void> dispose() {
    _closed = true;
    cancelCapture();
    return _closing ??= _dispose();
  }

  Future<void> _dispose() async {
    try {
      await _operation;
    } catch (_) {
      // Failed captures still own a native decoder and temporary directory.
    }
    final player = _player;
    _player = null;
    try {
      if (player != null) {
        final native = player.platform;
        if (native is NativePlayer && _observingSeeking) {
          _observingSeeking = false;
          _onSeekingChange = null;
          try {
            await native.unobserveProperty('seeking');
          } catch (_) {}
        }
        final dash = _dashMpv;
        if (native is NativePlayer && dash != null) {
          await dash.release(() => native.dispose(synchronized: false));
        } else if (native is NativePlayer) {
          await native.dispose(synchronized: false);
        } else {
          await player.dispose();
        }
      }
    } finally {
      final directory = _directory;
      _directory = null;
      try {
        if (directory != null && await directory.exists()) {
          await directory.delete(recursive: true);
        }
      } catch (_) {
      }
    }
  }
}
