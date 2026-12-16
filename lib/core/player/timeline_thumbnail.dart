import 'dart:async';

import 'package:flutter/foundation.dart';

import 'hls_ad_analysis.dart' show HlsThumbnailIndex;

/// The transport actually used by an opened media session. A replacement open,
/// including a retry through a different route, must use a new [sessionKey].
/// Headers and proxy values are kept in memory and must not be logged.
@immutable
class TimelineThumbnailSource {
  TimelineThumbnailSource({
    required this.sessionKey,
    required this.url,
    required this.httpProxy,
    Map<String, String> httpHeaders = const {},
    this.streamLavfOptions = '',
    this.curlEnabled = true,
    this.convertedDash = false,
    this.segments,
  }) : httpHeaders = Map.unmodifiable(httpHeaders);

  final Object sessionKey;
  final String url;
  final Map<String, String> httpHeaders;
  final HlsThumbnailIndex? segments;

  /// An empty value explicitly selects a direct connection.
  final String httpProxy;
  final String streamLavfOptions;
  final bool curlEnabled;
  final bool convertedDash;

  @override
  bool operator ==(Object other) =>
      other is TimelineThumbnailSource &&
      other.sessionKey == sessionKey &&
      other.url == url &&
      other.httpProxy == httpProxy &&
      other.streamLavfOptions == streamLavfOptions &&
      other.curlEnabled == curlEnabled &&
      other.convertedDash == convertedDash &&
      identical(other.segments, segments) &&
      mapEquals(other.httpHeaders, httpHeaders);

  @override
  int get hashCode => Object.hash(
    sessionKey,
    url,
    httpProxy,
    streamLavfOptions,
    curlEnabled,
    convertedDash,
    segments,
    Object.hashAllUnordered(
      httpHeaders.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );
}

/// Optional capability: publish null before closing or replacing media, and
/// publish a source only after its effective headers and route are known.
abstract interface class TimelineThumbnailSourceProvider {
  ValueListenable<TimelineThumbnailSource?> get timelineThumbnailSource;
}

/// A private decoder. Implementations must never control the foreground player.
abstract interface class TimelineThumbnailSession {
  Future<Uint8List?> capture(Duration position);
  Future<void> dispose();
}

/// Lets a new settled target interrupt a slow decoder without disposing it.
abstract interface class InterruptibleThumbnailSession
    implements TimelineThumbnailSession {
  void cancelCapture();
}

typedef TimelineThumbnailSessionFactory =
    TimelineThumbnailSession Function(TimelineThumbnailSource source);

@immutable
class TimelineThumbnailFrame {
  const TimelineThumbnailFrame(this.position, this.bytes);

  final Duration position;
  final Uint8List bytes;
}

/// One debounced request at a time, with a bounded per-media memory cache.
/// Obsolete work may finish, but can never publish into a later hover or media.
class TimelineThumbnailController
    extends ValueNotifier<TimelineThumbnailFrame?> {
  TimelineThumbnailController({
    required this.createSession,
    this.debounce = const Duration(milliseconds: 65),
    this.bucketSize = const Duration(seconds: 2),
    this.requestTimeout = const Duration(seconds: 15),
    this.maxEntries = 32,
    this.maxCacheBytes = 4 * 1024 * 1024,
  }) : assert(bucketSize > Duration.zero),
       assert(maxEntries > 0),
       assert(maxCacheBytes > 0),
       super(null);

  final TimelineThumbnailSessionFactory createSession;
  final Duration debounce;
  final Duration bucketSize;
  final Duration requestTimeout;
  final int maxEntries;
  final int maxCacheBytes;
  final _cache = <int, Uint8List?>{};
  int _cacheBytes = 0;
  TimelineThumbnailSource? _source;
  TimelineThumbnailSession? _session;
  Future<void> _retiring = Future<void>.value();
  Timer? _timer;
  _ThumbnailRequest? _pending;
  _ThumbnailRequest? _capturing;
  int? _target;
  int _epoch = 0;
  int _revision = 0;
  bool _busy = false;
  bool _closed = false;

  /// Completes when decoders retired so far have released their resources.
  Future<void> get released => _retiring;

  void setSource(TimelineThumbnailSource? source) {
    if (_closed || source == _source) return;
    _epoch++;
    _source = source;
    hide();
    _cache.clear();
    _cacheBytes = 0;
  }

  void hover(Duration position) {
    if (_closed || _source == null) return;
    final micros = position.inMicroseconds < 0 ? 0 : position.inMicroseconds;
    final bucket =
        micros ~/ bucketSize.inMicroseconds * bucketSize.inMicroseconds;
    if (_target == bucket) return;
    _timer?.cancel();
    _pending = null;
    _target = bucket;
    final revision = ++_revision;
    if (_cache.containsKey(bucket)) {
      final bytes = _cache.remove(bucket);
      _cache[bucket] = bytes;
      value = bytes == null
          ? null
          : TimelineThumbnailFrame(Duration(microseconds: bucket), bytes);
      return;
    }
    value = null;
    final request = _ThumbnailRequest(_epoch, revision, bucket, _source!);
    _timer = Timer(debounce, () {
      _timer = null;
      if (!_current(request)) return;
      _pending = request;
      if (_capturing != null && _capturing!.bucket != bucket) {
        final session = _session;
        if (session is InterruptibleThumbnailSession) {
          _capturing = null;
          session.cancelCapture();
        }
      }
      unawaited(_pump());
    });
  }

  void hide() {
    if (_closed) return;
    _revision++;
    _timer?.cancel();
    _timer = null;
    _pending = null;
    _target = null;
    value = null;
    _retire();
  }

  bool _current(_ThumbnailRequest request) =>
      !_closed &&
      request.epoch == _epoch &&
      request.revision == _revision &&
      request.bucket == _target &&
      request.source == _source;

  void _retire() {
    final session = _session;
    _session = null;
    if (session == null) return;
    final previous = _retiring;
    _retiring = previous.then((_) async {
      try {
        await session.dispose();
      } catch (_) {
        // Preview cleanup must not escape into foreground playback.
      }
    });
  }

  Future<void> _pump() async {
    if (_busy || _closed) return;
    _busy = true;
    try {
      while (!_closed && _pending != null) {
        final request = _pending!;
        _pending = null;
        await _retiring;
        if (!_current(request)) continue;
        if (_cache.containsKey(request.bucket)) {
          final cached = _cache.remove(request.bucket);
          _cache[request.bucket] = cached;
          value = cached == null
              ? null
              : TimelineThumbnailFrame(
                  Duration(microseconds: request.bucket),
                  cached,
                );
          continue;
        }
        Uint8List? bytes;
        TimelineThumbnailSession? session;
        var failed = false;
        try {
          session = _session ??= createSession(request.source);
          _capturing = request;
          bytes = await session
              .capture(Duration(microseconds: request.bucket))
              .timeout(requestTimeout);
          if (!identical(_capturing, request)) continue;
        } catch (_) {
          failed = true;
          _retire();
        } finally {
          _capturing = null;
        }
        if (_closed || request.epoch != _epoch || request.source != _source) {
          continue;
        }
        if (failed) {
          // A transient transport or decode failure says nothing about whether
          // this position has an image. Let a later hover try it again.
          if (_current(request)) _target = null;
          continue;
        }
        // Pointer exit retires the decoder; its cancellation is not a cached
        // empty frame for this media position.
        if (!identical(session, _session)) continue;
        if (bytes != null && (bytes.isEmpty || bytes.length > maxCacheBytes)) {
          bytes = null;
        }
        _remember(request.bucket, bytes);
        if (_current(request)) {
          value = bytes == null
              ? null
              : TimelineThumbnailFrame(
                  Duration(microseconds: request.bucket),
                  bytes,
                );
        }
      }
    } finally {
      _busy = false;
    }
  }

  void _remember(int bucket, Uint8List? bytes) {
    final previous = _cache.remove(bucket);
    _cacheBytes -= previous?.length ?? 0;
    _cache[bucket] = bytes;
    _cacheBytes += bytes?.length ?? 0;
    while (_cache.length > maxEntries || _cacheBytes > maxCacheBytes) {
      _cacheBytes -= _cache.remove(_cache.keys.first)?.length ?? 0;
    }
  }

  @override
  void dispose() {
    if (_closed) return;
    _timer?.cancel();
    _timer = null;
    _pending = null;
    _target = null;
    _retire();
    _closed = true;
    _epoch++;
    _source = null;
    _cache.clear();
    _cacheBytes = 0;
    super.dispose();
  }
}

class _ThumbnailRequest {
  const _ThumbnailRequest(this.epoch, this.revision, this.bucket, this.source);

  final int epoch;
  final int revision;
  final int bucket;
  final TimelineThumbnailSource source;
}
