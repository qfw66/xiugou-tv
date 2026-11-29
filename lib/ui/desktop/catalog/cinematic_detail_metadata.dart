part of 'vod_detail_dialog.dart';

/// 每个详情页独立取消资料和背景请求；播放与选集不依赖这两项。
class _DetailEnrichment extends ChangeNotifier {
  _DetailEnrichment(this._subjectLoader, this._tmdbScope);

  final Future<DoubanDetailMetadata?> Function(CancelToken)? _subjectLoader;
  final TmdbRouteScope? _tmdbScope;
  var _cancel = CancelToken();
  _DetailImageProbe? _pendingScene;
  ImageInfo? _artwork;
  ImageInfo? get artwork => _artwork;
  String? artworkUrl;
  _DetailLogo? logo;
  TmdbMovie? primary;
  DoubanDetailMetadata? supplement;
  Future<DoubanDetailMetadata?>? _subject;
  bool waitingForPrimary = false;
  final _failedPortraits = <(String, String)>{};

  ValueChanged<TmdbMovie> get episodeMatchReceiver {
    final request = _cancel;
    return (movie) {
      if (!request.isCancelled && primary == null) {
        unawaited(start(null, cachedMetadata: movie));
      }
    };
  }

  Future<void> start(
    Future<TmdbMovie?> Function(CancelToken)? load, {
    TmdbMovie? cachedMetadata,
    bool refresh = false,
  }) async {
    _cancel.cancel();
    _pendingScene?.cancel();
    _pendingScene = null;
    final cancel = _cancel = CancelToken();
    _subject = null;
    waitingForPrimary = cachedMetadata == null && load != null;
    var movie = cachedMetadata;
    if (movie == null && load != null) {
      notifyListeners();
      try {
        movie = await Future.sync(() => load(cancel));
      } catch (_) {
        // 资料可选，仍保留站源内容和播放入口。
      }
    }
    if (cancel.isCancelled) return;
    waitingForPrimary = false;
    if (movie != null) {
      primary = movie;
      _failedPortraits.clear();
      if (supplement case final extra? when !_matchesPrimary(extra)) {
        supplement = null;
      }
      final markUrl = _artworkUrl(movie.logo);
      if (markUrl == null) {
        logo = null;
      } else if (refresh) {
        unawaited(_reloadLogo(_DetailLogo(markUrl, _tmdbScope), cancel));
      } else if (logo?.url != markUrl) {
        logo = _DetailLogo(markUrl, _tmdbScope);
      }
      final urls = <String>{
        ?_artworkUrl(movie.backdrop),
        for (final url in movie.backdropFallbacks) ?_artworkUrl(url),
        ?_artworkUrl(movie.backdropPreview),
      };
      if (urls.isEmpty) {
        _artwork?.dispose();
        _artwork = null;
        artworkUrl = null;
      } else {
        unawaited(_loadPrimaryArt(urls, cancel));
      }
    }
    notifyListeners();
    final current = primary;
    if (current == null ||
        current.overview.trim().isEmpty ||
        current.year.isEmpty ||
        current.kind.isEmpty ||
        current.genres.isEmpty ||
        current.countries.isEmpty ||
        current.rating == null ||
        current.cast.isEmpty ||
        current.cast.any((a) => a.portrait == null || a.role.isEmpty)) {
      unawaited(_readSubject(cancel));
    }
  }

  Future<void> _reloadLogo(_DetailLogo next, CancelToken cancel) async {
    // Drop the playback pin and invalidate just this resized image key.
    await next.evict();
    if (cancel.isCancelled) return;
    logo = next;
    notifyListeners();
  }

  Future<void> _loadPrimaryArt(Set<String> urls, CancelToken cancel) async {
    for (final url in urls) {
      final probe = _pendingScene = _DetailImageProbe(
        url, landscape: true, scope: _tmdbScope,
      );
      final scene = await probe.frame;
      if (cancel.isCancelled) {
        scene?.dispose();
        return;
      }
      if (scene == null) continue;
      _pendingScene = null;
      final previous = _artwork;
      _artwork = scene;
      artworkUrl = url;
      previous?.dispose();
      notifyListeners();
      return;
    }
    _pendingScene = null;
  }

  Future<DoubanDetailMetadata?> _readSubject(CancelToken cancel) =>
      _subject ??= _fetchSubject(cancel);

  bool _matchesPrimary(DoubanDetailMetadata film) {
    final movie = primary;
    return movie == null ||
        ((movie.year.isEmpty || movie.year == film.year) &&
            (movie.kind != '电影' || film.kind == 'movie') &&
            (movie.kind != '剧集' || film.kind == 'tv'));
  }

  Future<DoubanDetailMetadata?> _fetchSubject(CancelToken cancel) async {
    try {
      final film = await _subjectLoader?.call(cancel);
      if (cancel.isCancelled || film == null || !_matchesPrimary(film)) {
        return null;
      }
      supplement = film;
      notifyListeners();
      return film;
    } catch (_) {
      return null;
    }
  }

  void actorPortraitUnavailable(String name, String url) {
    if (_cancel.isCancelled ||
        primary?.cast.any((a) => a.name == name && a.portrait == url) != true ||
        !_failedPortraits.add((name, url))) {
      return;
    }
    if (supplement != null) {
      notifyListeners();
    } else {
      unawaited(_readSubject(_cancel));
    }
  }

  List<TmdbActor> get cast {
    final base = primary?.cast ?? const <TmdbActor>[];
    final extra = supplement?.cast ?? const <TmdbActor>[];
    if (base.isEmpty) return extra;
    if (extra.isEmpty) return base;
    return [for (final person in base) _fillActor(person, extra)];
  }

  TmdbActor _fillActor(TmdbActor person, List<TmdbActor> extra) {
    final failed = _failedPortraits.contains((person.name, person.portrait));
    if (!failed && person.portrait != null && person.role.isNotEmpty) {
      return person;
    }
    final match = extra.where((a) => a.name == person.name).singleOrNull;
    if (match == null) return person;
    return (
      name: person.name,
      role: person.role.isEmpty ? match.role : person.role,
      portrait: failed
          ? (match.portrait == person.portrait ? null : match.portrait)
          : person.portrait ?? match.portrait,
    );
  }

  @override
  void dispose() {
    _cancel.cancel();
    _pendingScene?.cancel();
    _artwork?.dispose();
    super.dispose();
  }
}

/// errorBuilder 在构建期间运行；下一来源只在这帧绘制后启动一次。
class _ArtworkExhausted extends StatefulWidget {
  const _ArtworkExhausted(this.onExhausted);
  final VoidCallback onExhausted;
  @override
  State<_ArtworkExhausted> createState() => _ArtworkExhaustedState();
}

class _ArtworkExhaustedState extends State<_ArtworkExhausted> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onExhausted();
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
