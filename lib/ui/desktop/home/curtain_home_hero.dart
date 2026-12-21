part of 'netflix_home_view.dart';

class _HeroBillboard extends StatefulWidget {
  const _HeroBillboard({
    super.key,
    required this.items,
    required this.extent,
    required this.gutter,
    required this.footerInset,
    required this.siteName,
    required this.homeScope,
    required this.stillScope,
    required this.resumes,
    required this.onResume,
    required this.onItemTap,
    required this.imageProviderFor,
    required this.stillUrlFor,
    required this.stillUrlsFor,
    required this.synopsisFor,
  });

  final List<VodItem> items;
  final double extent, gutter, footerInset;
  final String? siteName;
  final Key? homeScope;

  /// TMDB/图片源配置；换源或换配置后不沿用上一条目缓存的剧照。
  final Object? stillScope;
  final List<HistoryRecord> resumes;
  final ValueChanged<HistoryRecord>? onResume;
  final ValueChanged<VodItem> onItemTap;
  final ImageProvider? Function(VodItem, PosterSpec)? imageProviderFor;
  final Future<String?> Function(VodItem)? stillUrlFor, synopsisFor;
  final Future<List<String>> Function(VodItem)? stillUrlsFor;
  @override
  State<_HeroBillboard> createState() => _HeroBillboardState();
}

class _HeroBillboardState extends State<_HeroBillboard>
    with WidgetsBindingObserver {
  int _index = 0;
  final _ticks = ValueNotifier(0);
  // 只更新当前的指示条，不随计时重建剧照及其 ImageProvider。
  static const _tick = Duration(milliseconds: 125);
  static const _period = 64;
  Timer? _timer;
  Timer? _retryTimer;
  final List<(ImageStream, ImageStreamListener)> _prewarmStreams = [];
  bool _paused = false, _hovered = false, _focused = false, _reduced = false;
  double _barHeight = NetflixHomeView.topBarExtent;
  AppLifecycleState? _lifecycle;
  ValueListenable<TickerModeData>? _tickerMode;
  ScrollPosition? _position;
  final _localArt = _HeroArtCache();
  final _synopses = <(String?, String), String?>{};

  VodItem get _item => widget.items[_index];
  (String?, String) _identity(VodItem v) => (v.siteKey, v.id);
  String _plain(String? s) => (s ?? '')
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll(RegExp(r'[\s\u3000]+'), ' ')
      .trim();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = WidgetsBinding.instance.lifecycleState;
    _resolveCurrent();
  }

  void _resolveCurrent() {
    final item = _item, key = _identity(item);
    void read(
      Map<(String?, String), String?> cache,
      Future<String?> Function(VodItem)? load,
    ) {
      if (load == null || cache.containsKey(key)) return;
      cache[key] = null;
      void finish(String? result) {
        if (!mounted) return;
        cache[key] = result?.trim() ?? '';
        if (key == _identity(_item)) setState(() {});
      }

      Future.sync(
        () => load(item),
      ).then(finish, onError: (Object _) => finish(null));
    }

    if (_plain(item.content).isEmpty) read(_synopses, widget.synopsisFor);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ticker = TickerMode.getValuesNotifier(context);
    if (_tickerMode != ticker) {
      _tickerMode?.removeListener(_syncTimer);
      _tickerMode = ticker..addListener(_syncTimer);
    }
    final position = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (_position != position) {
      _position?.removeListener(_syncTimer);
      _position = position?..addListener(_syncTimer);
    }
    _reduced = AppMotion.reduced(context);
    _barHeight = context.isGlass
        ? desktopTitleBarHeightOf(context)
        : NetflixHomeView.topBarExtent;
    _syncTimer();
  }

  @override
  void didUpdateWidget(_HeroBillboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = _identity(oldWidget.items[_index]);
    final next = widget.items.indexWhere((v) => _identity(v) == old);
    _index = next < 0 ? 0 : next;
    if (next < 0) _ticks.value = 0;
    _cancelRetryTimer();
    _clearPrewarmStreams();
    _resolveCurrent();
    _syncTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    _syncTimer();
  }

  void _syncTimer() {
    final pos = _position;
    if (_paused ||
        _focused ||
        _hovered ||
        _reduced ||
        widget.items.length < 2 ||
        _tickerMode?.value.enabled != true ||
        (_lifecycle != null && _lifecycle != AppLifecycleState.resumed) ||
        (pos != null &&
            pos.hasPixels &&
            pos.pixels >= widget.extent - _barHeight)) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(_tick, (_) {
      if (_ticks.value + 1 >= _period) {
        _go(_index + 1);
      } else {
        _ticks.value++;
      }
    });
  }

  void _go(int index) {
    _cancelRetryTimer();
    _clearPrewarmStreams();
    setState(() => _index = index % widget.items.length);
    _ticks.value = 0;
    _timer?.cancel();
    _timer = null;
    _resolveCurrent();
    _syncTimer();
  }

  void _cancelRetryTimer() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void _scheduleRetry(
    _HeroArtEntry entry,
    DateTime retryAfter,
    (String?, String) itemIdentity,
  ) {
    if (!mounted || itemIdentity != _identity(_item)) return;
    if (_retryTimer?.isActive == true) return;
    final remaining = retryAfter.difference(DateTime.now());
    final delay = remaining.isNegative
        ? const Duration(milliseconds: 50)
        : remaining + const Duration(milliseconds: 50);
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      entry.clearRetryCooldown();
      if (!mounted || itemIdentity != _identity(_item)) return;
      setState(() {});
    });
  }

  void _clearPrewarmStreams() {
    for (final (stream, listener) in _prewarmStreams) {
      stream.completer?.addEphemeralErrorListener((_, _) {});
      stream.removeListener(listener);
    }
    _prewarmStreams.clear();
  }

  void _prewarmNextSlide(_HeroArtCache cache, _HomeDecode decode) {
    if (widget.items.length < 2) return;
    final single = widget.stillUrlFor;
    final multi = widget.stillUrlsFor;
    if (single == null && multi == null) return;
    final nextItem = widget.items[(_index + 1) % widget.items.length];
    final nextKey = (
      widget.homeScope,
      widget.stillScope,
      nextItem.siteKey,
      widget.siteName ?? nextItem.siteName,
      nextItem.id,
      nextItem.name,
      nextItem.pic,
      nextItem.year,
      nextItem.doubanId,
      nextItem.typeName,
    );
    final nextEntry = cache.use(nextKey);
    void warmUrls(List<String> urls) {
      if (!mounted || urls.isEmpty) return;
      final provider = nextEntry.provider(
        nextItem,
        decode,
        urls.first,
        widget.imageProviderFor,
      );
      if (provider == null) return;
      final stream = provider.resolve(createLocalImageConfiguration(context));
      late final ImageStreamListener listener;
      void detach() {
        stream.removeListener(listener);
        _prewarmStreams.removeWhere((pair) => identical(pair.$2, listener));
      }
      listener = ImageStreamListener(
        (_, _) => detach(),
        onError: (_, _) => detach(),
      );
      _prewarmStreams.add((stream, listener));
      stream.addListener(listener);
    }

    if (nextEntry.stills case final ready?) {
      warmUrls(ready);
      return;
    }
    final pending = nextEntry.resolve(nextItem, single: single, multi: multi);
    if (pending != null) {
      unawaited(pending.then(warmUrls));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _position?.removeListener(_syncTimer);
    _tickerMode?.removeListener(_syncTimer);
    _timer?.cancel();
    _cancelRetryTimer();
    _clearPrewarmStreams();
    _ticks.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    return SizedBox(
      key: const ValueKey('hero-billboard'),
      height: context.isGlass ? null : widget.extent,
      width: double.infinity,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onFocusChange: (v) {
          _focused = v;
          _syncTimer();
        },
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent && widget.items.length > 1) {
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                event.logicalKey == LogicalKeyboardKey.arrowRight) {
              _go(
                _index +
                    (event.logicalKey == LogicalKeyboardKey.arrowLeft ? -1 : 1),
              );
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: MouseRegion(
          onEnter: (_) {
            _hovered = true;
            _syncTimer();
          },
          onExit: (_) {
            _hovered = false;
            _syncTimer();
          },
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth, stacked = w < 720;
              if (context.isGlass) {
                final resume = _resumeFor(item);
                return _GlassHero(
                  width: w,
                  extent: widget.extent,
                  gutter: widget.gutter,
                  bottom: widget.footerInset,
                  item: item,
                  siteName: widget.siteName,
                  synopsis: _synopsis(item),
                  onTap: () => widget.onItemTap(item),
                  resume: resume,
                  onResume: resume == null ? null : () => widget.onResume!(resume),
                  artwork: LayoutBuilder(
                    builder: (_, bounds) => _art(item, bounds.biggest),
                  ),
                  controls: widget.items.length < 2 ? null : _GlassCarousel(
                    width: w,
                    index: _index,
                    dots: [for (var i = 0; i < widget.items.length; i++) _pip(i, glassWidth: w)],
                    buttons: _buttons(_GlassCarousel.buttonSize(w)),
                  ),
                );
              }
              final h = constraints.maxHeight;
              final bottom = widget.footerInset;
              const top = NetflixHomeView.topBarExtent + AppSpacing.sm;
              final copyRoom = h - top - bottom;
              final scale = MediaQuery.textScalerOf(context);
              // 两行简介只有在片名、元信息和操作都有余量时才展开。
              final wideCopyHeight =
                  184 + 2 * (scale.scale(AppType.body) * 1.6).ceilToDouble();
              final copy = SizedBox(
                key: const ValueKey('hero-copy'),
                width: math.min(520, stacked ? w - 2 * widget.gutter : w * .48),
                child: _copy(
                  item,
                  compact: w <= 960 || copyRoom < wideCopyHeight,
                ),
              );
              final controls = widget.items.length > 1 ? _controls() : null;
              return Stack(
                fit: StackFit.expand,
                children: [
                  _art(item, Size(w, h)),
                  if (posterTagsFor(widget.items)(item) case final tags?)
                    Positioned(top: top, right: widget.gutter, child: tags),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      widget.gutter,
                      top,
                      widget.gutter,
                      bottom,
                    ),
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: stacked
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                copy,
                                if (controls != null) ...[
                                  const SizedBox(height: 12),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: controls,
                                  ),
                                ],
                              ],
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                copy,
                                const SizedBox(width: 16),
                                if (controls != null)
                                  Expanded(
                                    child: Align(
                                      alignment: Alignment.bottomRight,
                                      child: controls,
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _art(VodItem item, Size size) {
    final key = (
      widget.homeScope,
      widget.stillScope,
      item.siteKey,
      widget.siteName ?? item.siteName,
      item.id,
      item.name,
      item.pic,
      item.year,
      item.doubanId,
      item.typeName,
    );
    final route = ModalRoute.of(context);
    final cache = route == null
        ? _localArt
        : (_routeHeroArt[route] ??= _HeroArtCache());
    final entry = cache.use(key);
    final singleLookup = widget.stillUrlFor;
    final multiLookup = widget.stillUrlsFor;
    final create = widget.imageProviderFor;
    final decode = _homeDecodeFor(context, size, cover: true, step: 256);
    final itemIdentity = _identity(item);
    _prewarmNextSlide(cache, decode);
    final artwork = _HomeSlide(
      key: ValueKey(key),
      lookup: entry.resolve(
        item,
        single: singleLookup,
        multi: multiLookup,
        onRetryScheduled: (next) => _scheduleRetry(entry, next, itemIdentity),
      ),
      poster: entry.provider(item, decode, null, create),
      preferred: () => [
        if (singleLookup != null || multiLookup != null)
          for (final url in entry.stills ?? const <String>[])
            if (entry.provider(item, decode, url, create) case final full?)
              (
                full: full,
                preview: entry.previewProvider(item, url, create),
              ),
      ],
      size: size,
      masks: const [],
    );
    return _heroFade(
      KeyedSubtree(key: const ValueKey('hero-artwork'), child: artwork),
    );
  }

  HistoryRecord? _resumeFor(VodItem item) =>
        (item.siteKey ?? '').isEmpty ||
            item.id.isEmpty ||
            item.isFolder ||
            item.action != null ||
            item.siteKey == builtinDoubanSite.key ||
            item.id.startsWith('msearch:')
        ? null
        : widget.resumes
              .where((r) => r.siteKey == item.siteKey && r.vodId == item.id)
              .firstOrNull;

  String _synopsis(VodItem item) {
    final own = _plain(item.content), fetched = _synopses[_identity(item)];
    final synopsis = own.isNotEmpty ? own : _plain(fetched);
    if (synopsis.isNotEmpty) return synopsis;
    return widget.synopsisFor != null && fetched == null ? '' : '暂无剧情简介';
  }

  static const _heroCopyShadows = [
    Shadow(color: Color(0xCC0B0C0F), blurRadius: 6, offset: Offset(0, 1)),
    Shadow(color: Color(0x990B0C0F), blurRadius: 16, offset: Offset(0, 2)),
  ];

  Widget _copy(VodItem item, {required bool compact}) {
    const p = AppPalette.dark;
    final (action, icon) = _itemAction(item, widget.siteName);
    final resume = _resumeFor(item);
    final site = (widget.siteName ?? item.siteName ?? '').trim();
    final score = item.score?.trim() ?? '';
    final meta = _itemMeta(item);
    final copyStyle = TextStyle(
      fontSize: AppType.body,
      height: 1.6,
      color: p.t1,
      shadows: _heroCopyShadows,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '今日焦点',
              style: TextStyle(
                color: AppPalette.dark.ink,
                fontWeight: FontWeight.w600,
                fontSize: AppType.caption,
                letterSpacing: AppType.caption * .14,
                shadows: _heroCopyShadows,
              ),
            ),
            if (item.sourceType == VodSourceType.site && site.isNotEmpty) ...[
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  '来自 $site',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: p.t1,
                    fontSize: AppType.caption,
                    shadows: _heroCopyShadows,
                  ),
                ),
              ),
            ],
          ],
        ),
        SizedBox(height: compact ? AppSpacing.xs : AppSpacing.sm),
        Semantics(
          header: true,
          child: Text(
            item.name,
            key: const ValueKey('hero-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: AppType.display,
              fontWeight: FontWeight.w700,
              height: 1.15,
              letterSpacing: 0,
              color: AppOverlay.foreground,
              shadows: _heroCopyShadows,
            ),
          ),
        ),
        if (score.isNotEmpty || meta.isNotEmpty) ...[
          SizedBox(height: compact ? AppSpacing.xs : AppSpacing.sm),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 24),
            child: Row(
              children: [
                if (score.isNotEmpty) ...[
                  const Icon(
                    Icons.star_rounded,
                    semanticLabel: '评分',
                    size: 14,
                    color: AppOverlay.star,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                ],
                Flexible(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        if (score.isNotEmpty)
                          TextSpan(
                            text: score,
                            style: TextStyle(
                              color: p.t1,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        TextSpan(
                          text: score.isNotEmpty && meta.isNotEmpty
                              ? ' · $meta'
                              : meta,
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppType.label,
                      color: p.t1,
                      fontWeight: FontWeight.w500,
                      fontFeatures: AppType.numbers,
                      shadows: _heroCopyShadows,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        SizedBox(
          width: 500,
          height:
              (MediaQuery.textScalerOf(context).scale(AppType.body) * 1.6)
                  .ceilToDouble() *
              (compact ? 1 : 2),
          child: Text(
            _synopsis(item),
            key: const ValueKey('hero-synopsis'),
            maxLines: compact ? 1 : 2,
            style: copyStyle,
            strutStyle: _homeCardStrut(AppType.body, 1.6),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        SizedBox(height: compact ? AppSpacing.md : 20),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (resume != null) ...[
              Flexible(
                child: _HeroAction(
                  label: '继续播放 ${resume.episodeName}'.trim(),
                  icon: Icons.play_arrow_rounded,
                  onTap: () => widget.onResume!(resume),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: _HeroAction(
                label: resume == null ? action : '详细信息',
                icon: resume == null ? icon : Icons.info_outline_rounded,
                secondary: resume != null,
                onTap: () => widget.onItemTap(item),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _controls() => Wrap(
    key: const ValueKey('hero-controls'),
    alignment: WrapAlignment.end,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.xs,
    children: [
      Wrap(
        key: const ValueKey('hero-thumb-strip'),
        alignment: WrapAlignment.end,
        spacing: AppSpacing.xs,
        children: [for (var i = 0; i < widget.items.length; i++) _pip(i)],
      ),
      Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs),
            child: Text(
              '${_index + 1} / ${widget.items.length}',
              style: TextStyle(
                color: AppPalette.dark.t2,
                fontSize: AppType.caption,
                fontFeatures: AppType.numbers,
              ),
            ),
          ),
          ..._buttons(),
        ],
      ),
    ],
  );

  List<Widget> _buttons([double size = 36]) => [
          _HomeIcon(
            size: size,
            tooltip: _reduced ? '系统已减少动态效果' : (_paused ? '继续轮播' : '暂停轮播'),
            icon: _paused || _reduced
                ? Icons.play_arrow_rounded
                : Icons.pause_rounded,
            over: true,
            onTap: _reduced
                ? null
                : () {
                    setState(() => _paused = !_paused);
                    _syncTimer();
                  },
          ),
          _HomeIcon(
            size: size,
            tooltip: '上一张',
            icon: Icons.chevron_left_rounded,
            over: true,
            onTap: () => _go(_index - 1),
          ),
          _HomeIcon(
            size: size,
            tooltip: '下一张',
            icon: Icons.chevron_right_rounded,
            over: true,
            onTap: () => _go(_index + 1),
          ),
  ];

  Widget _pip(int i, {double? glassWidth}) {
    final active = i == _index;
    final label = '切换到 ${widget.items[i].name}';
    return Semantics(
      key: ValueKey(_identity(widget.items[i])),
      button: true,
      selected: active,
      label: label,
      onTap: () => _go(i),
      excludeSemantics: true,
      child: glassWidth != null
          ? _GlassPip(width: glassWidth, active: active, label: label, onTap: () => _go(i))
          : SizedBox(
        width: active ? 56 : 32,
        height: 32,
        child: Overlay.wrap(
          clipBehavior: Clip.none,
          child: Tooltip(
            message: label,
            excludeFromSemantics: true,
            child: FocusOutline(
              color: AppPalette.dark.focus,
              radius: AppRadii.xs,
              child: InkWell(
                onTap: () => _go(i),
                borderRadius: BorderRadius.circular(AppRadii.xs),
                child: SizedBox(
                  width: active ? 56 : 32,
                  height: 32,
                  child: Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      child: SizedBox(
                        height: 3,
                        width: double.infinity,
                        child: !active
                            ? const ColoredBox(color: AppOverlay.track)
                            : ValueListenableBuilder<int>(
                                valueListenable: _ticks,
                                builder: (_, value, _) =>
                                    LinearProgressIndicator(
                                      value: _reduced ? 1 : value / _period,
                                      backgroundColor: AppOverlay.track,
                                      color: AppOverlay.foreground,
                                      stopIndicatorRadius: 0,
                                    ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroAction extends StatelessWidget {
  const _HeroAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.secondary = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool secondary;

  @override
  Widget build(BuildContext context) => FocusOutline(
    radius: AppRadii.pill,
    color: AppPalette.dark.focus,
    child: TextButton(
      onPressed: onTap,
      style: ButtonStyle(
        animationDuration: Duration.zero,
        minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 24),
        ),
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        side: secondary
            ? const WidgetStatePropertyAll(BorderSide(color: AppOverlay.line))
            : null,
        foregroundColor: WidgetStatePropertyAll(
          secondary ? AppOverlay.foreground : AppOverlay.ink,
        ),
        backgroundColor: WidgetStateProperty.fromMap({
          WidgetState.hovered: secondary
              ? AppOverlay.fillHover
              : AppPalette.dark.accentHover,
          WidgetState.any: secondary ? AppOverlay.fill : AppOverlay.foreground,
        }),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: AppType.title,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
