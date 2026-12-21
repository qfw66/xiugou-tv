import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/api/douban_repository.dart';
import '../../../core/history/search_history_repository.dart';
import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import '../../theme/app_tokens.dart';

typedef HotTitlePageLoader = Future<DoubanTitlePage> Function({
  required int start,
  required int count,
});
typedef TitleSuggestionLoader = Future<List<String>> Function(String query, CancelToken cancel);
typedef _SearchOption = ({String title, bool history, int rank});

class HomeTitleSuggestions extends StatefulWidget {
  const HomeTitleSuggestions({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.load,
    required this.submit,
    required this.field,
    this.loadPage,
    this.loadSuggestions,
    this.page,
    this.history,
    this.owner,
    this.onSelectSites,
    this.sitesUnavailableReason,
    this.loadEnabled = true,
    this.enabled = true,
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final Future<List<String>> Function() load;
  final HotTitlePageLoader? loadPage;
  final TitleSuggestionLoader? loadSuggestions;
  final Object? page;
  final bool loadEnabled, enabled;
  final ValueChanged<String> submit;
  final SearchHistoryRepository? history;
  final Object? owner;
  final VoidCallback? onSelectSites;
  final String? sitesUnavailableReason;
  final Widget Function(
    ValueChanged<String>,
    Map<ShortcutActivator, VoidCallback>,
  ) field;

  @override
  State<HomeTitleSuggestions> createState() => _HomeTitleSuggestionsState();
}

class _HomeTitleSuggestionsState extends State<HomeTitleSuggestions> {
  static const _pageSize = 10;
  final _portal = OverlayPortalController();
  final _scroll = ScrollController();
  final _hotScroll = ScrollController();
  List<String> _titles = const [];
  List<String>? _legacyTitles;
  List<_SearchOption> _options = const [];
  int _generation = 0, _nextStart = 0, _active = -1;
  bool _dismissed = false, _loading = false, _failed = false;
  bool _loaded = false, _hasMore = true;
  TextEditingValue? _last;
  Timer? _debounce;
  CancelToken? _request;
  List<String> _suggestions = const [];
  bool _suggestionsFailed = false;

  bool get _typed => widget.controller.text.trim().isNotEmpty;

  String _identity(_SearchOption option) =>
      '${option.history}:${SearchHistory.identity(option.title)}';
  bool get _open =>
      widget.enabled &&
      widget.focusNode.hasFocus &&
      !_dismissed &&
      widget.controller.value.composing.isCollapsed;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_focusChanged);
    widget.controller.addListener(_edit);
    widget.history?.addListener(_historyChanged);
    if (widget.focusNode.hasFocus) _scheduleFocusChanged();
  }

  void _scheduleFocusChanged() {
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && generation == _generation) _focusChanged();
    });
  }

  @override
  void didUpdateWidget(HomeTitleSuggestions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.history != widget.history) {
      oldWidget.history?.removeListener(_historyChanged);
      widget.history?.addListener(_historyChanged);
    }
    final ownerChanged = oldWidget.owner != widget.owner ||
        oldWidget.focusNode != widget.focusNode ||
        oldWidget.controller != widget.controller ||
        oldWidget.history != widget.history ||
        (oldWidget.loadPage == null) != (widget.loadPage == null);
    if (ownerChanged) {
      oldWidget.focusNode.removeListener(_focusChanged);
      oldWidget.controller.removeListener(_edit);
      widget.focusNode.addListener(_focusChanged);
      widget.controller.addListener(_edit);
      _titles = const [];
      _legacyTitles = null;
      _options = const [];
      _active = -1;
      _nextStart = 0;
      _loaded = false;
      _hasMore = true;
      _failed = false;
      _last = null;
    }
    if (_typed && oldWidget.page != widget.page) {
      _dismissed = true;
      _invalidatePending();
      _options = const [];
      _active = -1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _dismissed) _refresh();
      });
    } else if (ownerChanged ||
        oldWidget.loadEnabled != widget.loadEnabled ||
        oldWidget.enabled != widget.enabled) {
      _invalidatePending();
      _scheduleFocusChanged();
    }
  }

  void _invalidatePending() {
    ++_generation;
    _loading = false;
    _cancelSuggestions();
  }

  void _cancelSuggestions() {
    _debounce?.cancel();
    _debounce = null;
    _request?.cancel();
    _request = null;
    _suggestions = const [];
    _suggestionsFailed = false;
  }

  @override
  void dispose() {
    _invalidatePending();
    widget.focusNode.removeListener(_focusChanged);
    widget.controller.removeListener(_edit);
    widget.history?.removeListener(_historyChanged);
    _scroll.dispose();
    _hotScroll.dispose();
    super.dispose();
  }

  void _historyChanged() {
    if (mounted && !_typed) _refresh();
  }

  void _focusChanged() {
    _dismissed = false;
    if (!widget.enabled || !widget.focusNode.hasFocus) {
      _invalidatePending();
      _refresh();
      return;
    }
    _last = widget.controller.value;
    if (!_loaded) _failed = false;
    _updateContent();
  }

  Future<void> _loadMore() async {
    if (!_open || _typed || !widget.loadEnabled || _loading || !_hasMore) return;
    final generation = _generation;
    final start = _nextStart;
    _loading = true;
    _failed = false;
    _refresh();
    try {
      final DoubanTitlePage page;
      final loadPage = widget.loadPage;
      if (loadPage != null) {
        page = await loadPage(start: start, count: _pageSize);
      } else {
        final titles = _legacyTitles ?? await widget.load();
        if (!mounted || generation != _generation) return;
        _legacyTitles = titles;
        final end = math.min(start + _pageSize, titles.length);
        page = DoubanTitlePage(
          titles: titles.sublist(math.min(start, end), end),
          rawCount: math.max(0, end - start),
          start: start,
          total: titles.length,
        );
      }
      if (!mounted || generation != _generation) return;
      if (page.start != start || page.rawCount < 0) {
        throw const DoubanException('热搜分页位置无效');
      }
      final seen = _titles.map(SearchHistory.identity).toSet();
      final added = <String>[];
      for (final title in page.titles) {
        final text = title.trim();
        if (text.isNotEmpty && seen.add(SearchHistory.identity(text))) {
          added.add(text);
        }
      }
      _titles = [..._titles, ...added];
      _nextStart = page.nextStart;
      _hasMore = page.hasMore && page.nextStart > start && added.isNotEmpty;
      _loaded = true;
    } catch (_) {
      if (!mounted || generation != _generation) return;
      _failed = true;
    }
    if (!mounted || generation != _generation) return;
    _loading = false;
    if (!_typed) _refresh();
  }

  void _edit() {
    final next = widget.controller.value;
    if (next.text == _last?.text && next.composing == _last?.composing) return;
    _cancelSuggestions();
    _last = next;
    _dismissed = false;
    _updateContent();
  }

  void _updateContent() {
    if (_open && _typed) {
      final load = widget.loadSuggestions;
      if (load == null) {
        _suggestionsFailed = true;
      } else if (_request == null) {
        final cancel = _request = CancelToken();
        final query = widget.controller.text.trim();
        _debounce = Timer(const Duration(milliseconds: 250), () async {
          try {
            final titles = await load(query, cancel);
            if (cancel.isCancelled) return;
            _suggestions = titles;
          } catch (_) {
            if (cancel.isCancelled) return;
            _suggestionsFailed = true;
          }
          _debounce = null;
          _refresh();
        });
      }
    } else if (_open) {
      unawaited(widget.history?.initialize());
      if (!_loaded && !_failed) unawaited(_loadMore());
    }
    _refresh();
  }

  void _refresh() {
    final typed = _typed;
    final matches = <_SearchOption>[];
    if (_open && typed) {
      for (final title in _suggestions) {
        matches.add((title: title, history: false, rank: 0));
      }
    } else if (_open) {
      for (var index = 0; widget.loadEnabled && index < _titles.length; index++) {
        matches.add((title: _titles[index], history: false, rank: index + 1));
      }
      final seen = <String>{};
      for (final title in widget.history?.entries ?? const <String>[]) {
        final key = SearchHistory.identity(title);
        if (seen.add(key)) {
          matches.add((title: title, history: true, rank: 0));
        }
      }
    }
    setState(() {
      _options = matches;
      _active = -1;
    });
    if (_open &&
        (typed || widget.loadEnabled || widget.history != null ||
            widget.onSelectSites != null || widget.sitesUnavailableReason != null)) {
      _portal.show();
    } else if (_portal.isShowing) {
      _portal.hide();
    }
  }

  void _dismiss() {
    _dismissed = true;
    _invalidatePending();
    _refresh();
  }

  void _selectSites() {
    if (widget.onSelectSites == null || widget.sitesUnavailableReason != null) {
      return;
    }
    _dismiss();
    widget.focusNode.unfocus();
    widget.onSelectSites!();
  }

  void _submit(String title) {
    if (!widget.enabled || !widget.controller.value.composing.isCollapsed) return;
    final query = title.trim();
    _dismiss();
    if (query.isNotEmpty) unawaited(widget.history?.record(query));
    widget.submit(query);
  }

  void _choose(String title) {
    if (!widget.controller.value.composing.isCollapsed) return;
    widget.controller.value = TextEditingValue(
      text: title,
      selection: TextSelection.collapsed(offset: title.length),
    );
    _submit(title);
  }

  void _step(int direction) {
    if (_options.isEmpty) return;
    setState(
      () => _active = _active < 0 && direction < 0
          ? _options.length - 1
          : (_active + direction) % _options.length,
    );
  }

  /// Consume a wheel delta in the inner list, then pass the remainder to the
  /// outer history scroller. Register inside the list before Scrollable does.
  void _hotWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      var remaining = event.scrollDelta.dy;
      if (_hotScroll.hasClients) {
        final position = _hotScroll.position;
        final target = (position.pixels + remaining).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        remaining -= target - position.pixels;
        _hotScroll.jumpTo(target);
      }
      if (remaining != 0 && _scroll.hasClients) {
        final position = _scroll.position;
        _scroll.jumpTo((position.pixels + remaining).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ));
      }
    });
  }

  void _submitActiveOrText() {
    if (!_open) return;
    if (_active >= 0) {
      _choose(_options[_active].title);
    } else if (_typed) {
      _submit(widget.controller.text);
    }
  }

  @override
  Widget build(BuildContext context) => OverlayPortal.overlayChildLayoutBuilder(
    controller: _portal,
    overlayChildBuilder: _panel,
    child: Listener(
      onPointerDown: (_) {
        if (_dismissed && widget.enabled && widget.focusNode.hasFocus) {
          _focusChanged();
        }
      },
      child: widget.field(_submit, {
        if (_open) const SingleActivator(LogicalKeyboardKey.escape): _dismiss,
        if (_open && (_typed || _active >= 0)) ...{
          const SingleActivator(LogicalKeyboardKey.enter): _submitActiveOrText,
          const SingleActivator(LogicalKeyboardKey.numpadEnter): _submitActiveOrText,
        },
        if (_options.isNotEmpty) ...{
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _step(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _step(-1),
          if (_active >= 0 && _options[_active].history)
            const SingleActivator(LogicalKeyboardKey.delete): () {
              if (_active >= 0 && _options[_active].history) {
                unawaited(widget.history?.remove(_options[_active].title));
              }
            },
        },
      }),
    ),
  );

  Widget _message(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Text(
      label,
      style: TextStyle(color: context.palette.t2, fontSize: AppType.label),
    ),
  );

  Widget _hotSection(BuildContext context, double width, List<_SearchOption> hot) {
    const gap = 4.0;
    final minCell = 8.5 * MediaQuery.textScalerOf(context).scale(AppType.label);
    final columns = width >= minCell * 2 + gap ? 2 : 1;
    return SizedBox(
      key: const ValueKey('home-hot-titles-section'),
      height: 240,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, bounds) => SingleChildScrollView(
                key: const ValueKey('home-hot-titles-scroll'),
                controller: _hotScroll,
                primary: false,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: bounds.maxHeight),
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerSignal: _hotWheel,
                    child: hot.isNotEmpty
                        ? Wrap(
                            spacing: gap,
                            runSpacing: 2,
                            children: [
                              for (final option in hot)
                                SizedBox(
                                  key: ValueKey(_identity(option)),
                                  width: (width - (columns - 1) * gap) / columns,
                                  child: _item(context, option),
                                ),
                            ],
                          )
                        : _message(
                            context,
                            _loading
                                ? '热搜加载中…'
                                : _failed
                                ? '热搜暂不可用'
                                : '暂无热搜',
                          ),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            height: math.max(
              36.0,
              MediaQuery.textScalerOf(context).scale(AppType.body) * 1.4 + 8,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _failed
                        ? '加载失败，可重试'
                        : !_hasMore
                        ? '已显示全部热搜'
                        : '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppType.label,
                      color: context.palette.t2,
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('home-hot-titles-more'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.standard,
                  ),
                  onPressed: _loading || !_hasMore
                      ? null
                      : () => unawaited(_loadMore()),
                  child: Text(_loading ? '加载中…' : _failed ? '重试' : '更多'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _panel(BuildContext context, OverlayChildLayoutInfo info) {
    final anchor = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final width = math.min(anchor.width, info.overlaySize.width - 16);
    final below = math.max(0.0, info.overlaySize.height - anchor.bottom - 14);
    final above = math.max(0.0, anchor.top - 14);
    final placeAbove = below < 120 && above > below;
    final height = math.min(placeAbove ? above : below, 480.0);
    if (width <= 0 || height <= 0 || !_open) return const SizedBox.shrink();
    final palette = context.palette;
    final hot = _options.where((option) => !option.history).toList();
    final history = _options.where((option) => option.history).toList();
    final contentWidth = math.max(0.0, width - 32);
    final canSelect = widget.onSelectSites != null &&
        widget.sitesUnavailableReason == null;
    final toolsHeight = math.min(44.0, height);
    return Positioned(
      top: placeAbove ? null : anchor.bottom + 6,
      bottom: placeAbove ? info.overlaySize.height - anchor.top + 6 : null,
      left: anchor.left.clamp(
        8.0,
        math.max(8.0, info.overlaySize.width - width - 8),
      ),
      width: width,
      height: height,
      child: TextFieldTapRegion(
        child: Focus(
          canRequestFocus: false,
          descendantsAreFocusable: false,
          child: Material(
          key: const ValueKey('home-title-suggestions'),
          color: palette.pop,
          elevation: 6,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(context.isGlass ? 25 : AppRadii.sm),
            side: BorderSide(color: palette.lineStrong),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: toolsHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _typed ? '搜索建议' : '热搜',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: palette.t1, fontSize: AppType.body, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (!_typed) IconButton(
                        key: const ValueKey('home-search-site-filter'),
                        tooltip: canSelect
                            ? '站点筛选'
                            : '站点筛选：${widget.sitesUnavailableReason ?? '当前不可用'}',
                        onPressed: canSelect ? _selectSites : null,
                        icon: const Icon(Icons.filter_alt_outlined, size: 18),
                        style: IconButton.styleFrom(
                          visualDensity: VisualDensity.standard,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (height > toolsHeight)
                Expanded(
                  child: Scrollbar(
                    controller: _scroll,
                    thumbVisibility: true,
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                      child: SingleChildScrollView(
                        key: ValueKey(_typed ? 'home-tmdb-suggestions-scroll' : 'home-suggestions-outer-scroll'),
                        controller: _scroll,
                        primary: false,
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_typed) ...[
                              if (_options.isEmpty)
                                _message(context, _suggestionsFailed ? '搜索建议暂不可用'
                                    : _debounce != null ? '搜索建议加载中…' : '暂无搜索建议')
                              else
                                for (final option in _options) _item(context, option),
                            ] else if (widget.loadEnabled)
                              LayoutBuilder(builder: (context, bounds) =>
                                  _hotSection(context, bounds.maxWidth, hot)),
                            if (!_typed && widget.history != null) ...[
                              if (widget.loadEnabled) const Divider(height: 24),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '搜索历史',
                                      style: TextStyle(
                                        color: palette.t1,
                                        fontSize: AppType.body,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: widget.history!.entries.isEmpty
                                        ? null
                                        : () => unawaited(widget.history?.clear()),
                                    child: const Text('清空历史'),
                                  ),
                                ],
                              ),
                              if (widget.history?.saveFailed == true)
                                _message(context, '搜索历史暂未保存'),
                              if (history.isEmpty)
                                _message(context, '暂无搜索历史')
                              else
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final option in history)
                                      ConstrainedBox(
                                        key: ValueKey(_identity(option)),
                                        constraints: BoxConstraints(maxWidth: contentWidth),
                                        child: _item(context, option),
                                      ),
                                  ],
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  Widget _item(BuildContext context, _SearchOption option) {
    final palette = context.palette;
    final index = _options.indexOf(option);
    final active = index == _active;
    final identity = _identity(option);
    final radius = BorderRadius.circular(
      option.history ? AppRadii.pill : AppRadii.xs,
    );
    final color = option.rank == 1
        ? const Color(0xFFE24C4B)
        : option.rank == 2
        ? const Color(0xFFE87E36)
        : option.rank == 3
        ? const Color(0xFFBA8D28)
        : palette.t3;
    return _RevealSuggestion(
      active: active,
      child: Semantics(
        key: ValueKey('suggestion-$identity'),
        selected: active,
        button: !option.history,
        child: Material(
          color: active
              ? palette.wash
              : option.history
              ? palette.raised
              : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: active
                ? BorderSide(color: palette.focus)
                : option.history
                ? BorderSide(color: palette.lineStrong)
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            mainAxisSize: option.history ? MainAxisSize.min : MainAxisSize.max,
            children: [
              Flexible(
                child: InkWell(
                  canRequestFocus: false,
                  onTap: () => _choose(option.title),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: option.history ? 12 : (option.rank > 0 ? 3 : 6),
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: option.history
                          ? MainAxisSize.min
                          : MainAxisSize.max,
                      children: [
                        if (option.rank > 0) ...[
                          SizedBox(
                            width: math.max(
                              26,
                              MediaQuery.textScalerOf(context).scale(19),
                            ),
                            child: Text(
                              '${option.rank}',
                              maxLines: 1,
                              style: TextStyle(
                                color: color,
                                fontSize: AppType.label,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            option.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.t1,
                              fontSize: AppType.label,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (option.history)
                Focus(
                  canRequestFocus: false,
                  descendantsAreFocusable: false,
                  child: IconButton(
                    tooltip: '删除搜索历史：${option.title}',
                    onPressed: () =>
                        unawaited(widget.history?.remove(option.title)),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: palette.t2,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The row stays under its locally keyed slot. Selection requests reveal only
/// after layout, without moving GlobalKey-owned widgets between candidates.
class _RevealSuggestion extends StatefulWidget {
  const _RevealSuggestion({required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<_RevealSuggestion> createState() => _RevealSuggestionState();
}

class _RevealSuggestionState extends State<_RevealSuggestion> {
  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(_RevealSuggestion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active) _reveal();
  }

  void _reveal() {
    if (!widget.active) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          widget.active &&
          context.findRenderObject()?.attached == true) {
        Scrollable.ensureVisible(context);
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
