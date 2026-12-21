part of 'vod_detail_dialog.dart';

typedef _DetailLocation = ({int source, int index});
typedef _MainPlay = ({
  int? source,
  int? index,
  String episodeName,
  HistoryRecord? record,
});

/// Playback names/indices are never inferred from the grid's visual sort order.
class _DetailPlayback {
  _DetailPlayback(this.page);

  final _CinematicVodPage page;
  List<PlayFrom> get sources => page.detail.sources;

  bool _belongs(HistoryRecord r) {
    final item = page.detail.item;
    final site = item.siteKey;
    return r.vodId == item.id &&
        (site == null || site.isEmpty || r.siteKey == site);
  }

  late final List<HistoryRecord> _history = [
    if (page.lastWatched case final r? when _belongs(r)) r,
    if (page.history?.resumeRecord case final r? when _belongs(r)) r,
    ...page.episodeHistory.where(_belongs),
  ];

  // A library can explicitly select a different episode than the most recent one.
  late final HistoryRecord? lastWatched =
      page.nativeDetail != null &&
          (page.current != null ||
              page.history != null ||
              page.lastWatched != null)
      ? [
          page.history?.resumeRecord,
          page.lastWatched,
        ].whereType<HistoryRecord>().where(_belongs).firstOrNull
      : _history.fold<HistoryRecord?>(
          null,
          (latest, r) =>
              latest == null || r.timestamp > latest.timestamp ? r : latest,
        );

  late final _DetailLocation? current = _currentLocation();
  late final _DetailLocation? history = _historyLocation();

  _DetailLocation? _currentLocation() {
    final snapshot = page.current;
    if (snapshot == null) return null;
    final matches = <_DetailLocation>[
      for (final (source, line) in sources.indexed)
        if (snapshot.index >= 0 &&
            snapshot.index < line.episodes.length &&
            snapshot.matches(
              sourceName: line.name,
              index: snapshot.index,
              episodeName: line.episodes[snapshot.index].name,
            ))
          (source: source, index: snapshot.index),
    ];
    return matches.singleOrNull;
  }

  _DetailLocation? _historyLocation() {
    final selection = page.history;
    if (selection != null &&
        identical(selection.resumeRecord, lastWatched) &&
        selection.sourceIndex >= 0 &&
        selection.sourceIndex < sources.length) {
      final line = sources[selection.sourceIndex];
      if (line.name == selection.sourceName &&
          selection.index >= 0 &&
          selection.index < line.episodes.length) {
        final episode = line.episodes[selection.index];
        if (episode.name == selection.episode.name &&
            episode.url == selection.episode.url) {
          return (source: selection.sourceIndex, index: selection.index);
        }
      }
    }
    final r = lastWatched;
    if (r == null) return null;
    // With no host selection, only a unique URL or unique title on the original line is safe.
    return _locations(r, byUrl: true, sameLine: true).singleOrNull ??
        _locations(r, byUrl: true, sameLine: false).singleOrNull ??
        _locations(r, byUrl: false, sameLine: true).singleOrNull;
  }

  Iterable<_DetailLocation> _locations(
    HistoryRecord r, {
    required bool byUrl,
    required bool sameLine,
  }) sync* {
    if (byUrl && r.episodeUrl.isEmpty) return;
    for (final (source, line) in sources.indexed) {
      if (sameLine && r.sourceName != line.name) continue;
      for (final (index, episode) in line.episodes.indexed) {
        if (byUrl
            ? r.episodeUrl == episode.url
            : r.episodeName == episode.name) {
          yield (source: source, index: index);
        }
      }
    }
  }

  bool failed(int source) =>
      page.failedLines.contains(lineSwitchKey(source, sources[source].name));

  late final int initialSource =
      current?.source ??
      history?.source ??
      sources.indexed
          .where((line) => line.$2.episodes.isNotEmpty && !failed(line.$1))
          .firstOrNull
          ?.$1 ??
      sources.indexed
          .where((line) => line.$2.episodes.isNotEmpty)
          .firstOrNull
          ?.$1 ??
      0;

  List<VodEpisode> episodes(int source) =>
      sources.isEmpty ? const [] : sources[source].episodes;

  int? initialIndex(int source) => switch ((current, history)) {
    ((source: final s, :final index), _) when s == source => index,
    (_, (source: final s, :final index)) when s == source => index,
    _ => null,
  };

  _MainPlay? mainAction(int source, {required bool followSelectedSource}) {
    final r = lastWatched;
    final target = history;
    if (r?.resumePosition != null &&
        (page.nativeDetail == null || current == null || current == target) &&
        (!followSelectedSource || target?.source == source)) {
      if (target != null) {
        return (
          source: target.source,
          index: target.index,
          episodeName: r!.episodeName,
          record: r,
        );
      }
      if (page.onResumeHistory != null) {
        return (
          source: null,
          index: null,
          episodeName: r!.episodeName,
          record: r,
        );
      }
    }
    final line = episodes(source);
    if (line.isEmpty) return null;
    final index = initialIndex(source) ?? 0;
    return (
      source: source,
      index: index,
      episodeName: line[index].name,
      record: null,
    );
  }

  // Real history only: do not assume all lower-numbered episodes were watched.
  final _watched = <int, Map<int, HistoryRecord>>{};

  Map<int, HistoryRecord> watchedOn(int source) =>
      _watched.putIfAbsent(source, () => _matchWatched(source));

  Map<int, HistoryRecord> _matchWatched(int source) {
    if (_history.isEmpty || sources.isEmpty) return const {};
    final line = sources[source];
    final byUrl = <String, List<int>>{};
    final byName = <String, List<int>>{};
    for (final (i, episode) in line.episodes.indexed) {
      if (episode.url.isNotEmpty) (byUrl[episode.url] ??= []).add(i);
      (byName[episode.name] ??= []).add(i);
    }
    final matched = <int, HistoryRecord>{};
    for (final r in _history) {
      final urls = byUrl[r.episodeUrl];
      final index =
          urls?.singleOrNull ??
          (r.sourceName == line.name
              ? byName[r.episodeName]?.singleOrNull
              : null);
      if (index == null) continue;
      final previous = matched[index];
      if (previous == null || previous.timestamp < r.timestamp) {
        matched[index] = r;
      }
    }
    return matched;
  }
}

class _DetailEpisodes extends StatefulWidget {
  const _DetailEpisodes({
    required this.playback,
    required this.source,
    required this.onSource,
    required this.onPlay,
    required this.poster,
    required this.onSeriesMovie,
    this.movie,
    this.loadSeries,
    this.stillImage,
    this.loadSeason,
    this.cinematicPreferences,
  });

  final _DetailPlayback playback;
  final int source;
  final ValueChanged<int> onSource;
  final ValueChanged<int> onPlay;
  final _EpisodePoster poster;
  final ValueChanged<TmdbMovie> onSeriesMovie;
  final TmdbMovie? movie;
  final DetailSeriesLoader? loadSeries;
  final ImageProvider Function(String)? stillImage;
  final DetailSeasonLoader? loadSeason;
  final TmdbPreferences? cinematicPreferences;

  @override
  State<_DetailEpisodes> createState() => _DetailEpisodesState();
}

class _DetailEpisodesState extends State<_DetailEpisodes> {
  static const _perPage = 24;
  final _sourceScroll = ScrollController();
  late final _rangeScroll = ScrollController(
    keepScrollOffset: _viewState != null,
  );
  final _rangeKeys = <int, GlobalKey>{};
  final _lineKeys = <int, GlobalKey>{};
  int _page = 0;
  bool _descending = false;
  var _numbers = _DetailEpisodeNumbers.empty;
  Map<int, TmdbEpisode> _seasonEpisodes = const {};
  Map<int, _MatchedEpisode> _matchedEpisodes = const {};
  TmdbSeriesIdentity? _series;
  CancelToken? _seriesCancel;
  (int, int)? _season;
  CancelToken? _seasonCancel;

  _DetailPlayback get _playback => widget.playback;
  VodNativeDetail? get _native => _playback.page.nativeDetail;
  VodDetailViewState? get _viewState => _native?.state;
  List<VodEpisode> get _episodes => _playback.episodes(widget.source);
  List<int> get _displayIndices => _showRail && _native == null
      ? _numbers.displayIndices(
          _episodes,
          preferred: _playback.initialIndex(widget.source),
        )
      : List.generate(_episodes.length, (index) => index);
  int get _pages =>
      math.max(1, (_displayIndices.length + _perPage - 1) ~/ _perPage);
  bool get _enhanced =>
      _native?.episodeImages.isNotEmpty == true ||
      (widget.cinematicPreferences?.cinematic ?? (widget.loadSeason != null));

  bool get _needsEpisodeMetadata {
    final native = _native;
    if (native == null) return true;
    return widget.loadSeason != null &&
        _showRail &&
        _episodes.any(
          (e) =>
              e.name.trim().isEmpty ||
              _numberOnly.hasMatch(e.name.trim()) ||
              !native.episodeImages.containsKey(e.url),
        );
  }

  TmdbSeriesIdentity? get _activeSeries => widget.movie?.kind == '电影'
      ? null
      : widget.movie?.episodeSeries ?? _series;

  bool get _showRail {
    if (!_enhanced || _episodes.isEmpty) return false;
    if (_native != null &&
        (_episodes.length > 1 ||
            _episodicType.hasMatch(
              _playback.page.detail.item.typeName ?? '',
            ))) {
      return true;
    }
    if (widget.movie?.kind == '电影') return false;
    return _activeSeries != null ||
        widget.movie?.kind == '剧集' ||
        _episodes.length > 1 ||
        _episodicType.hasMatch(_playback.page.detail.item.typeName ?? '') ||
        _numberedEpisode.hasMatch(_episodes.first.name);
  }

  static final _episodicType = RegExp(
    r'剧|动漫|综艺|动画|番剧|series|tv',
    caseSensitive: false,
  );
  static final _numberOnly = RegExp(
    r'^(?:第\s*[\d零〇一二两三四五六七八九十百]+\s*[集话話期回]|(?:episode|ep|e)?\s*\d+)$',
    caseSensitive: false,
  );
  static final _numberedEpisode = RegExp(
    r'第\s*[\d零〇一二两三四五六七八九十百]+\s*[集话話期回]|(?:^|[^a-z0-9])(?:s\d{1,2}[ ._-]*)?(?:episode|ep|e)\s*\d{1,4}(?!\d)',
    caseSensitive: false,
  );

  @override
  void initState() {
    super.initState();
    _descending = _viewState?._descending ?? false;
    _resolveSeries();
    _updateSeason();
    _selectInitialPage();
    _revealSelectedLine();
  }

  @override
  void didUpdateWidget(covariant _DetailEpisodes oldWidget) {
    super.didUpdateWidget(oldWidget);
    final lineChanged =
        widget.source != oldWidget.source ||
        !identical(widget.playback.sources, oldWidget.playback.sources);
    if (lineChanged ||
        widget.playback.initialIndex(widget.source) !=
            oldWidget.playback.initialIndex(oldWidget.source)) {
      _selectInitialPage();
      _revealSelectedLine();
    }
    final scopeChanged =
        widget.cinematicPreferences != oldWidget.cinematicPreferences ||
        (widget.loadSeason == null) != (oldWidget.loadSeason == null) ||
        (widget.loadSeries == null) != (oldWidget.loadSeries == null);
    final previous = oldWidget.playback.page.nativeDetail;
    final nativeChanged =
        _native != null &&
        (lineChanged || _native?.episodeImages != previous?.episodeImages);
    if (scopeChanged || nativeChanged) _resolveSeries();
    if (lineChanged ||
        widget.movie != oldWidget.movie ||
        scopeChanged ||
        nativeChanged ||
        _native?.seasonNumbers != previous?.seasonNumbers) {
      _updateSeason(reset: scopeChanged);
    }
    if (lineChanged) _selectInitialPage();
  }

  void _resolveSeries() {
    _seriesCancel?.cancel();
    _seriesCancel = null;
    _series = null;
    final load = widget.loadSeries;
    if (!_enhanced ||
        load == null ||
        !_needsEpisodeMetadata ||
        (_native != null && widget.movie?.episodeSeries != null)) {
      return;
    }
    final cancel = _seriesCancel = CancelToken();
    unawaited(_loadSeries(load, cancel));
  }

  Future<void> _loadSeries(DetailSeriesLoader load, CancelToken cancel) async {
    TmdbSeriesIdentity? series;
    try {
      series = await Future.sync(() => load(cancel, widget.onSeriesMovie));
    } on Exception {
      // The source episodes remain usable without an online match.
    }
    if (!mounted || !identical(_seriesCancel, cancel) || cancel.isCancelled) {
      return;
    }
    setState(() {
      _series = series;
      _updateSeason();
    });
  }

  void _updateSeason({bool reset = false}) {
    final series = _activeSeries;
    final load = _needsEpisodeMetadata ? widget.loadSeason : null;
    _numbers = _showRail && _episodes.isNotEmpty
        ? _DetailEpisodeNumbers.forLine(
            _playback.page.detail.item.name,
            _playback.sources[widget.source],
            series?.seasonNumbers ?? const [],
            seasonNumber:
                _native?.seasonNumbers[_playback.sources[widget.source].name],
          )
        : _DetailEpisodeNumbers.empty;
    final validPage = _page.clamp(0, _pages - 1);
    if (validPage != _page) {
      _page = validPage;
      _revealSelectedRange();
    }
    final season = _numbers.season;
    final target = load != null && series != null && season != null
        ? (series.id, season)
        : null;
    if (!reset &&
        target == _season &&
        (target == null ||
            _seasonCancel != null ||
            _seasonEpisodes.isNotEmpty)) {
      _matchedEpisodes = _numbers.match(_episodes, _seasonEpisodes);
      return;
    }
    _seasonCancel?.cancel();
    _seasonCancel = null;
    _seasonEpisodes = const {};
    _matchedEpisodes = const {};
    _season = target;
    if (target != null && load != null) {
      final cancel = _seasonCancel = CancelToken();
      unawaited(_loadSeason(load, target, cancel));
    }
  }

  Future<void> _loadSeason(
    DetailSeasonLoader load,
    (int, int) target,
    CancelToken cancel,
  ) async {
    Map<int, TmdbEpisode> episodes = const {};
    try {
      final response = await load(target.$1, target.$2, cancel);
      final usable = response.entries.any(
        (entry) =>
            entry.key > 0 &&
            (entry.value.name.trim().isNotEmpty ||
                _artworkUrl(entry.value.still) != null),
      );
      if (usable) episodes = response;
    } on Exception {
      // Empty/error responses leave the original episode slots as skeletons.
    }
    if (!mounted || !identical(_seasonCancel, cancel) || cancel.isCancelled) {
      return;
    }
    setState(() {
      _seasonCancel = null;
      _seasonEpisodes = episodes;
      _matchedEpisodes = _numbers.match(_episodes, episodes);
    });
  }

  void _selectInitialPage() {
    final state = _viewState;
    if (state != null &&
        state._selectedSource(_playback.sources) == widget.source &&
        state._page != null) {
      _page = state._page!.clamp(0, _pages - 1);
      return;
    }
    final initial = _playback.initialIndex(widget.source);
    final position = initial == null ? -1 : _displayIndices.indexOf(initial);
    _page = position < 0
        ? (_descending ? _pages - 1 : 0)
        : position ~/ _perPage;
    _revealSelectedRange();
  }

  void _rememberPage() => _viewState?._select(
    _playback.sources[widget.source].name,
    page: _page,
    descending: _descending,
  );

  void _revealSelectedLine() =>
      _revealHorizontal(_sourceScroll, () => _lineKeys[widget.source]);

  void _revealSelectedRange() =>
      _revealHorizontal(_rangeScroll, () => _rangeKeys[_page]);

  void _revealHorizontal(
    ScrollController controller,
    GlobalKey? Function() key,
  ) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !controller.hasClients) return;
    final r = key()?.currentContext?.findRenderObject();
    if (r == null) return;
    final position = controller.position;
    // Ensure only the horizontal position changes; the detail stays at the top.
    unawaited(
      position.ensureVisible(
        r,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ),
    );
    unawaited(
      position.ensureVisible(
        r,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ),
    );
  });

  @override
  void dispose() {
    _seriesCancel?.cancel();
    _seasonCancel?.cancel();
    _sourceScroll.dispose();
    _rangeScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = _episodes.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: context.isGlass ? 13 : AppSpacing.sm,
      children: [
        _lineAndControls(),
        if (_showRail && !context.isGlass)
          const SizedBox(height: AppSpacing.sm),
        if (_pages > 1) _pagination(),
        if (count == 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
            child: Text(
              '该播放源暂无选集',
              style: TextStyle(
                color: context.palette.t3,
                fontSize: AppType.label,
              ),
            ),
          )
        else if (_showRail)
          _rail()
        else
          _grid(),
      ],
    );
  }

  Widget _lineAndControls() => LayoutBuilder(
    builder: (context, box) {
      final font = MediaQuery.textScalerOf(context).scale(AppType.body);
      final stacked = box.maxWidth < font * 31;
      final controls = Wrap(
        spacing: AppSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '共 ${_displayIndices.length} 集',
            key: const ValueKey('detail-episode-count'),
            style: const TextStyle(fontFeatures: AppType.numbers),
          ),
          if (_episodes.length > 1) _orderControl(),
        ],
      );
      if (_playback.sources.isEmpty) return controls;
      final lines = Row(
        spacing: AppSpacing.md,
        children: [
          Text(
            _playback.page.detail.item.sourceType == VodSourceType.emby
                ? (_playback.sources.first.name == 'Emby' ? '来源' : '选季')
                : '线路',
            style: TextStyle(
              color: context.palette.t2,
              fontSize: AppType.label,
            ),
          ),
          Expanded(
            child: HorizontalScrollArea(
              controller: _sourceScroll,
              child: SingleChildScrollView(
                key: _viewState == null
                    ? null
                    : const PageStorageKey('seasons'),
                controller: _sourceScroll,
                scrollDirection: Axis.horizontal,
                dragStartBehavior: DragStartBehavior.down,
                child: Row(
                  spacing: context.isGlass ? 10 : AppSpacing.sm,
                  children: [
                    for (final (i, source) in _playback.sources.indexed)
                      _line(i, source),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
      return stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [lines, controls],
            )
          : Row(
              spacing: AppSpacing.lg,
              children: [
                Expanded(child: lines),
                controls,
              ],
            );
    },
  );
  void _changeOrder(bool descending) => setState(() {
    _descending = descending;
    _page = descending ? _pages - 1 : 0;
    _rememberPage();
    _revealSelectedRange();
  });

  Widget _orderControl() {
    if (context.isGlass) {
      return Semantics(
        container: true,
        label: '选集顺序',
        child: CurtainSegmented<bool>(
          options: const [
            CurtainOption(value: false, label: '正序'),
            CurtainOption(value: true, label: '倒序'),
          ],
          value: _descending,
          onChanged: _changeOrder,
        ),
      );
    }
    final p = context.palette;
    return Semantics(
      container: true,
      label: '选集顺序',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.s2,
          border: Border.all(color: p.line),
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 2,
            children: [
              _orderButton('正序', descending: false),
              _orderButton('倒序', descending: true),
            ],
          ),
        ),
      ),
    );
  }

  Widget _orderButton(String label, {required bool descending}) {
    final p = context.palette;
    final selected = _descending == descending;
    return Semantics(
      selected: selected,
      child: FocusOutline(
        radius: AppRadii.xs,
        child: TextButton(
          key: ValueKey(
            descending
                ? 'curtain-detail-order-desc'
                : 'curtain-detail-order-asc',
          ),
          onPressed: () => _changeOrder(descending),
          style: TextButton.styleFrom(
            animationDuration: Duration.zero,
            minimumSize: const Size(32, 32),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.xs),
            ),
            foregroundColor: selected ? p.t1 : p.t2,
            backgroundColor: selected ? p.s3 : Colors.transparent,
            overlayColor: Colors.transparent,
            textStyle: const TextStyle(
              fontSize: AppType.label,
              fontWeight: FontWeight.w500,
            ),
          ),
          child: Text(label),
        ),
      ),
    );
  }

  Widget _pagination() {
    String range(int p) =>
        '${p * _perPage + 1}-${math.min(_displayIndices.length, (p + 1) * _perPage)}';
    final order = List.generate(
      _pages,
      (i) => _descending ? _pages - 1 - i : i,
    );
    return HorizontalScrollArea(
      key: _viewState == null ? null : const PageStorageKey('ranges'),
      controller: _rangeScroll,
      child: SingleChildScrollView(
        key: const ValueKey('curtain-detail-range'),
        controller: _rangeScroll,
        scrollDirection: Axis.horizontal,
        child: Row(
          spacing: context.isGlass ? 2 : AppSpacing.sm,
          children: [
            for (final p in order)
              FocusOutline(
                key: _rangeKeys.putIfAbsent(p, GlobalKey.new),
                radius: context.isGlass ? AppRadii.pill : AppRadii.sm,
                child: ChoiceChip(
                  shape: context.isGlass ? const StadiumBorder() : null,
                  backgroundColor: context.isGlass
                      ? GlassTokens.wash(context)
                      : null,
                  selectedColor: context.isGlass ? context.palette.wash : null,
                  label: Text(range(p)),
                  selected: p == _page,
                  onSelected: (_) => setState(() {
                    _page = p;
                    _rememberPage();
                    _revealSelectedRange();
                  }),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _line(int i, PlayFrom source) {
    final active = _playback.current?.source == i;
    final empty = source.episodes.isEmpty;
    final failed = _playback.failed(i);
    final selected = widget.source == i;
    final p = context.palette;
    final status = <String>[
      if (active) '当前播放线路',
      if (empty) '暂无选集' else if (failed) '当前集线路失效，可重试',
    ].join('，');
    final label = _firstText([source.name]) ?? '线路 ${i + 1}';
    return KeyedSubtree(
      key: ValueKey('curtain-detail-line-$i'),
      child: FocusOutline(
        key: _lineKeys.putIfAbsent(i, GlobalKey.new),
        radius: AppRadii.pill,
        child: Tooltip(
          message: status.isEmpty ? label : '$label · $status',
          excludeFromSemantics: true,
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              shape: const StadiumBorder(),
              minimumSize: Size(48, context.isGlass ? 38 : 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: selected
                  ? p.wash
                  : (context.isGlass ? p.s1 : Colors.transparent),
              foregroundColor: selected ? p.ink : p.t2,
              disabledForegroundColor: p.t3,
              side: BorderSide(
                color: failed
                    ? p.danger
                    : selected
                    ? Color.lerp(p.ink, p.wash, .5)!
                    : p.lineStrong,
              ),
              padding: EdgeInsets.symmetric(
                horizontal: context.isGlass ? 17 : 12,
                vertical: 4,
              ),
            ),
            onPressed: empty ? null : () => widget.onSource(i),
            child: Semantics(
              selected: selected,
              label: status.isEmpty ? label : '$label，$status',
              excludeSemantics: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: AppSpacing.xs,
                children: [
                  if (failed || empty)
                    Icon(
                      Icons.error_outline_rounded,
                      size: 15,
                      color: failed ? p.danger : p.t3,
                    )
                  else if (active || selected)
                    Icon(
                      active ? Icons.equalizer_rounded : Icons.check_rounded,
                      size: 15,
                    ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        decoration: empty ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<int> _pageIndices() {
    final indices = _displayIndices;
    final start = _page * _perPage;
    final end = math.min(indices.length, (_page + 1) * _perPage);
    // Only the explicit reverse toggle changes the selected line's order.
    return List.generate(
      end - start,
      (i) => indices[_descending ? end - 1 - i : start + i],
    );
  }

  Widget _rail() {
    final watched = _playback.watchedOn(widget.source);
    final current = _playback.current;
    final initial = _playback.initialIndex(widget.source);
    return _DetailEpisodeRail(
      key: ValueKey((widget.source, _page, _descending, initial)),
      initialIndex: initial,
      initialOffset:
          _viewState?._selectedSource(_playback.sources) == widget.source &&
              _viewState?._page == _page
          ? _viewState?._episodeOffset
          : null,
      onScroll: _viewState == null
          ? null
          : (offset) {
              _rememberPage();
              _viewState?._episodeOffset = offset;
            },
      emptySkeletonCount: 0,
      stillImage: widget.stillImage,
      entries: [
        for (final i in _pageIndices())
          _cardEntry(
            i,
            watched[i],
            current?.source == widget.source && current?.index == i,
          ),
      ],
      onPlay: widget.onPlay,
    );
  }

  _EpisodeCardEntry _cardEntry(int index, HistoryRecord? record, bool current) {
    final episode = _episodes[index];
    final matched = _matchedEpisodes[index];
    final tmdb = matched?.metadata;
    final number =
        matched?.number ?? _numbers.numbers.elementAtOrNull(index)?.number;
    var label =
        _firstText([
          if (_native != null && !_numberOnly.hasMatch(episode.name.trim()))
            episode.name,
          tmdb?.name,
          episode.name,
        ]) ??
        '';
    if (number != null && _numberOnly.hasMatch(label.trim())) {
      label = '';
    }
    return (
      index: index,
      number: number,
      label: label,
      sizeLabel: _native == null
          ? episode.fileSizeLabel
          : episodeSizeLabel(_native?.episodeSizeBytes?.call(episode.url)),
      includesNumber: _native != null && _numberedEpisode.hasMatch(label),
      still: _artworkUrl(tmdb?.still),
      nativeImage: _native?.episodeImages[episode.url],
      played: _native?.episodePlayed?.call(episode.url) ?? false,
      poster: widget.poster,
      current: current,
      record: record,
      skeleton: false,
    );
  }

  Widget _grid() => LayoutBuilder(
    builder: (context, box) {
      final glass = context.isGlass;
      final font = MediaQuery.textScalerOf(
        context,
      ).scale(glass ? 14 : AppType.label);
      final gap = glass ? 10.0 : AppSpacing.sm;
      final compact = glass && MediaQuery.sizeOf(context).width <= 575;
      final minWidth = glass
          ? (compact ? 64 : 88) * math.max(1.0, font / 14)
          : font * 6.4;
      final columns = ((box.maxWidth + gap) / (minWidth + gap)).floor().clamp(
        1,
        compact ? 4 : (glass ? _perPage : 12),
      );
      final watched = _playback.watchedOn(widget.source);
      final current = _playback.current;
      return Wrap(
        key: const ValueKey('detail-episode-grid'),
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final i in _pageIndices())
            SizedBox(
              // Round down fractional widths so the final tile doesn't wrap from floating point error.
              width:
                  ((box.maxWidth - gap * (columns - 1)) / columns * 100)
                      .floorToDouble() /
                  100,
              height: math.max(
                glass ? 46 : 40,
                (font * 2.4 + 8).ceilToDouble(),
              ),
              child: _DetailEpisodeButton(
                key: ValueKey('detail-episode-$i'),
                label: _episodes[i].name,
                current:
                    current?.source == widget.source && current?.index == i,
                record: watched[i],
                onTap: () => widget.onPlay(i),
              ),
            ),
        ],
      );
    },
  );
}

class _DetailEpisodeButton extends StatelessWidget {
  const _DetailEpisodeButton({
    super.key,
    required this.label,
    required this.current,
    this.record,
    required this.onTap,
  });

  final String label;
  final bool current;
  final HistoryRecord? record;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final finished = record?.isFinished ?? false;
    final partial = record?.resumePosition != null;
    final status = current
        ? '当前播放集'
        : finished
        ? '已看完'
        : partial
        ? '已看部分'
        : '未看';
    final icon = current
        ? Icons.equalizer_rounded
        : finished
        ? Icons.check_rounded
        : partial
        ? Icons.history_rounded
        : null;
    final glass = context.isGlass;
    final button = FocusOutline(
      radius: glass ? 14 : AppRadii.sm,
      child: Tooltip(
        message: '$status：$label',
        excludeFromSemantics: true,
        child: SizedBox.expand(
          child: OutlinedButton(
            onPressed: onTap,
            style: OutlinedButton.styleFrom(
              animationDuration: Duration.zero,
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              backgroundColor: current
                  ? p.wash
                  : (glass ? GlassTokens.wash(context) : p.s2),
              foregroundColor: current
                  ? p.ink
                  : finished
                  ? p.t3
                  : p.t1,
              side: BorderSide(
                color: current
                    ? p.ink
                    : glass
                    ? p.line
                    : p.lineStrong,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(glass ? 14 : AppRadii.sm),
              ),
              textStyle: TextStyle(
                fontFamily: glass ? AppType.family : null,
                fontFamilyFallback: glass ? AppType.fallback : null,
                fontSize: glass ? 14 : AppType.label,
                fontWeight: FontWeight.w600,
                height: 1.15,
              ),
            ),
            child: Semantics(
              label: '$label，$status',
              selected: current,
              excludeSemantics: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 3,
                children: [
                  if (icon != null) Icon(icon, size: 14),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return glass ? _episodeProgress(context, record, button) : button;
  }
}

Widget _episodeProgress(
  BuildContext context,
  HistoryRecord? record,
  Widget child,
) {
  if (record == null || record.durationMs <= 0 || record.progress <= 0) {
    return child;
  }
  return Stack(
    children: [
      child,
      Positioned(
        left: 9,
        right: 9,
        bottom: 2,
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: LinearProgressIndicator(
              value: record.isFinished ? 1 : record.progress,
              color: context.palette.ink,
              backgroundColor: Colors.transparent,
              minHeight: 3,
              stopIndicatorRadius: 0,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ),
      ),
    ],
  );
}
