part of 'netflix_home_view.dart';

typedef _HeroArtKey = (
  Key? homeScope,
  Object? stillScope,
  String? siteKey,
  String? siteName,
  String id,
  String name,
  String pic,
  String? year,
  String? doubanId,
  String? type,
);

final _routeHeroArt = Expando<_HeroArtCache>();

class _HeroArtCache {
  static const _capacity = 24;
  final _entries = <_HeroArtKey, _HeroArtEntry>{};

  _HeroArtEntry use(_HeroArtKey key) {
    final entry = _entries.remove(key) ?? _HeroArtEntry();
    _entries[key] = entry;
    if (_entries.length > _capacity) _entries.remove(_entries.keys.first);
    return entry;
  }
}

class _HeroArtEntry {
  // 像素由 Flutter ImageCache 管理，路由只缓存提供器及其解析结果。
  final _providers = <(_HomeDecode, String?), ImageProvider?>{};
  Future<List<String>>? _lookup;
  List<String>? stills;
  // 瞬态失败后按 6s、25s 退避重试；三次仍失败才停在默认海报，不在轮换或重建时死循环请求。
  static const _attempts = 3;
  static const _backoff = [Duration(seconds: 6), Duration(seconds: 25)];
  int _failures = 0;
  DateTime? _retryAfter;

  DateTime? get retryAfter => _retryAfter;
  void clearRetryCooldown() => _retryAfter = null;
  bool get needsRetry =>
      stills == null &&
      _lookup == null &&
      _failures > 0 &&
      _failures < _attempts &&
      _retryAfter != null;

  Future<List<String>>? resolve(
    VodItem item, {
    Future<String?> Function(VodItem)? single,
    Future<List<String>> Function(VodItem)? multi,
    void Function(DateTime retryAfter)? onRetryScheduled,
  }) {
    if ((single == null && multi == null) ||
        stills != null ||
        _failures >= _attempts) {
      return null;
    }
    final retryAfter = _retryAfter;
    if (retryAfter != null && DateTime.now().isBefore(retryAfter)) {
      onRetryScheduled?.call(retryAfter);
      return null;
    }
    return _lookup ??= Future<List<String>>.microtask(() async {
      if (multi != null) {
        final raw = await multi(item);
        final urls = <String>[];
        for (final value in raw) {
          final url = value.trim();
          if (url.isNotEmpty && !urls.contains(url)) urls.add(url);
        }
        return urls;
      }
      final url = (await single!(item))?.trim() ?? '';
      return url.isEmpty ? const <String>[] : <String>[url];
    }).then(
      (urls) {
        _retryAfter = null;
        return stills = urls;
      },
      onError: (Object _) {
        _lookup = null;
        _failures += 1;
        _retryAfter = _failures >= _attempts
            ? null
            : DateTime.now().add(_backoff[_failures - 1]);
        if (_retryAfter case final next?) {
          onRetryScheduled?.call(next);
        }
        return const <String>[];
      },
    );
  }
  ImageProvider? provider(
    VodItem item,
    _HomeDecode decode,
    String? overrideUrl,
    ImageProvider? Function(VodItem, PosterSpec)? create, {
    bool highRes = true,
  }) {
    final key = (decode, overrideUrl);
    if (_providers.containsKey(key)) return _providers[key];
    if (_providers.length >= 8) _providers.remove(_providers.keys.first);
    return _providers[key] = _homePoster(
      item,
      decode,
      create,
      highRes: highRes,
      overrideUrl: overrideUrl,
    );
  }

  ImageProvider? previewProvider(
    VodItem item,
    String url,
    ImageProvider? Function(VodItem, PosterSpec)? create,
  ) {
    final previewUrl = _heroPreviewUrl(url);
    if (previewUrl == null) return null;
    return provider(
      item,
      _heroPreviewDecode,
      previewUrl,
      create,
      highRes: false,
    );
  }
}

const _heroPreviewDecode = (width: 384, height: 216, cover: true);

/// Derives a lightweight TMDB `w300` preview URL for progressive hero loading
/// while preserving the caller's exact TMDB endpoint/proxy prefix.
String? _heroPreviewUrl(String url) {
  final path = TmdbImageEndpoint.requestPath(url);
  if (path == null) return null;
  final slash = path.indexOf('/');
  if (slash <= 0) return null;
  final size = path.substring(0, slash);
  if (size == 'w300' || size == 'w185') return null;
  final file = path.substring(slash);
  if (url.startsWith(TmdbImageEndpoint.automatic.baseUrl)) {
    return TmdbImageEndpoint.automatic.urlFor(file, 'w300');
  }
  for (final endpoint in TmdbImageEndpoint.values) {
    if (endpoint == TmdbImageEndpoint.automatic) continue;
    if (url.startsWith(endpoint.baseUrl)) {
      return endpoint.urlFor(file, 'w300');
    }
  }
  final uri = Uri.tryParse(url);
  if (uri != null &&
      (uri.host == 'image.tmdb.org' || uri.host == 'images.tmdb.org') &&
      uri.path.startsWith('/t/p/')) {
    return uri.replace(path: '/t/p/w300$file').toString();
  }
  return TmdbImageEndpoint.automatic.urlFor(file, 'w300');
}

typedef _HomeDecode = ({int width, int height, bool cover});
const _homeDecodeEdge = 3072;
const _homeDecodePixels = 4 * 1024 * 1024;

_HomeDecode _homeDecodeFor(
  BuildContext context,
  Size size, {
  bool cover = false,
  int step = 64,
}) {
  final dpr = MediaQuery.devicePixelRatioOf(context);
  // Use stable physical decode tiers independently of continuous layout.
  int pixels(double length) => math.min(
    _homeDecodeEdge,
    math.max(step, (length * dpr / step).ceil() * step),
  );
  return (width: pixels(size.width), height: pixels(size.height), cover: cover);
}

ui.TargetImageSize _homeTargetSize(
  int w,
  int h,
  _HomeDecode size, {
  ui.TargetImageSize? originalLimit,
}) {
  final x = size.width / w, y = size.height / h;
  var scale = math.min(1.0, size.cover ? math.max(x, y) : math.min(x, y));
  scale = math.min(scale, _homeDecodeEdge / math.max(w, h));
  scale = math.min(scale, math.sqrt(_homeDecodePixels / (w * h)));
  if (originalLimit != null) {
    scale = math.min(scale, (originalLimit.width ?? w) / w);
    scale = math.min(scale, (originalLimit.height ?? h) / h);
  }
  return ui.TargetImageSize(
    width: math.max(1, (w * scale).floor()),
    height: math.max(1, (h * scale).floor()),
  );
}

ImageProvider? _homePoster(
  VodItem item,
  _HomeDecode size,
  ImageProvider? Function(VodItem, PosterSpec)? create, {
  required bool highRes,
  String? overrideUrl,
}) {
  final custom = create?.call(
    item,
    PosterSpec(
      targetWidth: size.width,
      highRes: highRes,
      urlOverride: overrideUrl,
    ),
  );
  if (custom == null &&
      overrideUrl != null &&
      TmdbImageEndpoint.values.any(
        (route) => overrideUrl.startsWith(route.baseUrl),
      )) {
    return _TmdbHomeBackdrop(Uri.parse(overrideUrl), size);
  }
  final source = custom ?? posterImageProvider(overrideUrl ?? item.pic);
  return source == null ? null : _SizedHomePoster(source, size);
}

/// 在现有图床解码器之后约束目标，保留其请求头、回落及校验。
class _SizedHomePoster extends ImageProvider<(Object, _HomeDecode)> {
  const _SizedHomePoster(this.source, this.size);

  final ImageProvider source;
  final _HomeDecode size;

  @override
  Future<(Object, _HomeDecode)> obtainKey(ImageConfiguration configuration) =>
      source.obtainKey(configuration).then((key) => (key, size));

  @override
  ImageStreamCompleter loadImage(
    (Object, _HomeDecode) key,
    ImageDecoderCallback decode,
  ) => source.loadImage(
    key.$1,
    (buffer, {getTargetSize}) => decode(
      buffer,
      getTargetSize: (w, h) =>
          _homeTargetSize(w, h, size, originalLimit: getTargetSize?.call(w, h)),
    ),
  );

  @override
  bool operator ==(Object other) =>
      other is _SizedHomePoster && source == other.source && size == other.size;

  @override
  int get hashCode => Object.hash(source, size);
}

class _Artwork extends StatelessWidget {
  const _Artwork({
    super.key,
    required this.title,
    this.image,
    this.resumeCovers,
  });

  final String title;
  final ImageProvider? image;
  final ({
    ImageProvider? snapshot,
    String saved,
    String? feed,
    _HomeDecode decode,
    Future<String?> Function()? load,
  })?
  resumeCovers;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final placeholder = ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomLeft,
            end: Alignment.topRight,
            colors: [p.s1, p.wash, p.raise],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Center(
            child: Text(
              title,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppType.h2,
                fontWeight: FontWeight.w600,
                height: 1.2,
                color: p.t2,
              ),
            ),
          ),
        ),
      ),
    );
    final covers = resumeCovers;
    if (covers == null) {
      return ColoredBox(
        color: p.s2,
        child: _imageWithFallback(
          image,
          placeholder,
          alignment: context.isGlass
              ? Alignment.center
              : const Alignment(0, -.28),
        ),
      );
    }

    // 只有上一张图不存在或解码失败，才解析下一张海报（含内联图片）或查询详情。
    Widget poster(String? pic, Widget fallback) {
      if (pic == null || pic.isEmpty) return fallback;
      return Builder(
        builder: (_) {
          final source = posterImageProvider(pic);
          return _imageWithFallback(
            source == null ? null : _SizedHomePoster(source, covers.decode),
            fallback,
            loading: placeholder,
          );
        },
      );
    }

    final load = covers.load;
    final detail = load == null
        ? placeholder
        : Builder(
            builder: (_) => FutureBuilder<String?>(
              future: load(),
              builder: (_, result) {
                final pic = result.connectionState == ConnectionState.done
                    ? result.data?.trim()
                    : null;
                return pic == covers.saved || pic == covers.feed
                    ? placeholder
                    : poster(pic, placeholder);
              },
            ),
          );
    return ColoredBox(
      color: p.s2,
      child: _imageWithFallback(
        covers.snapshot,
        poster(covers.saved, poster(covers.feed, detail)),
        loading: placeholder,
      ),
    );
  }

  /// 轨道卡片沿用 ab3511e 的铺满裁切：海报完整填充圆角图框，不露出底色边框。
  Widget _imageWithFallback(
    ImageProvider? provider,
    Widget fallback, {
    Alignment alignment = Alignment.center,
    Widget? loading,
  }) {
    if (provider == null) return fallback;
    return Image(
      image: provider,
      fit: BoxFit.cover,
      alignment: alignment,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      frameBuilder: (_, child, frame, _) =>
          frame == null ? loading ?? fallback : child,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

/// Uses the same cached decode for checking the dimensions and painting.
/// When [preview] is supplied and [provider] is not synchronously cached,
/// loads [preview] in parallel as a blurred placeholder until [provider] arrives.
class _HeroFirstFrame extends StatefulWidget {
  const _HeroFirstFrame({
    super.key,
    required this.provider,
    this.preview,
    required this.builder,
  });

  final ImageProvider? provider;
  final ImageProvider? preview;
  final Widget Function(ImageInfo? frame, bool settled, bool blurred) builder;

  @override
  State<_HeroFirstFrame> createState() => _HeroFirstFrameState();
}

class _HeroFirstFrameState extends State<_HeroFirstFrame> {
  ImageStream? _stream;
  ImageStream? _previewStream;
  ImageInfo? _frame;
  bool _listening = false;
  bool _previewListening = false;
  bool _settled = false;
  bool _blurred = false;
  bool _resolving = false;

  late final _listener = ImageStreamListener(
    (frame, _) {
      _stopListening();
      _stopPreview(ignorePendingError: true);
      void apply() {
        _settled = true;
        _blurred = false;
        _replaceFrame(frame);
      }
      if (_resolving || !mounted) {
        apply();
      } else {
        setState(apply);
      }
    },
    onError: (_, _) {
      _stopListening();
      _stopPreview(ignorePendingError: true);
      void apply() {
        _settled = true;
        if (_blurred) {
          _blurred = false;
          _replaceFrame(null);
        }
      }
      if (_resolving || !mounted) {
        apply();
      } else {
        setState(apply);
      }
    },
  );

  late final _previewListener = ImageStreamListener(
    (frame, _) {
      _stopPreview();
      if (_settled || frame.image.width <= frame.image.height) {
        frame.dispose();
        return;
      }
      void apply() {
        _blurred = true;
        _replaceFrame(frame);
      }
      if (_resolving || !mounted) {
        apply();
      } else {
        setState(apply);
      }
    },
    onError: (_, _) {
      _stopPreview();
    },
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(_HeroFirstFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.provider != oldWidget.provider ||
        widget.preview != oldWidget.preview) {
      _resolve();
    }
  }

  void _resolve() {
    final config = createLocalImageConfiguration(context);
    final next = widget.provider?.resolve(config);
    if (next?.key == _stream?.key) return;
    _stopListening(ignorePendingError: true);
    _stopPreview(ignorePendingError: true);
    _stream = next;
    _settled = next == null;
    if (next == null) {
      _blurred = false;
      _replaceFrame(null);
      return;
    }
    // Within the same slide, keep its sharp frame while a new decode size loads.
    _resolving = true;
    try {
      _listening = true;
      next.addListener(_listener);
      if (!_settled &&
          (_frame == null || _blurred) &&
          widget.preview != null &&
          widget.preview != widget.provider) {
        final previewStream = widget.preview!.resolve(config);
        _previewStream = previewStream;
        _previewListening = true;
        previewStream.addListener(_previewListener);
      }
    } finally {
      _resolving = false;
    }
  }

  void _replaceFrame(ImageInfo? frame) {
    final previous = _frame;
    _frame = frame;
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  void _stopListening({bool ignorePendingError = false}) {
    if (!_listening) return;
    _listening = false;
    final stream = _stream!;
    if (ignorePendingError) {
      stream.completer?.addEphemeralErrorListener((_, _) {});
    }
    stream.removeListener(_listener);
  }

  void _stopPreview({bool ignorePendingError = false}) {
    if (!_previewListening) return;
    _previewListening = false;
    final stream = _previewStream!;
    if (ignorePendingError) {
      stream.completer?.addEphemeralErrorListener((_, _) {});
    }
    stream.removeListener(_previewListener);
  }

  @override
  void dispose() {
    _stopListening(ignorePendingError: true);
    _stopPreview(ignorePendingError: true);
    _frame?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(_frame, _settled, _blurred);
}
