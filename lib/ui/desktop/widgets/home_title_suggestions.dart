import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';

/// 片名榜在搜索框获得焦点时读取，输入只筛选当前榜单。
class HomeTitleSuggestions extends StatefulWidget {
  const HomeTitleSuggestions({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.load,
    required this.submit,
    required this.field,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final Future<List<String>> Function() load;
  final ValueChanged<String> submit;
  final Widget Function(
    ValueChanged<String>,
    Map<ShortcutActivator, VoidCallback>,
  )
  field;

  @override
  State<HomeTitleSuggestions> createState() => _HomeTitleSuggestionsState();
}

class _HomeTitleSuggestionsState extends State<HomeTitleSuggestions> {
  final _portal = OverlayPortalController();
  final _activeLabel = GlobalKey();
  List<String> _titles = const [];
  List<String> _options = const [];
  int _generation = 0;
  int _active = -1;
  bool _dismissed = false;
  TextEditingValue? _last;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_focusChanged);
    widget.controller.addListener(_edit);
    if (widget.focusNode.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.focusNode.hasFocus) _focusChanged();
      });
    }
  }

  @override
  void didUpdateWidget(HomeTitleSuggestions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode ||
        oldWidget.controller != widget.controller) {
      oldWidget.focusNode.removeListener(_focusChanged);
      oldWidget.controller.removeListener(_edit);
      widget.focusNode.addListener(_focusChanged);
      widget.controller.addListener(_edit);
      ++_generation;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusChanged();
      });
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_focusChanged);
    widget.controller.removeListener(_edit);
    super.dispose();
  }

  void _focusChanged() async {
    final generation = ++_generation;
    _dismissed = false;
    _titles = const [];
    _refresh();
    if (!widget.focusNode.hasFocus) return;
    try {
      final titles = await widget.load();
      if (!mounted || generation != _generation) return;
      _titles = titles;
      _refresh();
    } on Exception {
      // 榜单未能读取时保留输入框的普通搜索行为。
    }
  }

  void _edit() {
    final next = widget.controller.value;
    if (next.text == _last?.text && next.composing == _last?.composing) return;
    _last = next;
    _dismissed = false;
    _refresh();
  }

  void _refresh() {
    final value = widget.controller.value;
    final query = value.text.trim().toLowerCase();
    final matches = <String>[];
    if (widget.focusNode.hasFocus &&
        !_dismissed &&
        value.composing.isCollapsed) {
      final prefixes = _titles.where(
        (title) => title.toLowerCase().startsWith(query),
      );
      final others = _titles.where((title) {
        final name = title.toLowerCase();
        return name.contains(query) && !name.startsWith(query);
      });
      matches.addAll(prefixes.followedBy(others).take(7));
    }
    setState(() {
      _options = matches;
      _active = -1;
    });
    if (matches.isNotEmpty) {
      _portal.show();
    } else if (_portal.isShowing) {
      _portal.hide();
    }
  }

  void _dismiss() {
    _dismissed = true;
    _refresh();
  }

  void _submit(String title) {
    _dismiss();
    widget.submit(title);
  }

  void _choose(String title) {
    widget.controller.value = TextEditingValue(
      text: title,
      selection: TextSelection.collapsed(offset: title.length),
    );
    _submit(title);
  }

  void _step(int direction) {
    setState(
      () => _active = _active < 0 && direction < 0
          ? _options.length - 1
          : (_active + direction) % _options.length,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _activeLabel.currentContext;
      if (mounted && anchor != null) Scrollable.ensureVisible(anchor);
    });
  }

  @override
  Widget build(BuildContext context) {
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: _panel,
      child: widget.field(_submit, {
        if (_options.isNotEmpty) ...{
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _step(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _step(-1),
          const SingleActivator(LogicalKeyboardKey.escape): _dismiss,
          if (_active >= 0) ...{
            const SingleActivator(LogicalKeyboardKey.enter): () =>
                _choose(_options[_active]),
            const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
                _choose(_options[_active]),
          },
        },
      }),
    );
  }

  Widget _panel(BuildContext context, OverlayChildLayoutInfo info) {
    final anchor = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final width = math.min(
      math.max(anchor.width, 240.0),
      info.overlaySize.width - 16,
    );
    final top = anchor.bottom + 6;
    final height = math.min(info.overlaySize.height - top - 8, 320.0);
    if (width <= 0 || height <= 0 || _options.isEmpty) {
      return const SizedBox.shrink();
    }
    final palette = context.palette;
    return Positioned(
      top: top,
      left: (anchor.right - width).clamp(
        8.0,
        math.max(8.0, info.overlaySize.width - width - 8),
      ),
      width: width,
      child: TextFieldTapRegion(
        child: Material(
          key: const ValueKey('home-title-suggestions'),
          color: palette.pop,
          elevation: 6,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.sm),
            side: BorderSide(color: palette.lineStrong),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.xs,
                    ),
                    child: Text(
                      '豆瓣热门国产剧',
                      style: TextStyle(
                        color: palette.t2,
                        fontSize: AppType.caption,
                      ),
                    ),
                  ),
                  for (final (index, title) in _options.indexed)
                    Semantics(
                      selected: _active == index,
                      button: true,
                      child: Ink(
                        color: _active == index ? palette.wash : null,
                        child: InkWell(
                          canRequestFocus: false,
                          onTap: () => _choose(title),
                          child: Padding(
                            key: _active == index ? _activeLabel : null,
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.md,
                              vertical: AppSpacing.sm,
                            ),
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.t1,
                                fontSize: AppType.body,
                              ),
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
      ),
    );
  }
}
