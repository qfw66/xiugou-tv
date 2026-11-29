enum TmdbEndpoint {
  official('api.themoviedb.org'),
  mirror('api.tmdb.org');

  const TmdbEndpoint(this.host);
  final String host;

  static const automaticRoutes = [mirror];
}

enum TmdbImageEndpoint {
  automatic('tmdb-image:/'),
  official('https://image.tmdb.org/t/p/'),
  legacyHttp('http://images.tmdb.org/t/p/'),
  seepProxy('https://seep.eu.org/https://image.tmdb.org/t/p/'),
  pagesProxy('https://jsnzkpg4.pages.dev/https://image.tmdb.org/t/p/'),
  nigxProxy('https://down.nigx.cn/image.tmdb.org/t/p/');

  const TmdbImageEndpoint(this.baseUrl);
  final String baseUrl;

  static const automaticRoutes = [legacyHttp, seepProxy, pagesProxy, nigxProxy];

  static final _filePath = RegExp(r'^/[a-zA-Z0-9_-]+\.(?:jpg|png|webp)$');
  static final _size = RegExp(r'^(?:original|[wh][0-9]{1,4})$');

  // Automatic URLs are stable cache keys. Only the image loader resolves them.
  static String? automaticPath(String url) {
    if (!url.startsWith(automatic.baseUrl)) return null;
    final suffix = url.substring(automatic.baseUrl.length);
    final slash = suffix.indexOf('/');
    return slash > 0 &&
            _size.hasMatch(suffix.substring(0, slash)) &&
            filePath(suffix.substring(slash)) != null
        ? suffix
        : null;
  }

  static String? requestPath(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    if (uri.scheme == 'tmdb-image') return automaticPath(url);
    if (uri.scheme != 'https' && uri.scheme != 'http' && uri.scheme.isNotEmpty) {
      return null;
    }
    if (uri.host == 'image.tmdb.org' || uri.host == 'images.tmdb.org') {
      return uri.path.startsWith('/t/p/')
          ? automaticPath('${automatic.baseUrl}${uri.path.substring(5)}')
          : null;
    }
    for (final endpoint in values) {
      if (endpoint == automatic) continue;
      final base = Uri.parse(endpoint.baseUrl);
      if (uri.host != base.host || !uri.path.startsWith(base.path)) continue;
      return automaticPath(
        '${automatic.baseUrl}${uri.path.substring(base.path.length)}',
      );
    }
    return null;
  }

  /// 已知 TMDB 图床即使路径非法，也不能退到普通图片的全局出口。
  static bool ownsUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    if (uri.scheme == 'tmdb-image' ||
        uri.host == 'image.tmdb.org' || uri.host == 'images.tmdb.org') {
      return true;
    }
    return values.where((endpoint) => endpoint != automatic).any((endpoint) {
      final base = Uri.parse(endpoint.baseUrl);
      return uri.host == base.host && uri.path.startsWith(base.path);
    });
  }

  static String? filePath(Object? value) =>
      value is String && _filePath.hasMatch(value) ? value : null;

  String? urlFor(Object? path, String size) =>
      _size.hasMatch(size) && filePath(path) != null
      ? '$baseUrl$size$path'
      : null;
}

class TmdbPreferences {
  const TmdbPreferences({
    this.cinematic = true,
    this.endpoint = defaultEndpoint,
    this.imageEndpoint = defaultImageEndpoint,
    this.imageProbeMinutes = defaultImageProbeMinutes,
    this.apiKey = '',
  });

  static const defaultEndpoint = TmdbEndpoint.mirror;
  static const defaultImageEndpoint = TmdbImageEndpoint.automatic;
  static const defaultImageProbeMinutes = 5;
  static const imageProbeIntervals = [1, defaultImageProbeMinutes, 10, 30];

  final bool cinematic;
  final TmdbEndpoint endpoint;
  final TmdbImageEndpoint imageEndpoint;
  final int imageProbeMinutes;

  Duration? get routeProbeInterval =>
      cinematic ? Duration(minutes: imageProbeMinutes) : null;

  /// 只存个人覆盖值；内置密钥不写入用户数据或备份。
  final String apiKey;

  static bool acceptsKey(String value) =>
      value.isEmpty || RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(value);

  factory TmdbPreferences.fromJson(Object? value) {
    if (value == null) return const TmdbPreferences();
    if (value is! Map) throw const FormatException('影片详情设置格式无效');
    final cinematic = value['cinematic'] ?? true;
    final host = value['endpoint'] ?? defaultEndpoint.name;
    final imageRoute = value['imageEndpoint'] ?? defaultImageEndpoint.name;
    final minutes = value['imageProbeMinutes'];
    final key = value['apiKey'] ?? '';
    final endpoint = TmdbEndpoint.values
        .where((e) => e.name == host)
        .firstOrNull;
    final imageEndpoint = TmdbImageEndpoint.values
        .where((e) => e.name == imageRoute)
        .firstOrNull;
    if (cinematic is! bool ||
        endpoint == null ||
        imageEndpoint == null ||
        key is! String ||
        !acceptsKey(key)) {
      throw const FormatException('影片详情设置格式无效');
    }
    return TmdbPreferences(
      cinematic: cinematic,
      endpoint: endpoint,
      imageEndpoint: imageEndpoint,
      imageProbeMinutes: minutes is int && imageProbeIntervals.contains(minutes)
          ? minutes
          : defaultImageProbeMinutes,
      apiKey: key,
    );
  }

  Map<String, Object> toJson() => {
    'cinematic': cinematic,
    'endpoint': endpoint.name,
    'imageEndpoint': imageEndpoint.name,
    'imageProbeMinutes': imageProbeMinutes,
    if (apiKey.isNotEmpty) 'apiKey': apiKey,
  };

  @override
  bool operator ==(Object other) =>
      other is TmdbPreferences &&
      cinematic == other.cinematic &&
      endpoint == other.endpoint &&
      imageEndpoint == other.imageEndpoint &&
      imageProbeMinutes == other.imageProbeMinutes &&
      apiKey == other.apiKey;
  @override
  int get hashCode => Object.hash(
    cinematic,
    endpoint,
    imageEndpoint,
    imageProbeMinutes,
    apiKey,
  );
}
