import 'dart:async';
import 'dart:math' as math;
import 'player_focus_guard.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import 'player_glass.dart';
import '../widgets/app_message.dart';
import '../widgets/focus_ring.dart';
import '../widgets/horizontal_scroll_area.dart';

/// 播放页「选集」抽屉里的一集（宿主装配，组件保持哑视图）。
class PlayerEpisodeOption {
  /// 0 基列表下标：只用于回调定位与测试构造，界面一律读 [ordinal]。
  final int index;
  final String name;
  final bool current;

  const PlayerEpisodeOption({
    required this.index,
    required this.name,
    this.current = false,
  });

  /// 1 基**列表位置**（`index + 1`，不补零）：显示 / Tooltip / 复制共用。
  ///
  /// 它回答「这次返回的列表里排第几」，不是「这是哪一集」；片段身份由
  /// `SegmentEpisodeKey` 按集名解析（失败才位置兜底），两者绝不互相换算。
  int get ordinal => index + 1;
}

/// 抽屉顶部的一条线路（`index` 是 `PlaybackSession.sources` 的下标）。
class PlayerLineChoice {
  final int index;
  final String name;

  /// 实际正在播放的线路。
  final bool current;

  /// 抽屉当前展示目录的线路；缺少当前集时可与 [current] 不同。
  final bool browsing;

  /// 本次会话里**确认失败**的线路（灰显不可点）；只是「用过」不算。
  final bool unavailable;

  const PlayerLineChoice({
    required this.index,
    required this.name,
    this.current = false,
    this.browsing = false,
    this.unavailable = false,
  });
}

/// 播放页选集抽屉视图模型（backlog §20）。
///
/// 只描述「现在能选什么」与「选中后通知谁」；切集 / 换线的管线仍在宿主。
class PlayerEpisodeListNav {
  final List<PlayerEpisodeOption> episodes;
  final List<PlayerLineChoice> lines;

  /// 当前线路名（副标题用）；为空时不显示。
  final String? lineName;

  /// 切集 / 换线进行中：整块禁用，防重复触发。
  final bool switching;

  /// 选集回调：参数是当前浏览线路里的集下标。
  final ValueChanged<int> onSelectEpisode;

  /// 当前目录是否就是实际播放线路；否则选集时走跨线路切集事务。
  final bool browsingPlayingLine;

  /// 换线路回调：参数是 `PlaybackSession.sources` 的下标。
  final ValueChanged<int> onSelectLine;

  const PlayerEpisodeListNav({
    required this.episodes,
    required this.lines,
    required this.onSelectEpisode,
    required this.onSelectLine,
    this.browsingPlayingLine = true,
    this.lineName,
    this.switching = false,
  });
}

/// 播放页右侧「选集 + 线路」抽屉（§20）。
///
/// - 由工具栏按钮控制 [open]，不从屏幕边缘热区触发（与直播频道抽屉区分）；
/// - 抽屉是模态侧面板：点遮罩 / Esc / 再点按钮都会收起；
/// - 选中某一集后**自动收起**（用户 2026-10-22 口径）；
/// - 换线路不收起抽屉，列表随会话更新（宿主的换线语义与 ⚙ 面板一致）。
class EpisodeDrawerLayer extends StatefulWidget {
  final bool open;
  final PlayerEpisodeListNav? nav;
  final VoidCallback onClose;
  final Widget child;
  final bool inline;
  final bool descending;
  final VoidCallback? onToggleOrder;
  final Widget? footer;
  final bool focusOnOpen;
  final PlayerFocusGuard? focusGuard;
  final int? focusRevision;

  const EpisodeDrawerLayer({
    super.key,
    required this.open,
    required this.nav,
    required this.onClose,
    required this.child,
    this.focusGuard,
    this.focusRevision,
  }) : inline = false,
       descending = false,
       onToggleOrder = null,
       footer = null,
       focusOnOpen = true;

  const EpisodeDrawerLayer.page({
    super.key,
    required this.nav,
    required this.onClose,
    required this.descending,
    required this.onToggleOrder,
    this.footer,
    this.focusOnOpen = false,
    this.focusGuard,
    this.focusRevision,
  }) : inline = true,
       open = true,
       child = const SizedBox.shrink();

  @override
  State<EpisodeDrawerLayer> createState() => _EpisodeDrawerLayerState();
}

class _EpisodeDrawerLayerState extends State<EpisodeDrawerLayer> {
  static const double _panelMaxWidth = 320;
  static const double _topInset = 54;
  static const double _bottomInset = 96;
  static const double _itemExtent = 46;
  static final _numberedTitle = RegExp(
    r'^(?:第\s*)?[\d一二三四五六七八九十百零〇两\s]+(?:集|话|期)?$',
  );

  bool get _compactTiles =>
      widget.nav?.episodes.every(
        (episode) => _numberedTitle.hasMatch(episode.name.trim()),
      ) ??
      true;

  int get _gridColumns {
    final scale =
        MediaQuery.textScalerOf(context).scale(AppType.label) / AppType.label;
    return _compactTiles ? (5 / scale).floor().clamp(2, 5) : 2;
  }

  double get _tileHeight {
    if (!_compactTiles) return 48;
    if (!context.isGlass) return 36;
    return (MediaQuery.sizeOf(context).height * .054).clamp(36, 48);
  }
  double get _tileExtent => _tileHeight + 8;

  /// 悬停显示完整集名的等待时长（Tooltip 默认是 0，划过就会闪）。
  static const Duration _tooltipWait = Duration(milliseconds: 400);

  /// 右键菜单文案；复制内容与界面 / Tooltip 同源，避免「界面 1、复制 01」。
  static const String _copyMenuLabel = '复制集信息（序号 : 原名）';

  final ScrollController _scrollController = ScrollController();

  /// 线路胶囊条的横向滚动控制器。
  ///
  /// 桌面鼠标默认拖不动 `ListView`，滚轮又只有 `dy` —— 两者都要靠
  /// [HorizontalScrollArea] 补，控制器必须与它共用同一个实例。
  final ScrollController _lineScrollController = ScrollController();

  final FocusNode _focusNode = FocusNode(debugLabel: 'episode-drawer');

  /// 键盘游标（与「当前集」分开：↑↓ 只是移动焦点，Enter 才切集）。
  int _cursor = 0;

  /// 面板是否在树里：完全关闭后卸载，避免隐藏内容进入语义树 / 测试查找。
  bool _panelMounted = false;

  int get _currentIndex {
    final episodes = widget.nav?.episodes ?? const <PlayerEpisodeOption>[];
    final index = episodes.indexWhere((episode) => episode.current);
    return index < 0 ? 0 : _visualIndex(index);
  }

  int _visualIndex(int index) => widget.descending
      ? (widget.nav?.episodes.length ?? 0) - 1 - index
      : index;

  Future<void> _requestDrawerFocus(int? revision) async {
    final guard = widget.focusGuard;
    if (guard != null &&
        (revision == null ||
            !await guard.mayRequestFocus(revision: revision))) {
      return;
    }
    if (!mounted || !widget.open || !identical(guard, widget.focusGuard)) {
      return;
    }
    if (guard != null && guard.revision != revision) return;
    _focusNode.requestFocus();
  }

  @override
  void initState() {
    super.initState();
    _cursor = _currentIndex;
    _panelMounted = widget.open;
    if (widget.open) {
      final revision = widget.focusRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.open) return;
        _scrollToCursor(animate: false);
        if (widget.focusOnOpen) unawaited(_requestDrawerFocus(revision));
      });
    }
  }

  @override
  void didUpdateWidget(covariant EpisodeDrawerLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open && !oldWidget.open) {
      _panelMounted = true;
      _cursor = _currentIndex;
      final revision = widget.focusRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.open) return;
        _scrollToCursor(animate: false);
        if (widget.focusOnOpen) unawaited(_requestDrawerFocus(revision));
      });
    } else if (!widget.open && oldWidget.open) {
      _focusNode.unfocus();
    }
    if (widget.inline && oldWidget.descending != widget.descending) {
      _cursor = _visualIndex(
        _cursor,
      ).clamp(0, math.max(0, widget.nav!.episodes.length - 1));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToCursor(animate: false);
      });
    }
    if (widget.open && !widget.inline) {
      final length = widget.nav?.episodes.length ?? 0;
      if (length == 0) {
        // 会话被关闭：没有可选项时直接收起，避免空抽屉挂在屏幕上。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              widget.open &&
              (widget.nav?.episodes.isEmpty ?? true)) {
            widget.onClose();
          }
        });
      } else if (_cursor >= length) {
        _cursor = length - 1;
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _lineScrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _scrollToCursor({bool animate = true}) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final extent = widget.inline ? _tileExtent : _itemExtent;
    final row = widget.inline ? _cursor ~/ _gridColumns : _cursor;
    final center = widget.inline && context.isGlass ? _tileHeight / 2 : extent;
    final target = (row * extent - position.viewportDimension / 2 + center)
        .clamp(0.0, position.maxScrollExtent)
        .toDouble();
    if (animate && !AppMotion.reduced(context)) {
      _scrollController.animateTo(
        target,
        duration: AppMotion.enter,
        curve: AppMotion.ease,
      );
    } else {
      _scrollController.jumpTo(target);
    }
  }

  void _moveCursor(int delta) {
    final length = widget.nav?.episodes.length ?? 0;
    if (length == 0) return;
    final next = (_cursor + delta).clamp(0, length - 1);
    if (next == _cursor) return;
    setState(() => _cursor = next);
    _scrollToCursor();
  }

  void _select(int index) {
    final nav = widget.nav;
    if (nav == null || nav.switching) return;
    if (index < 0 || index >= nav.episodes.length) return;
    nav.onSelectEpisode(nav.episodes[_visualIndex(index)].index);
    widget.onClose();
  }

  /// 显示 / Tooltip / 复制共用的唯一格式源：`序号 : 原名`（序号不补零）。
  String _episodeLabel(PlayerEpisodeOption episode) =>
      '${episode.ordinal} : ${episode.name}';

  Future<void> _copyEpisode(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showAppMessage('已复制选集序号与集名', type: AppMessageType.success);
  }

  /// 行右键菜单：只复制，**绝不触发切集**（与时间轴右键菜单同一范式）。
  Future<void> _showEpisodeMenu(
    int index,
    String copyText,
    TapUpDetails details,
  ) async {
    if (_cursor != index) {
      setState(() => _cursor = index);
    }
    final revision = widget.focusGuard?.revision;
    final choice = await showMenu<int>(
      context: context,
      color: PlayerGlass.popupColor(context),
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      menuPadding: PlayerGlass.popupPadding,
      shape: PlayerGlass.popupShape(context),
      position: RelativeRect.fromLTRB(
        details.globalPosition.dx,
        details.globalPosition.dy,
        details.globalPosition.dx,
        details.globalPosition.dy,
      ),
      items: const [
        PlayerActionMenuItem<int>(
          key: ValueKey('episode-drawer-copy-menu-item'),
          value: 0,
          height: 36,
          child: Row(
            children: [
              Icon(Icons.content_copy_rounded, size: 15),
              SizedBox(width: AppSpacing.sm),
              Text(_copyMenuLabel),
            ],
          ),
        ),
      ],
    );
    if (!mounted) return;
    // 菜单是独立路由：关闭后把焦点还给抽屉，键盘游标才能继续用（方案 §4.3）。
    unawaited(_requestDrawerFocus(revision));
    if (choice != 0) return;
    await _copyEpisode(copyText);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    // 目录游标不接管 Tab 到达的开关、线路和排序按钮。
    if (widget.inline && !node.hasPrimaryFocus) return KeyEventResult.ignored;
    // Ctrl+C：复制游标行（不切集、不收起抽屉）。
    if (key == LogicalKeyboardKey.keyC &&
        HardwareKeyboard.instance.isControlPressed) {
      final episodes = widget.nav?.episodes ?? const <PlayerEpisodeOption>[];
      if (episodes.isNotEmpty) {
        final episode =
            episodes[_visualIndex(_cursor.clamp(0, episodes.length - 1))];
        unawaited(_copyEpisode(_episodeLabel(episode)));
      }
      return KeyEventResult.handled;
    }
    if (widget.inline &&
        (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight)) {
      _moveCursor(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveCursor(widget.inline ? -_gridColumns : -1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveCursor(widget.inline ? _gridColumns : 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      setState(() => _cursor = 0);
      _scrollToCursor();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      final length = widget.nav?.episodes.length ?? 0;
      if (length > 0) {
        setState(() => _cursor = length - 1);
        _scrollToCursor();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _select(_cursor);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final nav = widget.nav;
    if (nav == null || (!_panelMounted && !widget.open)) {
      return widget.child;
    }
    if (widget.inline) {
      return Focus(
        focusNode: _focusNode,
        onKeyEvent: _onKey,
        child: _buildContents(context, nav, context.palette),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(_panelMaxWidth, constraints.maxWidth * 0.8);
        return Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            // 遮罩：盖住视频与控制条，点空白处收起（模态侧面板）。
            AnimatedOpacity(
              duration: AppMotion.durationOf(
                context,
                widget.open ? AppMotion.enter : AppMotion.exit,
              ),
              curve: widget.open ? AppMotion.ease : Curves.easeInCubic,
              opacity: widget.open ? 1 : 0,
              child: IgnorePointer(
                ignoring: !widget.open,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onClose,
                  child: const ColoredBox(color: Color(0x66000000)),
                ),
              ),
            ),
            AnimatedPositioned(
              duration: AppMotion.durationOf(
                context,
                widget.open ? AppMotion.enter : AppMotion.exit,
              ),
              curve: widget.open ? AppMotion.ease : Curves.easeInCubic,
              top: _topInset,
              bottom: _bottomInset,
              right: widget.open ? 0 : -width,
              width: width,
              onEnd: () {
                if (!widget.open && _panelMounted) {
                  setState(() => _panelMounted = false);
                }
              },
              child: IgnorePointer(
                ignoring: !widget.open,
                child: Focus(
                  focusNode: _focusNode,
                  onKeyEvent: _onKey,
                  child: _buildPanel(context, nav),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPanel(BuildContext context, PlayerEpisodeListNav nav) {
    final palette = context.palette;
    return Container(
      key: const ValueKey('episode-drawer-panel'),
      // 跟随主题（与「播放设置」「弹幕设置」抽屉同一套 player 色）：
      // 浅色主题下原先写死的深底 + 白描边会显得突兀（2026-10-27 实机反馈）。
      decoration: BoxDecoration(
        color: palette.playerChrome,
        border: Border(
          left: BorderSide(
            color: palette.playerText.withValues(alpha: 0.12),
            width: 1,
          ),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 24,
            offset: Offset(-8, 0),
          ),
        ],
      ),
      child: _buildContents(context, nav, palette),
    );
  }

  Widget _buildContents(
    BuildContext context,
    PlayerEpisodeListNav nav,
    AppPalette palette,
  ) {
    if (widget.inline) return _buildInlineContents(context, nav, palette);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.inline) _buildHeader(context, nav, palette),
        if (nav.lines.length > 1) _buildLinePills(context, nav, palette),
        const Divider(height: 1),
        Expanded(
          child: nav.episodes.isEmpty
              ? const Center(child: Text('当前线路没有可选剧集'))
              : ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemExtent: _itemExtent,
                  itemCount: nav.episodes.length,
                  itemBuilder: (context, index) =>
                      _buildEpisodeRow(context, nav, palette, index),
                ),
        ),
        if (widget.footer != null) ...[
          const Divider(height: 1),
          widget.footer!,
        ],
      ],
    );
  }

  Widget _buildInlineContents(
    BuildContext context,
    PlayerEpisodeListNav nav,
    AppPalette palette,
  ) {
    final short = context.isGlass && MediaQuery.sizeOf(context).height <= 620;
    return Padding(
      padding: short
          ? const EdgeInsets.fromLTRB(15, 4, 15, 4)
          : context.isGlass
          ? const EdgeInsets.fromLTRB(19, 11, 19, 16)
          : const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (nav.lines.isNotEmpty) ...[
            SizedBox(
              height: 28,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '线路',
                  style: TextStyle(color: palette.t2, fontSize: AppType.label),
                ),
              ),
            ),
            SizedBox(height: context.isGlass ? 8 : 12),
            _buildLinePills(context, nav, palette),
            const SizedBox(height: 12),
          ],
          SizedBox(
            height: 32,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '共 ${nav.episodes.length} 集',
                    style: TextStyle(
                      color: palette.t2,
                      fontSize: AppType.label,
                      fontFeatures: AppType.numbers,
                    ),
                  ),
                ),
                if (widget.onToggleOrder != null)
                  FocusOutline(
                    radius: AppRadii.pill,
                    child: TextButton.icon(
                      onPressed: widget.onToggleOrder,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.standard,
                        foregroundColor: palette.t1,
                        backgroundColor: palette.s2,
                        textStyle: context.isGlass
                            ? Theme.of(context).textTheme.labelSmall
                            : const TextStyle(fontSize: AppType.caption),
                      ),
                      icon: Icon(
                        widget.descending
                            ? Icons.arrow_downward_rounded
                            : Icons.arrow_upward_rounded,
                        size: 14,
                      ),
                      label: Text(widget.descending ? '倒序' : '正序'),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: nav.episodes.isEmpty
                ? const Center(child: Text('当前线路没有可选剧集'))
                : GridView.builder(
                    controller: _scrollController,
                    padding: EdgeInsets.zero,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: _gridColumns,
                      mainAxisExtent: _tileHeight,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                    ),
                    itemCount: nav.episodes.length,
                    itemBuilder: (context, index) =>
                        _buildEpisodeTile(nav, palette, index),
                  ),
          ),
          if (widget.footer != null) ...[
            const SizedBox(height: 12),
            const Divider(height: 1),
            widget.footer!,
          ],
        ],
      ),
    );
  }

  Widget _buildEpisodeTile(
    PlayerEpisodeListNav nav,
    AppPalette palette,
    int index,
  ) {
    final episode = nav.episodes[_visualIndex(index)];
    final selected = episode.current;
    final label = _episodeLabel(episode);
    return Tooltip(
      message: label,
      waitDuration: _tooltipWait,
      excludeFromSemantics: true,
      child: Semantics(
        selected: selected,
        child: FocusRing(
          key: ValueKey('episode-drawer-item-${episode.index}'),
          semanticLabel: '第 ${episode.ordinal} 项，${episode.name}',
          onTap: nav.switching ? null : () => _select(index),
          borderRadius: BorderRadius.circular(AppRadii.sm),
          child: SizedBox.expand(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: nav.switching ? null : () => _select(index),
              onSecondaryTapUp: nav.switching
                  ? null
                  : (details) =>
                        unawaited(_showEpisodeMenu(index, label, details)),
              child: MouseRegion(
                cursor: nav.switching
                    ? SystemMouseCursors.basic
                    : SystemMouseCursors.click,
                onEnter: (_) => setState(() => _cursor = index),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: context.isGlass
                      ? PlayerGlass.chip(selected: selected, hovered: index == _cursor, radius: 13)
                      : BoxDecoration(
                    color: selected
                        ? palette.wash
                        : (index == _cursor ? palette.s3 : palette.s2),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    border: Border.all(
                      color: selected ? palette.ink : palette.line,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (selected && _compactTiles) ...[
                        Icon(
                          Icons.equalizer_rounded,
                          size: 12,
                          color: palette.ink,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(
                          _compactTiles ? '${episode.ordinal}' : label,
                          key: ValueKey('episode-drawer-name-${episode.index}'),
                          maxLines: _compactTiles ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: _compactTiles
                              ? TextAlign.center
                              : TextAlign.start,
                          style: TextStyle(
                            fontSize: context.isGlass ? 14 : AppType.label,
                            fontWeight: FontWeight.w600,
                            fontFeatures: AppType.numbers,
                            color: nav.switching
                                ? palette.t3
                                : (selected ? palette.ink : palette.t1),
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
    );
  }

  Widget _buildHeader(
    BuildContext context,
    PlayerEpisodeListNav nav,
    AppPalette palette,
  ) {
    final subtitle = nav.lineName == null || nav.lineName!.isEmpty
        ? '共 ${nav.episodes.length} 集'
        : '共 ${nav.episodes.length} 集 · ${nav.lineName}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: palette.accentWash,
              borderRadius: BorderRadius.circular(AppRadii.sm),
              border: Border.all(
                color: palette.accentInk.withValues(alpha: 0.3),
                width: 0.8,
              ),
            ),
            child: Center(
              child: Icon(
                Icons.playlist_play_rounded,
                size: 17,
                color: palette.accentInk,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '选集',
                  style: TextStyle(
                    color: palette.playerText,
                    fontSize: AppType.title,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.playerText.withValues(alpha: 0.72),
                    fontSize: AppType.caption,
                  ),
                ),
              ],
            ),
          ),
          FocusOutline(
            key: const ValueKey('episode-drawer-close'),
            radius: AppRadii.pill,
            child: IconButton(
              icon: Icon(
                Icons.close_rounded,
                size: 18,
                color: palette.playerText.withValues(alpha: 0.78),
              ),
              tooltip: '关闭（Esc）',
              onPressed: widget.onClose,
            ),
          ),
        ],
      ),
    );
  }

  /// 横向滚动的线路选择；面板内用短横标签，独立抽屉保留胶囊。
  ///
  /// 桌面鼠标默认拖不动横向 `ListView`、滚轮又只给 `dy`，所以统一交给
  /// [HorizontalScrollArea]（与影片分类栏同一套口径）。
  Widget _buildLinePills(
    BuildContext context,
    PlayerEpisodeListNav nav,
    AppPalette palette,
  ) {
    final onAccent = Theme.of(context).colorScheme.onPrimary;
    return SizedBox(
      height: widget.inline ? 32 : 46,
      child: HorizontalScrollArea(
        controller: _lineScrollController,
        child: ListView.separated(
          controller: _lineScrollController,
          // 胶囊自己是 `GestureDetector(onTap:)`，与拖拽共用一个手势竞技场：
          // 默认 `DragStartBehavior.start` 会把「接受拖拽」之前的位移整段丢掉
          // —— 按住胶囊拖完全不动（只有按住 8px 空白才滚）。改从按下点起算。
          dragStartBehavior: DragStartBehavior.down,
          scrollDirection: Axis.horizontal,
          padding: widget.inline
              ? EdgeInsets.zero
              : const EdgeInsets.fromLTRB(12, 8, 12, 8),
          itemCount: nav.lines.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final line = nav.lines[index];
            if (widget.inline) return _buildInlineLineTab(nav, line, palette);
            final disabled = nav.switching || line.unavailable;
            final background = line.current
                ? palette.accent
                : line.browsing
                ? palette.accentWash
                : palette.playerText.withValues(alpha: 0.08);
            final foreground = line.current
                ? onAccent
                : line.browsing
                ? palette.accentInk
                : palette.playerText.withValues(alpha: 0.78);
            return FocusRing(
              key: ValueKey('episode-drawer-line-${line.index}'),
              onTap: disabled
                  ? null
                  : () {
                      if (!line.browsing) nav.onSelectLine(line.index);
                    },
              semanticLabel: line.unavailable ? '${line.name}（不可用）' : line.name,
              borderRadius: const BorderRadius.all(
                Radius.circular(AppRadii.pill),
              ),
              child: AnimatedOpacity(
                duration: Duration.zero,
                opacity: disabled && !line.current ? 0.4 : 1,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: disabled
                      ? null
                      : () {
                          if (!line.browsing) nav.onSelectLine(line.index);
                        },
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: background,
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      border: Border.all(
                        color: line.current || line.browsing
                            ? palette.accentInk.withValues(alpha: 0.6)
                            : palette.playerText.withValues(alpha: 0.10),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (line.current) ...[
                          Icon(
                            Icons.play_arrow_rounded,
                            size: 13,
                            color: foreground,
                          ),
                          const SizedBox(width: 2),
                        ],
                        Flexible(
                          child: Text(
                            line.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: foreground,
                              fontSize: AppType.caption,
                              fontWeight: FontWeight.w500,
                              decoration: line.unavailable
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildInlineLineTab(
    PlayerEpisodeListNav nav,
    PlayerLineChoice line,
    AppPalette palette,
  ) {
    final selected =
        line.browsing ||
        (line.current && !nav.lines.any((choice) => choice.browsing));
    final label = line.unavailable ? '${line.name}（不可用）' : line.name;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 264),
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Semantics(
          selected: selected,
          child: TextButton(
            key: ValueKey('episode-drawer-line-${line.index}'),
            onPressed: nav.switching || line.unavailable
                ? null
                : () {
                    if (!line.browsing) nav.onSelectLine(line.index);
                  },
            style:
                TextButton.styleFrom(
                  animationDuration: Duration.zero,
                  foregroundColor: selected ? palette.ink : palette.t2,
                  disabledForegroundColor: palette.t3,
                  backgroundColor: Colors.transparent,
                  overlayColor: Colors.transparent,
                  splashFactory: NoSplash.splashFactory,
                  shape: const RoundedRectangleBorder(),
                  side: BorderSide.none,
                  minimumSize: const Size(32, 32),
                  padding: EdgeInsets.symmetric(horizontal: context.isGlass ? 12 : 14),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.standard,
                  textStyle: TextStyle(
                    fontFamily: context.isGlass ? AppType.family : null,
                    fontFamilyFallback: context.isGlass ? AppType.fallback : null,
                    fontSize: context.isGlass ? 12 : AppType.label,
                    fontWeight: FontWeight.w500,
                  ),
                ).copyWith(
                  backgroundBuilder: (_, states, child) {
                    final focused = states.contains(WidgetState.focused);
                    if (context.isGlass) {
                      return DecoratedBox(
                        decoration: PlayerGlass.chip(
                          selected: selected,
                          focused: focused,
                          hovered: states.contains(WidgetState.hovered),
                        ),
                        child: child,
                      );
                    }
                    if (!selected && !focused) return child!;
                    return Stack(
                      alignment: Alignment.bottomCenter,
                      children: [
                        child!,
                        Positioned(
                          bottom: 1,
                          child: SizedBox(
                            width: focused ? 26 : 20,
                            height: focused ? 3 : 2,
                            child: ColoredBox(color: palette.ink),
                          ),
                        ),
                      ],
                    );
                  },
                ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (line.current)
                  const Icon(Icons.play_arrow_rounded, size: 13),
                Flexible(
                  child: Text(
                    line.name,
                    semanticsLabel: label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEpisodeRow(
    BuildContext context,
    PlayerEpisodeListNav nav,
    AppPalette palette,
    int index,
  ) {
    final episode = nav.episodes[_visualIndex(index)];
    final isCurrent = episode.current;
    final isCursor = index == _cursor;
    // 序号只表示「这次列表里的位置」（1 基、不补零），不是集号。
    final ordinalText = episode.ordinal.toString();
    final copyText = _episodeLabel(episode);
    final item = MergeSemantics(
      child: Semantics(
        selected: isCurrent,
        child: FocusRing(
          onTap: nav.switching ? null : () => _select(index),
          semanticLabel: '第 ${episode.ordinal} 项，${episode.name}',
          borderRadius: BorderRadius.circular(AppRadii.sm),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: nav.switching ? null : () => _select(index),
            // 右键只给「复制」入口，绝不切集（切集仍只走左键 / Enter）。
            onSecondaryTapUp: nav.switching
                ? null
                : (details) =>
                      unawaited(_showEpisodeMenu(index, copyText, details)),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) {
                if (isCursor) return;
                setState(() => _cursor = index);
              },
              child: AnimatedContainer(
                duration: Duration.zero,
                height: _itemExtent - 4,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: isCurrent
                      ? palette.accentInk.withValues(alpha: 0.22)
                      : (isCursor
                            ? palette.playerText.withValues(alpha: 0.08)
                            : Colors.transparent),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(
                    color: isCurrent
                        ? palette.accentInk.withValues(alpha: 0.45)
                        : (isCursor
                              ? palette.playerText.withValues(alpha: 0.12)
                              : Colors.transparent),
                    width: 1,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      // 三位数（100+ 集）自然撑开，两位及以内固定 30 宽，不挤爆 320 面板。
                      constraints: const BoxConstraints(minWidth: 30),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? palette.accentInk.withValues(alpha: 0.25)
                            : palette.playerText.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(AppRadii.xs),
                      ),
                      child: Text(
                        ordinalText,
                        key: ValueKey(
                          'episode-drawer-ordinal-${episode.index}',
                        ),
                        style: TextStyle(
                          color: isCurrent
                              ? palette.accentInk
                              : palette.playerText.withValues(alpha: 0.55),
                          fontSize: AppType.caption,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    // 分隔独立成 Text：名字仍是独立 Text，语义 / 测试按原名检索不受影响。
                    Text(
                      ' : ',
                      style: TextStyle(
                        color: palette.playerText.withValues(alpha: 0.4),
                        fontSize: AppType.caption,
                      ),
                    ),
                    Expanded(
                      child: Tooltip(
                        message: copyText,
                        waitDuration: _tooltipWait,
                        excludeFromSemantics: true,
                        constraints: const BoxConstraints(
                          maxWidth: _panelMaxWidth,
                        ),
                        child: Text(
                          episode.name,
                          key: ValueKey('episode-drawer-name-${episode.index}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isCurrent
                                ? palette.playerText
                                : palette.playerText.withValues(alpha: 0.82),
                            fontSize: AppType.body,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                    if (isCurrent)
                      Icon(
                        Icons.play_arrow_rounded,
                        size: 15,
                        color: palette.accentInk,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: widget.inline ? 3 : 10,
        vertical: 1,
      ),
      child: KeyedSubtree(
        key: ValueKey('episode-drawer-item-${episode.index}'),
        child: item,
      ),
    );
  }
}
