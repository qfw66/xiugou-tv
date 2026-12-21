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
/// Retains one decoded playback-origin full-res backdrop across player overlay
/// unmounts so returning from playback reuses the sharp original on frame 1.
ImageInfo? _tryCloneImageInfo(ImageInfo? frame) {
  if (frame == null) return null;
  try {
    return frame.clone();
  } on StateError {
    return null;
  }
}

class _DetailBackdropPin {
  static ({
    String url,
    TmdbRouteScope? scope,
    ImageInfo frame,
    ImageStream? stream,
    ImageStreamListener? listener,
  })? _pinned;

  static void retainForPlayback(
    String? url,
    TmdbRouteScope? scope,
    ImageInfo? frame,
  ) {
    release();
    if (url == null) return;
    final cloned = _tryCloneImageInfo(frame);
    if (cloned == null) return;
    ImageStream? stream;
    ImageStreamListener? listener;
    final status = _artworkStatus(url, scope);
    if (status.tracked && !status.pending) {
      final resolved = tmdbArtworkImage(url, scope: scope)
          .resolve(ImageConfiguration.empty);
      var decoded = false;
      final l = ImageStreamListener((info, synchronous) {
        decoded = synchronous;
        info.dispose();
      }, onError: (_, _) {});
      resolved.addListener(l);
      if (decoded) {
        stream = resolved;
        listener = l;
      } else {
        resolved.removeListener(l);
      }
    }
    _pinned = (
      url: url,
      scope: scope,
      frame: cloned,
      stream: stream,
      listener: listener,
    );
  }

  static ImageInfo? peek(String url, TmdbRouteScope? scope) {
    final current = _pinned;
    if (current == null ||
        current.url != url ||
        current.scope != scope) {
      return null;
    }
    final copy = _tryCloneImageInfo(current.frame);
    if (copy == null) return null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(_pinned, current)) release();
    });
    return copy;
  }
  static void release() {
    final current = _pinned;
    _pinned = null;
    if (current == null) return;
    current.frame.dispose();
    if (current.stream != null && current.listener != null) {
      current.stream!.removeListener(current.listener!);
    }
  }
}

/// Synchronously reads an already-decoded landscape frame from the playback pin
/// or [ImageCache] without starting any download.
ImageInfo? _cachedLandscapeArtwork(String url, TmdbRouteScope? scope) {
  final pinned = _DetailBackdropPin.peek(url, scope);
  if (pinned != null) return pinned;
  final status = _artworkStatus(url, scope);
  if (!status.tracked || status.pending) return null;
  final stream = tmdbArtworkImage(url, scope: scope)
      .resolve(ImageConfiguration.empty);
  ImageInfo? found;
  final listener = ImageStreamListener((frame, synchronous) {
    if (synchronous && frame.image.width > frame.image.height) {
      found = frame;
    } else {
      frame.dispose();
    }
  }, onError: (_, _) {});
  stream.addListener(listener);
  stream.removeListener(listener);
  return found;
}

// Both NetworkImage and the routed provider use themselves as cache keys.
ImageCacheStatus _artworkStatus(String url, TmdbRouteScope? scope) =>
    PaintingBinding.instance.imageCache.statusForKey(
      tmdbArtworkImage(url, scope: scope),
    );
String _artworkIdentity(String url) {
  final path = TmdbImageEndpoint.requestPath(url);
  return path == null ? url : path.substring(path.indexOf('/'));
}

String? _scenePreview(String? original, String? preview, TmdbRouteScope? scope) {
  if (original == null) return preview;
  final path = TmdbImageEndpoint.requestPath(original);
  if (path == null || !path.startsWith('original/')) {
    return original == preview ? null : preview;
  }
  // Derive all preview tiers from the same validated file, never a second still.
  // Reuse already-tracked larger tiers when present; otherwise fetch the tiny
  // w300 placeholder (matching the home hero) so the blurred backdrop appears
  // almost immediately while the original downloads in parallel.
  final file = path.substring('original'.length);
  final tiny = TmdbImageEndpoint.automatic.urlFor(file, 'w300')!;
  final medium = TmdbImageEndpoint.automatic.urlFor(file, 'w780')!;
  final large = TmdbImageEndpoint.automatic.urlFor(file, 'w1280')!;
  final largeStatus = _artworkStatus(large, scope);
  final mediumStatus = _artworkStatus(medium, scope);
  final tinyStatus = _artworkStatus(tiny, scope);
  if (largeStatus.tracked && (!largeStatus.pending || (!mediumStatus.tracked && !tinyStatus.tracked))) {
    return large;
  }
  if (mediumStatus.tracked && (!mediumStatus.pending || !tinyStatus.tracked)) {
    return medium;
  }
  return tiny;
}

/// Owns the first decoded landscape frame until its caller transfers or releases it.
class _DetailImageProbe {
  _DetailImageProbe(String url, TmdbRouteScope? scope)
    : _stream = tmdbArtworkImage(url, scope: scope).resolve(ImageConfiguration.empty) {
    _listener = ImageStreamListener((frame, _) {
      if (frame.image.width <= frame.image.height) {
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
    if (_result.isCompleted) {
      image?.dispose();
      return;
    }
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
  final seen = <String>{
    for (final url in [movie.backdrop, movie.backdropPreview, displayedScene])
      if (url != null) _artworkIdentity(url),
  };
  if (displayedScene == null) {
    // Before a scene decodes the hero displays a blurred site poster.
    for (final pic in sitePosters.whereType<String>()) {
      final source = PosterSource.parse(pic);
      seen.add(_artworkIdentity(source.url));
      if (source.fallbackUrl case final fallback?) seen.add(_artworkIdentity(fallback));
    }
  }
  final posters = <String>[];
  for (final raw in movie.backdropFallbacks) {
    final url = _artworkUrl(raw);
    if (url == null) continue;
    final key = _artworkIdentity(url);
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

/// Keep the outgoing frame opaque until the new one has finished fading in.
/// The loader can release its ImageInfo before the next build, so the painted
/// frames own independent handles, not additional decodes.
class _DetailScene extends StatefulWidget {
  const _DetailScene({
    super.key,
    required this.frame,
    required this.animate,
    this.blurred = false,
  });

  final ImageInfo frame;
  final bool animate;
  final bool blurred;

  @override
  State<_DetailScene> createState() => _DetailSceneState();
}

class _DetailSceneState extends State<_DetailScene>
    with SingleTickerProviderStateMixin {
  late ImageInfo _current = widget.frame.clone();
  late bool _currentBlurred = widget.blurred;
  ImageInfo? _previous;
  bool _previousBlurred = false;
  late final _fade = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 220),
  )..addStatusListener((status) {
    if (status == AnimationStatus.completed && _previous != null) {
      setState(_releasePrevious);
    }
  });

  void _releasePrevious() {
    _previous?.dispose();
    _previous = null;
    _previousBlurred = false;
  }

  @override
  void didUpdateWidget(_DetailScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    final imageChanged = !_current.image.isCloneOf(widget.frame.image);
    final blurChanged = _currentBlurred != widget.blurred;
    if (imageChanged || blurChanged) {
      _releasePrevious();
      _previous = _current;
      _previousBlurred = _currentBlurred;
      _current = widget.frame.clone();
      _currentBlurred = widget.blurred;
      if (widget.animate) {
        _fade.forward(from: 0);
      } else {
        _releasePrevious();
        _fade.value = 1;
      }
    }
    if (!widget.animate && _previous != null) {
      _releasePrevious();
      _fade.value = 1;
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    _current.dispose();
    _releasePrevious();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget still(ImageInfo frame, {required bool blurred, Key? key}) {
      if (context.isGlass) {
        return GlassHeroStill(
          image: frame.image,
          imageKey: key,
          blurred: blurred,
        );
      }
      final raw = RawImage(
        key: key,
        image: frame.image,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -.4),
        filterQuality: blurred ? FilterQuality.low : FilterQuality.medium,
      );
      if (!blurred) return raw;
      return ClipRect(
        child: ImageFiltered(
          key: key != null ? const ValueKey('detail-blurred-preview') : null,
          imageFilter: ui.ImageFilter.blur(
            sigmaX: 16,
            sigmaY: 16,
            tileMode: TileMode.clamp,
          ),
          child: raw,
        ),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        if (_previous case final old?)
          still(old, blurred: _previousBlurred),
        FadeTransition(
          opacity: _fade,
          child: still(
            _current,
            blurred: _currentBlurred,
            key: const ValueKey('detail-tmdb-backdrop'),
          ),
        ),
      ],
    );
  }
}
