part of 'vod_detail_dialog.dart';

/// 每个详情页独立取消资料和背景请求；播放与选集不依赖这两项。
class _DetailEnrichment extends ChangeNotifier {
  _DetailEnrichment(this._subjectLoader, this._tmdbScope, {
    required this.allowLogo,
    required this.allowBackdrop,
  });

  final bool allowLogo, allowBackdrop;

  final Future<DoubanDetailMetadata?> Function(CancelToken)? _subjectLoader;
  final TmdbRouteScope? _tmdbScope;
  var _cancel = CancelToken();
  final _pendingScenes = <_DetailImageProbe>{};
  ImageInfo? _artwork;
  ImageInfo? get artwork => _artwork;
  String? artworkUrl;
  bool artworkBlurred = false;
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
    _cancelScenes();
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
      if (primary?.tmdbId != movie.tmdbId) _clearScene();
      primary = movie;
      _failedPortraits.clear();
      if (supplement case final extra? when !_matchesPrimary(extra)) {
        supplement = null;
      }
      final markUrl = allowLogo ? _artworkUrl(movie.logo) : null;
      if (markUrl == null) {
        logo = null;
      } else if (refresh) {
        unawaited(_reloadLogo(_DetailLogo(markUrl, _tmdbScope), cancel));
      } else if (logo?.url != markUrl) {
        logo = _DetailLogo(markUrl, _tmdbScope);
      }
      if (allowBackdrop) {
        if (refresh) {
          _DetailBackdropPin.release();
        } else {
          final original = _artworkUrl(movie.backdrop);
          if (original != null && artworkUrl != original) {
            final cached = _cachedLandscapeArtwork(original, _tmdbScope);
            if (cached != null) {
              _artwork?.dispose();
              _artwork = cached;
              artworkUrl = original;
              artworkBlurred = false;
            }
          }
        }
        unawaited(_loadPrimaryArt(movie, cancel));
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

  void _cancelScenes() {
    for (final probe in _pendingScenes) {
      probe.cancel();
    }
    _pendingScenes.clear();
  }

  void _clearScene() {
    _artwork?.dispose();
    _artwork = null;
    artworkUrl = null;
    artworkBlurred = false;
  }

  Future<void> _loadPrimaryArt(TmdbMovie movie, CancelToken cancel) async {
    final original = _artworkUrl(movie.backdrop);
    final preview = _scenePreview(
      original,
      _artworkUrl(movie.backdropPreview),
      _tmdbScope,
    );
    final seen = <String>{
      if (original != null) _artworkIdentity(original),
      if (preview != null) _artworkIdentity(preview),
    };
    var sharp = false;
    Future<bool> show(String url, {bool blurred = false}) async {
      if (cancel.isCancelled) return false;
      if (artworkUrl == url) {
        if (artworkBlurred != blurred) {
          artworkBlurred = blurred;
          notifyListeners();
        }
        return true;
      }
      final probe = _DetailImageProbe(url, _tmdbScope);
      _pendingScenes.add(probe);
      final scene = await probe.frame;
      _pendingScenes.remove(probe);
      if (scene == null) return false;
      if (cancel.isCancelled || sharp) {
        scene.dispose();
        return false;
      }
      if (url == original) {
        // The preview may already have a frame queued on the microtask queue.
        sharp = true;
        _cancelScenes();
      }
      _artwork?.dispose();
      _artwork = scene;
      artworkUrl = url;
      artworkBlurred = blurred;
      notifyListeners();
      return true;
    }

    Future<bool>? pendingPreview;
    if (original != null) {
      if (original == artworkUrl) {
        if (artworkBlurred) {
          artworkBlurred = false;
          notifyListeners();
        }
        return;
      }
      final status = _artworkStatus(original, _tmdbScope);
      if (preview != null && (!status.tracked || status.pending)) {
        pendingPreview = show(preview, blurred: true);
      }
      if (await show(original) || cancel.isCancelled) return;
    }
    if (preview != null && await (pendingPreview ?? show(preview))) {
      if (!cancel.isCancelled && artworkUrl == preview && artworkBlurred) {
        artworkBlurred = false;
        notifyListeners();
      }
      return;
    }
    for (final raw in movie.backdropFallbacks) {
      if (cancel.isCancelled) return;
      final url = _artworkUrl(raw);
      if (url == null || !seen.add(_artworkIdentity(url))) continue;
      if (await show(url)) return;
    }
    if (!cancel.isCancelled && _artwork != null) {
      _clearScene();
      notifyListeners();
    }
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
    _cancelScenes();
    _clearScene();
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
