part of 'vod_detail_dialog.dart';

class _CinematicVodPage extends StatefulWidget {
  const _CinematicVodPage({
    super.key,
    required this.detail,
    this.posterImage,
    this.backdropImage,
    this.nativeDetail,
    this.sourceLabel,
    this.extraActions,
    required this.load,
    this.cachedMetadata,
    this.reload,
    this.loadSeason,
    this.loadSeries,
    this.episodeStill,
    this.cinematicPreferences,
    this.tmdbScope,
    required this.onPlay,
    required this.episodeHistory,
    required this.failedLines,
    this.loadDoubanMetadata,
    this.loadHotComments,
    this.loadMdblistRatings,
    this.onSearchRecommendation,
    this.onBrowseCatalog,
    this.current,
    this.lastWatched,
    this.history,
    this.onResumeHistory,
    this.favorite,
    this.crossSite,
    this.share,
    this.openConfig,
    this.error,
  });

  final VodDetail detail;
  final ImageProvider? posterImage, backdropImage;
  final VodNativeDetail? nativeDetail;
  bool get allowBackdrop => nativeDetail == null || backdropImage == null;
  final String? sourceLabel;
  final Widget? extraActions;
  final Future<TmdbMovie?> Function(CancelToken)? load;
  // A ready snapshot for this item; only explicit refresh bypasses it.
  final TmdbMovie? cachedMetadata;
  final Future<TmdbMovie?> Function(CancelToken)? reload;
  final DetailSeasonLoader? loadSeason;
  final DetailSeriesLoader? loadSeries;
  final ImageProvider Function(String)? episodeStill;
  final TmdbPreferences? cinematicPreferences;
  final TmdbRouteScope? tmdbScope;
  final Future<DoubanDetailMetadata?> Function(CancelToken)? loadDoubanMetadata;
  final Future<List<DoubanComment>> Function(CancelToken)? loadHotComments;
  final MdblistRatingsLoader? loadMdblistRatings;
  final PlayEpisodeCallback onPlay;
  final ValueChanged<String>? onSearchRecommendation;
  final VoidCallback? onBrowseCatalog;
  final CurrentEpisode? current;
  final HistoryRecord? lastWatched;
  final EpisodeSelection? history;
  final List<HistoryRecord> episodeHistory;
  final Set<String> failedLines;
  final ValueChanged<HistoryRecord>? onResumeHistory;
  final Widget? favorite, share;
  final _DetailSitesBuilder? crossSite;
  final VoidCallback? openConfig;
  final String? error;

  @override
  State<_CinematicVodPage> createState() => _CinematicVodPageState();
}

class _CinematicVodPageState extends State<_CinematicVodPage> {
  late _DetailEnrichment _metadata;
  late _DetailPlayback _playback;
  late int _source;
  bool _selectedLineByUser = false;
  ArtworkTitleBarSample? _titleBarSample;
  double? _titleBarScrollOffset = 0;
  late final _titleBarSampler = ArtworkTitleBarSampler((sample) {
    if (!mounted) return;
    _titleBarSample = sample;
    _updateTitleBar(_titleBarScrollOffset);
  });

  void _updateTitleBar(double? offset) {
    _titleBarScrollOffset = offset;
    if (offset == null) return;
    DetailArtworkPaletteChanged(
      null,
      regions: _titleBarSample?.scrolled(offset),
    ).dispatch(context);
  }

  int _siteCount = 0;

  VodItem get _item => widget.detail.item;
  List<PlayFrom> get _sources => widget.detail.sources;
  VodDetailViewState? get _viewState => widget.nativeDetail?.state;

  void _restoreSource() {
    final manual = _viewState?._selectedSource(_sources);
    _selectedLineByUser = manual != null;
    _source = manual ?? _playback.initialSource;
  }

  @override
  void initState() {
    super.initState();
    _playback = _DetailPlayback(widget);
    _restoreSource();
    _titleBarScrollOffset = _viewState?._scroll ?? 0;
    _startMetadata();
  }

  void _startMetadata() {
    _metadata = _DetailEnrichment(
      widget.loadDoubanMetadata,
      widget.tmdbScope,
      allowLogo: widget.nativeDetail == null,
      allowBackdrop: widget.allowBackdrop,
    );
    unawaited(
      _metadata.start(widget.load, cachedMetadata: widget.cachedMetadata),
    );
  }

  @override
  void didUpdateWidget(covariant _CinematicVodPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.crossSite == null) _siteCount = 0;
    if (oldWidget.cinematicPreferences != widget.cinematicPreferences ||
        oldWidget.tmdbScope != widget.tmdbScope ||
        oldWidget.allowBackdrop != widget.allowBackdrop ||
        (oldWidget.nativeDetail == null) != (widget.nativeDetail == null) ||
        (oldWidget.load == null) != (widget.load == null) ||
        (oldWidget.loadDoubanMetadata == null) !=
            (widget.loadDoubanMetadata == null)) {
      _metadata.dispose();
      _startMetadata();
    } else if (widget.cachedMetadata case final cached?
        when !identical(oldWidget.cachedMetadata, cached) &&
            !identical(_metadata.primary, cached)) {
      unawaited(_metadata.start(null, cachedMetadata: cached));
    }
    _playback = _DetailPlayback(widget);
    final previous = oldWidget.current;
    final current = widget.current;
    final sameEpisode = current == null
        ? previous == null
        : previous?.matches(
                sourceName: current.sourceName,
                index: current.index,
                episodeName: current.episodeName,
              ) ==
              true;
    if (!identical(oldWidget.detail.sources, _sources) || !sameEpisode) {
      _restoreSource();
    }
  }

  @override
  void dispose() {
    _titleBarSampler.dispose();
    _metadata.dispose();
    super.dispose();
  }

  void _play(int index, {int? sourceIndex, HistoryRecord? resume}) {
    final line = sourceIndex ?? _source;
    final source = _sources[line];
    final selection = EpisodeSelection(
      episode: source.episodes[index],
      sourceName: source.name,
      episodes: source.episodes,
      index: index,
      sources: _sources,
      sourceIndex: line,
      resumeRecord: resume,
    );
    _closeForPlayback();
    widget.onPlay(selection);
  }

  void _closeForPlayback() {
    _DetailLogo.retainForPlayback(_metadata.logo);
    final original = _artworkUrl(_metadata.primary?.backdrop);
    _DetailBackdropPin.retainForPlayback(
      original != null && _metadata.artworkUrl == original ? original : null,
      widget.tmdbScope,
      _metadata.artwork,
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Material(
          key: const ValueKey('cinematic-detail'),
          color: context.palette.bg,
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, size) {
                final glass = context.isGlass;
                final windowBack = DesktopWindowFrame.hasDetailBackButton(
                  context,
                );
                final gutter = glass
                    ? GlassTokens.gutter(size.maxWidth)
                    : size.maxWidth >= 960
                    ? AppSpacing.page
                    : size.maxWidth >= 640
                    ? AppSpacing.xxl
                    : AppSpacing.lg;
                final insets = EdgeInsets.symmetric(
                  horizontal: math.min(
                    windowBack ? gutter : math.max(gutter, 48.0),
                    size.maxWidth * .15,
                  ),
                );
                return ListenableBuilder(
                  listenable: _metadata,
                  builder: (context, _) {
                    final movie = _metadata.primary;
                    final native = widget.nativeDetail;
                    final cast = _castEntries(
                      native,
                      _firstText([_item.actor]),
                      _metadata.cast,
                    );
                    final suggestions =
                        movie?.recommendations ?? const <TmdbRecommendation>[];
                    return _DetailNavigation(
                      viewState: _viewState,
                      windowBack: windowBack,
                      onArtworkOffset: _updateTitleBar,
                      insets: insets,
                      siteCount: _siteCount,
                      hero: _hero(movie, size.biggest, insets),
                      sections: {
                        _DetailSection.episodes: _DetailEpisodes(
                          playback: _playback,
                          source: _source,
                          movie: movie,
                          poster: (
                            title: _item.name,
                            provider: native == null
                                ? null
                                : widget.posterImage ?? widget.backdropImage,
                            urls: _episodePosterUrls(
                              movie,
                              _metadata.artworkUrl,
                              [_item.pic, widget.detail.siteCardPic],
                            ),
                          ),
                          loadSeries: widget.loadSeries,
                          onSeriesMovie: _metadata.episodeMatchReceiver,
                          stillImage: widget.episodeStill,
                          loadSeason: widget.loadSeason,
                          cinematicPreferences: widget.cinematicPreferences,
                          onSource: (source) {
                            if (_source == source) return;
                            setState(() {
                              _selectedLineByUser = true;
                              _viewState?._select(_sources[source].name);
                              _source = source;
                            });
                          },
                          onPlay: _play,
                        ),
                        if (widget.crossSite case final crossSite?)
                          _DetailSection.sites: crossSite((count) {
                            if (mounted && count != _siteCount) {
                              setState(() => _siteCount = count);
                            }
                          }),
                        if (widget.sourceLabel == null ||
                            cast.isNotEmpty ||
                            _firstText([_item.director, _item.actor]) != null)
                          _DetailSection.cast: _cast(cast),
                        if (widget.loadHotComments case final load?)
                          _DetailSection.comments: _DetailComments(load: load),
                        if (native != null && native.similar.isNotEmpty)
                          _DetailSection.recommendations: _similarRail(native)
                        else if (suggestions.isNotEmpty)
                          _DetailSection.recommendations: _DetailRail(
                            heading: '相似推荐',
                            pictureSize: const Size(156, 234),
                            tmdbScope: widget.tmdbScope,
                            placeholder: Icons.movie_outlined,
                            onBrowse: widget.onBrowseCatalog == null
                                ? null
                                : () {
                                    Navigator.of(context).pop();
                                    widget.onBrowseCatalog!();
                                  },
                            entries: [
                              for (final r in suggestions)
                                (
                                  title: r.title,
                                  subtitle: r.year,
                                  image: r.poster,
                                  provider: null,
                                ),
                            ],
                            onPick: widget.onSearchRecommendation == null
                                ? null
                                : (title) {
                                    Navigator.of(context).pop();
                                    widget.onSearchRecommendation!(title);
                                  },
                          ),
                      },
                    );
                  },
                );
              },
            ),
          ),
        );

  static const _heroTextShadows = [
    Shadow(color: Color(0xFF0B0C0F), blurRadius: 4, offset: Offset(0, 1)),
    Shadow(color: Color(0xE60B0C0F), blurRadius: 12, offset: Offset(0, 2)),
  ];

  Widget _filmTitle(_DetailLogo? logo, {required bool compact}) {
    final glass = context.isGlass;
    final width = MediaQuery.sizeOf(context).width;
    final long = _item.name.characters.length > 6;
    final fontSize = glass
        ? width <= 979
              ? (long ? 28.0 : 36.0)
              : width <= 1180
              ? (long ? 32.0 : 44.0)
              : width < 1600
              ? (long ? 42.0 : 64.0)
              : (long ? 56.0 : 82.0)
        : compact
        ? AppType.h1
        : AppType.display;
    final logoHeight = compact ? 82.0 : 124.0;
    final textHeight = MediaQuery.textScalerOf(context).scale(fontSize) * 2.3;
    final title = Text(
      _item.name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: AppOverlay.foreground,
        fontSize: fontSize,
        height: 1.15,
        fontWeight: FontWeight.w700,
        shadows: _heroTextShadows,
      ),
    );
    return Semantics(
      container: true,
      header: true,
      label: _item.name,
      excludeSemantics: true,
      child: SizedBox(
        height: glass && logo == null ? null : math.max(logoHeight, textHeight),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: logo == null
              ? title
              : Image(
                  key: ObjectKey(logo),
                  image: logo.provider,
                  width: glass
                      ? width <= 575
                            ? 230
                            : width <= 1180
                            ? 360
                            : width < 1600
                            ? 440
                            : 520
                      : compact
                      ? 340
                      : 540,
                  height: logoHeight,
                  fit: BoxFit.contain,
                  alignment: Alignment.bottomLeft,
                  frameBuilder: (_, child, frame, _) {
                    if (frame == null) return title;
                    logo.releaseAfterReattach();
                    return KeyedSubtree(
                      key: const ValueKey('detail-tmdb-logo'),
                      child: child,
                    );
                  },
                  errorBuilder: (_, _, _) => title,
                ),
        ),
      ),
    );
  }

  Widget _facts(TmdbMovie? movie) {
    final db = _metadata.supplement;
    final native = widget.nativeDetail;
    final year = _firstText([
      if (native != null) _item.year,
      movie?.year,
      db?.year,
      _item.year,
    ]);
    final type = _firstText([
      if (native != null) _item.typeName,
      movie?.kind,
      if (db != null) db.kind == 'tv' ? '剧集' : '电影',
      _item.typeName,
    ]);
    final genres =
        native != null && native.genres.any((g) => g.trim().isNotEmpty)
        ? native.genres.map((g) => g.trim()).where((g) => g.isNotEmpty)
        : movie?.genres.isNotEmpty == true
        ? movie!.genres
        : db?.genres ?? const <String>[];
    final genre = genres.where((g) => g != type).join(' · ');
    final countries = movie?.countries.isNotEmpty == true
        ? movie!.countries
        : db?.countries ?? const <String>[];
    final country = _firstText([
      if (native != null) _item.area,
      countries.join(' / '),
      _item.area,
    ]);
    final score =
        (native == null ? null : _firstText([_item.score])) ??
        movie?.rating?.toStringAsFixed(1) ??
        (db?.rating == null
            ? _item.score?.trim()
            : '豆瓣 ${db!.rating!.toStringAsFixed(1)}');
    final remarks = _firstText([_item.remarks]);
    final facts = {
      if (year != null) year,
      if (country != null && country.isNotEmpty) country,
      if (genre.isNotEmpty) genre,
      if (type != null) type,
    };
    const p = AppPalette.dark;
    return DefaultTextStyle.merge(
      style: TextStyle(
        color: p.t1,
        fontSize: AppType.label,
        height: 1.4,
        fontWeight: FontWeight.w500,
        fontFeatures: AppType.numbers,
        shadows: _heroTextShadows,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            key: const ValueKey('detail-meta'),
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.sourceLabel case final label?
                  when _item.sourceType != VodSourceType.emby)
                _sourceBadge(label, p),
              for (final (index, value) in facts.indexed)
                _fact(value, dot: index > 0),
              if (remarks != null)
                DecoratedBox(
                  decoration: const ShapeDecoration(
                    color: AppOverlay.chip,
                    shape: StadiumBorder(),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: 2,
                    ),
                    child: Text(
                      remarks,
                      key: const ValueKey('detail-remarks'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
            ],
          ),
          if (widget.loadMdblistRatings case final load?)
            if (movie?.tmdbId case final id?)
              MdblistRatingLine(
                key: ValueKey((id, movie!.kind)),
                tmdbId: id,
                mediaType: movie.kind == '剧集' ? 'show' : 'movie',
                load: load,
                primaryScore: score,
              )
            else
              DetailRatingStrip(primaryScore: score)
          else
            DetailRatingStrip(primaryScore: score),
        ],
      ),
    );
  }

  Widget _fact(String label, {required bool dot}) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      if (dot)
        SizedBox.square(
          dimension: 3,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppPalette.dark.t3,
            ),
          ),
        ),
      Flexible(
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ],
  );

  void _requestTitleBarArtworkSample(
    ui.Image? image,
    Size viewport, {
    bool fallback = false,
    double? blurSigma,
  }) {
    _titleBarSampler.update(
      image,
      viewport: viewport,
      alignment: const Alignment(0, -.4),
      blurSigma: blurSigma ?? (fallback && widget.backdropImage == null ? 22 : 0),
      masks: const [],
    );
  }

  Widget _hero(TmdbMovie? movie, Size viewport, EdgeInsets insets) {
    final width = viewport.width;
    final wide = width >= 960;
    final compact = width < 640;
    final theme = Theme.of(context);
    final scene = _metadata.artwork;
    final showPoster =
        (widget.nativeDetail != null && widget.posterImage != null) ||
        (scene == null &&
            (widget.posterImage != null || widget.backdropImage == null));
    final posters = showPoster
        ? [
            ?widget.posterImage,
            for (final pic in {
              _item.pic.trim(),
              ?widget.detail.siteCardPic?.trim(),
            })
              ?_sitePosterProvider(pic),
          ]
        : const <ImageProvider>[];
    final posterWidth = math.min(
      wide ? 168.0 : (compact ? 88.0 : 136.0),
      (width - insets.horizontal) * (compact ? .24 : .3),
    );
    final textScale =
        MediaQuery.textScalerOf(context).scale(AppType.body) / AppType.body;
    // The stage and right slot depend on the viewport, never on decoded art.
    final glass = context.isGlass;
    final stageHeight = glass
        ? switch (width) {
            <= 575 => 490.0,
            <= 720 => 475.0,
            <= 979 => 465.0,
            _ => (viewport.height * .63).clamp(450.0, 790.0),
          }
        : math.max(
            wide ? 374.0 : (compact ? 350.0 : 360.0),
            math.min(width * .53, math.min(viewport.height * .72, 680.0)),
          );
    final height = stageHeight + math.max(0.0, textScale - 1) * 180;
    if (scene != null || (widget.backdropImage == null && posters.isEmpty)) {
      _requestTitleBarArtworkSample(
        scene?.image,
        Size(width, height),
        blurSigma: _metadata.artworkBlurred ? 16 : 0,
      );
    }
    const p = AppPalette.dark;
    return SizedBox(
      key: const ValueKey('curtain-detail-hero'),
      width: double.infinity,
      height: height,
      child: ColoredBox(
        color: p.s2,
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(child: _backdrop(scene, posters, Size(width, height))),
            Padding(
              padding: insets.copyWith(
                top: _detailChromeHeight(context) + AppSpacing.md,
                bottom: glass
                    ? (theme.brightness == Brightness.light ? 44 : 26)
                    : AppSpacing.xl,
              ),
              child: _DetailContent(
                child: Theme(
                  data: theme.copyWith(
                    extensions: [
                      ...theme.extensions.values.where(
                        (value) => value is! AppPalette,
                      ),
                      p,
                    ],
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: _heroDetails(
                      movie,
                      posters,
                      showPoster: showPoster,
                      posterWidth: posterWidth,
                      wide: wide,
                      compact: compact,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _backdrop(
    ImageInfo? scene,
    List<ImageProvider> posters,
    Size viewport,
  ) {
    if (widget.backdropImage case final image? when scene == null) {
      return _TitleBarBackdropFrame(
        key: const ValueKey('detail-source-backdrop'),
        providers: [image, ...posters],
        previewProviders: posters,
        animate: !MediaQuery.disableAnimationsOf(context),
        onFrame: (frame, blurred) => _requestTitleBarArtworkSample(
          frame,
          viewport,
          fallback: true,
          blurSigma: blurred ? 16 : 0,
        ),
      );
    }
    if (scene != null) {
      return _DetailScene(
        key: ValueKey((_metadata, _metadata.primary?.tmdbId)),
        frame: scene,
        blurred: _metadata.artworkBlurred,
        animate: !MediaQuery.disableAnimationsOf(context),
      );
    }
    if (posters.isEmpty) return const SizedBox.shrink();
    return ClipRect(
      child: ImageFiltered(
        key: const ValueKey('detail-blurred-backdrop'),
        imageFilter: ui.ImageFilter.blur(
          sigmaX: 22,
          sigmaY: 22,
          tileMode: TileMode.clamp,
        ),
        child: _TitleBarBackdropFrame(
          providers: posters,
          onFrame: (image, _) =>
              _requestTitleBarArtworkSample(image, viewport, fallback: true),
        ),
      ),
    );
  }

  Widget _heroDetails(
    TmdbMovie? movie,
    List<ImageProvider> posters, {
    required bool showPoster,
    required double posterWidth,
    required bool wide,
    required bool compact,
  }) {
    final siteContent = _item.content;
    final synopsis = _firstText([
      if (widget.nativeDetail != null) siteContent,
      // A source-specific configuration page must keep its instructions intact.
      if (widget.sourceLabel == null &&
          localConfigCenterUrlOf(siteContent) != null)
        siteContent,
      movie?.overview,
      _metadata.supplement?.overview,
      siteContent,
    ]);
    final width = MediaQuery.sizeOf(context).width;
    final introWidth = context.isGlass && width > 575
        ? math.min(
            580.0,
            width *
                switch (width) {
                  <= 720 => .71,
                  <= 979 => .58,
                  <= 1180 => .49,
                  _ => .44,
                },
          )
        : double.infinity;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: wide ? AppSpacing.xxl : AppSpacing.md,
      children: [
        Flexible(
          fit: context.isGlass ? FlexFit.loose : FlexFit.tight,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: introWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: context.isGlass ? 14 : AppSpacing.sm,
              children: [
                Flexible(
                  // Keep the controls available if scaling or narrow widths
                  // require the heading and facts to scroll within their space.
                  child: SingleChildScrollView(
                    key: _viewState == null
                        ? null
                        : const PageStorageKey('hero'),
                    primary: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: AppSpacing.xs,
                      children: [
                        _filmTitle(_metadata.logo, compact: compact),
                        _facts(movie),
                        if (_playback.lastWatched case final last?)
                          Row(
                            spacing: 6,
                            children: [
                              Icon(
                                Icons.history_rounded,
                                size: 12,
                                color: AppPalette.dark.ink,
                                shadows: _heroTextShadows,
                              ),
                              Flexible(
                                child: Text(
                                  lastWatchedLabel(last),
                                  key: const ValueKey('detail-last-watched'),
                                  style: TextStyle(
                                    color: AppPalette.dark.t1,
                                    fontSize: AppType.caption,
                                    height: 1.5,
                                    fontFeatures: AppType.numbers,
                                    shadows: _heroTextShadows,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        if (widget.error case final error?)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              error,
                              key: const ValueKey('detail-favorite-error'),
                              style: TextStyle(
                                color: AppPalette.dark.danger,
                                shadows: _heroTextShadows,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (widget.sourceLabel == null || synopsis != null)
                  _DetailOverview(synopsis ?? '暂无详细简介。'),
                IconTheme.merge(
                  data: const IconThemeData(shadows: _heroTextShadows),
                  child: _actions(),
                ),
              ],
            ),
          ),
        ),
        if (!context.isGlass || (showPoster && width > 575))
          SizedBox(
            width: posterWidth,
            height: posterWidth * 1.5,
            child: showPoster ? _poster(posters) : null,
          ),
      ],
    );
  }

  Widget _poster(List<ImageProvider> providers) {
    final radius = BorderRadius.circular(
      context.isGlass
          ? GlassTokens.coverRadius(MediaQuery.sizeOf(context).width)
          : AppRadii.sm,
    );
    final fallback = ColoredBox(
      color: AppPalette.dark.s2,
      child: Center(
        child: Icon(Icons.image_outlined, size: 36, color: AppPalette.dark.t3),
      ),
    );
    return ExcludeSemantics(
      // The adjacent heading already reads the title.
      child: Container(
        key: const ValueKey('curtain-detail-poster'),
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: AppShadows.level3(Brightness.dark),
        ),
        clipBehavior: Clip.antiAlias,
        foregroundDecoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(
            color: AppOverlay.foreground.withValues(alpha: .70),
            width: 2,
          ),
        ),
        child: posterWithTags(
          _sitePosterImage(providers, fallback: fallback),
          _detailPosterTag(_item, widget.nativeDetail),
        ),
      ),
    );
  }

  Widget _actions() {
    final action = _playback.mainAction(
      _source,
      followSelectedSource: _selectedLineByUser,
    );
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (action != null || widget.openConfig == null)
          _DetailMainButton(
            key: const ValueKey('cinematic-resume'),
            label: action == null
                ? '暂无选集'
                : action.record == null
                ? '播放'
                : '继续播放 ${action.episodeName}',
            icon: Icons.play_arrow_rounded,
            onPressed: action == null
                ? null
                : () {
                    if (action.index case final index?) {
                      _play(
                        index,
                        sourceIndex: action.source,
                        resume: action.record,
                      );
                    } else if (action.record case final record?) {
                      _closeForPlayback();
                      widget.onResumeHistory?.call(record);
                    }
                  },
          ),
        if (widget.favorite case final favorite?) favorite,
        ?widget.extraActions,
        if (widget.share case final share?) share,
        if (widget.reload case final reload?)
          FocusOutline(
            radius: AppRadii.pill,
            child: IconButton(
              key: const ValueKey('detail-refresh-tmdb'),
              tooltip: '刷新 TMDB 资料',
              icon: const Icon(Icons.refresh_rounded),
              style: _detailOverlayButtonStyle(context),
              onPressed: _metadata.waitingForPrimary
                  ? null
                  : () => unawaited(_metadata.start(reload, refresh: true)),
            ),
          ),
        if (widget.openConfig case final open?)
          CurtainButton(
            key: const ValueKey('vod-open-config-center'),
            label: '在本机打开配置页',
            icon: Icons.open_in_browser_rounded,
            onPressed: open,
            size: CurtainButtonSize.large,
            variant: action == null
                ? CurtainButtonVariant.primary
                : CurtainButtonVariant.secondary,
          ),
      ],
    );
  }

  Widget _cast(List<_DetailRailEntry> cast) {
    final directors = _firstText([_item.director]);
    final actors = widget.nativeDetail == null && _metadata.cast.isNotEmpty
        ? _firstText([_item.actor])
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _DetailSectionHeading(title: _DetailSection.cast.label),
        if (directors != null || (actors != null && cast.isNotEmpty))
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DefaultTextStyle.merge(
              style: TextStyle(
                color: context.palette.t2,
                fontSize: AppType.label,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  if (directors != null) Text('导演：$directors'),
                  if (actors != null && cast.isNotEmpty) Text('主演：$actors'),
                ],
              ),
            ),
          ),
        if (widget.sourceLabel == null || cast.isNotEmpty || actors != null)
          _DetailRail(
            heading: _DetailSection.cast.label,
            showHeading: false,
            circularPictures: true,
            pictureSize: const Size(64, 64),
            placeholder: Icons.person_outline_rounded,
            tmdbScope: widget.tmdbScope,
            emptyText: '暂无演员资料',
            onImageUnavailable: (entry) =>
                _metadata.actorPortraitUnavailable(entry.title, entry.image!),
            entries: cast,
          ),
      ],
    );
  }
}

class _DetailOverview extends StatefulWidget {
  const _DetailOverview(this.text);

  final String text;

  @override
  State<_DetailOverview> createState() => _DetailOverviewState();
}

class _DetailOverviewState extends State<_DetailOverview> {
  final _portal = OverlayPortalController();
  final _tapGroup = Object();
  final _triggerFocus = FocusNode();
  final _panelFocus = FocusNode();
  Timer? _pointerExit;
  bool _overAnchor = false;
  bool _overPanel = false;

  @override
  void dispose() {
    _pointerExit?.cancel();
    _triggerFocus.dispose();
    _panelFocus.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_portal.isShowing) {
      _dismiss();
      return;
    }
    setState(_portal.show);
    _triggerFocus.requestFocus();
    _panelFocus.requestFocus();
  }

  void _dismiss({bool restoreFocus = true}) {
    _pointerExit?.cancel();
    if (!_portal.isShowing) return;
    if (restoreFocus && _panelFocus.hasFocus) _triggerFocus.requestFocus();
    _overPanel = false;
    setState(_portal.hide);
  }

  void _onPointerRegion(bool inside, {required bool panel}) {
    if (panel) {
      _overPanel = inside;
    } else {
      _overAnchor = inside;
    }
    _pointerExit?.cancel();
    // Exit can arrive before enter when the pointer crosses into the panel.
    if (_portal.isShowing && !_overAnchor && !_overPanel) {
      _pointerExit = Timer(const Duration(milliseconds: 140), _dismiss);
    }
  }

  void _onFocusChange(bool focused) {
    if (focused || !_portal.isShowing) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_triggerFocus.hasFocus && !_panelFocus.hasFocus) {
        _dismiss(restoreFocus: false);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final style = DefaultTextStyle.of(context).style.copyWith(
        color: AppOverlay.foreground,
        fontSize: context.isGlass ? 15 : AppType.body,
        fontWeight: FontWeight.w400,
        height: context.isGlass ? 1.83 : 1.55,
        shadows: _CinematicVodPageState._heroTextShadows,
      );
      final width = math.min(
        context.isGlass ? 580.0 : 480.0,
        constraints.maxWidth,
      );
      final measure = TextPainter(
        text: TextSpan(text: widget.text, style: style),
        maxLines: 2,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
      )..layout(maxWidth: width);
      final more = measure.didExceedMaxLines;
      final height = math.max(
        28.0,
        (2 * measure.preferredLineHeight).ceilToDouble(),
      );
      measure.dispose();
      return Focus(
        canRequestFocus: false,
        onFocusChange: _onFocusChange,
        child: CallbackShortcuts(
          bindings: {
            if (_portal.isShowing)
              const SingleActivator(LogicalKeyboardKey.escape): _dismiss,
          },
          child: OverlayPortal.overlayChildLayoutBuilder(
            controller: _portal,
            overlayChildBuilder: (context, info) =>
                _panel(context, info, canExpand: more),
            child: TapRegion(
              groupId: _tapGroup,
              onTapOutside: _portal.isShowing
                  ? (_) => _dismiss(restoreFocus: false)
                  : null,
              child: MouseRegion(
                onEnter: (_) => _onPointerRegion(true, panel: false),
                onExit: (_) => _onPointerRegion(false, panel: false),
                child: SizedBox(
                  width: width,
                  height: height,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: AppSpacing.sm,
                    children: [
                      Expanded(
                        child: Text(
                          widget.text,
                          key: const ValueKey('curtain-detail-synopsis'),
                          style: style,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (more)
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: width / 2),
                          child: _toggleButton(),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _toggleButton() => Semantics(
    expanded: _portal.isShowing,
    child: FocusOutline(
      radius: AppRadii.xs,
      color: AppPalette.dark.focus,
      child: TextButton(
        key: const ValueKey('curtain-detail-expand'),
        focusNode: _triggerFocus,
        onPressed: _toggle,
        style: TextButton.styleFrom(
          animationDuration: Duration.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(
              context.isGlass ? AppRadii.pill : AppRadii.xs,
            ),
          ),
          backgroundColor: AppOverlay.chip,
          foregroundColor: AppOverlay.foreground,
          overlayColor: AppOverlay.fillHover,
          minimumSize: const Size(32, 32),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
          textStyle: context.isGlass
              ? Theme.of(context).textTheme.labelMedium
              : const TextStyle(
                  fontSize: AppType.label,
                  fontWeight: FontWeight.w500,
                ),
        ),
        child: Text(
          _portal.isShowing ? '收起' : '展开',
          semanticsLabel: _portal.isShowing ? '收起简介' : '展开简介',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ),
  );

  Widget _panel(
    BuildContext context,
    OverlayChildLayoutInfo info, {
    required bool canExpand,
  }) {
    const margin = AppSpacing.sm;
    const gap = AppSpacing.xs;
    final anchor = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final width = math.min(528.0, info.overlaySize.width - 2 * margin);
    final height = math.min(
      340.0,
      info.overlaySize.height - anchor.bottom - gap - margin,
    );
    // Keep the panel below the synopsis, including when scrolling/resizing.
    if (!canExpand ||
        !anchor.isFinite ||
        anchor.top < _detailChromeHeight(context) ||
        anchor.right <= 0 ||
        anchor.left >= info.overlaySize.width ||
        width < 96 ||
        height < 40) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _dismiss(restoreFocus: false);
      });
      return const SizedBox.shrink();
    }
    final left = anchor.left.clamp(
      margin,
      info.overlaySize.width - width - margin,
    );
    final palette = context.palette;
    return Stack(
      children: [
        Positioned(
          left: left,
          top: anchor.bottom,
          width: width,
          child: TapRegion(
            groupId: _tapGroup,
            child: MouseRegion(
              onEnter: (_) => _onPointerRegion(true, panel: true),
              onExit: (_) => _onPointerRegion(false, panel: true),
              child: Padding(
                // The small visual gap belongs to the panel's hover region.
                padding: const EdgeInsets.only(top: gap),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: height),
                  child: Material(
                    key: const ValueKey('curtain-detail-synopsis-popover'),
                    color: palette.pop,
                    elevation: 6,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      side: BorderSide(color: palette.lineStrong),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: SingleChildScrollView(
                      primary: false,
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Focus(
                        focusNode: _panelFocus,
                        skipTraversal: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: AppSpacing.sm,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                '影片简介',
                                style: TextStyle(
                                  color: palette.t1,
                                  fontWeight: FontWeight.w600,
                                  fontSize: AppType.title,
                                ),
                              ),
                            ),
                            SelectionArea(
                              child: Text(
                                widget.text,
                                style: TextStyle(
                                  color: palette.t1,
                                  fontSize: AppType.body,
                                  height: 1.65,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DetailMainButton extends StatelessWidget {
  const _DetailMainButton({
    super.key,
    required this.label,
    required this.onPressed,
    required this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    const p = AppPalette.dark;
    final glass = context.isGlass;
    final width = MediaQuery.sizeOf(context).width;
    final button = FocusOutline(
      radius: AppRadii.pill,
      color: p.focus,
      child: TextButton(
        onPressed: onPressed,
        style:
            TextButton.styleFrom(
              animationDuration: Duration.zero,
              visualDensity: VisualDensity.standard,
              minimumSize: Size(44, _detailActionHeight(context)),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: EdgeInsets.symmetric(
                horizontal: glass && width <= 850 ? 16 : 24,
                vertical: 6,
              ),
              shape: const StadiumBorder(),
              textStyle: TextStyle(
                fontFamily: glass ? AppType.family : null,
                fontFamilyFallback: glass ? AppType.fallback : null,
                fontSize: glass
                    ? width <= 850
                          ? 15
                          : width <= 1180
                          ? 16
                          : width < 1600
                          ? 18
                          : 21
                    : AppType.title,
                fontWeight: FontWeight.w600,
              ),
              foregroundColor: glass ? GlassTokens.leadInk : p.onAccent,
              disabledForegroundColor: p.t3,
            ).copyWith(
              backgroundColor: glass && onPressed != null
                  ? const WidgetStatePropertyAll(Colors.transparent)
                  : WidgetStateProperty.fromMap({
                      WidgetState.disabled: p.s3,
                      WidgetState.hovered: p.accentHover,
                      WidgetState.any: p.accent,
                    }),
            ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Icon(icon, size: 20),
            Flexible(
              child: glass
                  ? Tooltip(
                      message: label,
                      excludeFromSemantics: true,
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    )
                  : Text(label, textAlign: TextAlign.center),
            ),
          ],
        ),
      ),
    );
    return glass && onPressed != null
        ? LiquidGlass(primary: true, interactive: true, child: button)
        : button;
  }
}

String? _firstText(List<String?> candidates) => candidates
    .whereType<String>()
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .firstOrNull;

/// Paints and reports the same successfully decoded fallback frame.
class _TitleBarBackdropFrame extends StatefulWidget {
  const _TitleBarBackdropFrame({
    super.key,
    required this.providers,
    this.previewProviders = const [],
    this.animate = true,
    required this.onFrame,
  });
  final List<ImageProvider> providers;
  final List<ImageProvider> previewProviders;
  final bool animate;
  final void Function(ui.Image? image, bool blurred) onFrame;
  @override
  State<_TitleBarBackdropFrame> createState() => _TitleBarBackdropFrameState();
}

class _TitleBarBackdropFrameState extends State<_TitleBarBackdropFrame>
    with SingleTickerProviderStateMixin {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageStream? _previewStream;
  ImageStreamListener? _previewListener;
  ImageInfo? _frame;
  ImageInfo? _outgoingBlur;
  bool _blurred = false;
  bool _settled = false;
  bool _resolving = false;
  int _epoch = 0;
  late final _reveal = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 220),
  )..addStatusListener((status) {
    if (status == AnimationStatus.completed && _outgoingBlur != null) {
      setState(_releaseOutgoingBlur);
    }
  });

  void _detach() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _listener = null;
    _stream = null;
  }

  void _detachPreview() {
    final listener = _previewListener;
    if (listener != null) _previewStream?.removeListener(listener);
    _previewListener = null;
    _previewStream = null;
  }

  void _releaseOutgoingBlur() {
    _outgoingBlur?.dispose();
    _outgoingBlur = null;
  }

  void _replace(ImageInfo? frame, {required bool blurred}) {
    final previous = _frame;
    final wasBlurred = _blurred;
    _frame = frame;
    _blurred = blurred;
    if (wasBlurred &&
        !blurred &&
        previous != null &&
        frame != null &&
        widget.animate) {
      final outgoing = _tryCloneImageInfo(previous);
      if (outgoing != null) {
        _releaseOutgoingBlur();
        _outgoingBlur = outgoing;
        _reveal.forward(from: 0);
      } else {
        _releaseOutgoingBlur();
        _reveal.value = 1;
      }
    } else if (blurred || frame == null || !widget.animate) {
      _releaseOutgoingBlur();
      _reveal.value = 1;
    }
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  void _applyFrame(ImageInfo? frame, {required bool blurred}) {
    if (_resolving || !mounted) {
      _replace(frame, blurred: blurred);
    } else {
      setState(() => _replace(frame, blurred: blurred));
    }
  }

  void _resolvePreview(int index, int epoch) {
    _detachPreview();
    if (_settled || index >= widget.previewProviders.length) return;
    final stream = widget.previewProviders[index].resolve(
      createLocalImageConfiguration(context),
    );
    _previewStream = stream;
    _previewListener = ImageStreamListener(
      (frame, _) {
        if (!mounted || epoch != _epoch || _settled) {
          frame.dispose();
          return;
        }
        _detachPreview();
        _applyFrame(frame, blurred: true);
      },
      onError: (_, _) {
        if (mounted && epoch == _epoch && !_settled) {
          _resolvePreview(index + 1, epoch);
        }
      },
    );
    stream.addListener(_previewListener!);
  }

  void _resolve(int index) {
    _detach();
    if (index == 0) _detachPreview();
    final epoch = ++_epoch;
    _settled = false;
    if (index >= widget.providers.length) {
      _settled = true;
      _detachPreview();
      _applyFrame(null, blurred: false);
      return;
    }
    final stream = widget.providers[index].resolve(
      createLocalImageConfiguration(context),
    );
    _stream = stream;
    _listener = ImageStreamListener(
      (frame, _) {
        if (!mounted || epoch != _epoch) {
          frame.dispose();
          return;
        }
        _settled = true;
        _detachPreview();
        _applyFrame(frame, blurred: false);
      },
      onError: (_, _) {
        if (mounted && epoch == _epoch) _resolve(index + 1);
      },
    );
    _resolving = true;
    try {
      stream.addListener(_listener!);
      if (index == 0 && !_settled && widget.previewProviders.isNotEmpty) {
        _resolvePreview(0, epoch);
      }
    } finally {
      _resolving = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve(0);
  }

  @override
  void didUpdateWidget(_TitleBarBackdropFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    final providersChanged =
        oldWidget.providers.length != widget.providers.length ||
        widget.providers.asMap().entries.any(
          (entry) => oldWidget.providers[entry.key] != entry.value,
        );
    final previewChanged =
        oldWidget.previewProviders.length != widget.previewProviders.length ||
        widget.previewProviders.asMap().entries.any(
          (entry) => oldWidget.previewProviders[entry.key] != entry.value,
        );
    if (providersChanged || previewChanged) {
      _replace(null, blurred: false);
      _resolve(0);
    }
  }

  @override
  void dispose() {
    _epoch++;
    _detach();
    _detachPreview();
    _reveal.dispose();
    _releaseOutgoingBlur();
    _frame?.dispose();
    super.dispose();
  }

  Widget _buildFrame(
    BuildContext context,
    ui.Image? image, {
    required bool blurred,
    bool wrapGlass = true,
  }) {
    const alignment = Alignment(0, -.4);
    Widget child = RawImage(
      image: image,
      fit: BoxFit.cover,
      alignment: alignment,
      filterQuality: blurred ? FilterQuality.low : FilterQuality.medium,
    );
    if (blurred && image != null) {
      child = ClipRect(
        child: ImageFiltered(
          key: wrapGlass ? const ValueKey('detail-blurred-preview') : null,
          imageFilter: ui.ImageFilter.blur(
            sigmaX: 16,
            sigmaY: 16,
            tileMode: TileMode.clamp,
          ),
          child: child,
        ),
      );
    }
    return wrapGlass && context.isGlass && image != null
        ? GlassArtwork(image: image, alignment: alignment, child: child)
        : child;
  }

  @override
  Widget build(BuildContext context) {
    final frame = _frame;
    widget.onFrame(frame?.image, _blurred);
    final current = _buildFrame(context, frame?.image, blurred: _blurred);
    final outgoing = _outgoingBlur;
    if (outgoing == null) return current;
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildFrame(context, outgoing.image, blurred: true, wrapGlass: false),
        FadeTransition(opacity: _reveal, child: current),
      ],
    );
  }
}
