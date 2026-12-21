part of 'desktop_video_player.dart';

enum _PlayerPage {
  episodes('选集'),
  danmaku('弹幕'),
  picture('画面与音轨'),
  osd('屏显'),
  skip('跳过'),
  info('信息');

  const _PlayerPage(this.label);
  final String label;
}

class _PanelStateNotifier extends ChangeNotifier {
  _PlayerPage? page;
  int? osdPreviewSize;

  void setPage(
    _PlayerPage? value, {
    bool clearOsdPreview = false,
    bool notify = true,
  }) {
    final nextOsd = clearOsdPreview ? null : osdPreviewSize;
    if (page == value && osdPreviewSize == nextOsd) return;
    page = value;
    osdPreviewSize = nextOsd;
    if (notify) notifyListeners();
  }

  void setOsdPreviewSize(int? value, {bool notify = true}) {
    if (osdPreviewSize == value) return;
    osdPreviewSize = value;
    if (notify) notifyListeners();
  }

  void bump() => notifyListeners();
}
final _playerDarkTheme = buildAppTheme(
  brightness: Brightness.dark,
  palette: AppPalette.dark,
);

final _playerGlassThemes = <TargetPlatform, ThemeData>{};

ThemeData _playerTheme(BuildContext context) {
  if (!context.isGlass) return _playerDarkTheme;
  final platform = Theme.of(context).platform;
  return _playerGlassThemes.putIfAbsent(
    platform,
    () => PlayerGlass.theme.copyWith(platform: platform),
  );
}

/// In-player sheet. A focus scope keeps Tab traversal within the open panel;
/// routes for menus and other dialogs still get their own keyboard focus.
class _PlayerPanel extends StatefulWidget {
  const _PlayerPanel({
    required this.page,
    required this.focusGuard,
    required this.focusRevision,
    required this.live,
    required this.focusPageOnOpen,
    required this.onSelect,
    required this.onClose,
    required this.child,
  });

  final _PlayerPage page;
  final PlayerFocusGuard focusGuard;
  final int focusRevision;
  final bool live;
  final bool focusPageOnOpen;
  final ValueChanged<_PlayerPage> onSelect;
  final VoidCallback onClose;
  final Widget child;

  @override
  State<_PlayerPanel> createState() => _PlayerPanelState();
}

class _PlayerPanelState extends State<_PlayerPanel>
    with SingleTickerProviderStateMixin {
  final _tabs = {
    for (final page in _PlayerPage.values)
      page: FocusNode(debugLabel: page.name),
  };
  final _tabScroll = ScrollController();
  late final AnimationController _enterController = AnimationController(
    vsync: this,
    duration: AppMotion.enter,
  );
  late final CurvedAnimation _enterOpacity = CurvedAnimation(
    parent: _enterController,
    curve: AppMotion.ease,
  );
  late final Animation<Offset> _enterSlide = Tween<Offset>(
    begin: const Offset(0.045, 0),
    end: Offset.zero,
  ).animate(_enterOpacity);
  bool _enterStarted = false;
  final _showTabFocus = ValueNotifier<bool>(true);
  Future<void> _requestTabFocus(_PlayerPage page, int revision) async {
    final guard = widget.focusGuard;
    if (!await guard.mayRequestFocus(revision: revision)) return;
    if (mounted &&
        identical(guard, widget.focusGuard) &&
        guard.revision == revision &&
        widget.page == page &&
        widget.focusRevision == revision) {
      _tabs[page]!.requestFocus();
    }
  }

  @override
  void initState() {
    super.initState();
    if (!widget.focusPageOnOpen) {
      final page = widget.page;
      final revision = widget.focusRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_requestTabFocus(page, revision));
      });
    }
  }

  @override
  void didUpdateWidget(covariant _PlayerPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page && !widget.focusPageOnOpen) {
      final page = widget.page;
      final revision = widget.focusRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_requestTabFocus(page, revision));
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_enterStarted) {
      _enterStarted = true;
      final duration = AppMotion.durationOf(context, AppMotion.enter);
      if (duration == Duration.zero) {
        _enterController.value = 1.0;
      } else {
        _enterController
          ..duration = duration
          ..forward();
      }
    }
  }

  @override
  void dispose() {
    _enterOpacity.dispose();
    _enterController.dispose();
    _showTabFocus.dispose();
    for (final node in _tabs.values) {
      node.dispose();
    }
    _tabScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glass = context.isGlass;
    final width = MediaQuery.sizeOf(context).width;
    final radius = glass && width > 560 ? 26.0 : AppRadii.lg;
    return FadeTransition(
      opacity: _enterOpacity,
      child: SlideTransition(
        position: _enterSlide,
        child: RepaintBoundary(
          child: Theme(
            data: _playerTheme(context),
            child: FocusScope(
              autofocus: false,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  widget.onClose();
                  return KeyEventResult.handled;
                }
                if (event is KeyDownEvent && !_showTabFocus.value) {
                  _showTabFocus.value = true;
                }
                return KeyEventResult.ignored;
              },
          child: DecoratedBox(
            decoration: glass
                ? PlayerGlass.lens(
                    radius: radius,
                    tint: width <= 780 ? const Color(0xDC101925) : const Color(0xCE141D26),
                  )
                : BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadii.lg),
                    boxShadow: AppShadows.level3(Brightness.dark),
                  ),
            child: Semantics(
              container: true,
              label: '播放面板',
              child: Material(
                key: const ValueKey('player-panel'),
                type: MaterialType.card,
                color: glass ? Colors.transparent : AppOverlay.panel,
                surfaceTintColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                  side: glass ? BorderSide.none : BorderSide(color: AppPalette.dark.lineStrong),
                  borderRadius: BorderRadius.circular(radius),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.all(1),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: glass
                            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 4)
                            : const EdgeInsets.only(left: 16, right: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: HorizontalScrollArea(
                                controller: _tabScroll,
                                child: SingleChildScrollView(
                                  controller: _tabScroll,
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    spacing: glass ? 2 : 10,
                                    children: [
                                      for (final page in _PlayerPage.values)
                                        _tab(page),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FocusOutline(
                              radius: AppRadii.pill,
                              child: IconButton(
                                tooltip: '关闭播放面板（Esc）',
                                onPressed: widget.onClose,
                                style: _playerIconStyle(const Size.square(32), glass: glass),
                                icon: const Icon(Icons.close_rounded, size: 18),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      Expanded(
                        child: RepaintBoundary(
                          child: KeyedSubtree(
                            key: ValueKey(widget.page),
                            // Keep slider portals under the panel's entry opacity so
                            // their semantics cannot precede the slider anchors.
                            child: switch (widget.page) {
                              _PlayerPage.danmaku || _PlayerPage.picture =>
                                Overlay.wrap(
                                  clipBehavior: Clip.none,
                                  child: widget.child,
                                ),
                              _ => widget.child,
                            },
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
    );
  }

  Widget _tab(_PlayerPage page) {
    const palette = AppPalette.dark;
    final glass = context.isGlass;
    final selected = page == widget.page;
    final focusNode = _tabs[page]!;
    final label = widget.live && page == _PlayerPage.episodes
        ? '频道'
        : page.label;
    return Semantics(
      selected: selected,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          Listener(
            onPointerDown: (_) {
              if (_showTabFocus.value) _showTabFocus.value = false;
            },
            child: TextButton(
              key: ValueKey('player-panel-tab-${page.name}'),
              focusNode: focusNode,
              onPressed: () {
                unawaited(_requestTabFocus(page, widget.focusGuard.revision));
                widget.onSelect(page);
              },
              style:
                  TextButton.styleFrom(
                    animationDuration: AppMotion.hover,
                    backgroundColor: Colors.transparent,
                    overlayColor: Colors.transparent,
                    splashFactory: NoSplash.splashFactory,
                    // 主题 baseButton 是 StadiumBorder + focused 描边：不压掉时
                    // 焦点态会在文字周围画一圈药丸外框（看起来像圆底）。
                    shape: glass ? const StadiumBorder() : const RoundedRectangleBorder(),
                    side: BorderSide.none,
                    padding: glass ? const EdgeInsets.symmetric(horizontal: 9) : EdgeInsets.zero,
                    minimumSize: const Size(24, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.standard,
                    textStyle: TextStyle(
                      fontFamily: glass ? AppType.family : null,
                      fontFamilyFallback: glass ? AppType.fallback : null,
                      fontSize: glass ? 13 : AppType.label,
                      // 选中只加下方短横，字重固定，避免宽度/字形跳动。
                      fontWeight: FontWeight.w600,
                    ),
                  ).copyWith(
                    backgroundBuilder: glass
                        ? (_, states, child) => Stack(
                            alignment: Alignment.center,
                            children: [
                              if (selected || states.contains(WidgetState.hovered))
                                Positioned.fill(
                                  top: 6,
                                  bottom: 6,
                                  child: DecoratedBox(
                                    decoration: PlayerGlass.chip(
                                      selected: selected,
                                      hovered: states.contains(WidgetState.hovered),
                                    ),
                                  ),
                                ),
                              child!,
                            ],
                          )
                        : null,
                    foregroundColor: WidgetStateProperty.fromMap({
                      WidgetState.hovered: glass ? PlayerGlass.text : palette.t1,
                      WidgetState.any: glass
                          ? (selected ? PlayerGlass.selectedText : PlayerGlass.muted)
                          : selected ? palette.t1 : palette.t2,
                    }),
                  ),
              child: Text(label, maxLines: 1),
            ),
          ),
          Positioned(
            bottom: 0,
            child: IgnorePointer(
              child: ListenableBuilder(
                listenable: Listenable.merge([focusNode, _showTabFocus]),
                builder: (context, _) {
                  final focused =
                      _showTabFocus.value && focusNode.hasPrimaryFocus;
                  if ((!selected || glass) && !focused) {
                    return const SizedBox.shrink();
                  }
                  return SizedBox(
                    width: focused ? 26 : 20,
                    height: focused ? 3 : 2,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: context.isGlass ? PlayerGlass.mint : selected ? palette.ink : palette.t1,
                        borderRadius: BorderRadius.circular(AppRadii.hairline),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _scrollPanel(List<Widget> children, {Key? key}) => SingleChildScrollView(
  key: key,
  primary: false,
  padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: children,
  ),
);

Widget _buildPanelPage(_DesktopVideoPlayerState player) =>
    switch (player._panelPage) {
      _PlayerPage.episodes => _buildSelectionPage(player),
      _PlayerPage.danmaku => _buildDanmakuPage(player),
      _PlayerPage.picture => player._buildPicturePage(),
      _PlayerPage.osd => player._buildOsdPage(),
      _PlayerPage.skip => _buildSkipPage(player),
      _PlayerPage.info => _buildInfoPage(player),
      null => const SizedBox.shrink(),
    };

extension _PlayerOsdPanel on _DesktopVideoPlayerState {
  CornerOsdSettings get _previewOsd {
    final size = _osdPreviewSize;
    return size == null || _panelPage != _PlayerPage.osd
        ? widget.cornerOsd
        : widget.cornerOsd.withFontSize(size);
  }

  Future<void> _changeOsd(
    CornerOsdSettings Function(CornerOsdSettings) change,
  ) async {
    final repository = ref.read(settingsRepositoryProvider);
    final current = repository.playerSettings;
    try {
      await repository.updatePlayerSettings(
        current.copyWith(cornerOsd: change(current.cornerOsd)),
      );
    } catch (_) {
      if (mounted) showAppMessage('屏显设置保存失败', type: AppMessageType.warning);
    }
  }

  Widget _buildOsdPage() {
    final osd = _previewOsd;
    return _scrollPanel([
      SwitchListTile(
        key: const ValueKey('player-osd-enabled'),
        dense: true,
        title: const Text('四角屏显'),
        value: osd.enabled,
        onChanged: (value) => _changeOsd((s) => s.withEnabled(value)),
      ),
      if (osd.enabled) ...[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              const Expanded(child: Text('屏显字号')),
              Text('${osd.fontSize}'),
              IconButton(
                tooltip: '重置屏显字号',
                onPressed: () => _changeOsd(
                  (s) => s.withFontSize(CornerOsdSettings.defaults.fontSize),
                ),
                icon: const Icon(Icons.restart_alt_rounded),
              ),
            ],
          ),
        ),
        Semantics(
          label: '屏显字号',
          child: Slider(
            key: const ValueKey('player-osd-size'),
            min: CornerOsdSettings.minFontSize.toDouble(),
            max: CornerOsdSettings.maxFontSize.toDouble(),
            divisions: CornerOsdSettings.maxFontSize - CornerOsdSettings.minFontSize,
            value: osd.fontSize.toDouble(),
            semanticFormatterCallback: (v) => '${v.round()}',
            onChanged: (value) => _previewOsdSize(value.round()),
            onChangeEnd: (value) {
              _previewOsdSize(null);
              unawaited(_changeOsd((s) => s.withFontSize(value.round())));
            },
          ),
        ),
        const Divider(height: 1),
        _panelSection('显示位置'),
        for (final field in OsdField.values)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Row(
              children: [
                Expanded(child: Text(field.label, style: const TextStyle(fontSize: AppType.label))),
                SettingsSelect<OsdCorner>(
                  controlKey: ValueKey('player-osd-${field.name}'),
                  label: field.label,
                  width: 112,
                  value: osd.cornerOf(field),
                  options: {for (final corner in OsdCorner.values) corner: corner.label},
                  onChanged: (corner) => _changeOsd((s) => s.withCorner(field, corner)),
                ),
              ],
            ),
          ),
      ],
    ], key: const ValueKey('player-osd-panel'));
  }
}

String? _currentLine(DesktopVideoPlayer widget) {
  for (final line
      in widget.episodeListNav?.lines ?? const <PlayerLineChoice>[]) {
    if (line.current) return line.name;
  }
  for (final line in widget.lineNav?.options ?? const <PlayerLineOption>[]) {
    if (line.current) return line.name;
  }
  if (widget.qualityNav?.label == '线路') return widget.qualityNav?.currentName;
  final episodes = widget.episodeListNav;
  return episodes?.browsingPlayingLine == true ? episodes?.lineName : null;
}

String? _currentQuality(DesktopVideoPlayer widget) {
  final nav = widget.qualityNav;
  if (nav != null && nav.label != '线路') return nav.currentName;
  final spec = widget.playerEngine.currentSpec;
  if (nav?.label == '线路' ||
      spec == null ||
      spec.qualityIndex < 0 ||
      spec.qualityIndex >= spec.qualities.length) {
    return null;
  }
  return spec.qualities[spec.qualityIndex].name;
}

String? _currentSource(DesktopVideoPlayer widget) {
  final name = widget.playbackSourceName?.trim();
  return name == null || name.isEmpty ? null : name;
}

Widget _buildHeaderPlaybackFacts(_DesktopVideoPlayerState player) {
  final widget = player.widget;
  final engine = widget.playerEngine;
  final status = engine.status;
  final native = widget.embeddedPlayback?.value;
  final ready =
      native == null &&
      engine.currentSpec != null &&
      (status == PlaybackStatus.playing ||
          status == PlaybackStatus.paused ||
          status == PlaybackStatus.buffering);
  return _HeaderPlaybackFacts(
    key: ValueKey((engine, engine.currentSpec, ready)),
    engine: ready ? engine : null,
    line: _currentLine(widget),
    quality: _currentQuality(widget),
    fallback: native?.backend.label ?? widget.playerInfoLabel,
    source: _currentSource(widget),
  );
}

class _HeaderPlaybackFacts extends StatefulWidget {
  const _HeaderPlaybackFacts({
    super.key,
    required this.engine,
    this.line,
    this.quality,
    this.fallback,
    this.source,
  });

  final MpvPlayerEngine? engine;
  final String? line, quality, fallback, source;

  @override
  State<_HeaderPlaybackFacts> createState() => _HeaderPlaybackFactsState();
}

class _HeaderPlaybackFactsState extends State<_HeaderPlaybackFacts> {
  @override
  Widget build(BuildContext context) => PlaybackDecodeLabel(
    engine: widget.engine,
    builder: (decode) {
      final facts =
          [
                widget.line,
                widget.quality,
                decode ?? widget.fallback,
                widget.source,
              ]
              .whereType<String>()
              .where((value) => value.trim().isNotEmpty)
              .join(' · ');
      if (facts.isEmpty) return const SizedBox.shrink();
      return Tooltip(
        message: facts,
        excludeFromSemantics: true,
        child: Text(
          facts,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: context.isGlass ? const Color(0xFFE2E8F1) : AppPalette.dark.t2,
            fontSize: AppType.caption,
            shadows: const [
              Shadow(
                color: AppOverlay.ink,
                blurRadius: 2,
                offset: Offset(0, 1),
              ),
            ],
          ),
        ),
      );
    },
  );
}

Widget _panelToggleRow(
  String label,
  bool enabled,
  ValueChanged<bool>? onChanged,
) => SwitchListTile(
  dense: true,
  title: Text(label),
  value: enabled,
  onChanged: onChanged,
);

Widget _buildSelectionPage(_DesktopVideoPlayerState player) {
  final widget = player.widget;
  final channels = widget.liveChannels;
  if (channels != null && channels.isNotEmpty) {
    return LiveChannelPage(
      channels: channels,
      currentIndex: widget.liveCurrentIndex,
      favoriteKeys: widget.liveFavoriteKeys,
      open: true,
      inline: true,
      focusOnOpen: player._focusEpisodePage,
      focusGuard: player._focusGuard,
      focusRevision: player._panelFocusRevision,
      onSelect: (index) {
        widget.onLiveSelect?.call(index);
        player._closePanel();
      },
      onManage: widget.onLiveManage ?? () {},
      onRequestClose: () => player._closePanel(restoreFocus: true),
    );
  }
  if (player._isLiveMode) return const Center(child: Text('当前直播没有频道目录'));

  final episodeNav = widget.episodeNav;
  final list = widget.episodeListNav;
  final line = widget.lineNav;
  final auto = widget.autoPlayNextEpisode;
  final footerRows = <Widget>[
    if (episodeNav != null)
      Tooltip(
        message:
            '上一集 (${player._shortcutLabel(PlayerShortcutAction.previousEpisode)})',
        child: player._panelActionRow(
          icon: Icons.skip_previous_rounded,
          label: '上一集',
          enabled: episodeNav.canPrev && !episodeNav.switching,
          onTap: () {
            player._closePanel();
            player._handlePrevEpisode();
          },
        ),
      ),
    if (auto != null)
      _panelToggleRow('播完自动下一集', auto, widget.onAutoPlayNextEpisodeChanged),
  ];
  if (list != null) {
    return EpisodeDrawerLayer.page(
      nav: list,
      descending: player._episodesDescending,
      onToggleOrder: list.episodes.length > 1
          ? player._toggleEpisodeOrder
          : null,
      onClose: () => player._closePanel(restoreFocus: true),
      focusOnOpen: player._focusEpisodePage,
      focusGuard: player._focusGuard,
      focusRevision: player._panelFocusRevision,
      footer: footerRows.isEmpty
          ? null
          : Column(mainAxisSize: MainAxisSize.min, children: footerRows),
    );
  }
  return _scrollPanel([
    if (line != null && line.options.length > 1) ...[
      player._panelSection('线路'),
      for (final option in line.options)
        player._panelActionRow(
          icon: option.current
              ? Icons.check_circle_rounded
              : Icons.swap_horiz_rounded,
          label: option.name,
          value: option.current ? '当前线路' : (option.unavailable ? '已失败' : null),
          enabled: !line.busy && !option.current && !option.unavailable,
          selected: option.current,
          onTap: () {
            player._closePanel();
            line.onSelect(option.index);
          },
        ),
    ] else
      player._panelSection('当前没有可切换的分集或线路'),
    ...footerRows,
  ]);
}

Widget _buildDanmakuPage(_DesktopVideoPlayerState player) {
  final live = player.widget.liveDanmakuNav;
  final vod = player.widget.danmakuNav;
  if (live == null && vod == null) {
    if (player._isLiveMode || player._hasLiveChannels) {
      return const Center(child: Text('当前没有弹幕来源'));
    }
    final onConfigure = player.widget.onConfigureDanmaku;
    return _scrollPanel([
      player._panelRow(
        icon: Icons.subtitles_outlined,
        label: '弹幕内核',
        value: '已内置',
        trailing: const SizedBox.shrink(),
      ),
      player._panelSection('当前没有弹幕来源'),
      if (onConfigure != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.md,
            0,
          ),
          child: OutlinedButton.icon(
            key: const ValueKey('player-danmaku-configure'),
            icon: const Icon(Icons.settings_outlined, size: 18),
            onPressed: onConfigure,
            label: const Text('配置弹幕服务'),
          ),
        ),
    ]);
  }
  Widget render(bool enabled, DanmakuSettings settings, String status) {
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (enabled) player._panelSection(status),
        if (player._hasDanmakuSearch)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: OutlinedButton.icon(
              key: const ValueKey('player-danmaku-search'),
              icon: const Icon(Icons.manage_search_rounded, size: 18),
              onPressed: player._openDanmakuSearch,
              label: const Text('搜索弹幕'),
            ),
          ),
      ],
    );
    final onSettingsChanged = live?.onSettingsChanged ?? vod?.onSettingsChanged;
    if (onSettingsChanged == null) {
      return _scrollPanel([
        _panelToggleRow(
          '本次播放显示弹幕',
          enabled,
          (_) => player._handleToggleDanmaku(),
        ),
        details,
      ]);
    }
    return _scrollPanel([
      DanmakuSettingsPanel(
        key: const ValueKey('danmaku-settings-drawer'),
        inline: true,
        header: details,
        onEditWords: () => showDanmakuBlocklist(player.context, player.ref.read(settingsRepositoryProvider)),
        initial: settings,
        enabled: enabled,
        onChanged: onSettingsChanged,
        onToggle: player._handleToggleDanmaku,
        showSourceSelector: live == null,
        scrollingOnly: live != null,
      ),
    ]);
  }

  if (live != null) {
    return ListenableBuilder(
      listenable: Listenable.merge([live.enabled, live.settings, live.state]),
      builder: (_, _) => render(
        live.enabled.value,
        live.settings.value,
        player._liveDanmakuStatusLabel(live),
      ),
    );
  }
  return ValueListenableBuilder<DanmakuState>(
    valueListenable: vod!.state,
    builder: (_, state, _) => render(vod.enabled, vod.settings, state.label),
  );
}

Widget _buildSkipPage(_DesktopVideoPlayerState player) {
  final widget = player.widget;
  final nav = widget.skipNav;
  final settings = widget.introSettings;
  if (player._isLiveMode) return const Center(child: Text('直播没有片头片尾'));
  final showAds = canAnalyzeHlsAds(widget.playerEngine.currentSpec);
  if (!showAds && nav == null && settings == null) {
    return const Center(child: Text('当前播放没有可编辑的跳过点'));
  }
  final busy = player._skipEditBusy;
  return _scrollPanel([
    if (showAds) ...[
      player._panelSection('HLS 广告'),
      HlsAdPanel(engine: widget.playerEngine),
    ],
    if (nav != null) ...[
      _panelToggleRow('自动跳过片头片尾', nav.enabled, nav.onEnabledChanged),
      for (final ending in [false, true])
        Row(
          children: [
            Expanded(
              child: Tooltip(
                message: '设为当前位置',
                child: player._panelActionRow(
                  icon: ending
                      ? Icons.skip_previous_rounded
                      : Icons.skip_next_rounded,
                  label: ending ? '片尾' : '片头',
                  value: player._skipLabel(
                    ending ? nav.endingMs : nav.openingMs,
                    '未设置',
                  ),
                  enabled: !busy,
                  onTap: ending
                      ? player._handleEndingSkip
                      : player._handleOpeningSkip,
                ),
              ),
            ),
            if ((ending ? nav.endingMs : nav.openingMs) > 0)
              player._buildPanelClearButton(
                tooltip: ending ? '清除片尾' : '清除片头',
                onPressed: busy
                    ? null
                    : ending
                    ? player._handleClearEndingSkip
                    : player._handleClearOpeningSkip,
              ),
            const SizedBox(width: AppSpacing.sm),
          ],
        ),
    ],
    if (settings != null) ...[
      const Divider(height: 24),
      _IntroDbPanel(
        key: ObjectKey(settings),
        settings: settings,
        playback: player._intro,
        opening: player._localOpening,
        ending: player._localEnding,
        embedded: player._usingEmbedded,
        onSeek: (duration) => unawaited(widget.playerEngine.seek(duration)),
      ),
    ],
  ]);
}

Widget _buildInfoPage(_DesktopVideoPlayerState player) {
  final widget = player.widget;
  final source = _currentSource(widget);
  final line = _currentLine(widget);
  final quality = _currentQuality(widget);
  final refresh = widget.refreshNav;
  final replay = widget.replayNav;
  final external = player._canShowExternalPlayer ? widget.externalNav : null;
  final reset = widget.resetNav;
  return _scrollPanel([
    PlaybackInfoOverlay(
      key: ValueKey((widget.playerEngine, widget.embeddedPlayback)),
      engine: widget.playerEngine,
      embeddedPlayback: widget.embeddedPlayback,
      inline: true,
      facts: [
        if (widget.playerEngine.currentSpec?.title case final title?)
          ('影片', title),
        if (source != null) ('来源', source),
        if (line != null) ('线路', line),
        if (quality != null) ('清晰度', quality),
        if (widget.embeddedPlayback?.value?.backend.label ??
                widget.playerInfoLabel
            case final backend?)
          ('播放器', backend),
      ],
    ),
    _panelToggleRow(
      '在画面显示播放信息',
      player._showPlaybackInfo,
      player._setPlaybackInfoVisible,
    ),
    const Divider(height: 1),
    if (refresh != null)
      player._panelActionRow(
        icon: Icons.refresh_rounded,
        label: '刷新',
        value: refresh.busy ? '刷新中…' : null,
        enabled: !refresh.busy,
        onTap: () {
          player._closePanel();
          player._handleRefresh();
        },
      ),
    if (replay != null)
      player._panelActionRow(
        icon: Icons.replay_rounded,
        label: '重播（从头开始）',
        enabled: !replay.busy,
        onTap: () {
          player._closePanel();
          player._handleReplay();
        },
      ),
    if (external != null)
      KeyedSubtree(
        key: const ValueKey('player-external-launch'),
        child: player._panelActionRow(
          icon: Icons.open_in_new_rounded,
          label: external.busy ? '正在打开外部播放器…' : '外部播放器',
          value: external.statusText,
          enabled: external.enabled && !external.busy,
          trailing: external.busy
              ? const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
          onTap: player._launchExternalPlayer,
        ),
      ),
    if ((player._canShowSourceActions ? widget.sourceSwitchNav : null)
        case final nav?)
      PlayerSourceSwitchActions(nav: nav, onPlayerChrome: true),
    if (reset != null)
      player._panelActionRow(
        icon: Icons.restart_alt_rounded,
        label: '重置播放器数据',
        danger: true,
        enabled: reset.enabled,
        onTap: () {
          player._closePanel();
          unawaited(player._confirmReset());
        },
      ),
  ]);
}

class _IntroDbPanel extends StatefulWidget {
  const _IntroDbPanel({
    super.key,
    required this.settings,
    required this.playback,
    required this.opening,
    required this.ending,
    required this.embedded,
    required this.onSeek,
  });

  final SettingsRepository settings;
  final IntroPlayback? playback;
  final int opening, ending;
  final bool embedded;
  final ValueChanged<Duration> onSeek;

  @override
  State<_IntroDbPanel> createState() => _IntroDbPanelState();
}
class _IntroDbPanelState extends State<_IntroDbPanel> {
  late final _skip = widget.settings.playSkipPreferencesStream;
  late final _history = widget.settings.historyPreferencesStream;

  Future<void> _change(bool selected, [SegmentCategory? category]) async {
    try {
      await widget.settings.updateIntroDb(selected, category: category?.key);
    } catch (_) {
      if (mounted) showAppMessage('TheIntroDB 设置未保存', type: AppMessageType.error);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: _history,
    builder: (_, _) => StreamBuilder(
      stream: _skip,
      builder: (_, _) => _content(context),
    ),
  );

  Widget _content(BuildContext context) {
    final settings = widget.settings;
    final prefs = settings.playSkipPreferences;
    final playback = widget.playback;
    final enabled = prefs.introDbEnabled && !settings.playSkipReadFailed;
    final segments = playback?.visible(
        opening: widget.opening, ending: widget.ending) ?? const [];
    String status() {
      if (settings.playSkipReadFailed || settings.historyReadFailed) return '偏好读取失败，已暂停查询';
      if (settings.historyPreferences.incognito) return '无痕模式下不查询';
      if (!enabled) return '开启后匿名查询片段';
      if (widget.embedded) return '当前播放方式不支持在线片段';
      if (playback == null || playback.engine.currentSpec?.introMedia == null) return '未确认影片或季集编号，未查询';
      if (playback.engine.hlsAds.activeSplice != null) return '当前时间轴已裁剪，未使用在线片段';
      if (playback.engine.duration <= Duration.zero) return '正在等待视频时长…';
      if (playback.loading) return '正在匹配片段…';
      return segments.isEmpty ? '当前版本暂无可用的在线片段' : '已匹配 ${segments.length} 个片段';
    }
    final palette = context.palette;
    final glass = context.isGlass;
    final hint = TextStyle(color: palette.textSub, fontSize: AppType.caption);
    final showOptions = enabled &&
        !settings.historyPreferences.incognito &&
        !settings.historyReadFailed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const ValueKey('player-introdb'),
          dense: true,
          title: const Text('TheIntroDB 在线片段'),
          subtitle: Text(status(), style: hint),
          value: enabled,
          onChanged: settings.playSkipReadFailed ? null : _change,
        ),
        AnimatedSize(
          duration: AppMotion.durationOf(context, AppMotion.fast),
          curve: AppMotion.ease,
          alignment: Alignment.topCenter,
          child: !showOptions
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.xs,
                    AppSpacing.lg,
                    AppSpacing.sm,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('选中后自动跳过，未选中只提示', style: hint),
                      const SizedBox(height: AppSpacing.sm),
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.sm,
                        children: [
                          for (final category in PlaySkipPreferences.introDbCategories)
                            Builder(builder: (context) {
                              final selected = prefs.introDbAuto.contains(category);
                              return FilterChip(
                                key: ValueKey('player-introdb-auto-${category.key}'),
                                label: Text(
                                  category.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                visualDensity: VisualDensity.compact,
                                shape: const StadiumBorder(),
                                side: BorderSide(
                                  color: selected
                                      ? palette.selectionOutline
                                      : (glass ? PlayerGlass.line : palette.borderSubtle),
                                ),
                                backgroundColor: glass ? PlayerGlass.wash : palette.s2,
                                selectedColor: palette.selectionFill,
                                checkmarkColor: palette.selectionInk,
                                labelStyle: TextStyle(
                                  fontSize: AppType.caption,
                                  color: selected ? palette.selectionInk : palette.t2,
                                ),
                                selected: selected,
                                onSelected: (value) => _change(value, category),
                              );
                            }),
                        ],
                      ),
                      if (!widget.embedded && segments.isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.lg),
                        Text(
                          '已匹配片段',
                          style: TextStyle(
                            color: palette.textDim,
                            fontSize: AppType.caption,
                            letterSpacing: 0.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        for (final s in segments)
                          InkWell(
                            key: ValueKey('player-introdb-seg-${s.id}'),
                            borderRadius: BorderRadius.circular(AppRadii.xs),
                            onTap: () => widget.onSeek(Duration(milliseconds: s.startMs)),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm,
                                vertical: AppSpacing.sm,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.fast_forward_rounded,
                                    size: 18,
                                    color: SegmentColors.of(s.category, s.action),
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  Expanded(
                                    child: Text(
                                      s.category.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: palette.playerText,
                                        fontSize: AppType.label,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  Text(
                                    '${formatSegmentTime(s.startMs)}–${formatSegmentTime(s.endMs)}',
                                    style: hint.copyWith(fontFeatures: AppType.numbers),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}
