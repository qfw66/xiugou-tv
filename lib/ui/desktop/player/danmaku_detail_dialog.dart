import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/danmaku/danmaku_blocklist.dart';
import '../../../core/settings/settings_repository.dart';
import 'danmaku_blocklist_dialog.dart';
import '../../../core/danmaku/danmaku_api.dart';
import '../../../core/danmaku/danmaku_controller.dart';
import '../../../core/danmaku/danmaku_models.dart';
import '../../../core/danmaku/danmaku_search.dart';
import '../../theme/app_tokens.dart';
import '../dialogs/app_dialog.dart';

class DanmakuDetailDialog extends StatefulWidget {
  const DanmakuDetailDialog({
    super.key,
    required this.controller,
    required this.entry,
    this.settings,
  });
  final DanmakuController controller;
  final DanmakuSearchEntry entry;
  final SettingsRepository? settings;

  @override
  State<DanmakuDetailDialog> createState() => _DanmakuDetailDialogState();
}

class _DanmakuDetailDialogState extends State<DanmakuDetailDialog> {
  late final int _revision;
  bool _stale = false;
  _PreviewFilter? _filter;
  late DanmakuCancelToken _cancel;
  DanmakuState? _result;
  bool _showBlocked = false;
  late final _rulesStream = widget.settings?.playerSettingsStream
      .map((s) => s.danmaku.blocklist)
      .distinct();

  @override
  void initState() {
    super.initState();
    _revision = widget.controller.contextRevision;
    widget.controller.addListener(_checkRevision);
    _load();
  }

  void _checkRevision() {
    if (_stale || _revision == widget.controller.contextRevision) return;
    _cancel.cancel();
    setState(() {
      _stale = true;
      _result = null;
      _filter = null;
    });
  }

  Future<void> _load() async {
    final token = _cancel = DanmakuCancelToken();
    setState(() => _result = null);
    final result = await widget.controller.preview(
      widget.entry.candidate,
      cancel: token,
    );
    if (mounted && !token.isCancelled) setState(() => _result = result);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_checkRevision);
    _cancel.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<DanmakuBlocklist>(
    stream: _rulesStream,
    initialData:
        widget.settings?.playerSettings.danmaku.blocklist ??
        const DanmakuBlocklist.empty(),
    builder: (context, snapshot) => _details(snapshot.requireData),
  );

  Widget _details(DanmakuBlocklist rules) {
    final stale = _stale;
    final result = _result;
    final track = result?.track;
    final all = track?.items ?? const <DanmakuItem>[];
    var filter = _filter;
    if (filter == null ||
        !identical(filter.items, all) ||
        filter.rules != rules) {
      filter = _filter = _PreviewFilter(all, rules);
    }
    final view = filter;
    final blocked = view.blockedCount;
    return CurtainDialogSurface(
      child: SizedBox(
        width: 580,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('弹幕详情', style: Theme.of(context).textTheme.titleLarge),
              Text(
                widget.entry.fullName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (!stale && result?.candidateSource != null)
                Text('来源 · ${result!.candidateSource!.label}'),
              const Divider(),
              if (!stale && track != null && widget.settings != null)
                CheckboxListTile(
                  dense: true,
                  title: const Text('显示已屏蔽弹幕'),
                  value: _showBlocked,
                  onChanged: (value) =>
                      setState(() => _showBlocked = value == true),
                ),
              Flexible(
                child: SizedBox(
                  height: 320,
                  child: stale
                      ? const Center(child: Text('播放集或接口已变化，请返回重新选择'))
                      : result == null
                      ? const Center(child: CircularProgressIndicator())
                      : result.phase == DanmakuLoadPhase.failed
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(result.message ?? '加载失败'),
                              TextButton(
                                onPressed: _load,
                                child: const Text('重试'),
                              ),
                            ],
                          ),
                        )
                      : track == null
                      ? const Center(child: Text('这一集暂无弹幕'))
                      : _PreviewRows(
                          view: view,
                          showBlocked: _showBlocked,
                          block: widget.settings == null
                              ? null
                              : (item) => showDanmakuBlocklist(
                                  context,
                                  widget.settings!,
                                  draft: item.text,
                                ),
                        ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      !stale &&
                              result != null &&
                              result.phase != DanmakuLoadPhase.failed
                          ? '收到 ${all.length} 条（含 ${view.colorfulCount} 条彩色）· 个人规则屏蔽 $blocked 条'
                          : '',
                      style: const TextStyle(fontFeatures: AppType.numbers),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('返回'),
                  ),
                  FilledButton(
                    onPressed: stale || track == null
                        ? null
                        : () {
                            if (widget.controller.usePreview(result!)) {
                              Navigator.pop(context, true);
                            }
                          },
                    child: const Text('使用这组弹幕'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewRows extends StatefulWidget {
  const _PreviewRows({
    required this.view,
    required this.showBlocked,
    this.block,
  });
  final _PreviewFilter view;
  final bool showBlocked;
  final ValueChanged<DanmakuItem>? block;

  @override
  State<_PreviewRows> createState() => _PreviewRowsState();
}

class _PreviewRowsState extends State<_PreviewRows> {
  // A distant thumb drag can skip thousands of rows. Give the sliver their
  // actual wrapped extents without constructing their buttons and render trees.
  Object? _geometry;
  late Float64List _heights;
  late Float64List _blockedHeights;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final inherited = DefaultTextStyle.of(context);
      final theme = Theme.of(context);
      final bold = MediaQuery.boldTextOf(context)
          ? const TextStyle(fontWeight: FontWeight.bold)
          : null;
      final body = inherited.style
          .merge(theme.textTheme.bodyMedium)
          .merge(bold);
      final meta = inherited.style.merge(theme.textTheme.bodySmall).merge(bold);
      final scaler = MediaQuery.textScalerOf(context);
      final locale = Localizations.maybeLocaleOf(context);
      final direction = Directionality.of(context);
      final behavior =
          inherited.textHeightBehavior ??
          DefaultTextHeightBehavior.maybeOf(context);
      final width = constraints.maxWidth;
      final timeWidth = math.min(width * .28, scaler.scale(72));
      final actionWidth = widget.block == null ? 0.0 : 48.0;
      final textWidth = math.max(1.0, width - 38 - timeWidth - actionWidth);
      final items = widget.view.items;
      final geometry = (
        items,
        width,
        actionWidth,
        body,
        meta,
        scaler,
        locale,
        direction,
        behavior,
      );
      if (_geometry != geometry) {
        _geometry = geometry;
        _heights = Float64List(items.length);
        _blockedHeights = Float64List(items.length);
      }
      double height(String text, TextStyle style, double width) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: direction,
          textScaler: scaler,
          locale: locale,
          textHeightBehavior: behavior,
        )..layout(maxWidth: width);
        final result = painter.height;
        painter.dispose();
        return result;
      }

      final view = widget.view;
      final showAll = widget.showBlocked;
      final count = showAll ? items.length : items.length - view.blockedCount;
      int source(int index) => showAll ? index : view.visibleIndex(index);
      final estimate = math.max(56.0, scaler.scale(48) + 8);
      Float64List heights(int i) =>
          showAll && view.isBlocked(i) ? _blockedHeights : _heights;
      double extent(int index) {
        final i = source(index);
        final cached = heights(i)[i];
        return cached == 0 ? estimate : cached;
      }

      void measure(int index) {
        final i = source(index);
        final blocked = showAll && view.isBlocked(i);
        final cache = heights(i);
        if (cache[i] != 0) return;
        final item = items[i];
        final textHeight =
            height(item.text, body, textWidth) +
            height(_metadata(item, blocked), meta, textWidth);
        cache[i] =
            8 +
            math.max(
              math.max(textHeight, actionWidth),
              height(_timestamp(item.time), meta, timeWidth),
            );
      }

      var total = 0.0;
      for (var i = 0; i < count; i++) {
        total += extent(i);
      }
      Widget buildRow(int index) {
        final i = source(index);
        final item = items[i];
        return Padding(
          key: ValueKey(i),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              SizedBox(
                width: timeWidth,
                child: Text(_timestamp(item.time), style: meta),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          margin: const EdgeInsets.only(right: 6),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: item.colors.length >= 2
                                ? null
                                : Color(0xFF000000 | (item.color & 0xFFFFFF)),
                            gradient: item.colors.length >= 2
                                ? LinearGradient(
                                    colors: [
                                      for (final c in item.colors)
                                        Color(0xFF000000 | (c & 0xFFFFFF)),
                                    ],
                                  )
                                : null,
                            border: Border.all(
                              color: theme.colorScheme.outlineVariant,
                              width: 0.75,
                            ),
                          ),
                        ),
                        Expanded(child: Text(item.text, style: body)),
                      ],
                    ),
                    Text(
                      _metadata(item, showAll && view.isBlocked(i)),
                      style: meta,
                    ),
                  ],
                ),
              ),
              if (widget.block != null)
                SizedBox.square(
                  dimension: actionWidth,
                  child: IconButton(
                    tooltip: '屏蔽此内容',
                    icon: const Icon(Icons.block),
                    onPressed: () => widget.block!(item),
                  ),
                ),
            ],
          ),
        );
      }

      return CustomScrollView(
        semanticChildCount: count,
        slivers: [
          SliverLayoutBuilder(
            builder: (_, constraints) {
              // Unvisited rows contribute a scroll estimate. Shape text only for
              // rows entering the viewport/cache, including after a thumb jump.
              final start = constraints.scrollOffset + constraints.cacheOrigin;
              final end = start + constraints.remainingCacheExtent;
              var top = 0.0;
              var first = 0;
              while (first < count && top + extent(first) < start) {
                top += extent(first++);
              }
              final leading = top;
              var last = first;
              while (last < count && top <= end) {
                final old = extent(last);
                measure(last);
                final actual = extent(last++);
                total += actual - old;
                top += actual;
              }
              return SliverPadding(
                padding: EdgeInsets.only(
                  top: leading,
                  bottom: math.max(0.0, total - top),
                ),
                sliver: SliverVariedExtentList(
                  itemExtentBuilder: (i, _) =>
                      i < last - first ? extent(first + i) : null,
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => buildRow(first + i),
                    childCount: last - first,
                    semanticIndexOffset: first,
                    findChildIndexCallback: (key) {
                      if (key is! ValueKey<int>) return null;
                      for (var i = first; i < last; i++) {
                        if (source(i) == key.value) return i - first;
                      }
                      return null;
                    },
                  ),
                ),
              );
            },
          ),
        ],
      );
    },
  );

  String _metadata(DanmakuItem item, bool blocked) {
    final mode = switch (item.mode) {
      DanmakuMode.scroll => '滚动',
      DanmakuMode.top => '顶部',
      DanmakuMode.bottom => '底部',
      DanmakuMode.advanced => '高级',
    };
    final color = item.color.toRadixString(16).padLeft(6, '0').toUpperCase();
    return '$mode · #$color${blocked ? ' · 已屏蔽' : ''}';
  }

  String _timestamp(double time) {
    final ms = (time * 1000).round();
    final minutes = (ms ~/ 60000).toString().padLeft(2, '0');
    final seconds = (ms ~/ 1000 % 60).toString().padLeft(2, '0');
    final fraction = (ms % 1000)
        .toString()
        .padLeft(3, '0')
        .replaceFirst(RegExp('0+\$'), '');
    return '$minutes:$seconds${fraction.isEmpty ? '' : '.$fraction'}';
  }
}

/// One immutable track and rule snapshot. With no enabled words the source
/// list already has the required order and no per-item storage is needed.
class _PreviewFilter {
  _PreviewFilter(this.items, this.rules)
      : colorfulCount = items.where((item) => item.isColorful).length {
    if (items.isEmpty || !rules.words.containsValue(true)) return;
    final hits = Uint8List(items.length);
    final visible = <int>[];
    for (var i = 0; i < items.length; i++) {
      if (rules.blocks(items[i].text)) {
        hits[i] = 1;
      } else {
        visible.add(i);
      }
    }
    if (visible.length < items.length) {
      _hits = hits;
      _visible = visible;
    }
  }

  final List<DanmakuItem> items;
  final DanmakuBlocklist rules;
  final int colorfulCount;
  Uint8List? _hits;
  List<int>? _visible;
  int get blockedCount => items.length - (_visible?.length ?? items.length);
  bool isBlocked(int index) => _hits?[index] == 1;
  int visibleIndex(int index) => _visible?[index] ?? index;
}
