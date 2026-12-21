part of 'timeline_thumbnail_mpv.dart';

/// One bounded download at a time, owned by the silent decoder. The local
/// manifest lets libavformat probe and seek without fetching the TS twice.
class _ThumbnailSegments {
  _ThumbnailSegments(this.source);

  static const _limit = 4 * 1024 * 1024;
  static const _maxCachedSegments = 4;
  static const _maxCachedBytes = 8 * 1024 * 1024;
  static const _timeout = Duration(seconds: 4);
  final TimelineThumbnailSource source;
  HttpClient? _client;
  int _slot = 0;
  final _cache = <Uri, Uint8List>{};
  int _cacheBytes = 0;
  Uri? _writtenUri;
  String? _writtenPath;

  void cancel() {
    _client?.close(force: true);
    _client = null;
  }

  HttpClient? _connect() {
    final proxy = source.httpProxy;
    final endpoint = Uri.tryParse(proxy);
    if (proxy.isNotEmpty &&
        (endpoint == null || !endpoint.isScheme('http') ||
            endpoint.host.isEmpty || endpoint.userInfo.isNotEmpty ||
            endpoint.hasQuery || endpoint.hasFragment ||
            endpoint.path.isNotEmpty && endpoint.path != '/')) {
      return null;
    }
    // Pin the actual playback route, including explicit direct connections.
    final route = proxy.isEmpty ? 'DIRECT' : 'PROXY ${endpoint!.authority}';
    return HttpClientFactory.createHttpClient(connectionTimeout: _timeout)
      ..findProxy = (_) => route;
  }

  Future<Uint8List?> load(HlsThumbnailSegment segment) async {
    final uri = segment.uri;
    final cached = _cache.remove(uri);
    if (cached != null) {
      _cache[uri] = cached;
      return cached;
    }
    try {
      final client = _client ??= _connect();
      if (client == null) return null;
      final data = await _fetch(client, uri).timeout(_timeout);
      if (!identical(client, _client)) return null;
      _remember(uri, data);
      return data;
    } catch (_) {
      cancel();
      return null;
    }
  }

  void _remember(Uri uri, Uint8List data) {
    final prev = _cache.remove(uri);
    _cacheBytes -= prev?.length ?? 0;
    _cache[uri] = data;
    _cacheBytes += data.length;
    while (_cache.length > _maxCachedSegments || _cacheBytes > _maxCachedBytes) {
      _cacheBytes -= _cache.remove(_cache.keys.first)?.length ?? 0;
    }
  }

  Future<Uint8List> _fetch(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    hlsManifestHeaders(uri, uri, source.httpHeaders).forEach(request.headers.set);
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok || response.contentLength > _limit) {
      throw const FormatException('Preview requires a complete small segment');
    }
    final buffer = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (buffer.length + chunk.length > _limit) {
        throw const FormatException('Preview segment too large');
      }
      buffer.add(chunk);
    }
    final bytes = buffer.takeBytes();
    if (bytes.length < 376 || bytes.length % 188 != 0 ||
        bytes[0] != 0x47 || bytes[188] != 0x47) {
      throw const FormatException('Expected MPEG-TS packets');
    }
    return bytes;
  }

  Future<String> playlist(Directory directory, HlsThumbnailSegment segment,
      Uint8List bytes) async {
    if (_writtenUri == segment.uri && _writtenPath != null &&
        await File(_writtenPath!).exists()) {
      return _writtenPath!;
    }
    // mpv may hold the current file until the next open completes on Windows.
    _slot ^= 1;
    final name = 'preview-$_slot';
    final manifest = File(p.join(directory.path, '$name.m3u8'));
    final seconds = segment.length.inMicroseconds / Duration.microsecondsPerSecond;
    await File(p.join(directory.path, '$name.ts')).writeAsBytes(bytes);
    await manifest.writeAsString(
      '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:${seconds.ceil()}\n'
      '#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-MEDIA-SEQUENCE:0\n'
      '#EXTINF:${seconds.toStringAsFixed(6)},\n$name.ts\n#EXT-X-ENDLIST\n',
    );
    _writtenUri = segment.uri;
    return _writtenPath = manifest.path;
  }
}
