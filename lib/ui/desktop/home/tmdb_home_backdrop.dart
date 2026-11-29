part of 'netflix_home_view.dart';

/// Reuses the encoded TMDB still across decode sizes and ImageCache eviction.
class _TmdbHomeBackdrop extends ImageProvider<_TmdbHomeBackdrop> {
  const _TmdbHomeBackdrop(this.uri, this.size);

  final Uri uri;
  final _HomeDecode size;

  static const _timeout = Duration(seconds: 15);
  static const _maxImageBytes = 16 * 1024 * 1024;
  static const _maxCacheBytes = 12 * 1024 * 1024;
  static const _maxEntries = 24;
  static final _client = HttpClientFactory.createHttpClient(
    connectionTimeout: const Duration(seconds: 8),
  );
  static final _downloads = <Uri, Future<Uint8List>>{};
  static final _cache = <Uri, Uint8List>{};
  static final _retryAfter = <Uri, DateTime>{};
  static int _cacheBytes = 0;

  @override
  Future<_TmdbHomeBackdrop> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _TmdbHomeBackdrop key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: key._decode(decode), scale: 1);

  Future<ui.Codec> _decode(ImageDecoderCallback decode) async {
    Uint8List? bytes;
    try {
      bytes = await _read(uri);
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(buffer,
          getTargetSize: (w, h) => _homeTargetSize(w, h, size));
    } catch (_) {
      if (bytes != null && identical(_cache[uri], bytes)) {
        _cacheBytes -= _cache.remove(uri)!.lengthInBytes;
        _coolDown(uri);
      }
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  static Future<Uint8List> _read(Uri uri) {
    final hit = _cache.remove(uri);
    if (hit != null) {
      _cache[uri] = hit;
      return SynchronousFuture(hit);
    }
    final retryAt = _retryAfter[uri];
    if (retryAt != null && DateTime.now().isBefore(retryAt)) {
      return Future.error(HttpException('TMDB backdrop retry deferred', uri: uri));
    }
    return _downloads.putIfAbsent(uri, () async {
      try {
        final bytes = await _download(uri);
        if (bytes.lengthInBytes <= _maxCacheBytes) {
          while (_cache.isNotEmpty && (_cache.length >= _maxEntries ||
              _cacheBytes + bytes.lengthInBytes > _maxCacheBytes)) {
            _cacheBytes -= _cache.remove(_cache.keys.first)!.lengthInBytes;
          }
          _cache[uri] = bytes;
          _cacheBytes += bytes.lengthInBytes;
        }
        _retryAfter.remove(uri);
        return bytes;
      } catch (_) {
        _coolDown(uri);
        rethrow;
      } finally {
        _downloads.remove(uri);
      }
    });
  }

  static void _coolDown(Uri uri) {
    _retryAfter.remove(uri);
    if (_retryAfter.length >= _maxEntries) {
      _retryAfter.remove(_retryAfter.keys.first);
    }
    _retryAfter[uri] = DateTime.now().add(const Duration(seconds: 30));
  }

  static Future<Uint8List> _download(Uri uri) async {
    final url = uri.toString();
    if (TmdbImageEndpoint.ownsUrl(url)) {
      return TmdbImageRouter.shared.read(url);
    }
    final request = await _client.getUrl(uri).timeout(_timeout);
    final response = await request.close().timeout(_timeout, onTimeout: () {
      request.abort();
      throw TimeoutException('TMDB backdrop response', _timeout);
    });
    if (response.statusCode != HttpStatus.ok ||
        response.contentLength > _maxImageBytes) {
      await response.listen(null).cancel();
      throw HttpException('Invalid TMDB backdrop response', uri: uri);
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(_timeout)) {
      if (bytes.length + chunk.length > _maxImageBytes) {
        throw HttpException('TMDB backdrop too large', uri: uri);
      }
      bytes.add(chunk);
    }
    if (bytes.isEmpty) throw HttpException('Empty TMDB backdrop', uri: uri);
    return bytes.takeBytes();
  }

  @override
  bool operator ==(Object other) =>
      other is _TmdbHomeBackdrop && other.uri == uri && other.size == size;

  @override
  int get hashCode => Object.hash(uri, size);
}
