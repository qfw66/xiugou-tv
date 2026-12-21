part of 'vod_detail_dialog.dart';

/// The v1.2.0 two-pane dialog with the host's current playback and browsing callbacks.
class _ClassicVodDetail extends StatefulWidget {
  const _ClassicVodDetail({
    super.key,
    required this.options,
    required this.actions,
    this.favorite,
    this.crossSite,
    this.error,
  });

  final VodDetailDialog options;
  final List<Widget> actions;
  final Widget? favorite;
  final _DetailSitesBuilder? crossSite;
  final String? error;

  @override
  State<_ClassicVodDetail> createState() => _ClassicVodDetailState();
}

class _ClassicVodDetailState extends State<_ClassicVodDetail> {
  static const _episodeGap = 8.0;
  final _sourceScroll = ScrollController();
  int? _manualSource;
  bool _showOtherSites = false;
  CancelToken? _nativeCancel;
  TmdbMovie? _nativeSupplement;

  Future<void> _fillNativeFields() async {
    final load = _options.loadCinematicMetadata;
    if (_options._native == null || load == null || _options.cachedCinematicMetadata != null ||
        !_options._native!.needsMetadata(_item, _options.backdropImage)) {
      return;
    }
    final cancel = _nativeCancel = CancelToken();
    try {
      final movie = await load(cancel);
      if (mounted && !cancel.isCancelled && movie != null) {
        setState(() => _nativeSupplement = movie);
      }
    } on Exception {
      // Source fields remain usable while the supplementary service is offline.
    }
  }

  VodDetailDialog get _options => widget.options;
  List<PlayFrom> get _sources => _options.detail.sources;
  VodItem get _item => _options.detail.item;
  VodDetailViewState? get _viewState => _options._native?.state;

  @override
  void initState() {
    super.initState();
    _manualSource = _viewState?._selectedSource(_sources);
    unawaited(_fillNativeFields());
  }

  @override
  void didUpdateWidget(covariant _ClassicVodDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.options;
    final previous = before.currentEpisode;
    final current = _options.currentEpisode;
    final sameEpisode = current == null
        ? previous == null
        : previous?.matches(
                sourceName: current.sourceName,
                index: current.index,
                episodeName: current.episodeName,
              ) ==
              true;
    if (!identical(before.detail.sources, _sources) || !sameEpisode) {
      _manualSource = _viewState?._selectedSource(_sources);
    }
    if (widget.crossSite == null) _showOtherSites = false;
  }

  @override
  void dispose() {
    _nativeCancel?.cancel();
    _sourceScroll.dispose();
    super.dispose();
  }

  int? get _currentLine {
    final current = _options.currentEpisode;
    if (current == null || current.index < 0) return null;
    return _sources.indexed
        .where((entry) {
          final line = entry.$2;
          final episode = line.episodes.elementAtOrNull(current.index);
          return episode != null &&
              current.matches(
                sourceName: line.name,
                index: current.index,
                episodeName: episode.name,
              );
        })
        .singleOrNull
        ?.$1;
  }

  bool _belongs(HistoryRecord record) {
    final site = _item.siteKey;
    return record.vodId == _item.id &&
        (site == null || site.isEmpty || site == record.siteKey);
  }

  HistoryRecord? get _lastWatched {
    if (_options.lastWatched case final record? when _belongs(record)) {
      return record;
    }
    final record = _options.historySelection?.resumeRecord;
    return record != null && _belongs(record) ? record : null;
  }

  // The host resolves resume targets; a stale selection falls back to its history handler.
  EpisodeSelection? _validHistorySelection(HistoryRecord? record) {
    final selected = _options.historySelection;
    if (record == null ||
        selected == null ||
        !identical(record, selected.resumeRecord) ||
        selected.sourceIndex < 0 ||
        selected.index < 0) {
      return null;
    }
    final line = _sources.elementAtOrNull(selected.sourceIndex);
    final episode = line?.episodes.elementAtOrNull(selected.index);
    return line?.name == selected.sourceName &&
            episode?.name == selected.episode.name &&
            episode?.url == selected.episode.url
        ? selected
        : null;
  }

  bool _isFailed(int source) => _options.failedLines.contains(
    lineSwitchKey(source, _sources[source].name),
  );

  int _firstSource(int? current, EpisodeSelection? history) =>
      _manualSource ??
      current ??
      history?.sourceIndex ??
      _sources.indexed
          .where((line) => line.$2.episodes.isNotEmpty && !_isFailed(line.$1))
          .firstOrNull
          ?.$1 ??
      _sources.indexed
          .where((line) => line.$2.episodes.isNotEmpty)
          .firstOrNull
          ?.$1 ??
      0;

  void _leave([VoidCallback? action]) {
    // The host presents classic on its own dialog route, not in its page history.
    final route = ModalRoute.of(context);
    if (route is! PopupRoute || !route.isCurrent) return;
    route.navigator!.pop();
    action?.call();
  }

  void _selectEpisode(int lineIndex, int index, {HistoryRecord? resume}) {
    final line = _sources[lineIndex];
    final selection = EpisodeSelection(
      episode: line.episodes[index],
      sourceName: line.name,
      episodes: line.episodes,
      index: index,
      sources: _sources,
      sourceIndex: lineIndex,
      resumeRecord: resume,
    );
    _leave(() => _options.onPlayEpisode(selection));
  }

  VoidCallback? _resumeAction(HistoryRecord? last, EpisodeSelection? target) {
    if (last == null || last.resumePosition == null) return null;
    if (target != null) {
      return () =>
          _selectEpisode(target.sourceIndex, target.index, resume: last);
    }
    final resume = _options.onResumeHistory;
    return resume == null ? null : () => _leave(() => resume(last));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final current = _currentLine;
    final last = _lastWatched;
    final resume = _validHistorySelection(last);
    final source = _firstSource(current, resume);
    final episodes = _sources.isEmpty
        ? const <VodEpisode>[]
        : _sources[source].episodes;
    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(ClassicTokens.body);
    final details = _facts(context, last, resume, source, current);
    return Dialog(
      key: const ValueKey('classic-detail'),
      elevation: 0,
      backgroundColor: p.panel,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ClassicTokens.largeRadius),
        side: BorderSide(color: p.borderStrong),
      ),
      child: SizedBox(
        key: const ValueKey('classic-detail-surface'),
        width: 860,
        height: 540,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 610;
              final playback = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '选集播放',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            color: p.textTitle,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      ?widget.favorite,
                      FocusOutline(
                        child: IconButton(
                          tooltip: '关闭',
                          onPressed: _leave,
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ),
                    ],
                  ),
                  Expanded(
                    key: _viewState == null ? null : const PageStorageKey('classic-grid'),
                    child: CustomScrollView(
                      key: const ValueKey('classic-detail-scroll'),
                      primary: false,
                      slivers: [
                        if (!wide)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: details,
                            ),
                          ),
                        SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 8,
                            children: [
                              if (widget.error case final error?)
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    error,
                                    key: const ValueKey(
                                      'detail-favorite-error',
                                    ),
                                    style: TextStyle(color: p.danger),
                                  ),
                                ),
                              ?_options.extraActions,
                              if (episodes.isNotEmpty)
                                Text(
                                  '共 ${episodes.length} 集',
                                  key: const ValueKey('detail-episode-count'),
                                  style: TextStyle(
                                    fontSize: ClassicTokens.body,
                                    color: p.textSub,
                                  ),
                                ),
                              if (_sources.length > 1 ||
                                  (_options._native != null && _sources.length == 1 &&
                                      _sources.single.name != 'Emby') ||
                                  (_sources.isNotEmpty && _isFailed(source)))
                                SizedBox(
                                  height: math.max(34.0, textScale + 16),
                                  child: _sourceBar(context, source),
                                ),
                              const SizedBox.shrink(),
                            ],
                          ),
                        ),
                        if (episodes.isEmpty)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 24),
                              child: Text(
                                '该播放源暂无选集',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: p.textDim),
                              ),
                            ),
                          )
                        else
                          SliverGrid.builder(
                            key: ValueKey(('detail-episode-grid', source)),
                            gridDelegate:
                                SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: math.max(
                                    165,
                                    textScale * 7,
                                  ),
                                  mainAxisExtent: math.max(
                                    58,
                                    textScale * 2.5 + 8,
                                  ),
                                  crossAxisSpacing: _episodeGap,
                                  mainAxisSpacing: _episodeGap,
                                ),
                            itemCount: episodes.length,
                            itemBuilder: (context, index) =>
                                _ClassicEpisodeButton(
                                  key: ValueKey('detail-episode-$index'),
                                  label: episodes[index].name,
                                  image: _options._native?.episodeImages[episodes[index].url],
                                  played: _options._native?.episodePlayed
                                          ?.call(episodes[index].url) ??
                                      false,
                                  current:
                                      current == source &&
                                      index == _options.currentEpisode?.index,
                                  watched: _watched(source, index),
                                  onPressed: () =>
                                      _selectEpisode(source, index),
                                ),
                          ),
                      ],
                    ),
                  ),
                ],
              );
              if (!wide) return playback;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 280,
                    child: SingleChildScrollView(
                      key: _viewState == null ? null : const PageStorageKey('classic-facts'),
                      primary: false,
                      child: details,
                    ),
                  ),
                  const SizedBox(width: 20),
                  VerticalDivider(color: p.divider, width: 1),
                  const SizedBox(width: 20),
                  Expanded(child: playback),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _facts(
    BuildContext context,
    HistoryRecord? last,
    EpisodeSelection? resume,
    int source,
    int? current,
  ) {
    final p = context.palette;
    final native = _options._native;
    final movie = native == null ? null : _options.cachedCinematicMetadata ?? _nativeSupplement;
    final cast = native == null
        ? const <_DetailRailEntry>[]
        : _castEntries(native, _item.actor, movie?.cast ?? const []);
    final labels = [
      _firstText([_item.year, movie?.year]),
      _firstText([_item.area, movie?.countries.join(' / ')]),
      _firstText([_item.typeName, movie?.kind]),
      if (native != null) ...[
        if (native.genres.any((g) => g.trim().isNotEmpty))
          ...native.genres
        else
          ...?movie?.genres,
        _firstText([_item.score, movie?.rating?.toStringAsFixed(1)]),
      ],
    ]
        .whereType<String>()
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .join(' · ');
    final label = _options._sourceLabel;
    final switched = (label != null || native != null) &&
        _manualSource != null && resume?.sourceIndex != source;
    final explicitStart = native != null && current != null &&
        (resume?.sourceIndex != current || resume?.index != _options.currentEpisode?.index);
    final openResume = switched || explicitStart
        ? null
        : _resumeAction(last, resume);
    final synopsis = _firstText([_item.content, movie?.overview]);
    final browse = _options.onBrowseCatalog;
    final search = _options.onSearchRecommendation;
    final title = _item.name.trim();
    final style = TextStyle(
      fontSize: ClassicTokens.body,
      color: p.textBody,
      height: 1.55,
    );
    final heading = style.copyWith(
      color: p.textTitle,
      fontWeight: FontWeight.w600,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 14,
          children: [
            _poster(p),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Text(
                    title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: heading.copyWith(
                      fontSize: ClassicTokens.heading,
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (label != null && _item.sourceType != VodSourceType.emby)
                    _sourceBadge(label, p),
                  if (labels.isNotEmpty)
                    Text(
                      labels,
                      key: const ValueKey('detail-meta'),
                      style: style,
                    ),
                  if (_firstText([_item.remarks]) case final remarks?)
                    Text(
                      remarks,
                      key: const ValueKey('detail-remarks'),
                      style: heading.copyWith(color: p.accentInk),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ],
        ),
        if (last != null)
          DecoratedBox(
            decoration: BoxDecoration(
              color: p.raised,
              borderRadius: BorderRadius.circular(ClassicTokens.smallRadius),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  Icon(Icons.history_rounded, size: 14, color: p.textSub),
                  Expanded(
                    child: Text(
                      lastWatchedLabel(last),
                      key: const ValueKey('detail-last-watched'),
                      style: style,
                    ),
                  ),
                ],
              ),
            ),
          ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (openResume != null)
              FilledButton.icon(
                key: const ValueKey('classic-detail-resume'),
                onPressed: openResume,
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text('继续播放 ${last!.episodeName}'),
              )
            else if (label != null &&
                _sources.isNotEmpty &&
                _sources[source].episodes.isNotEmpty)
              FilledButton.icon(
                key: const ValueKey('classic-detail-play'),
                onPressed: () => _selectEpisode(
                  source,
                  current == source ? _options.currentEpisode!.index : 0,
                ),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('播放'),
              ),
            ...widget.actions,
            if (browse != null)
              TextButton(
                onPressed: () => _leave(browse),
                child: const Text('浏览片库'),
              ),
            if (search != null && title.isNotEmpty)
              TextButton(
                onPressed: () => _leave(() => search(title)),
                child: const Text('按片名搜索'),
              ),
          ],
        ),
        if (_firstText([_item.director]) case final director?)
          Text('导演：$director', style: style),
        if (cast.isNotEmpty)
          _DetailRail(
            heading: '演职员',
            entries: cast,
            circularPictures: true,
            pictureSize: const Size(64, 64),
            placeholder: Icons.person_outline_rounded,
            tmdbScope: _options.tmdbScope,
          )
        else if (_firstText([_item.actor]) case final actor?)
          Text('主演：$actor', style: style),
        if (widget.crossSite case final otherSites?)
          if (_showOtherSites)
            otherSites((_) {})
          else
            TextButton.icon(
              key: const ValueKey('classic-detail-find-sites'),
              onPressed: () => setState(() => _showOtherSites = true),
              icon: const Icon(Icons.search_rounded),
              label: const Text('查找其他站点'),
            ),
        if (synopsis != null || label == null) ...[
          Text('剧情简介', style: heading.copyWith(fontSize: 13)),
          Text(synopsis ?? '暂无详细简介。', style: style),
        ],
        if (native != null && native.similar.isNotEmpty)
          _similarRail(native, compact: true),
      ],
    );
  }

  Widget _poster(AppPalette p) {
    final images = <ImageProvider>[
      ?_options.posterImage,
      ?_options.backdropImage,
      for (final url in {
        _item.pic,
        _options.detail.siteCardPic,
      }.whereType<String>())
        if (_sitePosterProvider(url) case final image?) image,
    ];
    return Container(
      key: const ValueKey('classic-detail-poster'),
      width: 110,
      height: 156,
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: p.raised,
        borderRadius: BorderRadius.circular(ClassicTokens.mediumRadius),
        border: Border.all(color: p.borderStrong),
      ),
      child: posterWithTags(
        _sitePosterImage(
          images,
          fallback: Icon(Icons.movie_outlined, size: 36, color: p.textDim),
        ),
        _detailPosterTag(_item, _options._native),
      ),
    );
  }

  Widget _sourceBar(BuildContext context, int source) {
    final p = context.palette;
    return HorizontalScrollArea(
      controller: _sourceScroll,
      child: ListView.separated(
        key: _viewState == null ? null : const PageStorageKey('classic-seasons'),
        controller: _sourceScroll,
        scrollDirection: Axis.horizontal,
        primary: false,
        dragStartBehavior: DragStartBehavior.down,
        itemCount: _sources.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final line = _sources[index];
          final label = _firstText([line.name]) ?? '线路 ${index + 1}';
          final empty = line.episodes.isEmpty;
          final failed = _isFailed(index);
          final selected = source == index;
          final status = empty
              ? '：暂无选集'
              : failed
              ? '：当前集线路失效，可重试'
              : '';
          return FocusOutline(
            radius: AppRadii.pill,
            child: Tooltip(
              message: '$label$status',
              excludeFromSemantics: true,
              child: OutlinedButton(
                key: ValueKey('classic-detail-line-$index'),
                style: OutlinedButton.styleFrom(
                  animationDuration: Duration.zero,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: selected ? p.accent : p.raised,
                  foregroundColor: selected ? p.onAccent : p.textSub,
                  side: BorderSide(
                    color: failed
                        ? p.danger
                        : selected
                        ? p.accentInk
                        : p.border,
                  ),
                  textStyle: const TextStyle(fontSize: ClassicTokens.body),
                ),
                onPressed: empty
                    ? null
                    : () => setState(() {
                        _manualSource = index;
                        _viewState?._select(line.name);
                      }),
                child: Semantics(
                  selected: selected,
                  label: '$label$status',
                  excludeSemantics: true,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: _options._native == null ? 160 : 260),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  HistoryRecord? _watched(int source, int index) {
    final line = _sources[source];
    final episode = line.episodes[index];
    // Only mark unambiguous entries from the host's same-title history.
    HistoryRecord? newest;
    for (final record in _options.episodeHistory) {
      if (!_belongs(record) ||
          record.sourceName != line.name ||
          (record.episodeUrl.isNotEmpty
              ? record.episodeUrl != episode.url
              : record.episodeName != episode.name)) {
        continue;
      }
      if (newest == null || record.timestamp > newest.timestamp) {
        newest = record;
      }
    }
    if (newest == null) return null;
    return line.episodes
                .where(
                  (ep) => newest!.episodeUrl.isNotEmpty
                      ? ep.url == episode.url
                      : ep.name == episode.name,
                )
                .take(2)
                .length ==
            1
        ? newest
        : null;
  }
}

class _ClassicEpisodeButton extends StatelessWidget {
  const _ClassicEpisodeButton({
    super.key,
    required this.label,
    this.image,
    required this.played,
    required this.current,
    required this.watched,
    required this.onPressed,
  });
  final String label;
  final ImageProvider? image;
  final bool played;
  final bool current;
  final HistoryRecord? watched;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (icon, status) = current
        ? (Icons.play_arrow_rounded, '当前播放集')
        : played
        ? (image == null ? Icons.check_rounded : null, '已看')
        : watched?.isFinished == true
        ? (Icons.check_rounded, '已看完')
        : watched?.resumePosition != null
        ? (Icons.history_rounded, '已看部分')
        : (null, '未看');
    return FocusOutline(
      radius: ClassicTokens.smallRadius,
      child: SizedBox.expand(
        child: Tooltip(
          message: '$status：$label',
          excludeFromSemantics: true,
          child: OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              animationDuration: Duration.zero,
              backgroundColor: current ? p.accent : p.raised,
              foregroundColor: current ? p.onAccent : p.textMain,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(ClassicTokens.smallRadius),
              ),
              side: BorderSide(
                color: current ? p.accentInk : p.borderStrong,
                width: current ? 1.5 : 1,
              ),
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: TextStyle(
                fontSize: ClassicTokens.body,
                fontWeight: current ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            child: Semantics(
              selected: current,
              label: '$label，$status',
              excludeSemantics: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  if (image case final still?)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(ClassicTokens.smallRadius),
                      child: SizedBox(
                        width: 40,
                        height: 32,
                        child: posterWithTags(
                          Image(
                            image: still,
                            fit: BoxFit.cover,
                            excludeFromSemantics: true,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                          _playedTag(played),
                          inset: 2,
                        ),
                      ),
                    ),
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
  }
}

/// All results go to the existing chooser; classic does not build inline site cards.
class _ClassicCrossSiteSection extends _CrossSiteDetailSection {
  const _ClassicCrossSiteSection({
    super.key,
    required super.target,
    required super.search,
    required super.load,
    required super.open,
    required super.onCountChanged,
  });

  @override
  State<_CrossSiteDetailSection> createState() => _ClassicCrossSiteState();
}

class _ClassicCrossSiteState extends _CrossSiteDetailSectionState {
  @override
  List<CrossSiteDetailCandidate> _inlineCandidates(
    CrossSiteDetailSearchResult result,
  ) => const [];
}
