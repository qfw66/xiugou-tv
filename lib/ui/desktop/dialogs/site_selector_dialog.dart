import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/config/models/vod_config.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import 'app_dialog.dart';

/// 按名称或 key 筛选当前主配置中的点播站源。
class SiteSelectorDialog extends StatefulWidget {
  const SiteSelectorDialog({
    super.key,
    required this.sites,
    required this.currentSite,
    required this.onSiteSelected,
    this.anchor,
  });

  final List<Site> sites;
  final Site? currentSite;
  final ValueChanged<Site> onSiteSelected;
  final Rect? anchor;

  @override
  State<SiteSelectorDialog> createState() => _SiteSelectorDialogState();
}

class _SiteSelectorDialogState extends State<SiteSelectorDialog> {
  static const _rowHeight = 36.0;
  final _scroll = ScrollController(keepScrollOffset: false);
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: '搜索站源');
  final _listFocus = FocusNode(debugLabel: '站源列表');
  String _query = '';
  int _cursor = 0;
  bool _revealCurrent = true;

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _listFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _filter(String value) => setState(() {
    _query = value.trim().toLowerCase();
    _revealCurrent = true;
  });

  void _select(Site site) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    Navigator.of(context).pop();
    widget.onSiteSelected(site);
  }

  // 远处的条目还没有 Element，用定高行的位置定位，不依赖缓存区大小。
  void _reveal(int index, {bool alignTop = false}) {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final pos = _scroll.position;
    final top = index * _rowHeight;
    final bottom = top + _rowHeight;
    final target = alignTop || top < pos.pixels
        ? top
        : bottom > pos.pixels + pos.viewportDimension
        ? bottom - pos.viewportDimension
        : pos.pixels;
    final offset = target.clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if (offset != pos.pixels) _scroll.jumpTo(offset);
  }

  void _focusRow(int index) {
    setState(() => _cursor = index);
    _listFocus.requestFocus();
    _reveal(index);
  }

  KeyEventResult _listKey(KeyEvent event, List<Site> sites) {
    if (sites.isEmpty || event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) _select(sites[_cursor]);
    } else if (key == LogicalKeyboardKey.home ||
        key == LogicalKeyboardKey.end) {
      _focusRow(key == LogicalKeyboardKey.home ? 0 : sites.length - 1);
    } else if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.tab) {
      final backwards =
          key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.tab &&
              HardwareKeyboard.instance.isShiftPressed;
      final next = _cursor + (backwards ? -1 : 1);
      // Tab 在边界交还给弹窗的焦点循环，方向键则停在列表边界。
      if (key == LogicalKeyboardKey.tab && (next < 0 || next >= sites.length)) {
        return KeyEventResult.ignored;
      }
      _focusRow(next.clamp(0, sites.length - 1));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final sites = _query.isEmpty
        ? widget.sites
        : [
            for (final site in widget.sites)
              if (site.name.toLowerCase().contains(_query) ||
                  site.key.toLowerCase().contains(_query))
                site,
          ];
    if (_revealCurrent && sites.isNotEmpty) {
      _revealCurrent = false;
      _cursor = sites
          .indexWhere((s) => s.key == widget.currentSite?.key)
          .clamp(0, sites.length - 1);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reveal(_cursor, alignTop: true);
      });
    } else if (_cursor >= sites.length && sites.isNotEmpty) {
      _cursor = sites.length - 1;
    }
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadii.sm),
      borderSide: BorderSide(color: palette.lineStrong),
    );
    final anchor = widget.anchor;
    final viewport = MediaQuery.sizeOf(context);
    final top = (anchor?.bottom ?? 0) + AppSpacing.sm;
    final width = anchor == null
        ? 480.0
        : math.min(340.0, viewport.width - 2 * AppSpacing.sm);
    final height = anchor == null
        ? 440.0
        : math
              .min(
                viewport.height - top - AppSpacing.sm,
                78 + math.max(1, widget.sites.length) * _rowHeight,
              )
              .clamp(144.0, 440.0)
              .toDouble();
    final contents = SizedBox(
      width: width,
      height: height,
      child: Padding(
        padding: EdgeInsets.all(anchor == null ? AppSpacing.lg : AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      '切换点播站源',
                      style: TextStyle(
                        fontSize: anchor == null ? AppType.h2 : AppType.title,
                        fontWeight: FontWeight.w600,
                        color: palette.t1,
                      ),
                    ),
                  ),
                ),
                Text(
                  '共 ${widget.sites.length} 个可用站点',
                  style: TextStyle(
                    fontSize: AppType.caption,
                    color: palette.t3,
                  ),
                ),
                if (anchor == null)
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            CallbackShortcuts(
              bindings: {
                if (sites.isNotEmpty &&
                    _search.value.composing.isCollapsed) ...{
                  const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                      _focusRow(_cursor),
                  const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                      _focusRow(_cursor),
                },
              },
              child: TextField(
                controller: _search,
                focusNode: _searchFocus,
                autofocus: true,
                style: TextStyle(fontSize: AppType.label, color: palette.t1),
                textInputAction: TextInputAction.search,
                onChanged: _filter,
                onSubmitted: (_) {
                  if (sites.isNotEmpty) _select(sites[_cursor]);
                },
                decoration: InputDecoration(
                  hintText: '搜索站源名称或关键字...',
                  hintStyle: TextStyle(color: palette.t3),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: palette.t2,
                  ),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空搜索',
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            _search.clear();
                            _filter('');
                            _searchFocus.requestFocus();
                          },
                        ),
                  isDense: true,
                  filled: true,
                  fillColor: palette.s2,
                  border: border,
                  enabledBorder: border,
                  focusedBorder: border.copyWith(
                    borderSide: BorderSide(
                      color: palette.focus,
                      width: AppFocus.ringWidth,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Expanded(
              child: sites.isEmpty
                  ? Center(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          '未找到匹配的站源',
                          style: TextStyle(color: palette.t3),
                        ),
                      ),
                    )
                  : Focus(
                      focusNode: _listFocus,
                      includeSemantics: false,
                      onFocusChange: (_) => setState(() {}),
                      onKeyEvent: (_, event) => _listKey(event, sites),
                      child: GridView.builder(
                        controller: _scroll,
                        primary: false,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 1,
                              mainAxisExtent: _rowHeight,
                            ),
                        itemCount: sites.length,
                        itemBuilder: (context, index) {
                          final site = sites[index];
                          return _SiteRow(
                            key: ValueKey(site.key),
                            site: site,
                            current: site.key == widget.currentSite?.key,
                            focused: _listFocus.hasFocus && index == _cursor,
                            onTap: () => _select(site),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
    if (anchor == null) return CurtainDialogSurface(child: contents);
    final radius = BorderRadius.circular(AppRadii.md);
    final left = anchor.left.clamp(
      AppSpacing.sm,
      math.max(AppSpacing.sm, viewport.width - width - AppSpacing.sm),
    );
    return Stack(
      children: [
        Positioned(
          left: left.toDouble(),
          top: math.min(top, viewport.height - height - AppSpacing.sm),
          child: DecoratedBox(
            key: const ValueKey('curtain-anchored-site-picker'),
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: AppShadows.level2(Theme.of(context).brightness),
            ),
            child: Material(
              color: palette.pop,
              shape: RoundedRectangleBorder(
                borderRadius: radius,
                side: BorderSide(color: palette.lineStrong),
              ),
              clipBehavior: Clip.antiAlias,
              child: contents,
            ),
          ),
        ),
      ],
    );
  }
}

class _SiteRow extends StatefulWidget {
  const _SiteRow({
    super.key,
    required this.site,
    required this.current,
    required this.focused,
    required this.onTap,
  });
  final Site site;
  final bool current;
  final bool focused;
  final VoidCallback onTap;

  @override
  State<_SiteRow> createState() => _SiteRowState();
}

class _SiteRowState extends State<_SiteRow> {
  bool _hovered = false;

  String get _tag {
    final site = widget.site;
    if (site.type == 0 || site.type == 1) {
      return site.type == 0 ? 'CMS XML' : 'CMS JSON';
    }
    final http = [
      site.api.trim(),
      site.ext?.trim() ?? '',
    ].any((url) => url.startsWith('http://') || url.startsWith('https://'));
    return http ? 'HTTP 扩展' : 'Dex 插件 (Android)';
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final tag = _tag;
    final radius = BorderRadius.circular(AppRadii.xs);
    return Semantics(
      button: true,
      selected: widget.current,
      focusable: true,
      focused: widget.focused,
      label: '${widget.site.name}，$tag',
      onTap: widget.onTap,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: Duration.zero,
            decoration: BoxDecoration(
              borderRadius: radius,
              color: widget.current
                  ? palette.wash
                  : _hovered
                  ? palette.hover
                  : Colors.transparent,
            ),
            foregroundDecoration: widget.focused
                ? BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(
                      color: palette.focus,
                      width: AppFocus.ringWidth,
                    ),
                  )
                : null,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.site.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppType.label,
                      fontWeight: FontWeight.w500,
                      color: widget.current ? palette.ink : palette.t1,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  tag,
                  style: TextStyle(
                    fontSize: AppType.caption,
                    color: palette.t3,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                SizedBox.square(
                  dimension: 16,
                  child: widget.current
                      ? Icon(
                          Icons.radio_button_checked_rounded,
                          size: 16,
                          color: palette.ink,
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
