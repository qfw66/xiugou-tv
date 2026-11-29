part of 'vod_detail_dialog.dart';

class _DetailLogo {
  _DetailLogo(this.url, TmdbRouteScope? scope)
    : provider = tmdbTitleLogoImage(url, scope: scope);

  final String url;
  final ImageProvider provider;

  // One decoded playback-origin logo survives LRU eviction while the detail
  // is unmounted. The live listener keeps the existing ImageCache key usable.
  static ({_DetailLogo owner, ImageStream stream, ImageStreamListener listener})?
  _playbackLogo;

  static void retainForPlayback(_DetailLogo? logo) {
    _releasePlaybackLogo();
    if (logo == null) return;
    const config = ImageConfiguration.empty;
    final provider = logo.provider;
    // The resized logo key resolves synchronously.
    unawaited(provider.obtainKey(config).then<void>((key) {
      final status = PaintingBinding.instance.imageCache.statusForKey(key);
      if (!status.tracked || status.pending) return;
      final stream = provider.resolve(config);
      var decoded = false;
      final listener = ImageStreamListener((frame, synchronous) {
        decoded = synchronous;
        frame.dispose();
      }, onError: (_, _) {});
      stream.addListener(listener);
      if (decoded) {
        _playbackLogo = (owner: logo, stream: stream, listener: listener);
      } else {
        stream.removeListener(listener);
      }
    }));
  }

  static void _releasePlaybackLogo() {
    final retained = _playbackLogo;
    _playbackLogo = null;
    if (retained != null) retained.stream.removeListener(retained.listener);
  }

  void releaseAfterReattach() {
    final retained = _playbackLogo;
    if (retained == null ||
        identical(retained.owner, this) ||
        retained.owner.url != url) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(_playbackLogo?.listener, retained.listener)) {
        _releasePlaybackLogo();
      }
    });
  }

  Future<void> evict() async {
    if (_playbackLogo?.owner.url == url) _releasePlaybackLogo();
    await provider.evict();
  }
}

/// Owns the first decoded frame until its caller transfers or releases it.
class _DetailImageProbe {
  _DetailImageProbe(String url, {bool landscape = false, TmdbRouteScope? scope})
    : _stream = tmdbArtworkImage(url, scope: scope).resolve(ImageConfiguration.empty) {
    _listener = ImageStreamListener((frame, _) {
      if (landscape && frame.image.width <= frame.image.height) {
        frame.dispose();
        _finish();
      } else {
        _finish(frame);
      }
    }, onError: (_, _) => _finish());
    _deadline = Timer(const Duration(seconds: 8), cancel);
    _stream.addListener(_listener);
  }

  final ImageStream _stream;
  final _result = Completer<ImageInfo?>();
  late final ImageStreamListener _listener;
  late final Timer _deadline;

  Future<ImageInfo?> get frame => _result.future;

  void cancel() {
    if (_result.isCompleted) return;
    // The provider may still finish the download after our listener leaves.
    _stream.completer?.addEphemeralErrorListener((_, _) {});
    _finish();
  }

  void _finish([ImageInfo? image]) {
    _deadline.cancel();
    _stream.removeListener(_listener);
    _result.complete(image);
  }
}

String? _artworkUrl(String? raw) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;
  if (TmdbImageEndpoint.automaticPath(value) != null) return value;
  final uri = Uri.tryParse(value);
  return uri != null &&
          (uri.isScheme('https') || uri.isScheme('http')) &&
          uri.host.isNotEmpty
      ? value
      : null;
}

List<String> _episodePosterUrls(
  TmdbMovie? movie,
  String? displayedScene,
  Iterable<String?> sitePosters,
) {
  if (movie == null || movie.backdropFallbacks.isEmpty) return const [];
  String identity(String url) {
    final path = TmdbImageEndpoint.requestPath(url);
    return path == null ? url : path.substring(path.indexOf('/'));
  }
  final seen = <String>{
    for (final url in [movie.backdrop, movie.backdropPreview, displayedScene])
      if (url != null) identity(url),
  };
  if (displayedScene == null) {
    // Before a scene decodes the hero displays a blurred site poster.
    for (final pic in sitePosters.whereType<String>()) {
      final source = PosterSource.parse(pic);
      seen.add(identity(source.url));
      if (source.fallbackUrl case final fallback?) seen.add(identity(fallback));
    }
  }
  final posters = <String>[];
  for (final raw in movie.backdropFallbacks) {
    final url = _artworkUrl(raw);
    if (url == null) continue;
    final key = identity(url);
    if (seen.add(key)) {
      posters.add(TmdbImageEndpoint.automatic.urlFor(key, 'w300') ?? url);
    }
  }
  return posters;
}

ImageProvider? _sitePosterProvider(String pic) {
  if (pic.isEmpty) return null;
  final url = PosterSource.parse(pic).url;
  if (url.startsWith('//')) {
    final absolute = 'https:$url';
    return _artworkUrl(absolute) == null
        ? null
        : posterImageProvider('https:$pic', targetWidth: 336);
  }
  if (url.toLowerCase().startsWith('data:image/') || _artworkUrl(url) != null) {
    return posterImageProvider(pic, targetWidth: 336);
  }
  return null;
}

Widget _sitePosterImage(
  List<ImageProvider> providers, {
  required Widget fallback,
  Alignment alignment = Alignment.center,
}) {
  Widget load(int index) => index == providers.length
      ? fallback
      : Image(
          image: providers[index],
          fit: BoxFit.cover,
          alignment: alignment,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => load(index + 1),
        );
  return load(0);
}
