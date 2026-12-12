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
  Future<String?>? _lookup;
  String? still;
  // 失败后按 20s、2min 退避；三次仍未拿到就停在这张海报，不在轮换或首页重建时反复请求。
  static const _attempts = 3;
  static const _backoff = [Duration(seconds: 20), Duration(minutes: 2)];
  int _failures = 0;
  DateTime? _retryAfter;

  Future<String?>? resolve(
    VodItem item,
    Future<String?> Function(VodItem)? lookup,
  ) {
    if (lookup == null || still != null || _failures >= _attempts) return null;
    final retryAfter = _retryAfter;
    if (retryAfter != null && DateTime.now().isBefore(retryAfter)) return null;
    return _lookup ??= Future<String?>.microtask(() => lookup(item)).then(
      (url) => still = url?.trim() ?? '',
      onError: (Object _) {
        _lookup = null;
        _failures += 1;
        _retryAfter = _failures >= _attempts
            ? null
            : DateTime.now().add(_backoff[_failures - 1]);
        return null;
      },
    );
  }

  ImageProvider? provider(
    VodItem item,
    _HomeDecode decode,
    String? overrideUrl,
    ImageProvider? Function(VodItem, PosterSpec)? create,
  ) {
    final key = (decode, overrideUrl);
    if (_providers.containsKey(key)) return _providers[key];
    if (_providers.length >= 8) _providers.remove(_providers.keys.first);
    return _providers[key] = _homePoster(
      item,
      decode,
      create,
      highRes: true,
      overrideUrl: overrideUrl,
    );
  }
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

class _HeroArtClip extends CustomClipper<Rect> {
  const _HeroArtClip();

  @override
  Rect getClip(Size size) =>
      // 暗场不能和底色一起落在同一分数像素边界，否则会混出一条缝。
      Rect.fromLTWH(0, 0, size.width, size.height - 2);

  @override
  bool shouldReclip(_HeroArtClip oldClipper) => false;
}

class _Artwork extends StatelessWidget {
  const _Artwork({
    super.key,
    required this.title,
    this.image,
    this.preferredImage,
    this.resumeCovers,
    this.hero = false,
    this.onHeroFrame,
    this.waitingForPreferred = false,
  });

  final String title;
  final ImageProvider? image, preferredImage;
  final ({
    ImageProvider? snapshot,
    String saved,
    String? feed,
    _HomeDecode decode,
    Future<String?> Function()? load,
  })?
  resumeCovers;
  final bool hero;
  final void Function(ImageInfo?, Alignment)? onHeroFrame;
  final bool waitingForPreferred;

  @override
  Widget build(BuildContext context) {
    final p = hero ? AppPalette.dark : context.palette;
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
          padding: EdgeInsets.all(hero ? 32 : 12),
          child: Align(
            alignment: hero ? const Alignment(.84, -.25) : Alignment.center,
            child: FractionallySizedBox(
              widthFactor: hero ? .43 : 1,
              child: Text(
                title,
                maxLines: 2,
                textAlign: hero ? TextAlign.end : TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: hero ? AppType.display : AppType.h2,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  color: p.t2,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (hero) {
      Widget fallback() => _HeroFirstFrame(
        provider: image,
        onFrame: (frame) => onHeroFrame?.call(frame, const Alignment(0, -.28)),
        builder: (frame, _) => frame == null
            ? placeholder
            : _heroImage(frame, alignment: const Alignment(0, -.28)),
      );
      final still = preferredImage;
      if (still == null) return waitingForPreferred ? placeholder : fallback();
      return _HeroFirstFrame(
        onFrame: (frame) => onHeroFrame?.call(frame, Alignment.center),
        acceptFrame: (frame) => frame.image.width > frame.image.height,
        provider: still,
        builder: (frame, settled) {
          if (frame != null && frame.image.width > frame.image.height) {
            return _heroImage(frame);
          }
          return settled ? fallback() : placeholder;
        },
      );
    }
    final covers = resumeCovers;
    if (covers == null) {
      return ColoredBox(
        color: p.s2,
        child: _imageWithFallback(
          image,
          placeholder,
          alignment: const Alignment(0, -.28),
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

Widget _heroImage(ImageInfo frame, {Alignment alignment = Alignment.center}) =>
    RawImage(
      image: frame.image,
      scale: frame.scale,
      fit: BoxFit.cover,
      alignment: alignment,
      filterQuality: FilterQuality.medium,
    );

/// Uses the same cached decode for checking the dimensions and painting.
class _HeroFirstFrame extends StatefulWidget {
  const _HeroFirstFrame({
    required this.provider,
    required this.builder,
    this.onFrame,
    this.acceptFrame,
  });

  final ImageProvider? provider;
  final Widget Function(ImageInfo?, bool settled) builder;
  final ValueChanged<ImageInfo?>? onFrame;
  final bool Function(ImageInfo)? acceptFrame;

  @override
  State<_HeroFirstFrame> createState() => _HeroFirstFrameState();
}

class _HeroFirstFrameState extends State<_HeroFirstFrame> {
  ImageStream? _stream;
  ImageInfo? _frame;
  bool _listening = false;
  bool _settled = false;
  late final _listener = ImageStreamListener(
    (frame, _) {
      _stopListening();
      widget.onFrame?.call(
        widget.acceptFrame == null || widget.acceptFrame!(frame) ? frame : null,
      );
      setState(() {
        _settled = true;
        _replaceFrame(frame);
      });
    },
    onError: (_, _) {
      _stopListening();
      if (_frame == null) widget.onFrame?.call(null);
      setState(() => _settled = true);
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
    if (widget.provider != oldWidget.provider) {
      _resolve();
    } else if (widget.onFrame != oldWidget.onFrame) {
      final frame = _frame;
      widget.onFrame?.call(
        frame != null &&
                (widget.acceptFrame == null || widget.acceptFrame!(frame))
            ? frame
            : null,
      );
    }
  }

  void _resolve() {
    final next = widget.provider?.resolve(
      createLocalImageConfiguration(context),
    );
    if (next?.key == _stream?.key) return;
    _stopListening(ignorePendingError: true);
    _stream = next;
    _settled = next == null;
    if (next == null) {
      widget.onFrame?.call(null);
      _replaceFrame(null);
    } else {
      // Within the same slide, keep its frame while a new decode size loads.
      _listening = true;
      next.addListener(_listener);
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

  @override
  void dispose() {
    _stopListening(ignorePendingError: true);
    _frame?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_frame, _settled);
}
