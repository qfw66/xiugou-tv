import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/scheduler.dart';

import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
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

/// Uses the shipped libmpv runtime with its own silent, windowless decoder.
/// The foreground player and its command queue are never passed to this class.
class TimelineThumbnailMpvSession implements InterruptibleThumbnailSession {
  TimelineThumbnailMpvSession(this.source);

  final TimelineThumbnailSource source;
  Player? _player;
  DashMpv? _dashMpv;
  VideoController? _video;
  Directory? _directory;
  Future<Uint8List?>? _operation;
  Future<void>? _closing;
  late final _segments = _ThumbnailSegments(source);
  var _cancelled = Completer<void>();
  bool _closed = false;
  bool _opened = false;
  bool _unsupported = false;
  int _captureId = 0;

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
        muted: true,
        pitch: false,
        libass: false,
        bufferSize: 2 * 1024 * 1024,
        logLevel: MPVLogLevel.error,
        protocolWhitelist: mpvProtocolWhitelist,
      ),
    );
    _video ??= VideoController(player);
    SchedulerBinding.instance.ensureVisualUpdate();
    final native = player.platform;
    if (native is! NativePlayer) {
      _unsupported = true;
      return null;
    }
    if (_directory == null) {
      _directory = await Directory.systemTemp.createTemp('xiugou-timeline-');
      final properties = <String, String>{
        'ao': 'null',
        'aid': 'no',
        'sid': 'no',
        'audio-display': 'no',
        'sub-auto': 'no',
        'autoload-files': 'no',
        'hwdec': 'no',
        'vf': 'scale=320:-2',
        'cache': 'no',
        'cache-on-disk': 'no',
        'demuxer-readahead-secs': '0',
        'demuxer-max-bytes': '${2 * 1024 * 1024}',
        'demuxer-max-back-bytes': '0',
        'network-timeout': '5',
        'screenshot-format': 'png',
        'screenshot-png-compression': '1',
        ...timelineThumbnailStreamProperties(source),
      };
      for (final property in properties.entries) {
        if (_closed) return null;
        await native.setProperty(property.key, property.value);
      }
      if (_closed) return null;
      // media_kit property setters do not report native rejection. Verify the
      // effective route rather than silently fetching via a different exit.
      if (await native.getProperty('http-proxy') != source.httpProxy) {
        throw StateError('The preview transport could not be applied');
      }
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

  Future<Uint8List?> _decode(NativePlayer native, Duration position, DateTime deadline,
      {String? segmentPath}) async {
    final scheme = Uri.tryParse(source.url)?.scheme;
    final network = scheme == 'http' || scheme == 'https';
    Future<void> seek() => native.command([
      'seek',
      (position.inMicroseconds / Duration.microsecondsPerSecond).toStringAsFixed(6),
      'absolute+exact',
    ]);
    // A cancelled hover doesn't cancel the native start seek. Reuse the DASH
    // demuxer and wait for that seek instead of interrupting it with loadfile.
    if (_dashMpv case final dash?) {
      await dash.seek(seek, current: () => !_closed && !_cancelled.isCompleted);
    } else if (segmentPath != null || !_opened || network || p.extension(source.url).toLowerCase() == '.m3u8') {
      if (source.convertedDash) {
        final dash = DashMpv.forPlayer(native);
        await dash.configure(true);
        if (_cancelled.isCompleted) return null;
        _dashMpv = dash;
      }
      // Some HLS demuxers never finish a paused in-place seek. Opening at the
      // target rebuilds the demuxer without touching the foreground player.
      final media = Media(
        segmentPath ?? source.url,
        httpHeaders: segmentPath == null ? source.httpHeaders : null,
        start: position == Duration.zero ? null : position,
      );
      Future<void> load() => native.open(media, play: false, synchronized: false);
      await (_dashMpv?.open(media.uri, load) ?? load());
      if (_cancelled.isCompleted) return null;
      if (!_opened) {
        await Future.any<void>([
          _video!.waitUntilFirstFrameRendered,
          _cancelled.future,
        ]).timeout(deadline.difference(DateTime.now()));
      }
      if (_cancelled.isCompleted) return null;
      _opened = true;
    } else {
      await seek();
    }
    // The first network load and frame readiness share one bounded budget.
    final file = File(p.join(_directory!.path, 'frame-${_captureId++}.png'));
    try {
      while (!_cancelled.isCompleted && DateTime.now().isBefore(deadline)) {
        if (source.segments != null) {
          // Distinct segments can have identical local timestamps.
          final path = await native.getProperty('path');
          final expected = segmentPath ?? source.url;
          if (path.isEmpty || path != expected && Media(path).uri != Media(expected).uri) {
            await Future<void>.delayed(const Duration(milliseconds: 16));
            continue;
          }
        }
        final seekable = await native.getProperty('seekable');
        if (_closed) return null;
        if (seekable == 'no') {
          if (segmentPath == null) _unsupported = true;
          return null;
        }
        final video = await native.getProperty('current-tracks/video/id');
        if (_closed) return null;
        final image = await native.getProperty('current-tracks/video/image');
        if (_closed) return null;
        final album = await native.getProperty('current-tracks/video/albumart');
        if (_closed) return null;
        if (image == 'yes' || album == 'yes') {
          if (segmentPath == null) _unsupported = true;
          return null;
        }
        final time = double.tryParse(await native.getProperty('time-pos'));
        if (_closed) return null;
        final seeking = await native.getProperty('seeking');
        if (_closed) return null;
        final width = int.tryParse(await native.getProperty('width')) ?? 0;
        if (_cancelled.isCompleted) return null;
        final target = position.inMicroseconds / Duration.microsecondsPerSecond;
        if (video.isNotEmpty &&
            width > 0 &&
            seeking == 'no' &&
            time != null &&
            (time - target).abs() <= 0.75) {
          await native.command(['screenshot-to-file', file.path, 'video']);
          if (_closed) return null;
          if (await file.exists()) {
            final length = await file.length();
            if (_closed) return null;
            if (length > 0 && length <= 1024 * 1024) {
              final bytes = await file.readAsBytes();
              return _closed ? null : bytes;
            }
            return null;
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      if (!_cancelled.isCompleted) throw TimeoutException('The preview frame was not ready');
      return null;
    } finally {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // The session directory is removed again on close.
      }
    }
  }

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
    _video = null;
    try {
      if (player != null) {
        final native = player.platform;
        final dash = _dashMpv;
        if (dash != null && native is NativePlayer) {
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
        // A transient OS file lock must not affect the foreground player.
      }
    }
  }
}
