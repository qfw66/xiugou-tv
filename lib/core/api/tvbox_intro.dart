part of 'tmdb_repository.dart';

extension TvBoxIntroCache on TmdbRepository {
  static bool _eligibleForIntro(VodItem item, String siteKey) =>
      item.sourceType == VodSourceType.site &&
      !item.isFolder &&
      item.action == null &&
      item.id.trim().isNotEmpty &&
      siteKey.trim().isNotEmpty &&
      (item.siteKey == null || item.siteKey == siteKey);

  TvBoxIntro? _introFromMovie(
    TmdbMovie movie,
    String host,
    TmdbImageEndpoint endpoint,
    _TmdbKeys key,
  ) {
    final tmdbId = movie.episodeSeries?.id ?? movie.tmdbId;
    if (tmdbId == null || tmdbId <= 0) return null;
    if (movie.kind == '电影') return TvBoxIntro._(tmdbId, null);
    final series = movie.episodeSeries;
    final regularSeasons = [
      for (final season in series?.seasonNumbers ?? const <int>[])
        if (season > 0) season,
    ];
    final seasons = <int, Set<int>>{
      for (final season in regularSeasons.isEmpty ? const [1] : regularSeasons)
        season:
            _seasonCache[(tmdbId, season, host, endpoint, key)]?.rows.keys.toSet() ??
            const <int>{},
    };
    return TvBoxIntro._(tmdbId, seasons);
  }

  /// 读取内存中已匹配好的 TMDB 影片身份；不要求开启影院模式、不要求站点提供年份或预加载分季集表。
  TvBoxIntro? cachedIntro(
    VodItem item,
    TmdbPreferences settings, {
    required String siteKey,
    TmdbMovie? displayed,
    List<PlayFrom> sources = const [],
  }) {
    if (_closed || _cache.isEmpty || !_eligibleForIntro(item, siteKey)) {
      return null;
    }
    final query = TmdbRepository._queryFor(item);
    if (query == null) return null;
    final host = _cacheHost(settings);
    final key = _keyFor(settings);
    final endpoint = _artworkEndpoint(settings);
    if (key == null) return null;
    final origin = (siteKey, item.id);
    final release = singleMovieReleaseName(item.name, sources);
    final credits = TmdbRepository._creditEvidence(item);
    var match =
        _cache[(host, key, endpoint, query, origin, release, credits)] ??
        (release == null ? null : _cache[(host, key, endpoint, query, origin, null, credits)]) ??
        (displayed == null ? null : _cache[(host, key, endpoint, query, origin, release, null)]) ??
        (displayed == null ? null : _cache[(host, key, endpoint, query, origin, null, null)]);
    if (match == null) {
      for (final entry in _cache.entries) {
        final k = entry.key;
        if (k.$1 == host && k.$2 == key && k.$3 == endpoint && k.$4 == query && k.$5 == origin) {
          match = entry.value;
          break;
        }
      }
    }
    if (match == null ||
        match.playbackEpoch != (_refreshEpochs[origin] ?? 0) ||
        (displayed != null && !identical(displayed, match.movie))) {
      return null;
    }
    return _introFromMovie(match.movie, host, endpoint, key);
  }

  /// 优先读内存缓存；若当前尚未匹配过 TMDB（如历史直放、经典模式或快速起播），在有可用 TMDB Key 时即时查询。
  Future<TvBoxIntro?> resolveIntro(
    VodItem item,
    TmdbPreferences settings, {
    required String siteKey,
    List<PlayFrom> sources = const [],
    TmdbMovie? displayed,
    CancelToken? cancel,
  }) async {
    final cached = cachedIntro(
      item,
      settings,
      siteKey: siteKey,
      displayed: displayed,
      sources: sources,
    );
    if (cached != null) return cached;
    if (_closed || !_eligibleForIntro(item, siteKey)) return null;
    final key = _keyFor(settings);
    if (key == null) return null;
    final normalizedItem = item.siteKey == siteKey ? item : item.copyWith(siteKey: siteKey);
    final movie = await _lookupItem(
      normalizedItem,
      settings,
      sources,
      cancel,
      ignoreCinematic: true,
    );
    if (movie == null || _closed || cancel?.isCancelled == true) return null;
    return cachedIntro(
      normalizedItem,
      settings,
      siteKey: siteKey,
      displayed: movie,
      sources: sources,
    );
  }
}

/// Immutable per-title evidence, shared with the detached player without any
/// search strings, artwork, site handles or keys. Null seasons mean a movie.
final class TvBoxIntro {
  const TvBoxIntro._(this._id, this._seasons);
  final int _id;
  final Map<int, Set<int>>? _seasons;

  static final _extra = RegExp(
    r'特[别別][篇集]|特[辑輯]|番外|[预預]告|花絮|片花|合[集辑輯]|剪[辑輯]|上下[集部]|'
    r'第\s*[零〇两]\s*季|第\s*\d+\s*[-~～至到]\s*\d+\s*季|'
    r'\b(?:specials?|sp\d*|ova|oad|trailer|preview|extras?|part\s*\d+)\b',
  );
  static final _multiEpisode = RegExp(
    r'第\s*\d{1,4}\s*[-~～至到]\s*\d{1,4}\s*[集话話回]|'
    r'(?:^|[^a-z0-9])(?:s\d{1,3}\s*)?(?:ep?|episode)\s*\d{1,4}\s*(?:[-~～]\s*(?:ep?)?\d{1,4}|(?:ep?)\s*\d{1,4})(?![a-z0-9])|'
    r'第\s*\d{1,4}\s*[集话話回]\s*[上下前后]',
  );
  static final _season = RegExp(
    r'第\s*(\d{1,3}|[一二三四五六七八九]?十[一二三四五六七八九]?|[一二三四五六七八九])\s*季|'
    r'(?<![a-z0-9])(?:season\s*|s)(\d{1,3})(?![a-z0-9])',
  );
  static final _episode = RegExp(
    r'^(?:(?:s(\d{1,3})\s*)?(?:e|ep|episode)\s*(\d{1,4})|'
    r'(?:第\s*(\d{1,3})\s*季\s*)?第\s*(\d{1,4})\s*[集话話回]|(\d{1,3}))$',
  );
  static final _seasonEpisodeToken = RegExp(
    r'(?<![a-z0-9])s(\d{1,3})\s*(?:ep?|episode)\s*(\d{1,4})(?![a-z0-9])',
  );
  static final _cjkEpisodeToken = RegExp(
    r'(?:第\s*(\d{1,3})\s*季\s*)?第\s*(\d{1,4})\s*[集话話回]',
  );
  static final _enEpisodeToken = RegExp(
    r'(?<![a-z0-9])(?:ep|episode|e)\s*(\d{1,4})(?![a-z0-9])',
  );

  static (int?, int)? _number(String label) {
    final normalized = normalizeHistoryTitle(label);
    if (_extra.hasMatch(normalized) || _multiEpisode.hasMatch(normalized)) return null;
    final exact = _episode.firstMatch(normalized);
    if (exact != null) {
      final ep = int.parse(exact[2] ?? exact[4] ?? exact[5]!);
      return ep > 0 ? (int.tryParse(exact[1] ?? exact[3] ?? ''), ep) : null;
    }
    final seMatches = {
      for (final m in _seasonEpisodeToken.allMatches(normalized))
        (int.parse(m[1]!), int.parse(m[2]!)),
    };
    if (seMatches.length == 1) {
      final only = seMatches.single;
      return only.$2 > 0 ? (only.$1, only.$2) : null;
    }
    if (seMatches.length > 1) return null;
    final cjkMatches = {
      for (final m in _cjkEpisodeToken.allMatches(normalized))
        (int.tryParse(m[1] ?? ''), int.parse(m[2]!)),
    };
    if (cjkMatches.length == 1) {
      final only = cjkMatches.single;
      return only.$2 > 0 ? only : null;
    }
    if (cjkMatches.length > 1) return null;
    final enMatches = {
      for (final m in _enEpisodeToken.allMatches(normalized)) int.parse(m[1]!),
    };
    if (enMatches.length == 1 && enMatches.single > 0) {
      return (null, enMatches.single);
    }
    return null;
  }

  IntroMedia? forEpisode(
    String title,
    String source,
    List<VodEpisode> episodes,
    VodEpisode target,
  ) {
    final context = normalizeHistoryTitle('$title\n$source');
    if (_extra.hasMatch(context) || target.url.trim().isEmpty || !episodes.contains(target)) {
      return null;
    }
    final seasons = _seasons;
    if (seasons == null) {
      if (episodes.length != 1 ||
          !isMovieEpisodeName(target.name) ||
          _season.hasMatch(context)) {
        return null;
      }
      return IntroMedia.tryCreate(tmdbId: _id);
    }
    final selected = _number(target.name);
    if (selected == null) return null;
    final hints = <int>{
      for (final m in _season.allMatches(context)) parseChineseNumber(m[1] ?? m[2]!) ?? 0,
    };
    if (hints.length > 1) return null;
    final season = selected.$1 ??
        hints.singleOrNull ??
        seasons.keys.singleOrNull ??
        (seasons.containsKey(1) ? 1 : null);
    if (season == null || (hints.isNotEmpty && !hints.contains(season))) {
      return null;
    }
    final knownEpisodes = seasons[season];
    if (knownEpisodes == null) return null;
    if (knownEpisodes.isNotEmpty && !knownEpisodes.contains(selected.$2)) {
      return null;
    }
    var matches = 0;
    for (final row in episodes) {
      if (!identical(row, target) && row.url == target.url) return null;
      final number = _number(row.name);
      if (number == null) continue;
      if (number.$1 != null && number.$1 != season && selected.$1 == null) {
        return null;
      }
      if ((number.$1 ?? season) == season && number.$2 == selected.$2) matches++;
    }
    if (matches != 1) return null;
    return IntroMedia.tryCreate(tmdbId: _id, season: season, episode: selected.$2);
  }
  Map<String, Object> toJson() => {
    'tmdb_id': _id,
    if (_seasons case final seasons?)
      'seasons': [
        for (final entry in seasons.entries) [entry.key, ...entry.value],
      ]
    else
      'movie': true,
  };

  static TvBoxIntro? fromJson(Object? raw) {
    if (raw is! Map || raw['tmdb_id'] is! int) return null;
    final id = raw['tmdb_id'] as int;
    if (id <= 0 || id > 0x7fffffff) return null;
    if (raw['movie'] == true && !raw.containsKey('seasons')) {
      return TvBoxIntro._(id, null);
    }
    final rows = raw['seasons'];
    if (raw.containsKey('movie') || rows is! List || rows.isEmpty) return null;
    final seasons = <int, Set<int>>{};
    for (final row in rows) {
      if (row is! List || row.isEmpty || row.any((n) => n is! int || n <= 0)) {
        return null;
      }
      final season = row.first as int;
      if (seasons.containsKey(season)) return null;
      seasons[season] = row.skip(1).cast<int>().toSet();
    }
    return TvBoxIntro._(id, seasons);
  }
}
