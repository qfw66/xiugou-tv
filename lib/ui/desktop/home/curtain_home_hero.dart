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
    required this.synopsisFor,
    this.onArtworkFrame,
    this.onTitleBarArtwork,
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
  final void Function(ImageInfo? frame, Size viewport)? onArtworkFrame;
  final void Function(ImageInfo?, Size, Alignment, List<Gradient>)?
  onTitleBarArtwork;
  final Future<String?> Function(VodItem)? stillUrlFor, synopsisFor;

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
  bool _paused = false, _hovered = false, _focused = false, _reduced = false;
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
    _syncTimer();
  }

  @override
  void didUpdateWidget(_HeroBillboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = _identity(oldWidget.items[_index]);
    final next = widget.items.indexWhere((v) => _identity(v) == old);
    _index = next < 0 ? 0 : next;
    if (next < 0) _ticks.value = 0;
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
            pos.pixels >= widget.extent - NetflixHomeView.topBarExtent)) {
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
    widget.onArtworkFrame?.call(null, Size.zero);
    widget.onTitleBarArtwork?.call(null, Size.zero, Alignment.center, const []);
    setState(() => _index = index % widget.items.length);
    _ticks.value = 0;
    _timer?.cancel();
    _timer = null;
    _resolveCurrent();
    _syncTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _position?.removeListener(_syncTimer);
    _tickerMode?.removeListener(_syncTimer);
    _timer?.cancel();
    _ticks.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    return SizedBox(
      key: const ValueKey('hero-billboard'),
      height: widget.extent,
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
                  _art(item, Size(w, h), stacked: stacked),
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

  Widget _art(VodItem item, Size size, {required bool stacked}) {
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
    final lookup = widget.stillUrlFor;
    final create = widget.imageProviderFor;
    final decode = _homeDecodeFor(context, size, cover: true, step: 256);
    final bg = AppPalette.dark.bg;
    final pageBg = context.palette.bg;
    final clear = bg.withValues(alpha: 0);
    final fadeStart = 1 - (widget.footerInset - AppSpacing.xs) / size.height;
    final masks = <Gradient>[];
    Widget shade(
      String key,
      Alignment from,
      Alignment to,
      List<double> stops,
      List<Color> colors,
    ) {
      final gradient = LinearGradient(
        begin: from,
        end: to,
        stops: stops,
        colors: colors,
      );
      masks.add(gradient);
      return DecoratedBox(
        key: ValueKey(key),
        decoration: BoxDecoration(gradient: gradient),
      );
    }

    final artwork = AnimatedSwitcher(
      duration: AppMotion.durationOf(context, AppMotion.slow),
      child: FutureBuilder<String?>(
        key: ValueKey(key),
        future: entry.resolve(item, lookup),
        builder: (context, snapshot) {
          final url = lookup == null ? null : entry.still;
          return SizedBox.expand(
            child: _Artwork(
              title: item.name,
              image: entry.provider(item, decode, null, create),
              preferredImage: url == null || url.isEmpty
                  ? null
                  : entry.provider(item, decode, url, create),
              hero: true,
              onHeroFrame: (frame, alignment) {
                widget.onArtworkFrame?.call(frame, size);
                widget.onTitleBarArtwork?.call(frame, size, alignment, masks);
              },
              waitingForPreferred:
                  lookup != null &&
                  entry.still == null &&
                  snapshot.connectionState == ConnectionState.waiting,
            ),
          );
        },
      ),
    );
    return IgnorePointer(
      child: Stack(
        key: const ValueKey('hero-artwork'),
        fit: StackFit.expand,
        children: [
          ClipRect(
            clipper: const _HeroArtClip(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: AppOverlay.ink),
                artwork,
                shade(
                  'hero-side-scrim',
                  Alignment.centerLeft,
                  Alignment.centerRight,
                  const [0, .28, .60],
                  [
                    bg.withValues(alpha: stacked ? .36 : .68),
                    bg.withValues(alpha: .26),
                    clear,
                  ],
                ),
                shade(
                  'hero-top-scrim',
                  Alignment.topCenter,
                  Alignment.bottomCenter,
                  [0, math.min(.30, 116 / size.height)],
                  [bg.withValues(alpha: .76), clear],
                ),
                shade(
                  'hero-bottom-scrim',
                  Alignment.topCenter,
                  Alignment.bottomCenter,
                  [stacked ? .36 : .44, .78, fadeStart],
                  [clear, bg.withValues(alpha: .83), bg],
                ),
              ],
            ),
          ),
          shade(
            'hero-page-fade',
            Alignment.topCenter,
            Alignment.bottomCenter,
            [fadeStart, 1 - 2 / size.height],
            [pageBg.withValues(alpha: 0), pageBg],
          ),
        ],
      ),
    );
  }

  Widget _copy(VodItem item, {required bool compact}) {
    const p = AppPalette.dark;
    final (action, icon) = _itemAction(item, widget.siteName);
    final resume =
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
    final site = (widget.siteName ?? item.siteName ?? '').trim();
    final score = item.score?.trim() ?? '';
    final meta = _itemMeta(item);
    final own = _plain(item.content), fetched = _synopses[_identity(item)];
    final synopsis = own.isNotEmpty ? own : _plain(fetched);
    final copyStyle = TextStyle(
      fontSize: AppType.body,
      height: 1.6,
      color: p.t2,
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
              ),
            ),
            if (site.isNotEmpty) ...[
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  '来自 $site',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.t2, fontSize: AppType.caption),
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
                      color: p.t2,
                      fontWeight: FontWeight.w500,
                      fontFeatures: AppType.numbers,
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
            synopsis.isNotEmpty
                ? synopsis
                : (widget.synopsisFor != null && fetched == null
                      ? ''
                      : '暂无剧情简介'),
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
          _HomeIcon(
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
            tooltip: '上一张',
            icon: Icons.chevron_left_rounded,
            over: true,
            onTap: () => _go(_index - 1),
          ),
          _HomeIcon(
            tooltip: '下一张',
            icon: Icons.chevron_right_rounded,
            over: true,
            onTap: () => _go(_index + 1),
          ),
        ],
      ),
    ],
  );

  Widget _pip(int i) {
    final active = i == _index;
    final label = '切换到 ${widget.items[i].name}';
    return Semantics(
      key: ValueKey(_identity(widget.items[i])),
      button: true,
      selected: active,
      label: label,
      onTap: () => _go(i),
      excludeSemantics: true,
      child: SizedBox(
        width: active ? 56 : 28,
        height: 24,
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
                  width: active ? 56 : 28,
                  height: 24,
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
