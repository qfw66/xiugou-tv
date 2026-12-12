part of 'vod_detail_dialog.dart';

class _CinematicVodPage extends StatefulWidget {
  const _CinematicVodPage({
    super.key,
    required this.detail,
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
  double _titleBarScrollOffset = 0;
  late final _titleBarSampler = ArtworkTitleBarSampler((sample) {
    if (!mounted) return;
    _titleBarSample = sample;
    DetailArtworkPaletteChanged(
      null,
      regions: sample?.scrolled(_titleBarScrollOffset),
    ).dispatch(context);
  });
  int _siteCount = 0;

  VodItem get _item => widget.detail.item;
  List<PlayFrom> get _sources => widget.detail.sources;

  @override
  void initState() {
    super.initState();
    _playback = _DetailPlayback(widget);
    _source = _playback.initialSource;
    _startMetadata();
  }

  void _startMetadata() {
    _metadata = _DetailEnrichment(widget.loadDoubanMetadata, widget.tmdbScope);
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
      _selectedLineByUser = false;
      _source = _playback.initialSource;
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
    Navigator.of(context).pop();
  }

  @override
  Widget build(
    BuildContext context,
  ) => NotificationListener<ScrollNotification>(
    onNotification: (event) {
      if (event.depth == 0 && event.metrics.axis == Axis.vertical) {
        final offset = event.metrics.pixels;
        if ((offset - _titleBarScrollOffset).abs() >= 4) {
          _titleBarScrollOffset = offset;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              DetailArtworkPaletteChanged(
                null,
                regions: _titleBarSample?.scrolled(_titleBarScrollOffset),
              ).dispatch(context);
            }
          });
        }
      }
      return false;
    },
    child: Material(
      key: const ValueKey('cinematic-detail'),
      color: context.palette.bg,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, size) {
            final windowBack = DesktopWindowFrame.hasDetailBackButton(context);
            final gutter = size.maxWidth >= 960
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
                final suggestions =
                    movie?.recommendations ?? const <TmdbRecommendation>[];
                return _DetailNavigation(
                  windowBack: windowBack,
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
                        urls: _episodePosterUrls(movie, _metadata.artworkUrl, [
                          _item.pic,
                          widget.detail.siteCardPic,
                        ]),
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
                    _DetailSection.cast: _cast(_metadata.cast),
                    if (widget.loadHotComments case final load?)
                      _DetailSection.comments: _DetailComments(load: load),
                    if (suggestions.isNotEmpty)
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
                            (title: r.title, subtitle: r.year, image: r.poster),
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
    ),
  );

  static const _heroTextShadows = [
    Shadow(color: Color(0xFF0B0C0F), blurRadius: 4, offset: Offset(0, 1)),
    Shadow(color: Color(0xE60B0C0F), blurRadius: 12, offset: Offset(0, 2)),
  ];

  Widget _filmTitle(_DetailLogo? logo, {required bool compact}) {
    final fontSize = compact ? AppType.h1 : AppType.display;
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
        height: math.max(logoHeight, textHeight),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: logo == null
              ? title
              : Image(
                  key: ObjectKey(logo),
                  image: logo.provider,
                  width: compact ? 340 : 540,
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
    final year = _firstText([movie?.year, db?.year, _item.year]);
    final type = _firstText([
      movie?.kind,
      if (db != null) db.kind == 'tv' ? '剧集' : '电影',
      _item.typeName,
    ]);
    final genres = movie?.genres.isNotEmpty == true
        ? movie!.genres
        : db?.genres ?? const <String>[];
    final genre = genres.where((g) => g != type).join(' · ');
    final countries = movie?.countries.isNotEmpty == true
        ? movie!.countries
        : db?.countries ?? const <String>[];
    final country = countries.isNotEmpty
        ? countries.join(' / ')
        : _item.area?.trim();
    final score =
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
  }) {
    const p = AppPalette.dark;
    _titleBarSampler.update(
      image,
      viewport: viewport,
      alignment: const Alignment(0, -.4),
      blurSigma: fallback ? 22 : 0,
      masks: fallback
          ? [
              LinearGradient(
                begin: Alignment.bottomLeft,
                end: Alignment.topRight,
                colors: [p.bg, p.bg.withValues(alpha: .42)],
              ),
            ]
          : const [],
    );
  }

  Widget _hero(TmdbMovie? movie, Size viewport, EdgeInsets insets) {
    final width = viewport.width;
    final wide = width >= 960;
    final compact = width < 640;
    final theme = Theme.of(context);
    final scene = _metadata.artwork;
    final posters = scene == null
        ? [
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
    final height =
        math.max(
          wide ? 374.0 : (compact ? 350.0 : 360.0),
          math.min(width * .53, math.min(viewport.height * .72, 680.0)),
        ) +
        math.max(0.0, textScale - 1) * 180;
    if (scene != null || posters.isEmpty) {
      _requestTitleBarArtworkSample(scene?.image, Size(width, height));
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
            _backdrop(scene, posters, Size(width, height)),
            if (scene == null)
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomLeft,
                      end: Alignment.topRight,
                      colors: [p.bg, p.bg.withValues(alpha: .42)],
                    ),
                  ),
                ),
              ),
            Padding(
              padding: insets.copyWith(
                top: kDesktopTitleBarHeight + AppSpacing.md,
                bottom: AppSpacing.xl,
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
                      showPoster: scene == null,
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
    const alignment = Alignment(0, -.4);
    if (scene != null) {
      return RawImage(
        key: const ValueKey('detail-tmdb-backdrop'),
        image: scene.image,
        fit: BoxFit.cover,
        alignment: alignment,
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
          onFrame: (image) =>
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
      // A source-specific configuration page must keep its instructions intact.
      if (localConfigCenterUrlOf(siteContent) != null) siteContent,
      movie?.overview,
      _metadata.supplement?.overview,
      siteContent,
    ]);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: wide ? AppSpacing.xxl : AppSpacing.md,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: AppSpacing.sm,
            children: [
              Flexible(
                // Keep the controls available if scaling or narrow widths
                // require the heading and facts to scroll within their space.
                child: SingleChildScrollView(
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
              _DetailOverview(synopsis ?? '暂无详细简介。'),
              IconTheme.merge(
                data: const IconThemeData(shadows: _heroTextShadows),
                child: _actions(),
              ),
            ],
          ),
        ),
        SizedBox(
          width: posterWidth,
          height: posterWidth * 1.5,
          child: showPoster ? _poster(posters) : null,
        ),
      ],
    );
  }

  Widget _poster(List<ImageProvider> providers) {
    final radius = BorderRadius.circular(AppRadii.sm);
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
        child: _sitePosterImage(providers, fallback: fallback),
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
        if (widget.share case final share?) share,
        if (widget.reload case final reload?)
          FocusOutline(
            radius: AppRadii.pill,
            child: IconButton(
              key: const ValueKey('detail-refresh-tmdb'),
              tooltip: '刷新 TMDB 资料',
              icon: const Icon(Icons.refresh_rounded),
              style: _detailOverlayButtonStyle(),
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

  Widget _cast(List<TmdbActor> cast) {
    final directors = _firstText([_item.director]);
    final actors = _firstText([_item.actor]);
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
          entries: [
            for (final a in cast)
              (title: a.name, subtitle: a.role, image: a.portrait),
            if (cast.isEmpty && actors != null)
              for (final name
                  in actors
                      .split(RegExp(r'[,，、/;；|]'))
                      .map((s) => s.trim())
                      .where((s) => s.isNotEmpty)
                      .toSet())
                (title: name, subtitle: '', image: null),
          ],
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
        fontSize: AppType.body,
        fontWeight: FontWeight.w400,
        height: 1.55,
        shadows: _CinematicVodPageState._heroTextShadows,
      );
      final width = math.min(480.0, constraints.maxWidth);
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
            borderRadius: BorderRadius.circular(AppRadii.xs),
          ),
          backgroundColor: AppOverlay.chip,
          foregroundColor: AppOverlay.foreground,
          overlayColor: AppOverlay.fillHover,
          minimumSize: const Size(32, 32),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
          textStyle: const TextStyle(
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
        anchor.top < kDesktopTitleBarHeight ||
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
    return FocusOutline(
      radius: AppRadii.pill,
      color: p.focus,
      child: TextButton(
        onPressed: onPressed,
        style:
            TextButton.styleFrom(
              animationDuration: Duration.zero,
              visualDensity: VisualDensity.standard,
              minimumSize: const Size(44, 44),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
              shape: const StadiumBorder(),
              textStyle: const TextStyle(
                fontSize: AppType.title,
                fontWeight: FontWeight.w600,
              ),
              foregroundColor: p.onAccent,
              disabledForegroundColor: p.t3,
            ).copyWith(
              backgroundColor: WidgetStateProperty.fromMap({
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
            Flexible(child: Text(label, textAlign: TextAlign.center)),
          ],
        ),
      ),
    );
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
    required this.providers,
    required this.onFrame,
  });
  final List<ImageProvider> providers;
  final ValueChanged<ui.Image?> onFrame;
  @override
  State<_TitleBarBackdropFrame> createState() => _TitleBarBackdropFrameState();
}

class _TitleBarBackdropFrameState extends State<_TitleBarBackdropFrame> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageInfo? _frame;
  int _epoch = 0;

  void _detach() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _listener = null;
  }

  void _replace(ImageInfo? frame) {
    final previous = _frame;
    _frame = frame;
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  void _resolve(int index) {
    _detach();
    final epoch = ++_epoch;
    if (index >= widget.providers.length) {
      setState(() => _replace(null));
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
        setState(() => _replace(frame));
      },
      onError: (_, _) {
        if (mounted && epoch == _epoch) _resolve(index + 1);
      },
    );
    stream.addListener(_listener!);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve(0);
  }

  @override
  void didUpdateWidget(_TitleBarBackdropFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.providers.length != widget.providers.length ||
        widget.providers.asMap().entries.any(
          (entry) => oldWidget.providers[entry.key] != entry.value,
        )) {
      _replace(null);
      _resolve(0);
    }
  }

  @override
  void dispose() {
    _epoch++;
    _detach();
    _frame?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    widget.onFrame(_frame?.image);
    return RawImage(
      image: _frame?.image,
      fit: BoxFit.cover,
      alignment: const Alignment(0, -.4),
    );
  }
}
