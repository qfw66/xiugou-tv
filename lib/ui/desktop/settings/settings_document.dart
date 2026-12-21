part of 'settings_page.dart';

class _SettingsDocument extends StatefulWidget {
  const _SettingsDocument({
    super.key,
    required this.compact,
    required this.visible,
    required this.initialSection,
    this.openRequestId = 0,
    required this.sections,
    required this.active,
    required this.onSectionChanged,
    this.onAllSectionsMounted,
  });
  final bool compact;
  final bool visible;
  final SettingsSection? initialSection;
  final int openRequestId;
  final Map<SettingsSection, Widget> sections;
  final ValueNotifier<SettingsSection> active;
  final ValueChanged<SettingsSection>? onSectionChanged;
  final VoidCallback? onAllSectionsMounted;
  @override
  State<_SettingsDocument> createState() => _SettingsDocumentState();
}

class _SettingsDocumentState extends State<_SettingsDocument> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _anchors = {
    for (final section in SettingsSection.values) section: GlobalKey(),
  };
  final _headers = {
    for (final section in SettingsSection.values) section: GlobalKey(),
  };
  final _headings = {
    for (final section in SettingsSection.values)
      section: FocusNode(debugLabel: 'Settings: ${section.name}'),
  };
  int _request = 0;
  bool _opening = false;
  bool _syncScheduled = false;
  bool _mountScheduled = false;
  bool _allMountedReported = false;
  bool _allMountedRequested = false;
  final _mountedSections = <SettingsSection>{};
  final _activatedControls = <SettingsSection>{};
  (SettingsSection, double)? _alignedAnchor;

  SettingsSection get _initialTarget {
    final requested = widget.initialSection;
    if (requested != null && widget.sections.containsKey(requested)) {
      return requested;
    }
    return widget.sections.keys.first;
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_scheduleSync);
    final initial = _initialTarget;
    _mountedSections.add(initial);
    _activatedControls.add(initial);
    if (widget.visible) {
      _openFromHost(initial);
      _scheduleNextSectionMount();
    }
  }

  void mountAllSections() {
    _allMountedRequested = true;
    var added = false;
    for (final section in widget.sections.keys) {
      if (_mountedSections.add(section)) added = true;
    }
    if (added && mounted) setState(() {});
    _reportAllMountedIfReady();
  }
  void _scheduleNextSectionMount() {
    if (_mountScheduled || !widget.visible) return;
    final ordered = widget.sections.keys.toList(growable: false);
    if (ordered.every(_mountedSections.contains)) {
      _reportAllMountedIfReady();
      return;
    }
    _mountScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _mountScheduled = false;
      if (!mounted || !widget.visible) return;
      final next = _pickNextUnmountedSection();
      if (next == null) {
        _reportAllMountedIfReady();
        return;
      }
      setState(() => _mountedSections.add(next));
      _scheduleNextSectionMount();
    });
  }

  SettingsSection? _pickNextUnmountedSection() {
    final ordered = widget.sections.keys.toList(growable: false);
    final anchorIndex = ordered.indexOf(widget.active.value);
    final pivot = anchorIndex < 0 ? 0 : anchorIndex;
    SettingsSection? best;
    var bestDistance = 1 << 20;
    for (var i = 0; i < ordered.length; i++) {
      final candidate = ordered[i];
      if (_mountedSections.contains(candidate)) continue;
      final distance = (i - pivot).abs();
      if (distance < bestDistance) {
        bestDistance = distance;
        best = candidate;
      }
    }
    return best;
  }

  void _reportAllMountedIfReady() {
    if (_allMountedReported) return;
    if (widget.sections.keys.every(_mountedSections.contains)) {
      _allMountedReported = true;
      widget.onAllSectionsMounted?.call();
    }
  }

  @override
  void didUpdateWidget(covariant _SettingsDocument oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_allMountedRequested) {
      _mountedSections.addAll(widget.sections.keys);
    }
    if (!widget.visible) {
      if (oldWidget.visible) {
        // Cancel a pending anchor jump so the hidden document keeps its position.
        ++_request;
        _opening = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              !widget.visible &&
              _scroll.hasClients &&
              _scroll.position.isScrollingNotifier.value) {
            _scroll.jumpTo(_scroll.offset);
          }
        });
      }
      return;
    }
    if (widget.sections.keys.any((s) => !_mountedSections.contains(s))) {
      _allMountedReported = false;
      _scheduleNextSectionMount();
    } else if (!oldWidget.visible) {
      _scheduleNextSectionMount();
    }
    final initial = widget.initialSection;
    if (initial != null &&
        (initial != oldWidget.initialSection ||
            widget.openRequestId != oldWidget.openRequestId ||
            (!oldWidget.sections.containsKey(initial) &&
                widget.sections.containsKey(initial)))) {
      _openFromHost(initial);
    } else if (!widget.sections.containsKey(widget.active.value)) {
      _openFromHost(widget.sections.keys.first);
    } else {
      _scheduleSync();
    }
  }

  void _openFromHost(SettingsSection section) {
    final request = ++_request;
    _opening = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || request != _request) return;
      unawaited(
        _open(
          widget.sections.containsKey(section)
              ? section
              : widget.sections.keys.first,
          fromHost: true,
        ),
      );
    });
  }

  void open(SettingsSection section, {SettingsSearchEntry? entry}) =>
      unawaited(_open(section, entry: entry));

  double? _offsetOf(SettingsSection section) {
    final sliver = _anchors[section]?.currentContext?.findRenderObject();
    return sliver is RenderSliver && sliver.geometry != null
        ? sliver.constraints.precedingScrollExtent
        : null;
  }

  double? _searchOffset(SettingsSearchEntry entry) {
    if (!entry.anchor.mounted) return null;
    if (entry.anchor.findAncestorWidgetOfExactType<PinnedHeaderSliver>() !=
        null) {
      return _offsetOf(entry.section);
    }
    final target = entry.anchor.findRenderObject();
    if (target is! RenderBox || !target.attached || !target.hasSize) {
      return null;
    }
    final viewport = RenderAbstractViewport.maybeOf(target);
    if (viewport == null) return null;
    final headerContext = _headers[entry.section]?.currentContext;
    final header = headerContext?.findRenderObject();
    final pinned =
        headerContext?.findAncestorWidgetOfExactType<PinnedHeaderSliver>() !=
        null;
    // The viewport sees the section sliver, not the pinned header inside it.
    final inset = pinned && header is RenderBox && header.hasSize
        ? header.size.height
        : 0.0;
    return viewport.getOffsetToReveal(target, 0).offset - inset - AppSpacing.sm;
  }

  double _clamp(double offset) => offset.clamp(
    _scroll.position.minScrollExtent,
    _scroll.position.maxScrollExtent,
  );

  void _setActive(SettingsSection section, {bool report = true}) {
    if (widget.active.value == section) return;
    widget.active.value = section;
    if (report) widget.onSectionChanged?.call(section);
  }

  Future<void> _open(
    SettingsSection section, {
    bool fromHost = false,
    SettingsSearchEntry? entry,
  }) async {
    if (!widget.visible ||
        !_scroll.hasClients ||
        !widget.sections.containsKey(section)) {
      if (fromHost) _opening = false;
      return;
    }
    final request = ++_request;
    _opening = true;
    _alignedAnchor = null;
    // A category selection must land before another page can suspend our ticker.
    final duration = fromHost || entry == null
        ? Duration.zero
        : AppMotion.durationOf(context, AppMotion.rowScroll);
    _setActive(section, report: !fromHost);
    final needsMount = _mountedSections.add(section);
    final needsActivate = _activatedControls.add(section);
    if (needsMount || needsActivate) {
      setState(() {});
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || request != _request) return;
    }
    // The previous page's focus context can already be deactivated. Transfer
    // focus within this document before a pending caret reveal can undo the jump.
    final heading = _headings[section]!;
    if (entry == null && !heading.hasFocus) {
      heading.requestFocus();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || request != _request) return;
    }
    double? resolveOffset() =>
        entry == null ? _offsetOf(section) : _searchOffset(entry);
    final offset = resolveOffset();
    if (offset == null) {
      _opening = false;
      _scheduleSync();
      return;
    }
    final target = _clamp(offset);
    final focusAtStart = FocusManager.instance.primaryFocus;
    if (duration == Duration.zero || (target - _scroll.offset).abs() < 0.5) {
      _scroll.jumpTo(target);
    } else {
      await _scroll.animateTo(
        target,
        duration: duration,
        curve: AppMotion.ease,
      );
    }
    if (!mounted || request != _request) return;
    _opening = false;
    if ((_scroll.offset - target).abs() < 1) {
      // Content above the anchor may have reflowed while the scroll was moving.
      final current = _clamp(resolveOffset() ?? offset);
      if (entry == null) _alignedAnchor = (section, current);
      if ((current - _scroll.offset).abs() >= 1) _scroll.jumpTo(current);
      if (entry?.anchor.mounted != false &&
          (duration == Duration.zero ||
              FocusManager.instance.primaryFocus == focusAtStart)) {
        (entry?.focusNode ?? _headings[section])?.requestFocus();
      }
    }
    _scheduleSync();
  }

  void _scheduleSync() {
    if (!widget.visible || _syncScheduled || _opening) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted || !widget.visible || _opening || !_scroll.hasClients) {
        return;
      }
      final position = _scroll.position;
      if (_alignedAnchor case (final section, final previous)) {
        final offset = _offsetOf(section);
        if (offset == null ||
            position.isScrollingNotifier.value ||
            (position.pixels - previous).abs() >= 1) {
          _alignedAnchor = null;
        } else {
          final current = _clamp(offset);
          if ((current - previous).abs() >= 1) {
            _alignedAnchor = (section, current);
            _scroll.jumpTo(current);
          }
        }
      }
      final marker =
          position.pixels +
          (position.viewportDimension * 0.2).clamp(0, AppSpacing.page);
      var section = widget.sections.keys.first;
      for (final candidate in widget.sections.keys) {
        final offset = _offsetOf(candidate);
        if (offset == null || offset > marker) break;
        section = candidate;
      }
      _setActive(section);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final node in _headings.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // In a very short viewport the header must not hide all of the form.
      final titleSize = MediaQuery.textScalerOf(context).scale(AppType.h1);
      final pinHeaders =
          constraints.maxHeight >= 3 * titleSize + AppSpacing.page &&
          (!context.isGlass || MediaQuery.sizeOf(context).height > 410);
      return NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          if (notification.depth == 0) _scheduleSync();
          return false;
        },
        child: _SettingsScrollbar(
          controller: _scroll,
          child: CustomScrollView(
            key: const ValueKey('settings-document-scroll'),
            controller: _scroll,
            primary: false,
            slivers: [
              for (final entry in widget.sections.entries)
                _section(entry.key, entry.value, pinHeaders),
              // Even a short final section must be able to reach its anchor.
              SliverLayoutBuilder(
                builder: (context, constraints) {
                  final end = constraints.precedingScrollExtent;
                  final start = _offsetOf(widget.sections.keys.last) ?? end;
                  final viewport = constraints.viewportMainAxisExtent;
                  final gap = (viewport - (end - start)).clamp(0.0, viewport);
                  return SliverToBoxAdapter(child: SizedBox(height: gap));
                },
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _section(SettingsSection section, Widget panel, bool pinHeader) {
    if (!_mountedSections.contains(section)) {
      return SliverToBoxAdapter(
        key: ValueKey(section),
        child: const SizedBox(height: 120),
      );
    }
    final wide =
        section == SettingsSection.configSources ||
        section == SettingsSection.liveSources;
    // Scroll offsets change on every frame. Keep the themed subtree stable
    // until a section is activated or the document itself changes.
    final content = _SettingsSectionScope(
      anchor: _anchors[section]!,
      header: _headers[section]!,
      node: _headings[section]!,
      active: widget.active,
      inset: widget.compact
          ? AppSpacing.lg
          : wide
          ? AppSpacing.xl
          : AppSpacing.page,
      maxWidth: wide ? 1180 : 760,
      pinHeader: pinHeader,
      child: SettingsFormTheme(child: panel),
    );
    final enabled = SettingsControlScope(enabled: true, child: content);
    final deferred = SettingsControlScope(enabled: false, child: content);
    return SliverLayoutBuilder(
      key: ValueKey(section),
      builder: (context, constraints) {
        if (_activatedControls.contains(section)) return enabled;
        final render = _anchors[section]?.currentContext?.findRenderObject();
        final extent = render is RenderSliver
            ? render.geometry?.scrollExtent
            : null;
        final cacheStart = constraints.scrollOffset + constraints.cacheOrigin;
        if (widget.visible &&
            (widget.active.value == section ||
                constraints.remainingCacheExtent > 0 &&
                    (cacheStart <= 0 ||
                        extent != null && cacheStart < extent))) {
          _activatedControls.add(section);
          return enabled;
        }
        return deferred;
      },
    );
  }
}

class _SettingsSectionScope extends InheritedWidget {
  const _SettingsSectionScope({
    required this.anchor,
    required this.header,
    required this.node,
    required this.active,
    required this.inset,
    required this.maxWidth,
    required this.pinHeader,
    required super.child,
  });

  final GlobalKey anchor;
  final GlobalKey header;
  final FocusNode node;
  final ValueNotifier<SettingsSection> active;
  final double inset;
  final double maxWidth;
  final bool pinHeader;

  Widget frame(Widget child) => Padding(
    padding: EdgeInsets.symmetric(horizontal: inset),
    child: Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    ),
  );

  static _SettingsSectionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SettingsSectionScope>();

  @override
  bool updateShouldNotify(_SettingsSectionScope oldWidget) =>
      anchor != oldWidget.anchor ||
      header != oldWidget.header ||
      node != oldWidget.node ||
      active != oldWidget.active ||
      inset != oldWidget.inset ||
      maxWidth != oldWidget.maxWidth ||
      pinHeader != oldWidget.pinHeader;
}
