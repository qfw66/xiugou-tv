import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

import '../../../core/config/config_repository.dart';
import '../../../core/config/config_source_switcher.dart';
import '../../../core/config/models/config_source_summary.dart';
import '../../../core/net/site_icon_url.dart';
import '../../../core/settings/models/config_source_entry.dart';
import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import '../../theme/app_tokens.dart';
import '../player/live_source_picker.dart' show LiveSourceNav, LiveSourceOption;
import 'desktop_config_loading.dart';
import 'artwork_title_bar_style.dart';
import 'focus_ring.dart';
import 'site_source_icon.dart';
import 'home_search_bar_host.dart' show TitleBarControlScope;

part 'desktop_source_capsule.dart';

typedef DesktopConfigSelection =
    Future<ConfigSwitchResult> Function(
      ConfigSourceEntry entry, {
      required DepotNavigator navigateDepot,
      required bool Function() tryBeginCommit,
      required CancelToken cancelToken,
    });

class EmbySourceOption {
  const EmbySourceOption({
    required this.key,
    required this.label,
    this.subtitle,
    this.selected = false,
  });

  final String key;
  final String label;
  final String? subtitle;
  final bool selected;
}

class EmbySourceNav {
  const EmbySourceNav({
    required this.active,
    required this.label,
    required this.options,
    required this.onSelectAccount,
    this.onOpenCatalog,
    this.onReturnToTvBox,
    required this.onManage,
  });

  final bool active;
  final String label;
  final List<EmbySourceOption> options;
  final ValueChanged<String> onSelectAccount;
  final VoidCallback? onOpenCatalog;
  final VoidCallback? onReturnToTvBox;
  final VoidCallback onManage;
}

class DesktopConfigSourceMenu extends StatefulWidget {
  const DesktopConfigSourceMenu({
    super.key,
    required this.summary,
    required this.entries,
    required this.busy,
    required this.playbackActive,
    required this.onSelect,
    required this.onManage,
    this.overArtwork = false,
    this.siteName,
    this.siteIcon,
    this.siteHeaders,
    this.onSelectSite,
    this.onSelectLive,
    this.liveSourceNav,
    this.embySourceNav,
    this.onRefreshContent,
    this.onReloadConfig,
    this.onDefaultHome,
  });
  final ConfigSourceSummary summary;
  final List<ConfigSourceEntry> entries;
  final bool busy;
  final bool playbackActive;
  final bool overArtwork;
  final DesktopConfigSelection onSelect;
  final VoidCallback onManage;
  final String? siteName;
  final String? siteIcon;
  final Map<String, String>? siteHeaders;
  final VoidCallback? onSelectSite;
  final VoidCallback? onSelectLive;
  final LiveSourceNav? liveSourceNav;
  final EmbySourceNav? embySourceNav;

  /// 刷新当前站源的内容，不重新导入主配置。
  final VoidCallback? onRefreshContent;

  /// 重新加载主配置；无可重新加载的来源时不提供此动作。
  final VoidCallback? onReloadConfig;
  final VoidCallback? onDefaultHome;

  bool get _unified =>
      siteName != null ||
      onSelectSite != null ||
      onSelectLive != null ||
      liveSourceNav != null ||
      embySourceNav != null ||
      onRefreshContent != null ||
      onReloadConfig != null;
  String? get _siteLabel {
    final name = siteName?.trim();
    return name != null && name.isNotEmpty
        ? name
        : onSelectSite != null
        ? '选择站源'
        : null;
  }

  static const double capsuleWidth = 200;
  static const double narrowCapsuleWidth = 124;
  static const double capsuleHeight = 32;

  static const double compactWidth = 44;
  static const double labelWidth = 128;

  @override
  State<DesktopConfigSourceMenu> createState() =>
      _DesktopConfigSourceMenuState();
}

class _DesktopConfigSourceMenuState extends State<DesktopConfigSourceMenu> {
  late final _host = ValueNotifier(widget);
  final _sourceTypes = <String, bool>{};
  RawDialogRoute<void>? _route;

  @override
  void didUpdateWidget(DesktopConfigSourceMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _route != null) _host.value = widget;
    });
  }

  @override
  void dispose() {
    final route = _route;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final navigator = route.navigator;
        if (navigator != null && navigator.mounted && route.isActive) {
          navigator.removeRoute(route);
        }
      });
    }
    _host.dispose();
    super.dispose();
  }

  void _open(BuildContext trigger) {
    if (widget.busy ||
        !TitleBarControlScope.enabledOf(context) ||
        _route != null)
      return;
    final navigator = Navigator.of(context, rootNavigator: true);
    final box = trigger.findRenderObject()! as RenderBox;
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    final anchor = box.localToGlobal(
      Offset(0, box.size.height),
      ancestor: overlay,
    );
    final themes = InheritedTheme.capture(
      from: widget.overArtwork ? navigator.context : context,
      to: navigator.context,
    );
    _host.value = widget;
    final route = RawDialogRoute<void>(
      barrierColor: Colors.transparent,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      requestFocus: true,
      transitionDuration: AppMotion.durationOf(context, AppMotion.enter),
      pageBuilder: (_, _, _) => themes.wrap(
        _SourceMenuPanel(
          host: _host,
          hostMounted: () => mounted,
          sourceTypes: _sourceTypes,
          anchor: anchor,
        ),
      ),
    );
    setState(() => _route = route);
    unawaited(
      navigator.push(route).whenComplete(() {
        if (mounted && identical(_route, route)) setState(() => _route = null);
      }),
    );
  }

  @override
  Widget build(BuildContext context) => _SourceCapsule(
    host: widget,
    configName: _SourceMenuEntries(widget).name,
    expanded: _route != null,
    onOpen: _open,
  );
}

class _SourceMenuLayout extends SingleChildLayoutDelegate {
  const _SourceMenuLayout(this.anchor);

  final Offset anchor;

  double _rootX(double width) => anchor.dx.clamp(
    0.0,
    math.max(0.0, width - _SourceMenuPanelState._columnWidth - AppSpacing.sm),
  );

  bool opensLeft(double width) =>
      _rootX(width) > (width - _SourceMenuPanelState._columnWidth) / 2;

  double _rootRight(double width) => math.min(
    width - AppSpacing.sm,
    _rootX(width) + _SourceMenuPanelState._columnWidth,
  );

  double _top(double height) =>
      (anchor.dy + AppSpacing.xs).clamp(0.0, math.max(0.0, height - 150));

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(
          0.0,
          opensLeft(constraints.maxWidth)
              ? _rootRight(constraints.maxWidth)
              : constraints.maxWidth -
                    _rootX(constraints.maxWidth) -
                    AppSpacing.sm,
        ),
        maxHeight: math.min(
          440.0,
          math.max(
            0.0,
            constraints.maxHeight - _top(constraints.maxHeight) - AppSpacing.sm,
          ),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    opensLeft(size.width)
        ? _rootRight(size.width) - childSize.width
        : _rootX(size.width),
    _top(size.height),
  );

  @override
  bool shouldRelayout(_SourceMenuLayout oldDelegate) =>
      anchor != oldDelegate.anchor;
}

class _SourceMenuEntries {
  _SourceMenuEntries(DesktopConfigSourceMenu host) {
    final summary = host.summary;
    final current = summary.location;
    for (final entry in host.entries) {
      final location = entry.location.trim();
      if (location.isNotEmpty) options.putIfAbsent(location, () => entry);
    }
    final kind = summary.kind;
    if (current != null && kind != null) {
      active =
          options.remove(current) ??
          ConfigSourceEntry(kind: kind, location: current);
    }
    final activeEntry = active;
    final locationsByName = <String, List<String>>{};
    for (final MapEntry(key: location, :value) in options.entries) {
      (locationsByName[_label(value)] ??= []).add(location);
    }
    if (activeEntry != null) {
      (locationsByName[_label(activeEntry)] ??= []).add(
        activeEntry.location.trim(),
      );
    }
    for (final MapEntry(key: name, value: locations)
        in locationsByName.entries) {
      locations.sort();
      for (final (index, location) in locations.indexed) {
        names[location] = locations.length == 1 ? name : '$name · ${index + 1}';
      }
    }
    name = names[current] ?? summary.displayName;
    currentIcon = summary.iconResolved
        ? summary.icon
        : summary.icon ?? active?.icon;
  }

  ConfigSourceEntry? active;
  late final String name;
  late final String? currentIcon;
  final options = <String, ConfigSourceEntry>{};
  final names = <String, String>{};

  String _label(ConfigSourceEntry entry) {
    final alias = entry.name.trim();
    final location = entry.location.trim();
    if (alias.isNotEmpty &&
        alias != location &&
        Uri.tryParse(alias)?.hasAuthority != true) {
      return readableConfigLabel(alias);
    }
    if (entry.kind == ConfigSourceKind.file) {
      final filename = p.basenameWithoutExtension(location);
      return filename.isEmpty ? '本地配置' : readableConfigLabel(filename);
    }
    final host = Uri.tryParse(location)?.host ?? '';
    return host.isEmpty ? '远程配置' : readableConfigLabel(host);
  }
}

class _PendingSwitch {
  _PendingSwitch(this.entry, this.label);

  final ConfigSourceEntry entry;
  final String label;
  final picks = <int, int>{};
  final levels = <int, DepotLevel>{};
  Completer<DepotChoice>? selection;
  bool committing = false;
  final cancelToken = CancelToken();

  // 等待文档时，已选的列留作父列，下一列负责反馈。
  int depth = 0;

  void choose(DepotChoice choice) {
    final reply = selection;
    selection = null;
    reply?.complete(choice);
  }

  void cancel() {
    if (committing) return;
    cancelToken.cancel();
    choose(const DepotChoice.cancel());
  }
}

class _SourceMenuPanel extends StatefulWidget {
  const _SourceMenuPanel({
    required this.host,
    required this.hostMounted,
    required this.sourceTypes,
    required this.anchor,
  });

  final ValueNotifier<DesktopConfigSourceMenu> host;
  final bool Function() hostMounted;
  final Map<String, bool> sourceTypes;
  final Offset anchor;

  @override
  State<_SourceMenuPanel> createState() => _SourceMenuPanelState();
}

class _SourceMenuPanelState extends State<_SourceMenuPanel> {
  static const _columnWidth = 264.0;
  static const _columnGap = 8.0;
  final _focus = FocusNode(debugLabel: '源菜单');
  bool _configsOpen = false;
  bool _liveOpen = false;
  bool _embyOpen = false;
  bool _switchingLive = false;
  _PendingSwitch? _operation;
  _PendingSwitch? _failed;
  int? _focused;
  int? _rootFocus;

  DesktopConfigSourceMenu get _host => widget.host.value;
  bool get _atHub =>
      _host._unified && !_configsOpen && !_liveOpen && !_embyOpen;
  @override
  void initState() {
    super.initState();
    widget.host.addListener(_hostChanged);
  }

  @override
  void dispose() {
    widget.host.removeListener(_hostChanged);
    _operation?.cancel();
    _operation = null;
    _focus.dispose();
    super.dispose();
  }

  void _hostChanged() {
    setState(() {
      if (_host.playbackActive && _operation?.committing != true) {
        _operation?.cancel();
        _reset();
      }
    });
    if (!_focus.hasFocus && ModalRoute.of(context)?.isCurrent == true) {
      _focus.requestFocus();
    }
  }

  void _reset() {
    _operation = null;
    _failed = null;
    _focused = null;
  }

  bool _isCurrent(_PendingSwitch operation) =>
      mounted && widget.hostMounted() && identical(_operation, operation);

  void _close() {
    if (_operation?.committing == true) return;
    _dismiss();
  }

  void _dismiss() {
    final route = ModalRoute.of(context);
    final navigator = route?.navigator;
    if (route?.isCurrent == true) {
      navigator!.pop();
    } else if (route?.isActive == true) {
      navigator!.removeRoute(route!);
    }
    _operation?.cancel();
    _operation = null;
  }

  void _showHub() {
    if (_operation != null || _failed != null) return;
    setState(() {
      _configsOpen = false;
      _liveOpen = false;
      _embyOpen = false;
      _focused = 0;
    });
  }

  void _showConfigs() {
    if (_host.busy || _operation != null || _failed != null) return;
    setState(() {
      _configsOpen = true;
      _liveOpen = false;
      _embyOpen = false;
      final firstSource = _rootRows().indexWhere((row) => row.onTap != null, 1);
      _focused = firstSource < 0 ? 0 : firstSource;
    });
  }

  void _showLive() {
    if (_host.busy || _operation != null || _failed != null) return;
    setState(() {
      _configsOpen = false;
      _liveOpen = true;
      _embyOpen = false;
      _focused = 0;
    });
  }

  void _showEmby() {
    if (_host.busy || _operation != null || _failed != null) return;
    setState(() {
      _configsOpen = false;
      _liveOpen = false;
      _embyOpen = true;
      _focused = 0;
    });
  }
  Future<void> _switchLive(LiveSourceOption option) async {
    final nav = _host.liveSourceNav;
    if (nav == null ||
        _switchingLive ||
        option.current ||
        ModalRoute.of(context)?.isCurrent != true)
      return;
    setState(() => _switchingLive = true);
    try {
      await nav.onSelect(option);
    } finally {
      if (mounted) setState(() => _switchingLive = false);
    }
  }

  List<_MenuRow> _liveRows() {
    final nav = _host.liveSourceNav;
    return [
      _MenuRow('返回源菜单', icon: Icons.arrow_back_rounded, onTap: _showHub),
      if (_switchingLive) const _MenuRow('正在切换直播源…'),
      if (nav != null) ...[
        for (final option in nav.options)
          _MenuRow(
            option.name,
            detail: option.subtitle,
            current: option.current,
            icon: Icons.live_tv_outlined,
            onTap: _switchingLive || option.current
                ? null
                : () => unawaited(_switchLive(option)),
          ),
        if (nav.onManage case final manage?)
          _MenuRow(
            '管理直播源',
            icon: Icons.settings_outlined,
            divider: true,
            onTap: _switchingLive
                ? null
                : () {
                    _close();
                    manage();
                  },
          ),
      ],
    ];
  }

  List<_MenuRow> _embyRows() {
    final nav = _host.embySourceNav;
    return [
      _MenuRow('返回源菜单', icon: Icons.arrow_back_rounded, onTap: _showHub),
      if (nav != null) ...[
        for (final option in nav.options)
          _MenuRow(
            option.label,
            detail: option.subtitle,
            current: nav.active && option.selected,
            icon: Icons.video_library_outlined,
            onTap: _host.busy || (nav.active && option.selected)
                ? null
                : () {
                    _close();
                    nav.onSelectAccount(option.key);
                  },
          ),
        if (nav.options.isEmpty)
          const _MenuRow('尚未连接 Emby 服务器'),
        if (!nav.active && nav.onOpenCatalog != null && nav.options.isNotEmpty)
          _MenuRow(
            '进入 Emby 片库',
            icon: Icons.open_in_new_rounded,
            divider: true,
            onTap: _host.busy
                ? null
                : () {
                    _close();
                    nav.onOpenCatalog!();
                  },
          ),
        if (nav.active && nav.onReturnToTvBox != null)
          _MenuRow(
            '切回 TVBox 点播站源',
            icon: Icons.swap_horiz_rounded,
            divider: true,
            onTap: _host.busy
                ? null
                : () {
                    _close();
                    nav.onReturnToTvBox!();
                  },
          ),
        _MenuRow(
          '管理 Emby 服务器',
          icon: Icons.settings_outlined,
          divider: nav.options.isNotEmpty &&
              !(!nav.active && nav.onOpenCatalog != null) &&
              !(nav.active && nav.onReturnToTvBox != null),
          onTap: _host.busy
              ? null
              : () {
                  _close();
                  nav.onManage();
                },
        ),
      ],
    ];
  }

  void _showRoot() {
    if (_operation?.committing == true ||
        (_operation?.selection == null && _failed == null)) {
      return;
    }
    setState(() {
      _operation?.cancel();
      _reset();
      _focused = _rootFocus;
    });
  }

  Future<void> _start(ConfigSourceEntry entry, String label) async {
    if (_host.busy || _host.playbackActive || _operation != null) return;
    if (_failed == null) _rootFocus = _focused;
    final operation = _PendingSwitch(entry, label);
    setState(() {
      _operation = operation;
      _failed = null;
      _focused = null;
    });
    final result = await _host.onSelect(
      entry,
      cancelToken: operation.cancelToken,
      navigateDepot: (level) {
        if (!_isCurrent(operation) || _host.playbackActive) {
          return Future.value(const DepotChoice.cancel());
        }
        final reply = Completer<DepotChoice>();
        setState(() {
          final depth = operation.depth = level.path.length;
          widget.sourceTypes[depth == 0 ? entry.location : level.path.last] =
              true;
          operation.levels.removeWhere((key, _) => key > depth);
          operation.levels[depth] = level;
          operation.selection = reply;
          final index = operation.picks[depth] ?? level.selectedIndex;
          _focused = index == null || index >= level.entries.length
              ? null
              : index + 1;
        });
        return reply.future;
      },
      tryBeginCommit: () {
        if (!_isCurrent(operation) || _host.playbackActive) return false;
        setState(() => operation.committing = true);
        return true;
      },
    );
    if (!_isCurrent(operation)) return;
    if (result.configChanged) {
      widget.sourceTypes[entry.location] = operation.levels.isNotEmpty;
      if (operation.levels.isNotEmpty) {
        final leafLevel = operation.levels[operation.depth - 1];
        final leafIndex = operation.picks[operation.depth - 1];
        if (leafLevel != null && leafIndex != null) {
          final leaf = leafLevel.entries[leafIndex];
          if (leaf.content == null) widget.sourceTypes[leaf.url] = false;
        }
      }
      _dismiss();
      return;
    }
    setState(() {
      _reset();
      if (result.level == ConfigSwitchMessageLevel.error) _failed = operation;
      if (_failed == null) _focused = _rootFocus;
    });
  }

  void _respond({int? index}) {
    final operation = _operation;
    if (operation == null ||
        operation.selection == null ||
        _host.playbackActive) {
      return;
    }
    setState(() {
      final depth = operation.depth;
      if (index == null) {
        operation.levels.remove(depth);
        operation.depth--;
        operation.choose(const DepotChoice.back());
      } else {
        operation.picks[depth] = index;
        operation.picks.removeWhere((key, _) => key > depth);
        operation.depth++;
        operation.choose(DepotChoice.select(index));
      }
      _focused = null;
    });
  }

  KeyEventResult _handleKey(KeyEvent event, List<_MenuRow> rows) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final forward =
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.tab &&
            !HardwareKeyboard.instance.isShiftPressed;
    if (forward ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.tab) {
      final enabled = [
        for (final (i, row) in rows.indexed)
          if (row.onTap != null) i,
      ];
      if (enabled.isNotEmpty) {
        final from = enabled.indexOf(_focused ?? -1);
        final to = from < 0
            ? (forward ? 0 : enabled.length - 1)
            : (from + (forward ? 1 : -1)) % enabled.length;
        setState(() => _focused = enabled[to]);
      }
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.arrowLeft) {
      final operation = _operation;
      if (operation?.selection != null && operation!.depth > 0) {
        _respond();
      } else if (key == LogicalKeyboardKey.arrowLeft &&
          (_operation?.selection != null || _failed != null)) {
        _showRoot();
      } else if (key == LogicalKeyboardKey.arrowLeft &&
          _host._unified &&
          (_configsOpen || _liveOpen || _embyOpen) &&
          operation == null &&
          _failed == null) {
        _showHub();
      } else if (key == LogicalKeyboardKey.escape) {
        _close();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.arrowRight) {
      final index = _focused ?? rows.indexWhere((row) => row.onTap != null);
      if (index >= 0 && index < rows.length) rows[index].onTap?.call();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  List<_MenuRow> _activeRows() {
    final operation = _operation;
    if (operation != null) {
      return operation.selection == null
          ? [_MenuRow('取消', onTap: operation.committing ? null : _close)]
          : _depotRows(operation, operation.depth, active: true);
    }
    final failed = _failed;
    if (failed != null) {
      return [
        _MenuRow('返回配置列表', icon: Icons.arrow_back_rounded, onTap: _showRoot),
        _MenuRow(
          '重试',
          onTap: _host.busy ? null : () => _start(failed.entry, failed.label),
        ),
      ];
    }
    if (_liveOpen) return _liveRows();
    if (_embyOpen) return _embyRows();
    return _atHub ? _hubRows() : _rootRows();
  }

  List<_MenuRow> _hubRows() {
    final view = _SourceMenuEntries(_host);
    final locked = _host.busy || _operation != null || _failed != null;
    VoidCallback? action(VoidCallback callback, {bool changesConfig = false}) {
      if (locked || changesConfig && _host.playbackActive) return null;
      return () {
        if (ModalRoute.of(context)?.isCurrent != true ||
            _host.busy ||
            _operation != null ||
            changesConfig && _host.playbackActive) {
          return;
        }
        _close();
        callback();
      };
    }

    return [
      _MenuRow(
        '主配置',
        detail: view.name,
        icon: Icons.layers_outlined,
        image: view.currentIcon,
        submenu: true,
        branch: _configsOpen,
        onTap: locked
            ? null
            : _configsOpen
            ? _showHub
            : _showConfigs,
      ),
      if (_host.onSelectSite case final select?)
        _MenuRow(
          '点播站源',
          detail: _host._siteLabel,
          icon: Icons.dns_outlined,
          image: _host.siteIcon,
          headers: _host.siteHeaders,
          submenu: true,
          onTap: action(select),
        ),
      if (_host.embySourceNav case final emby?)
        _MenuRow(
          'Emby 媒体库',
          detail: emby.active ? '当前 · ${emby.label}' : emby.label,
          icon: Icons.video_library_outlined,
          submenu: true,
          branch: _embyOpen,
          onTap: locked
              ? null
              : _embyOpen
              ? _showHub
              : _showEmby,
        ),
      if (_host.liveSourceNav case final nav?)
        _MenuRow(
          '直播源',
          detail: nav.label,
          icon: Icons.live_tv_outlined,
          submenu: true,
          branch: _liveOpen,
          onTap: locked
              ? null
              : _liveOpen
              ? _showHub
              : _showLive,
        )
      else if (_host.onSelectLive case final select?)
        _MenuRow(
          '直播源',
          icon: Icons.live_tv_outlined,
          submenu: true,
          onTap: action(select),
        ),
      if (_host.onReloadConfig case final reload?)
        _MenuRow(
          '重新加载当前配置',
          icon: Icons.sync_rounded,
          divider: true,
          onTap: action(reload, changesConfig: true),
        ),
      if (_host.onRefreshContent case final refresh?)
        _MenuRow(
          '刷新站源内容',
          icon: Icons.refresh_rounded,
          divider: _host.onReloadConfig == null,
          onTap: action(refresh),
        ),
      if (_host.onDefaultHome case final go?)
        _MenuRow(
          '回到默认首页站源',
          icon: Icons.home_outlined,
          onTap: action(go, changesConfig: true),
        ),
    ];
  }

  List<_MenuRow> _rootRows() {
    final view = _SourceMenuEntries(_host);
    final operation = _operation ?? _failed;
    final canReturn = _operation?.selection != null || _failed != null;

    _MenuRow source(
      ConfigSourceEntry? entry,
      String label, {
      bool current = false,
    }) {
      final branch =
          operation != null &&
          operation.entry.location.trim() == entry?.location.trim();
      return _MenuRow(
        label,
        current: current,
        branch: branch,
        sourceType: entry == null
            ? null
            : (current ? _host.summary.isDepot : null) ??
                  widget.sourceTypes[entry.location] ??
                  entry.isDepot,
        showSourceType: entry != null,
        image: current ? view.currentIcon : entry?.icon,
        onTap: operation != null
            ? (branch && canReturn ? _showRoot : null)
            : entry == null || _host.playbackActive || _host.busy
            ? null
            : () => _start(entry, label),
      );
    }

    return [
      if (_host._unified)
        _MenuRow(
          '返回源菜单',
          icon: Icons.arrow_back_rounded,
          onTap: operation == null ? _showHub : null,
        ),
      source(view.active, view.name, current: _host.summary.fullLabel != null),
      if (_host.playbackActive)
        const _MenuRow('播放中不可切换')
      else ...[
        for (final MapEntry(key: location, :value) in view.options.entries)
          source(value, view.names[location]!),
        _MenuRow(
          '管理配置源',
          icon: Icons.settings_outlined,
          divider: true,
          onTap: _host.busy || operation != null
              ? null
              : () {
                  if (_operation != null ||
                      _host.playbackActive ||
                      _host.busy) {
                    return;
                  }
                  _close();
                  _host.onManage();
                },
        ),
      ],
    ];
  }

  List<_MenuRow> _depotRows(
    _PendingSwitch operation,
    int depth, {
    required bool active,
  }) {
    final level = operation.levels[depth]!;
    final canReturn =
        operation.selection != null && depth == operation.depth - 1;
    return [
      _MenuRow(
        depth == 0 ? '返回配置列表' : '返回上一级',
        icon: Icons.arrow_back_rounded,
        onTap: !active
            ? null
            : depth == 0
            ? _showRoot
            : _respond,
      ),
      for (final (i, entry) in level.entries.indexed)
        _MenuRow(
          _depotLabel(entry, i),
          current: i == level.selectedIndex,
          branch: !active && operation.picks[depth] == i,
          sourceType: entry.content != null
              ? false
              : widget.sourceTypes[entry.url],
          showSourceType: true,
          image: entry.icon,
          onTap: active
              ? () => _respond(index: i)
              : canReturn && operation.picks[depth] == i
              ? _respond
              : null,
        ),
    ];
  }

  String _depotLabel(DepotEntry entry, int index) =>
      entry.unnamed || Uri.tryParse(entry.name)?.hasAuthority == true
      ? '仓库 ${index + 1}'
      : readableConfigLabel(entry.name);

  String _heading(int depth) => switch (depth) {
    -2 => '源',
    -1 => '主配置',
    0 => '仓库',
    _ => '第 ${depth + 1} 层仓库',
  };

  String _parentLabel(_PendingSwitch operation, int depth) {
    final index = operation.picks[depth];
    final entries = operation.levels[depth]?.entries;
    if (index == null || entries == null || index >= entries.length) {
      return operation.label;
    }
    return _depotLabel(entries[index], index);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = AppPalette.of(context);
    final rows = _activeRows();
    final pending = _operation;
    final failed = _failed;
    final operation = pending ?? failed;
    final selection = pending?.selection;
    final loading = pending != null && selection == null;
    final atHub = _atHub;
    final host = _host;
    final depth = atHub
        ? -2
        : loading
        ? pending.depth - 1
        : operation?.depth ?? -1;
    final heading = _liveOpen
        ? '切换直播源'
        : _embyOpen
        ? 'Emby 媒体库'
        : failed != null
        ? '主配置切换'
        : _heading(depth);
    final visibleRows = loading
        ? depth < 0
              ? _rootRows()
              : _depotRows(pending, depth, active: false)
        : rows;

    bool isDisplayedLevel() =>
        mounted &&
        atHub == _atHub &&
        identical(host, _host) &&
        identical(pending, _operation) &&
        widget.hostMounted() &&
        identical(failed, _failed) &&
        identical(selection, pending?.selection);

    void activate(List<_MenuRow> rows, int index, {bool active = false}) {
      // 文档可能在下一帧绘出前就已变更；旧行不能代替新层作出选择。
      if (!isDisplayedLevel()) return;
      if (active) setState(() => _focused = index);
      rows[index].onTap?.call();
    }

    final layout = _SourceMenuLayout(widget.anchor);
    final menu = SafeArea(
      child: CustomSingleChildLayout(
        delegate: layout,
        child: Semantics(
          role: SemanticsRole.menu,
          child: LayoutBuilder(
            builder: (context, constraints) {
              // 每列独立定宽、定高；空间不足时只保留父子，极窄时显示当前层。
              final parentDepth =
                  operation?.levels.containsKey(depth - 1) == true
                  ? depth - 1
                  : -1;
              final showParent =
                  depth >= 0 &&
                  constraints.maxWidth >= 2 * _columnWidth + _columnGap;
              final showRoot =
                  parentDepth >= 0 &&
                  constraints.maxWidth >= 3 * _columnWidth + 2 * _columnGap;
              _MenuColumn contextColumn(int depth) {
                final rows = depth < 0
                    ? _rootRows()
                    : _depotRows(operation!, depth, active: false);
                return _MenuColumn(
                  key: ValueKey(depth),
                  heading: _heading(depth),
                  rows: rows,
                  onActivate: (index) => activate(rows, index),
                );
              }

              final showHub =
                  _host._unified &&
                  depth != -2 &&
                  (depth == -1 &&
                          constraints.maxWidth >=
                              2 * _columnWidth + _columnGap ||
                      depth == 0 &&
                          constraints.maxWidth >=
                              3 * _columnWidth + 2 * _columnGap);
              final hubRows = showHub ? _hubRows() : const <_MenuRow>[];
              final columns = [
                if (showHub)
                  _MenuColumn(
                    key: const ValueKey(-2),
                    heading: _heading(-2),
                    rows: hubRows,
                    onActivate: (index) => activate(hubRows, index),
                  ),
                if (showRoot) contextColumn(-1),
                if (showParent) contextColumn(parentDepth),
                _MenuColumn(
                  key: ValueKey(depth),
                  heading: depth >= 0 && !showParent
                      ? '${_parentLabel(operation!, parentDepth)}  ›  $heading'
                      : heading,
                  rows: visibleRows,
                  feedback: failed != null ? '切换失败，当前主配置未改变。' : null,
                  focused: loading ? null : _focused,
                  onActivate: (index) =>
                      activate(visibleRows, index, active: true),
                ),
              ];
              final height = columns.fold(
                0.0,
                (height, column) => math.max(height, column.height),
              );
              return SizedBox(
                width: math.min(
                  constraints.maxWidth,
                  _columnWidth * columns.length +
                      _columnGap * (columns.length - 1),
                ),
                height: math.min(constraints.maxHeight, height),
                child: Row(
                  textDirection:
                      layout.opensLeft(MediaQuery.sizeOf(context).width)
                      ? TextDirection.rtl
                      : TextDirection.ltr,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, column) in columns.indexed) ...[
                      if (i > 0) const SizedBox(width: _columnGap),
                      SizedBox(
                        key: column.key,
                        width: math.min(_columnWidth, constraints.maxWidth),
                        height: math.min(constraints.maxHeight, column.height),
                        child: Material(
                          color: palette.pop,
                          surfaceTintColor: Colors.transparent,
                          shadowColor: AppShadows.level2(
                            theme.brightness,
                          ).first.color,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(context.isGlass ? 25 : AppRadii.md),
                            side: BorderSide(color: palette.line),
                          ),
                          elevation: theme.popupMenuTheme.elevation ?? 3,
                          clipBehavior: Clip.antiAlias,
                          child: column,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
    return PopScope<void>(
      canPop: pending?.committing != true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _operation?.cancel();
          _operation = null;
        }
      },
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: (_, event) =>
            isDisplayedLevel() || event.logicalKey == LogicalKeyboardKey.escape
            ? _handleKey(event, rows)
            : KeyEventResult.handled,
        child: Stack(
          fit: StackFit.expand,
          children: [
            menu,
            if (loading) ...[
              ModalBarrier(dismissible: false, color: palette.scrim),
              Center(
                child: Material(
                  key: const ValueKey('config-switch-loading'),
                  color: palette.pop,
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                  shadowColor: AppShadows.level3(theme.brightness).first.color,
                  elevation: 4,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(28, 24, 28, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const DesktopConfigLoading(
                          key: ValueKey('config-switch-progress'),
                          label: '正在加载配置',
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        TextButton(
                          onPressed: pending.committing ? null : _close,
                          child: const Text('取消'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MenuColumn extends StatefulWidget {
  const _MenuColumn({
    super.key,
    required this.heading,
    required this.rows,
    this.focused,
    required this.onActivate,
    this.feedback,
  });

  static const _rowHeight = 36.0;
  static const _headingHeight = 32.0;
  static const _feedbackHeight = 56.0;

  final String heading;
  final List<_MenuRow> rows;
  final int? focused;
  final ValueChanged<int> onActivate;
  final String? feedback;

  int get revealIndex => focused ?? rows.indexWhere((row) => row.branch);
  double get prefixHeight =>
      _headingHeight + (feedback == null ? 0 : _feedbackHeight);
  double get height => prefixHeight + _rowHeight * rows.length;

  @override
  State<_MenuColumn> createState() => _MenuColumnState();
}

class _MenuColumnState extends State<_MenuColumn> {
  final _scroll = ScrollController(keepScrollOffset: false);

  @override
  void initState() {
    super.initState();
    _revealRow();
  }

  @override
  void didUpdateWidget(_MenuColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revealIndex != oldWidget.revealIndex ||
        widget.prefixHeight != oldWidget.prefixHeight) {
      _revealRow();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _revealRow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final index = widget.revealIndex;
      if (index < 0) return;
      final position = _scroll.position;
      final top = widget.prefixHeight + _MenuColumn._rowHeight * index;
      final bottom = top + _MenuColumn._rowHeight;
      if (top < position.pixels) {
        _scroll.jumpTo(top.clamp(0.0, position.maxScrollExtent));
      } else if (bottom > position.pixels + position.viewportDimension) {
        _scroll.jumpTo(
          (bottom - position.viewportDimension).clamp(
            0.0,
            position.maxScrollExtent,
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final feedback = widget.feedback;
    final onActivate = widget.onActivate;
    return CustomScrollView(
      controller: _scroll,
      primary: false,
      slivers: [
        SliverToBoxAdapter(
          child: Container(
            height: _MenuColumn._headingHeight,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Semantics(
              header: true,
              child: Text(
                widget.heading,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.textSub,
                  fontSize: AppType.caption,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
        if (feedback != null)
          SliverToBoxAdapter(
            child: Semantics(
              liveRegion: true,
              child: SizedBox(
                height: _MenuColumn._feedbackHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          feedback,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: palette.textBody),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        SliverFixedExtentList.builder(
          itemExtent: _MenuColumn._rowHeight,
          itemCount: widget.rows.length,
          itemBuilder: (context, index) => widget.rows[index].build(
            palette,
            focused: index == widget.focused,
            onActivate: () => onActivate(index),
          ),
        ),
      ],
    );
  }
}

class _MenuRow {
  const _MenuRow(
    this.label, {
    this.onTap,
    this.current = false,
    this.branch = false,
    this.icon,
    this.divider = false,
    this.sourceType,
    this.showSourceType = false,
    this.image,
    this.headers,
    this.detail,
    this.submenu = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool current;
  final bool branch;
  final IconData? icon;
  final bool divider;
  final bool? sourceType;
  final bool showSourceType;
  final String? image;
  final Map<String, String>? headers;
  final String? detail;
  final bool submenu;

  Widget build(
    AppPalette palette, {
    required bool focused,
    required VoidCallback onActivate,
  }) => Semantics(
    role: SemanticsRole.menuItem,
    selected: current || branch ? true : null,
    enabled: onTap != null,
    focusable: onTap != null,
    focused: focused && onTap != null,
    child: InkWell(
      canRequestFocus: false,
      hoverDuration: Duration.zero,
      hoverColor: palette.hover,
      onTap: onTap == null ? null : onActivate,
      child: Ink(
        color: branch || current ? palette.wash : null,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: focused && onTap != null
                ? Border.all(
                    color: palette.selectionInk,
                    width: AppFocus.ringWidth,
                  )
                : divider
                ? Border(top: BorderSide(color: palette.divider))
                : null,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Row(
              children: [
                if (resolveSiteIconUrl(image) case final url?) ...[
                  SiteSourceIcon(iconUrl: url, headers: headers, size: 18),
                  const SizedBox(width: AppSpacing.sm),
                ] else if (icon != null) ...[
                  Icon(icon, size: 16, color: palette.t2),
                  const SizedBox(width: AppSpacing.sm),
                ],
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppType.label,
                      color: current || branch
                          ? palette.ink
                          : onTap == null
                          ? palette.t3
                          : palette.t1,
                    ),
                  ),
                ),
                if (detail case final value?) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    child: Text(
                      value,
                      maxLines: 1,
                      textAlign: TextAlign.end,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.t3,
                        fontSize: AppType.caption,
                      ),
                    ),
                  ),
                ],
                if (showSourceType) ...[
                  const SizedBox(width: AppSpacing.sm),
                  _SourceTypeTag(isDepot: sourceType),
                ],
                if (current) ...[
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    '当前',
                    style: TextStyle(
                      color: palette.accentInk,
                      fontSize: AppType.caption,
                    ),
                  ),
                ],
                if (showSourceType || branch || submenu) ...[
                  const SizedBox(width: AppSpacing.xs),
                  SizedBox.square(
                    dimension: 16,
                    child: branch || sourceType == true || submenu
                        ? Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: palette.selectionInk,
                          )
                        : null,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _SourceTypeTag extends StatelessWidget {
  const _SourceTypeTag({required this.isDepot});

  final bool? isDepot;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final label = switch (isDepot) {
      true => '多仓',
      false => '单仓',
      null => '待识别',
    };
    final ink = switch (isDepot) {
      true => palette.ink,
      false => palette.t2,
      null => palette.warning,
    };
    return Container(
      height: 22,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: isDepot == true ? palette.accentWash : palette.raised,
        border: Border.all(color: ink.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(AppRadii.xs),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            switch (isDepot) {
              true => Icons.layers_outlined,
              false => Icons.inventory_2_outlined,
              null => Icons.help_outline_rounded,
            },
            size: 12,
            color: ink,
          ),
          const SizedBox(width: 2),
          Text(
            label,
            style: TextStyle(fontSize: AppType.caption, color: ink),
          ),
        ],
      ),
    );
  }
}
