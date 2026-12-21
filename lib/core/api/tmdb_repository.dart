import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../config/app_env.dart';
import '../danmaku/danmaku_matcher.dart' show parseChineseNumber;
import '../history/history_match.dart' show isMovieEpisodeName, normalizeHistoryTitle;
import '../net/tmdb_image_router.dart';
import '../segments/intro_media.dart';
import '../settings/models/tmdb_preferences.dart';
import 'models/vod_models.dart';
import 'tmdb_episode_cache.dart';
import 'tmdb_release_name.dart';
import 'tmdb_title_query.dart';

export '../net/tmdb_image_router.dart' show TmdbRouteScope;
export 'tmdb_episode_cache.dart' show TmdbSeriesIdentity;
part 'tmdb_lookup_flight.dart';
part 'tvbox_intro.dart';

typedef TmdbActor = ({String name, String role, String? portrait});
typedef TmdbRecommendation = ({String title, String year, String? poster});
typedef TmdbEpisode = ({String name, String? still});
typedef _FilmQuery = ({String title, String year, String? kind});
typedef _SearchFilter = ({String kind, String year});
typedef _TitleCandidates = ({List<Map> rows, bool narrow});
typedef _CreditEvidence = ({String directors, String actors});
typedef _TmdbKeys = ({String primary, String publicOne, String publicTwo});
typedef _ApiTarget = ({String host, Dio client});
typedef _MovieKey = (
  String,
  _TmdbKeys,
  TmdbImageEndpoint,
  _FilmQuery,
  (String?, String),
  TmdbReleaseName?,
  _CreditEvidence?,
);
typedef _SeasonKey = (int, int, String, TmdbImageEndpoint, _TmdbKeys?);

/// 只有站源确认打开同片，预取才能重试故障请求或按单片文件名补查。
class _CardRequest extends CancelToken {
  final _confirmed = Completer<bool>();
  final _series = Completer<TmdbSeriesIdentity?>();

  void _publishSeries(TmdbSeriesIdentity? value) {
    if (!_series.isCompleted) _series.complete(value);
  }
  TmdbReleaseName? release;
  _CreditEvidence? credits;

  void confirm(TmdbReleaseName? value, _CreditEvidence? evidence) {
    if (_confirmed.isCompleted) return;
    release = value;
    credits = evidence;
    _confirmed.complete(true);
  }

  @override
  void cancel([Object? reason]) {
    super.cancel(reason);
    if (!_confirmed.isCompleted) _confirmed.complete(false);
    _publishSeries(null);
  }
}

/// 只属于一次点片操作，不与别的窗口或影片共享取消令牌。
class TmdbCardPreview {
  TmdbCardPreview._(
    this._id,
    this._siteKey,
    this._query,
    this._settings,
    this._cancel, {
    this.route,
    this.movie,
    this._completeSearch,
  });

  final String _id;
  final String? _siteKey;
  final _FilmQuery _query;
  final TmdbPreferences _settings;
  final _CardRequest _cancel;
  final TmdbRouteScope? route;
  final Future<TmdbMovie?>? movie;
  final Future<TmdbMovie?> Function(_FilmQuery)? _completeSearch;
  _FilmQuery? _resolvedQuery;
  Future<TmdbMovie?>? _resolvedMovie;

  bool get cancelled => _cancel.isCancelled;
  void cancel() => _cancel.cancel();

  Future<TmdbMovie?>? forDetail(
    VodItem detail,
    TmdbPreferences settings, {
    List<PlayFrom> sources = const [],
  }) {
    final confirmed = TmdbRepository._queryFor(detail);
    if (!cancelled &&
        confirmed != null &&
        !detail.isFolder &&
        detail.action == null &&
        detail.id == _id &&
        (_siteKey == null ||
            detail.siteKey == null ||
            detail.siteKey == _siteKey) &&
        settings == _settings &&
        confirmed.title == _query.title) {
      // 详情缺字段不等于否定片卡；但明确给出的年份或类型优先于片卡。
      final resolved = (
        title: confirmed.title,
        year: confirmed.year.isEmpty ? _query.year : confirmed.year,
        kind: confirmed.kind ?? _query.kind,
      );
      if (_completeSearch != null || resolved == _query) {
        if (_resolvedQuery != null && _resolvedQuery != resolved) {
          cancel();
          return null;
        }
        _cancel.confirm(
          singleMovieReleaseName(detail.name, sources),
          TmdbRepository._creditEvidence(detail),
        );
        _resolvedQuery = resolved;
        return _resolvedMovie ??= _completeSearch?.call(resolved) ?? movie;
      }
    }
    cancel();
    return null;
  }
}

/// TMDB 线路或网络瞬态故障；不含密钥或完整请求地址，供调用方区分「无匹配」与「可退避重试」。
class TmdbTransientException implements Exception {
  const TmdbTransientException(this.message);

  final String message;

  @override
  String toString() => message;
}

class TmdbMovie {
  const TmdbMovie({
    required this.kind,
    this.tmdbId,
    this.seasonNumbers = const [],
    this.year = '',
    this.genres = const [],
    this.countries = const [],
    this.rating,
    this.overview = '',
    this.backdrop,
    this.backdropPreview,
    this.backdropFallbacks = const [],
    this.logo,
    this.cast = const [],
    this.recommendations = const [],
  });

  final String kind, year, overview;
  final int? tmdbId;
  final List<int> seasonNumbers;
  final List<String> genres, countries;
  final String? backdrop, backdropPreview, logo;
  final List<String> backdropFallbacks;
  final double? rating;
  final List<TmdbActor> cast;
  final List<TmdbRecommendation> recommendations;

  TmdbSeriesIdentity? get episodeSeries => kind == '剧集' && tmdbId != null
      ? (id: tmdbId!, seasonNumbers: seasonNumbers)
      : null;

  /// 首页横版轮播候选：优先 `w1280` 剧照与备选横图（体积小、加载快），最后才回退原图。
  List<String> get preferredHeroBackdrops {
    final urls = <String>[];
    void add(String? raw) {
      final url = raw?.trim() ?? '';
      if (url.isNotEmpty && !urls.contains(url)) urls.add(url);
    }

    String preferW1280(String url) {
      final path = TmdbImageEndpoint.requestPath(url);
      if (path == null) return url;
      final slash = path.indexOf('/');
      if (slash <= 0 || path.substring(0, slash) != 'original') return url;
      return '${TmdbImageEndpoint.automatic.baseUrl}w1280${path.substring(slash)}';
    }

    add(backdropPreview);
    for (final fallback in backdropFallbacks) {
      add(preferW1280(fallback));
    }
    add(backdrop);
    return urls;
  }
}

/// 密钥只发送给选定的 HTTPS 主机，不跟随重定向。
class TmdbRepository {
  TmdbRepository({
    Dio? client,
    String Function()? defaultKey,
    TmdbEpisodeCache? episodeCache,
  })
    : _client = client,
      _defaultKey = defaultKey ?? (() => AppEnv.get('XIUGOU_TMDB_API_KEY')),
      _episodeCache = episodeCache;

  final Dio? _client;
  final String Function() _defaultKey;
  final TmdbEpisodeCache? _episodeCache;
  final _cache = <_MovieKey, ({TmdbMovie movie, int? playbackEpoch})>{};
  final _seasonCache = <_SeasonKey, ({Map<int, TmdbEpisode> rows, DateTime? retryAt})>{};
  static const _incompleteSeasonRetry = Duration(minutes: 15);
  final _flights = <(_MovieKey, _ApiTarget), _TmdbLookupFlight>{};
  final _cardRequests = <(_CardRequest, Object)>{};
  final _keyRetryAfter = <(String, String), DateTime>{};
  final _refreshEpochs = <(String?, String), int>{};
  var _closed = false;
  static const _maxSearchPages = 3;
  static const _maxCachedMovies = 128;
  static const _maxCachedSeasons = 32;
  static final _nonFilmTitle = RegExp(
    r'://|magnet:\?|^(?:[a-z]:[\\/]|[\\/])|(?:cookie|token)\s*=',
    caseSensitive: false,
  );

  static bool _searchableTitle(String title) =>
      title.isNotEmpty && title.length <= 160 && !_nonFilmTitle.hasMatch(title);

  static _FilmQuery? _queryFor(VodItem item) {
    final name = TmdbTitleQuery.parse(item.name, _year(item.year));
    if (name == null || !_searchableTitle(name.title)) return null;
    return (
      title: name.title,
      year: name.year,
      kind: _mediaHint(item.typeName),
    );
  }

  static String _personName(Object? value) =>
      _text(value).toLowerCase().replaceAll(RegExp(r'[\s·•・‧.]'), '');

  static final _creditSeparator = RegExp(
    r'[、,，/;；|\r\n]+|(?<=[\u3400-\u9fff])[\t \u3000]+(?=[\u3400-\u9fff])',
  );

  static _CreditEvidence? _creditEvidence(VodItem item) {
    List<String> names(String? value) {
      if (value == null || value.length > 4096) return const [];
      return (value
          .split(_creditSeparator)
          .map(_personName)
          .where((name) => name.length >= 2)
          .toSet()
          .toList()
        ..sort());
    }

    final directors = names(item.director);
    final actors = names(item.actor);
    if (directors.isEmpty || actors.length < 2) return null;
    return (directors: directors.join('\n'), actors: actors.join('\n'));
  }

  static bool _creditsMatch(Map data, _CreditEvidence evidence) {
    final credits = data['credits'];
    if (credits is! Map) return false;
    final directors = evidence.directors.split('\n').toSet();
    final actors = evidence.actors.split('\n').toSet();
    Set<String> names(Map person) => {
      _personName(person['name']),
      _personName(person['original_name']),
    };
    if (!_rows(credits['crew']).any(
      (person) =>
          person['job'] == 'Director' &&
          names(person).intersection(directors).isNotEmpty,
    )) {
      return false;
    }
    final matchedNames = <String>{};
    final matchedPeople = <Object>{};
    for (final person in _rows(credits['cast'])) {
      final matched = names(person).intersection(actors);
      if (matched.isEmpty) continue;
      matchedNames.addAll(matched);
      matchedPeople.add(
        person['id'] is int
            ? person['id'] as int
            : _personName(person['original_name'] ?? person['name']),
      );
    }
    return matchedNames.length >= 2 && matchedPeople.length >= 2;
  }

  String _cacheHost(TmdbPreferences settings) => _client == null
      ? TmdbEndpoint.official.host : settings.endpoint.host;

  TmdbImageEndpoint _artworkEndpoint(TmdbPreferences settings) => _client == null
      ? TmdbImageEndpoint.automatic : settings.imageEndpoint;

  Future<_ApiTarget?> _apiFor(
    TmdbPreferences settings,
    TmdbRouteScope? scope,
    CancelToken? cancel, {
    bool refresh = false,
    bool throwOnTransientError = false,
  }) async {
    if (_closed || cancel?.isCancelled == true) return null;
    if (_client case final client?) {
      return (host: settings.endpoint.host, client: client);
    }
    try {
      final page = scope ?? TmdbImageRouter.shared.openScope();
      final selection = refresh ? page.retryFailedConnection() : page.connection;
      final connection = cancel == null
          ? await selection
          : await Future.any<TmdbConnection?>([
              selection,
              cancel.whenCancel.then<TmdbConnection?>((_) => null),
            ]);
      return connection == null || _closed || cancel?.isCancelled == true
          ? null
          : (host: connection.api.host, client: connection.client);
    } on StateError {
      if (throwOnTransientError) {
        throw const TmdbTransientException('TMDB 资料线路暂不可用');
      }
      return null;
    }
  }

  TmdbMovie? _cachedMovie(_MovieKey key) {
    final movie = _cache.remove(key);
    if (movie != null) _cache[key] = movie;
    return movie?.movie;
  }

  TmdbCardPreview? preloadCard(
    VodItem item,
    TmdbPreferences settings, {
    required bool allowPosterOnly,
  }) {
    final query = _queryFor(item);
    if (_closed ||
        !settings.cinematic ||
        item.action != null ||
        item.isFolder ||
        query == null ||
        RegExp(
          r'[/\\]|扫码|配置中心|cookie',
          caseSensitive: false,
        ).hasMatch(query.title)) {
      return null;
    }
    // 普通影视接口常只给海报和片名；可执行站源还会返回设置、登录等非影片卡片。
    final poster = Uri.tryParse(item.pic);
    if (query.year.isEmpty &&
        query.kind == null &&
        !(allowPosterOnly &&
            poster != null &&
            (poster.isScheme('https') || poster.isScheme('http')) &&
            poster.host.isNotEmpty)) {
      return null;
    }
    final key = _keyFor(settings);
    final origin = (item.siteKey, item.id);
    final verified = key != null && _cache.keys.any((entry) =>
        entry.$1 == _cacheHost(settings) &&
        entry.$2 == key &&
        entry.$3 == _artworkEndpoint(settings) &&
        entry.$4.title == query.title &&
        entry.$5 == origin);
    final token = _CardRequest();
    final route = _client == null ? TmdbImageRouter.shared.openScope() : null;
    if (verified || query.year.isEmpty || query.kind == null) {
      if (key == null) return null;
      // 已有缓存时等详情核对年份、类型和线路证据，不做推测性搜索。
      final search = verified ? null : _trackCard<Map?>(
        token,
        () async {
          final api = await _apiFor(settings, route, token);
          if (api == null) return null;
          return _search(api, key, query.title, 1, token);
        },
      ).onError<Object>((_, _) => null);
      return TmdbCardPreview._(
        item.id,
        item.siteKey,
        query,
        settings,
        token,
        route: route,
        completeSearch: (confirmed) => _lookup(
          confirmed,
          settings,
          origin: origin,
          cancel: token,
          firstSearch: search,
          scope: route,
        ),
      );
    }
    // 可选资料可能早于详情页返回；网络异常不应成为未处理异常，也不能中断站源取集。
    final movie = Future<TmdbMovie?>.sync(
      () => lookup(item, settings, cancel: token, scope: route),
    ).onError<Object>((_, _) => null);
    return TmdbCardPreview._(
      item.id,
      item.siteKey,
      query,
      settings,
      token,
      route: route,
      movie: movie,
    );
  }

  Future<T> _trackCard<T>(
    _CardRequest token,
    Future<T> Function() fetch,
  ) async {
    final entry = (token, Object());
    _cardRequests.add(entry);
    try {
      return await fetch();
    } finally {
      _cardRequests.remove(entry);
    }
  }

  _TmdbKeys? _keyFor(TmdbPreferences settings) {
    if (settings.apiKey.isNotEmpty) {
      return (primary: settings.apiKey, publicOne: '', publicTwo: '');
    }
    final keys = (
      primary: _defaultKey(),
      publicOne: AppEnv.get('XIUGOU_TMDB_PUBLIC_API_KEY_ONE'),
      publicTwo: AppEnv.get('XIUGOU_TMDB_PUBLIC_API_KEY_TWO'),
    );
    return keys.primary.isEmpty && keys.publicOne.isEmpty && keys.publicTwo.isEmpty
        ? null
        : keys;
  }

  /// 当前配置是否拥有可用的 TMDB API Key（个人 Key 或内置公共 Key）。
  bool hasApiKey(TmdbPreferences settings) => !_closed && _keyFor(settings) != null;

  static bool _isTransient(DioException error) => switch (error.type) {
    DioExceptionType.connectionError ||
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout => true,
    DioExceptionType.badResponse => const {
      408,
      500,
      502,
      503,
      504,
    }.contains(error.response?.statusCode),
    _ => false,
  };

  Future<Map?> _get(
    _ApiTarget api,
    _TmdbKeys keys,
    String path,
    Map<String, String> params,
    CancelToken? cancel, {
    bool localized = true,
  }) async {
    Future<Response<Object?>> request(String key) => api.client.getUri<Object?>(
      Uri.https(api.host, '/3/$path', {
        if (localized) 'language': 'zh-CN',
        ...params,
        'api_key': key,
      }),
      cancelToken: cancel,
      options: Options(
        followRedirects: false,
        headers: {'Accept': 'application/json'},
      ),
    );

    Future<Response<Object?>> requestWithRetry(String key) async {
      try {
        return await request(key);
      } on DioException catch (e) {
        if (!_isTransient(e)) rethrow;
        if (cancel is _CardRequest && !await cancel._confirmed.future) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (cancel?.isCancelled == true) rethrow;
        return request(key);
      }
    }

    final candidates = {keys.primary, keys.publicOne, keys.publicTwo}..remove('');
    final canRotate = candidates.length > 1;
    for (final key in candidates) {
      if (cancel?.isCancelled == true) return null;
      final identity = (api.host, key);
      final retryAfter = canRotate ? _keyRetryAfter[identity] : null;
      if (retryAfter != null && DateTime.now().isBefore(retryAfter)) continue;
      try {
        final res = await requestWithRetry(key);
        return res.data is Map ? res.data as Map : null;
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        if (!canRotate || cancel?.isCancelled == true ||
            e.type != DioExceptionType.badResponse ||
            (status != 401 && status != 429)) {
          rethrow;
        }
        final retry = e.response?.headers['retry-after']?.firstOrNull;
        final seconds = status == 401 ? 300 : (int.tryParse(retry ?? '') ?? 60).clamp(1, 3600);
        _keyRetryAfter[identity] = DateTime.now().add(Duration(seconds: seconds));
      }
    }
    return null;
  }

  Future<Map?> _search(
    _ApiTarget api,
    _TmdbKeys key,
    String name,
    int page,
    CancelToken? cancel, {
    _SearchFilter? filter,
  }) => _get(api, key, 'search/${filter?.kind ?? 'multi'}', {
    'query': name,
    'include_adult': 'false',
    if (filter != null)
      (filter.kind == 'movie' ? 'primary_release_year' : 'first_air_date_year'):
          filter.year,
    if (page > 1) 'page': '$page',
  }, cancel);

  /// Search-as-you-type only needs titles from the first page.
  Future<List<String>> suggestTitles(
    String input,
    TmdbPreferences settings, {
    required CancelToken cancel,
  }) async {
    final query = input.trim();
    if (!_searchableTitle(query) || cancel.isCancelled) return const [];
    final keys = _keyFor(settings);
    if (keys == null) throw StateError('TMDB 凭据不可用');
    final api = await _apiFor(settings, null, cancel);
    if (cancel.isCancelled) return const [];
    if (api == null) throw StateError('TMDB 线路不可用');
    final page = await _search(api, keys, query, 1, cancel);
    if (cancel.isCancelled) return const [];
    final results = page?['results'];
    if (results is! List) throw const FormatException('TMDB 搜索响应无效');
    final titles = <String>[];
    final seen = <String>{};
    for (final row in _rows(results)) {
      final fields = switch (row['media_type']) {
        'tv' => ('name', 'original_name'),
        'movie' => ('title', 'original_title'),
        _ => null,
      };
      if (fields == null) continue;
      final localized = _text(row[fields.$1]);
      final title = localized.isEmpty ? _text(row[fields.$2]) : localized;
      if (title.isNotEmpty && seen.add(title.toLowerCase())) titles.add(title);
    }
    return titles;
  }

  Future<TmdbMovie?> lookup(
    VodItem item,
    TmdbPreferences settings, {
    CancelToken? cancel,
    List<PlayFrom> sources = const [],
    TmdbRouteScope? scope,
    bool throwOnTransientError = false,
  }) => _lookupItem(
    item,
    settings,
    sources,
    cancel,
    scope: scope,
    throwOnTransientError: throwOnTransientError,
  );

  /// Re-resolves the same film without reading the metadata cache.
  Future<TmdbMovie?> refresh(
    VodItem item,
    TmdbPreferences settings, {
    CancelToken? cancel,
    List<PlayFrom> sources = const [],
    TmdbRouteScope? scope,
  }) => _lookupItem(item, settings, sources, cancel, refresh: true, scope: scope);

  TmdbMovie? cachedForDetail(
    VodItem item,
    TmdbPreferences settings, {
    List<PlayFrom> sources = const [],
  }) {
    if (_closed || !settings.cinematic || item.isFolder || item.action != null) return null;
    final query = _queryFor(item);
    final key = _keyFor(settings);
    if (query == null || key == null) return null;
    return _cachedMovie((
      _cacheHost(settings),
      key,
      _artworkEndpoint(settings),
      query,
      (item.siteKey, item.id),
      singleMovieReleaseName(item.name, sources),
      _creditEvidence(item),
    ));
  }

  Future<TmdbSeriesIdentity?> lookupEpisodeSeries(
    VodItem item,
    TmdbPreferences settings, {
    required List<PlayFrom> sources,
    required CancelToken cancel,
    TmdbMovie? verified,
    TmdbCardPreview? preview,
    void Function(TmdbMovie)? onMatched,
    TmdbRouteScope? scope,
  }) async {
    if (_closed || !settings.cinematic || cancel.isCancelled ||
        item.isFolder || item.action != null) {
      return null;
    }
    final known = verified ?? cachedForDetail(item, settings, sources: sources);
    final query = _queryFor(item);
    if (query == null) return known?.episodeSeries;
    final credits = _creditEvidence(item);
    final identity = jsonEncode([
      item.siteKey,
      item.id,
      query.title,
      query.year,
      query.kind,
      credits?.directors,
      credits?.actors,
    ]);
    final cached = known == null
        ? await _episodeCache?.readSeries(identity)
        : null;
    if (_closed || cancel.isCancelled) return null;
    if (cached != null) return cached;

    var series = known?.episodeSeries;
    if (known == null) {
      final aborted = cancel.whenCancel.then<TmdbSeriesIdentity?>((_) => null);
      final preloaded = preview != null && !preview.cancelled &&
              preview._settings == settings && (scope == null || preview.route == scope)
          ? preview._resolvedMovie
          : null;
      if (preloaded != null) {
        series = await Future.any<TmdbSeriesIdentity?>([
          preview!._cancel._series.future,
          preloaded.then((movie) => movie?.episodeSeries),
          aborted,
        ]);
        if (_closed || cancel.isCancelled) return null;
        if (series == null) {
          final movie = await Future.any<TmdbMovie?>([
            preloaded,
            cancel.whenCancel.then<TmdbMovie?>((_) => null),
          ]);
          if (movie != null && movie.episodeSeries == null) return null;
          series = movie?.episodeSeries;
        }
      }
      if (series == null && !cancel.isCancelled) {
        final early = Completer<TmdbSeriesIdentity?>();
        final movie = _lookupItem(
          item, settings, sources, cancel,
          onSeries: early.complete, scope: scope ?? preview?.route,
        );
        series = await Future.any<TmdbSeriesIdentity?>([
          early.future,
          movie.then((value) {
            if (value != null && !_closed && !cancel.isCancelled) {
              onMatched?.call(value);
            }
            return value?.episodeSeries;
          }),
          aborted,
        ]);
      }
    }
    if (_closed || cancel.isCancelled) return null;
    final cache = _episodeCache;
    if (series != null && cache != null) {
      unawaited(cache.writeSeries(identity, series));
    }
    return series;
  }

  /// Loads display metadata for a season of an already matched TMDB TV show.
  Future<Map<int, TmdbEpisode>> loadSeasonEpisodes(
    int tmdbId,
    int seasonNumber,
    TmdbPreferences settings, {
    CancelToken? cancel,
    TmdbRouteScope? scope,
  }) async {
    if (_closed ||
        !settings.cinematic ||
        tmdbId <= 0 ||
        seasonNumber < 0 ||
        cancel?.isCancelled == true) {
      return const {};
    }
    final host = _cacheHost(settings);
    final imageEndpoint = _artworkEndpoint(settings);
    final key = _keyFor(settings);
    final request = (tmdbId, seasonNumber, host, imageEndpoint, key);
    final memory = _seasonCache[request];
    if (memory != null &&
        (memory.retryAt == null || DateTime.now().isBefore(memory.retryAt!))) {
      return memory.rows;
    }
    var fallback = memory?.rows ?? const <int, TmdbEpisode>{};
    if (memory == null) {
      final saved = await _episodeCache?.readSeason(tmdbId, seasonNumber);
      if (_closed || cancel?.isCancelled == true) return const {};
      if (saved != null) {
        fallback = _seasonView(imageEndpoint, saved);
        if (fallback.values.every((e) => e.still != null)) {
          return _rememberSeason(request, fallback);
        }
      }
    }
    Map<int, TmdbEpisode> stale() {
      if (_closed || cancel?.isCancelled == true || fallback.isEmpty) return const {};
      final latest = _seasonCache[request];
      if (latest != null && latest != memory) return latest.rows;
      return _rememberSeason(request, fallback);
    }
    if (key == null) return stale();
    final api = await _apiFor(settings, scope, cancel);
    if (api == null) return stale();

    try {
      final data = await _get(
        api,
        key,
        'tv/$tmdbId/season/$seasonNumber',
        const {},
        cancel,
      );
      if (data == null || _closed || cancel?.isCancelled == true) {
        return stale();
      }
      final episodes = _parseSeasonEpisodes(data, tmdbId, seasonNumber);
      if (episodes == null ||
          !episodes.values.any(
            (episode) => episode.name.isNotEmpty || episode.stillPath != null,
          )) {
        return stale();
      }
      if (_episodeCache case final cache?) {
        unawaited(cache.writeSeason(tmdbId, seasonNumber, episodes));
      }
      return _rememberSeason(request, _seasonView(imageEndpoint, episodes));
    } on DioException {
      return stale();
    } on FormatException {
      return stale();
    }
  }

  static Map<int, TmdbEpisode> _seasonView(
    TmdbImageEndpoint imageEndpoint,
    Map<int, CachedTmdbEpisode> episodes,
  ) => Map<int, TmdbEpisode>.unmodifiable({
      for (final entry in episodes.entries)
        entry.key: (
          name: entry.value.name,
          still: imageEndpoint.urlFor(entry.value.stillPath, 'w300'),
        ),
    });

  Map<int, TmdbEpisode> _rememberSeason(
    _SeasonKey key,
    Map<int, TmdbEpisode> result,
  ) {
    _seasonCache[key] = (
      rows: result,
      retryAt: result.values.any((episode) => episode.still == null)
          ? DateTime.now().add(_incompleteSeasonRetry)
          : null,
    );
    if (_seasonCache.length > _maxCachedSeasons) {
      _seasonCache.remove(_seasonCache.keys.first);
    }
    return result;
  }

  Future<TmdbMovie?> _lookupItem(
    VodItem item,
    TmdbPreferences settings,
    List<PlayFrom> sources,
    CancelToken? cancel, {
    bool refresh = false,
    void Function(TmdbSeriesIdentity)? onSeries,
    TmdbRouteScope? scope,
    bool throwOnTransientError = false,
    bool ignoreCinematic = false,
  }) async {
    if (item.isFolder || item.action != null) return null;
    final query = _queryFor(item);
    if (query == null) return null;
    return _lookup(
      query,
      settings,
      origin: (item.siteKey, item.id),
      refresh: refresh,
      cancel: cancel,
      release: singleMovieReleaseName(item.name, sources),
      credits: cancel is _CardRequest ? null : _creditEvidence(item),
      onSeries: onSeries,
      scope: scope,
      throwOnTransientError: throwOnTransientError,
      ignoreCinematic: ignoreCinematic,
    );
  }

  Future<List<Map>?> _candidates(
    _ApiTarget api,
    _TmdbKeys key,
    String name,
    CancelToken? cancel, {
    Map? firstPage,
    _SearchFilter? filter,
  }) async {
    final rows = <Map>[];
    var pages = 1;
    for (var page = 1; page <= pages; page++) {
      final search =
          (page == 1 ? firstPage : null) ??
          await _search(api, key, name, page, cancel, filter: filter);
      if (search == null ||
          search['results'] is! List ||
          (search['page'] != null && search['page'] != page)) {
        return null;
      }
      final results = search['results'] as List;
      final total = search['total_pages'] ?? 1;
      if (total == 0 && page == 1 && results.isEmpty) return rows;
      // 没有核对完整的查询不是「无匹配」，不能拿它触发另一部片的检索。
      if (total is! int ||
          total < 1 ||
          total > _maxSearchPages ||
          (page > 1 && total != pages)) {
        return null;
      }
      pages = total;
      // 分类搜索的原生结果没有 media_type，类型来自所请求的接口。
      for (final row in results.whereType<Map>()) {
        rows.add(filter == null ? row : {'media_type': filter.kind, ...row});
      }
    }
    return rows;
  }

  Future<_TitleCandidates?> _titleCandidates(
    _ApiTarget api,
    _TmdbKeys key,
    String title,
    String year,
    String? kind,
    CancelToken? cancel, {
    Future<Map?>? firstSearch,
  }) async {
    final first = await (firstSearch ?? _search(api, key, title, 1, cancel));
    if (first == null) return null;
    final pageCount = first['total_pages'];
    final narrow =
        kind != null &&
        year.isNotEmpty &&
        (first['page'] ?? 1) == 1 &&
        first['results'] is List &&
        pageCount is int &&
        pageCount > _maxSearchPages;
    final rows = await _candidates(
      api,
      key,
      title,
      cancel,
      firstPage: narrow ? null : first,
      filter: narrow ? (kind: kind, year: year) : null,
    );
    return rows == null ? null : (rows: rows, narrow: narrow);
  }

  static List<Map> _matchesFor(
    List<Map> rows,
    String title,
    String year,
    String? hint,
  ) {
    final target = _normalized(title);
    return {
      for (final row in rows)
        if (_matches(row, target, year, hint))
          (row['media_type'], row['id']): row,
    }.values.toList();
  }

  Future<List<Map>?> _withAliases(
    _ApiTarget api,
    _TmdbKeys key,
    List<Map> rows,
    String year,
    String? kind,
    Map<(Object?, Object?), Map> checked,
    CancelToken? cancel,
  ) async {
    final eligible = rows
        .where((row) => _sameContext(row, year, kind))
        .toList();
    final missing = eligible.where(
      (row) => !checked.containsKey((row['media_type'], row['id'])),
    );
    // 只核对一小组完整候选，不把尚未检查的同名片当成不存在。
    if (eligible.length > 3 || checked.length + missing.length > 3) return rows;
    for (final row in missing) {
      if (cancel?.isCancelled == true) return null;
      final identity = (row['media_type'], row['id']);
      final data = await _get(
        api,
        key,
        '${identity.$1}/${identity.$2}/alternative_titles',
        const {},
        cancel,
      );
      if (data == null ||
          data['id'] != identity.$2 ||
          (data['titles'] ?? data['results']) is! List) {
        return null;
      }
      checked[identity] = data;
    }
    return [
      for (final row in rows)
        if (checked[(row['media_type'], row['id'])] case final aliases?)
          {...row, 'alternative_titles': aliases}
        else
          row,
    ];
  }

  Future<TmdbMovie?> _lookup(
    _FilmQuery query,
    TmdbPreferences settings, {
    required (String?, String) origin,
    bool refresh = false,
    CancelToken? cancel,
    Future<Map?>? firstSearch,
    TmdbReleaseName? release,
    _CreditEvidence? credits,
    void Function(TmdbSeriesIdentity)? onSeries,
    TmdbRouteScope? scope,
    bool throwOnTransientError = false,
    bool ignoreCinematic = false,
  }) async {
    if (_closed ||
        (!ignoreCinematic && !settings.cinematic) ||
        !_searchableTitle(query.title) ||
        _normalized(query.title).isEmpty ||
        cancel?.isCancelled == true) {
      return null;
    }
    final key = _keyFor(settings);
    if (key == null) return null;
    final request = (
      _cacheHost(settings),
      key,
      _artworkEndpoint(settings),
      query,
      origin,
      release ?? (cancel is _CardRequest ? cancel.release : null),
      credits ?? (cancel is _CardRequest ? cancel.credits : null),
    );
    final cached = refresh ? null : _cachedMovie(request);
    if (cached != null) {
      final series = cached.episodeSeries;
      if (cancel is _CardRequest) cancel._publishSeries(series);
      if (series != null) onSeries?.call(series);
      return cached;
    }
    final api = await _apiFor(
      settings,
      scope,
      cancel,
      refresh: refresh,
      throwOnTransientError: throwOnTransientError,
    );
    if (api == null) return null;

    // Preload owns a confirmation gate and cannot borrow another caller's gate.
    if (cancel is _CardRequest) {
      return _trackCard(
        cancel,
        () => _lookupVerified(
          request,
          api,
          cancel,
          _refreshEpochs[origin] ?? 0,
          firstSearch: firstSearch,
          onSeries: cancel._publishSeries,
        ),
      ).whenComplete(() => cancel._publishSeries(null));
    }
    final flightKey = (request, api);
    final pending = _flights[flightKey];
    if (pending != null &&
        !pending.cancel.isCancelled &&
        (!refresh || pending.refreshing)) {
      final result = await pending.listen(cancel, onSeries);
      if (result == null &&
          throwOnTransientError &&
          pending.transientError &&
          cancel?.isCancelled != true) {
        throw const TmdbTransientException('TMDB 请求暂不可用');
      }
      return result;
    }
    if (refresh) {
      _refreshEpochs.update(origin, (epoch) => epoch + 1, ifAbsent: () => 1);
      pending?.cancel.cancel();
    }
    final flight = _flights[flightKey] = _TmdbLookupFlight(refresh);
    flight.result =
        _lookupVerified(
          request,
          api,
          flight.cancel,
          _refreshEpochs[origin] ?? 0,
          allowSearchFallback: !refresh,
          onSeries: flight.series.complete,
          onTransientError: () => flight.transientError = true,
        ).whenComplete(() {
          flight.finished = true;
          if (!flight.series.isCompleted) flight.series.complete(null);
          if (identical(_flights[flightKey], flight)) _flights.remove(flightKey);
        });
    final result = await flight.listen(cancel, onSeries);
    if (result == null &&
        throwOnTransientError &&
        flight.transientError &&
        cancel?.isCancelled != true) {
      throw const TmdbTransientException('TMDB 请求暂不可用');
    }
    return result;
  }

  Future<TmdbMovie?> _lookupVerified(
    _MovieKey request,
    _ApiTarget api,
    CancelToken cancel,
    int epoch, {
    bool allowSearchFallback = true,
    Future<Map?>? firstSearch,
    void Function(TmdbSeriesIdentity)? onSeries,
    void Function()? onTransientError,
  }) async {
    var (host, key, imageEndpoint, query, origin, release, credits) = request;
    final name = query.title;
    final target = _normalized(name);
    final plan = TmdbTitleQuery.parse(name, query.year)!;
    final year = query.year;
    final hint = query.kind;

    try {
      final candidatesById = <(Object?, Object?), Map>{};
      final aliases = <(Object?, Object?), Map>{};
      final searchedKeywords = <String>{};
      final narrowedKeywords = <String>{};
      var rows = <Map>[];
      var narrow = false;
      var matches = <Map>[];
      for (var round = 0; round < plan.keywords.length; round++) {
        if (cancel.isCancelled) return null;
        searchedKeywords.add(plan.keywords[round]);
        final primary = await _titleCandidates(
          api,
          key,
          plan.keywords[round],
          year,
          hint,
          cancel,
          firstSearch: round == 0 ? firstSearch : null,
        );
        if (primary == null) return null;
        narrow = narrow || primary.narrow;
        if (primary.narrow) {
          narrowedKeywords.add(_normalized(plan.keywords[round]));
        }
        for (final row in primary.rows) {
          candidatesById[(row['media_type'], row['id'])] = row;
        }
        rows = candidatesById.values.toList();
        matches = _matchesFor(rows, name, year, hint);
        if (matches.isNotEmpty) break;
        if (plan.keywords.length > 1) {
          final enriched = await _withAliases(
            api,
            key,
            rows,
            year,
            hint,
            aliases,
            cancel,
          );
          if (enriched == null) return null;
          rows = enriched;
          matches = _matchesFor(rows, name, year, hint);
          if (matches.isNotEmpty) break;
        }
      }
      var needsCredits = false;
      var structureConfirmed = false;
      var matchedTitle = name;
      if (matches.isEmpty) {
        if (cancel is _CardRequest) {
          if (!await cancel._confirmed.future) return null;
          release = cancel.release;
          credits = cancel.credits;
        }
        if (cancel.isCancelled) return null;
        var byStructure = const <Map>[];
        final formatTitle = plan.titleWithoutFormat;
        if (formatTitle != null) {
          final exact = _matchesFor(rows, formatTitle, year, hint);
          if (exact.length > 1) return null;
          if (exact.length == 1 &&
              _normalized(_primaryTitle(exact.single)) == _normalized(formatTitle)) {
            byStructure = exact;
          }
        }
        final fromFormat = byStructure.isNotEmpty;
        if (!fromFormat && plan.keywords.length > 1 && credits != null && year.isNotEmpty) {
          final eligible = rows.where((row) => _sameContext(row, year, hint));
          if (eligible.every((row) => row['alternative_titles'] is Map)) {
            byStructure = eligible.where((row) => plan.canDescribe(_primaryTitle(row))).toList();
          }
        }
        if (byStructure.length == 1 && !plan.conflictsWith(_names(byStructure.single))) {
          final file = release;
          if (file != null &&
              !_matches(
                byStructure.single,
                _normalized(file.title),
                file.year,
                'movie',
              )) {
            return null;
          }
          matches = byStructure;
          matchedTitle = _primaryTitle(byStructure.single);
          needsCredits = !fromFormat;
          structureConfirmed = true;
        }
      }
      if (matches.isEmpty && hint != 'tv') {
        final byTitle =
            credits != null && hint == 'movie' && year.isNotEmpty && !narrow
            ? _matchesFor(rows, name, '', 'movie')
            : const <Map>[];
        final file = release;
        if (byTitle.length == 1 &&
            _year(byTitle.single['release_date']).isNotEmpty &&
            (file == null ||
                _matches(
                  byTitle.single,
                  _normalized(file.title),
                  file.year,
                  'movie',
                ))) {
          matches = byTitle;
          needsCredits = true;
        } else if (file != null) {
          final differentYear = year.isNotEmpty && year != file.year;
          if (differentYear &&
              (int.parse(year) - int.parse(file.year)).abs() > 1) {
            return null;
          }
          final sameTitle = _normalized(file.title) == target;
          // 旧年份窄搜没有覆盖文件年份；同一关键词换筛选条件不占新词预算。
          final correctYear =
              differentYear &&
              narrowedKeywords.contains(_normalized(file.title));
          // 文件名补查与标题变体共用三个不同关键词的预算。
          final reuseSearch =
              !correctYear &&
              (sameTitle ||
                  searchedKeywords.contains(file.title) ||
                  searchedKeywords.length >= 3);
          final candidates = reuseSearch
              ? rows
              : await _candidates(
                  api,
                  key,
                  file.title,
                  cancel,
                  filter: correctYear ? (kind: 'movie', year: file.year) : null,
                );
          if (candidates == null ||
              (differentYear &&
                  _matchesFor(
                    candidates,
                    file.title,
                    year,
                    'movie',
                  ).isNotEmpty)) {
            return null;
          }
          matches = _matchesFor(candidates, file.title, file.year, 'movie');
          if (matches.isEmpty) return null;
        }
      }
      if (matches.length != 1 || cancel.isCancelled) return null;
      final match = matches.single;
      final id = match['id'] as int;
      if (id <= 0) return null;
      final kind = match['media_type'] as String;
      final originalLanguage = _text(match['original_language']);
      final searchOverview = _text(match['overview']);
      Map? data;
      var detailTransientError = false;
      try {
        data = await _get(api, key, '$kind/$id', {
          'append_to_response': 'images,credits,recommendations,similar',
          'include_image_language': {
            'zh',
            if (originalLanguage.isNotEmpty) originalLanguage,
            'en',
            'null',
          }.join(','),
        }, cancel);
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) return null;
        if (e.response?.statusCode != 404) detailTransientError = true;
      }
      if (cancel.isCancelled) return null;
      if (data == null) {
        if (structureConfirmed || needsCredits || !allowSearchFallback) {
          if (detailTransientError) onTransientError?.call();
          return null;
        }
        final fallbackBackdrop = imageEndpoint.urlFor(
          match['backdrop_path'],
          'original',
        );
        final fallbackPreview = imageEndpoint.urlFor(
          match['backdrop_path'],
          'w1280',
        );
        // 搜索结果已经唯一匹配；详情暂不可用时不缓存，下次打开仍取完整资料。
        if (searchOverview.isEmpty &&
            kind != 'tv' &&
            fallbackPreview == null &&
            fallbackBackdrop == null) {
          if (detailTransientError) onTransientError?.call();
          return null;
        }
        return TmdbMovie(
          kind: kind == 'movie' ? '电影' : '剧集',
          tmdbId: id,
          year: _year(
            match[kind == 'movie' ? 'release_date' : 'first_air_date'],
          ),
          overview: searchOverview,
          backdrop: fallbackBackdrop,
          backdropPreview: fallbackPreview,
        );
      }
      if (data['id'] != id) return null;
      final detailRow = {
        ...data,
        'media_type': kind,
        if (match['alternative_titles'] is Map)
          'alternative_titles': match['alternative_titles'],
      };
      if (structureConfirmed && !needsCredits &&
          (!_sameContext(detailRow, year, kind) ||
              _normalized(_primaryTitle(detailRow)) != _normalized(matchedTitle))) {
        return null;
      }
      if (structureConfirmed &&
          (!plan.canDescribe(_primaryTitle(detailRow)) ||
              plan.conflictsWith(_names(detailRow)) ||
              (release != null &&
                  !_matches(
                    detailRow,
                    _normalized(release.title),
                    release.year,
                    'movie',
                  )))) {
        return null;
      }
      if (needsCredits &&
          (!_matches(
                detailRow,
                _normalized(matchedTitle),
                _year(
                  kind == 'movie'
                      ? match['release_date']
                      : match['first_air_date'],
                ),
                kind,
              ) ||
              !_creditsMatch(data, credits!))) {
        return null;
      }
      if (kind == 'tv') {
        onSeries?.call((id: id, seasonNumbers: _seasonNumbers(data['seasons'])));
      }
      final logo = await _preferredLogo(
        api, key, kind, id, data,
        originalLanguage, imageEndpoint, cancel,
      );
      if (cancel.isCancelled) return null;
      final movie = _movie(
        data,
        kind,
        id,
        logo,
        searchOverview,
        imageEndpoint,
      );
      if (!_closed && !cancel.isCancelled &&
          epoch == (_refreshEpochs[origin] ?? 0)) {
        final cacheKey = (
          host,
          key,
          imageEndpoint,
          query,
          origin,
          release,
          credits,
        );
        _cache.remove(cacheKey);
        final detailVerified =
            (data['media_type'] == null || data['media_type'] == kind) &&
            _matches(detailRow, _normalized(matchedTitle), year, kind);
        _cache[cacheKey] = (
          movie: movie,
          playbackEpoch: detailVerified ? epoch : null,
        );
        if (_cache.length > _maxCachedMovies) _cache.remove(_cache.keys.first);
      }
      return movie;
    } on DioException catch (e) {
      // 异常含带 key 的请求地址，不写入错误面板或日志；失败也不写缓存。
      if (!CancelToken.isCancel(e) && e.response?.statusCode != 404) {
        onTransientError?.call();
      }
      return null;
    } on FormatException {
      return null;
    }
  }

  static bool _sameContext(Map row, String year, String? hint) {
    final kind = row['media_type'];
    if ((kind != 'movie' && kind != 'tv') ||
        (hint != null && hint != kind) ||
        row['id'] is! int) {
      return false;
    }
    final date = kind == 'movie' ? row['release_date'] : row['first_air_date'];
    if (year.isNotEmpty && year != _year(date)) return false;
    return true;
  }

  static Iterable<String> _names(Map row) sync* {
    for (final key in const [
      'title',
      'original_title',
      'name',
      'original_name',
    ]) {
      final value = _text(row[key]);
      if (value.isNotEmpty) yield value;
    }
    final aliases = row['alternative_titles'];
    if (aliases is Map) {
      for (final alias in _rows(aliases['titles'] ?? aliases['results'])) {
        final title = _text(alias['title']);
        if (title.isNotEmpty) yield title;
      }
    }
  }

  static String _primaryTitle(Map row) =>
      _text(row[row['media_type'] == 'tv' ? 'name' : 'title']);

  static bool _matches(Map row, String title, String year, String? hint) =>
      _sameContext(row, year, hint) &&
      _names(row).any((name) => _normalized(name) == title);

  static String? _mediaHint(String? value) {
    final text = value ?? '';
    if (text.contains('电影') ||
        RegExp(r'(动作|喜剧|爱情|恐怖|剧情|科幻|动画|动漫)片').hasMatch(text)) {
      return 'movie';
    }
    return RegExp(
      r'电视剧|连续剧|剧集|国产剧|大陆剧|内地剧|美剧|欧美剧|韩剧|日剧|日韩剧|港剧|台剧|港台剧|泰剧|英剧|海外剧|新马剧|短剧|网剧|动漫|番剧|国漫|日漫|综艺',
    ).hasMatch(text)
        ? 'tv'
        : null;
  }

  Future<String?> _preferredLogo(
    _ApiTarget api,
    _TmdbKeys key,
    String kind,
    int id,
    Map data,
    String originalLanguage,
    TmdbImageEndpoint endpoint,
    CancelToken cancel,
  ) async {
    String language(Map row) =>
        _text(row['iso_639_1']).toLowerCase().replaceAll('_', '-').split('-').first;
    String? pick(Iterable<Map> rows) => rows
        .map((row) => endpoint.urlFor(row['file_path'], 'w500'))
        .whereType<String>()
        .firstOrNull;

    String? preferred(List<Map> logos) {
      for (final locale in {'zh', originalLanguage.toLowerCase(), 'en', ''}) {
        final found = pick(logos.where((row) => language(row) == locale));
        if (found != null) return found;
      }
      return pick(logos);
    }

    final images = data['images'];
    final rows = images is Map ? images['logos'] : null;
    // An endpoint that omits the appended catalog has not confirmed a logo miss.
    if (rows is! List) return null;
    final appended = preferred(_rows(rows).toList());
    if (appended != null || cancel.isCancelled) return appended;

    try {
      final gallery = await _get(api, key, '$kind/$id/images', const {},
          cancel, localized: false);
      if (gallery != null && gallery['id'] == id) {
        return preferred(_rows(gallery['logos']).toList());
      }
    } on DioException {
      // A failed optional image request must not discard the verified metadata.
    }
    return null;
  }

  static TmdbMovie _movie(
    Map data,
    String kind,
    int id,
    String? logo,
    String searchOverview,
    TmdbImageEndpoint imageEndpoint,
  ) {
    final images = data['images'];
    final backdrops = _backdropPaths(
      images is Map ? images['backdrops'] : null,
      data['backdrop_path'],
    );
    final countries = <String>{};
    for (final row in _rows(data['production_countries'])) {
      final name = _countryNames[row['iso_3166_1']] ?? _text(row['name']);
      if (name.isNotEmpty) countries.add(name);
    }
    final origins = data['origin_country'];
    if (countries.isEmpty && origins is List) {
      for (final code in origins.whereType<String>()) {
        countries.add(_countryNames[code] ?? code);
      }
    }
    final credits = data['credits'];
    final votes = data['vote_count'];
    final rating = data['vote_average'];
    final overview = _text(data['overview']);
    return TmdbMovie(
      kind: kind == 'movie' ? '电影' : '剧集',
      tmdbId: id,
      seasonNumbers: kind == 'tv' ? _seasonNumbers(data['seasons']) : const [],
      year: _year(
        kind == 'movie' ? data['release_date'] : data['first_air_date'],
      ),
      genres: [
        for (final row in _rows(data['genres']))
          if (_text(row['name']).isNotEmpty) _text(row['name']),
      ],
      countries: countries.toList(),
      rating:
          votes is num &&
              votes > 0 &&
              rating is num &&
              rating >= 0 &&
              rating <= 10
          ? rating.toDouble()
          : null,
      overview: overview.isEmpty ? searchOverview : overview,
      backdrop: imageEndpoint.urlFor(backdrops.firstOrNull, 'original'),
      backdropPreview: imageEndpoint.urlFor(backdrops.firstOrNull, 'w1280'),
      backdropFallbacks: [
        for (final path in backdrops.skip(1))
          imageEndpoint.urlFor(path, 'original')!,
      ],
      logo: logo,
      recommendations: _recommendations(
        data,
        kind,
        imageEndpoint,
      ).take(20).toList(),
      cast: [
        for (final row in _rows(
          credits is Map ? credits['cast'] : null,
        ).where((r) => _text(r['name']).isNotEmpty).take(60))
          (
            name: _text(row['name']),
            role: _text(row['character']),
            portrait: imageEndpoint.urlFor(row['profile_path'], 'w185'),
          ),
      ],
    );
  }

  static List<int> _seasonNumbers(Object? rows) {
    final seasons = <int>{};
    for (final row in _rows(rows)) {
      final number = _nonNegativeInt(row['season_number']);
      if (number != null) seasons.add(number);
    }
    return List<int>.unmodifiable(seasons);
  }

  static Map<int, CachedTmdbEpisode>? _parseSeasonEpisodes(
    Map data,
    int tmdbId,
    int seasonNumber,
  ) {
    // The top-level `id` identifies the season, not its show.
    if (!_matchesSeasonIdentity(data, tmdbId, seasonNumber)) return null;
    final rows = data['episodes'];
    if (rows is! List) return null;
    if (rows.isEmpty) return const {};

    final episodes = <int, CachedTmdbEpisode>{};
    for (final row in rows.whereType<Map>()) {
      if (!_matchesSeasonIdentity(row, tmdbId, seasonNumber)) continue;
      final number = _nonNegativeInt(row['episode_number']);
      if (number == null || number == 0 || episodes.containsKey(number)) {
        continue;
      }
      episodes[number] = (
        name: _text(row['name']),
        stillPath: TmdbImageEndpoint.filePath(row['still_path']),
      );
    }
    if (episodes.isEmpty) return null;
    return episodes;
  }

  static bool _matchesSeasonIdentity(Map row, int tmdbId, int seasonNumber) =>
      (!row.containsKey('show_id') ||
          _nonNegativeInt(row['show_id']) == tmdbId) &&
      (!row.containsKey('season_number') ||
          _nonNegativeInt(row['season_number']) == seasonNumber);

  static int? _nonNegativeInt(Object? value) {
    if (value is! num || !value.isFinite || value < 0) return null;
    final number = value.toInt();
    return number == value ? number : null;
  }

  static List<String> _backdropPaths(Object? gallery, Object? defaultPath) {
    final scenes = <({String path, int rank, num width, int order})>[];
    var fallback = TmdbImageEndpoint.filePath(defaultPath);
    for (final row in _rows(gallery)) {
      final path = TmdbImageEndpoint.filePath(row['file_path']);
      if (path == null) continue;
      final ratio = row['aspect_ratio'];
      final width = row['width'], height = row['height'];
      if ((ratio is num && ratio <= 1) ||
          (width is num && height is num && (height <= 0 || width <= height))) {
        if (path == fallback) fallback = null;
        continue;
      }
      final pixels = width is num && width > 0 ? width : 0;
      // 先保住桌面全高清，再选无字剧照；同档按原图宽度、TMDB 原顺序择优。
      final rank =
          (pixels >= 1920 ? 0 : 2) + (_text(row['iso_639_1']).isEmpty ? 0 : 1);
      scenes.add((path: path, rank: rank, width: pixels, order: scenes.length));
    }
    scenes.sort((a, b) {
      final rank = a.rank.compareTo(b.rank);
      if (rank != 0) return rank;
      final width = b.width.compareTo(a.width);
      return width != 0 ? width : a.order.compareTo(b.order);
    });
    final selected = scenes.map((scene) => scene.path).toSet().take(3);
    return {...selected, ?fallback}.toList(growable: false);
  }

  static Iterable<TmdbRecommendation> _recommendations(
    Map data,
    String kind,
    TmdbImageEndpoint imageEndpoint,
  ) sync* {
    final seen = <(String, int)>{};
    for (final field in ['recommendations', 'similar']) {
      final section = data[field];
      for (final row in _rows(section is Map ? section['results'] : null)) {
        final type = row['media_type'] ?? kind;
        final id = row['id'];
        if (type is! String ||
            (type != 'movie' && type != 'tv') ||
            id is! int ||
            id <= 0 ||
            (type == kind && id == data['id'])) {
          continue;
        }
        final key = type == 'movie' ? 'title' : 'name';
        final localized = _text(row[key]);
        final title = localized.isEmpty
            ? _text(row['original_$key'])
            : localized;
        if (title.isEmpty || !seen.add((type, id))) continue;
        yield (
          title: title,
          year: _year(row[type == 'movie' ? 'release_date' : 'first_air_date']),
          poster: imageEndpoint.urlFor(row['poster_path'], 'w342'),
        );
      }
    }
  }

  static String _text(Object? value) => value is String ? value.trim() : '';
  static String _year(Object? date) =>
      RegExp(r'\b(?:18|19|20)\d{2}\b').firstMatch(_text(date))?.group(0) ?? '';
  static String _normalized(String name) => tmdbTitleKey(name);
  static Iterable<Map> _rows(Object? value) =>
      value is List ? value.whereType<Map>() : const [];
  static const _countryNames = {
    'CN': '中国大陆',
    'HK': '中国香港',
    'TW': '中国台湾',
    'US': '美国',
    'GB': '英国',
    'JP': '日本',
    'KR': '韩国',
    'CA': '加拿大',
    'FR': '法国',
    'DE': '德国',
    'IT': '意大利',
    'ES': '西班牙',
    'IN': '印度',
    'TH': '泰国',
    'AU': '澳大利亚',
  };

  void dispose() {
    if (_closed) return;
    _closed = true;
    _cache.clear();
    _seasonCache.clear();
    _refreshEpochs.clear();
    for (final (request, _) in _cardRequests) {
      request.cancel();
    }
    _cardRequests.clear();
    for (final flight in _flights.values) {
      flight.cancel.cancel();
    }
    _flights.clear();
    _client?.close(force: true);
  }
}
