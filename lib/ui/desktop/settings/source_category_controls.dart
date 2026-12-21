import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/settings/models/source_categories.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../dialogs/escape_closable.dart';
import '../dialogs/app_dialog.dart';
import '../widgets/focus_ring.dart';
import 'settings_dialog.dart';
import 'settings_glass.dart';
import 'source_history_table.dart';

/// null 表示全部，空串表示未分类；空分类来自独立保存的目录。
class SourceCategoryRail extends StatefulWidget {
  final Iterable<String> categories;
  final Iterable<String> directory;
  final String? selected;
  final ValueChanged<String?> onSelected;
  final SourceCategoryController controller;
  final ValueChanged<String>? onRename;
  final ValueChanged<String>? onDelete;
  final bool compact;
  final bool inline;

  const SourceCategoryRail({
    super.key,
    required this.categories,
    required this.directory,
    required this.selected,
    required this.onSelected,
    required this.controller,
    this.onRename,
    this.onDelete,
    this.compact = false,
    this.inline = false,
  });

  @override
  State<SourceCategoryRail> createState() => _SourceCategoryRailState();
}

class _SourceCategoryRailState extends State<SourceCategoryRail> {
  final _toggleFocus = FocusNode();
  bool _collapsed = false;

  @override
  void dispose() {
    _toggleFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final counts = <String, int>{};
    var total = 0;
    for (final name in widget.categories) {
      counts.update(name, (n) => n + 1, ifAbsent: () => 1);
      total++;
    }
    final names = {
      ...widget.directory,
      ...counts.keys,
    }.where((name) => name.isNotEmpty);
    Widget row(String? name, String label, int count) => _CategoryRailRow(
      key: ValueKey((name, name == null)),
      category: name,
      label: label,
      count: count,
      selected: widget.selected == name,
      controller: widget.controller,
      onSelected: () => widget.onSelected(name),
      onRename: name == null || name.isEmpty || widget.onRename == null
          ? null
          : () => widget.onRename!(name),
      onDelete: name == null || name.isEmpty || widget.onDelete == null
          ? null
          : () => widget.onDelete!(name),
    );
    final toggle = Semantics(
      expanded: !_collapsed,
      child: SourceIconButton(
        key: ValueKey(
          _collapsed
              ? 'source-category-rail-expand'
              : 'source-category-rail-collapse',
        ),
        tooltip: _collapsed ? '展开分类栏' : '收起分类栏',
        icon: Icons.view_sidebar_outlined,
        focusNode: _toggleFocus,
        onPressed: () {
          setState(() => _collapsed = !_collapsed);
          _toggleFocus.requestFocus();
        },
      ),
    );
    final rows = [
      row(null, '全部', total),
      row('', '未分类', counts[''] ?? 0),
      for (final name in names)
        row(
          name,
          SourceCategories.reserved.contains(name) ? '$name（旧分类）' : name,
          counts[name] ?? 0,
        ),
    ];
    final create = FocusOutline(
      radius: AppRadii.pill,
      child: TextButton.icon(
        key: const ValueKey('source-category-create'),
        onPressed: widget.controller.busy
            ? null
            : () => widget.controller.edit(context, create: true),
        style: sourceTextActionStyle(context),
        icon: const Icon(Icons.add_rounded, size: 14),
        label: const Text('新建分类'),
      ),
    );
    if (context.isGlass && widget.inline) {
      final small = SettingsPane.widthOf(context) <= 905;
      final scale = SourceTableColumns.scale(context);
      return FocusTraversalGroup(
        policy: WidgetOrderTraversalPolicy(),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // A horizontal Flex gives its rail unbounded width. When stacked,
            // wrap the same drop targets into as many lines as needed.
            final wrap = constraints.hasBoundedWidth;
            final heading = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!_collapsed) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text('分类', style: TextStyle(color: p.t1, fontWeight: FontWeight.w600)),
                  ),
                  if (!wrap) const Spacer(),
                ],
                toggle,
              ],
            );
            return Container(
              key: const ValueKey('source-category-rail'),
              width: _collapsed ? 44 : wrap ? constraints.maxWidth : (small ? 128 : 148) + 42 * (scale - 1),
              padding: EdgeInsets.all(_collapsed ? 5 : (small ? 7 : 10)),
              decoration: GlassTokens.decoration(context),
              child: Material(
                type: MaterialType.transparency,
                child: _collapsed
                    ? toggle
                    : wrap
                    ? Wrap(
                        spacing: 5,
                        runSpacing: 5,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          heading,
                          for (final item in rows)
                            SizedBox(width: 132 * scale, child: item),
                          create,
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 4,
                        children: [heading, ...rows, create],
                      ),
              ),
            );
          },
        ),
      );
    }
    return FocusTraversalGroup(
      policy: WidgetOrderTraversalPolicy(),
      child: SizedBox(
        key: const ValueKey('source-category-rail'),
        width: _collapsed ? 48 : 196,
        child: Material(
          color: p.s1,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
            side: BorderSide(color: p.line),
          ),
          child: _collapsed
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Center(heightFactor: 1, child: toggle),
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(9, 11, 9, 11),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 2, 4, 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '分类',
                                style: TextStyle(
                                  fontSize: AppType.label,
                                  fontWeight: FontWeight.w600,
                                  color: p.t1,
                                ),
                              ),
                            ),
                            toggle,
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Flexible(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final list = Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = 0; i < rows.length; i++) ...[
                                  if (i > 0) const SizedBox(height: 2),
                                  rows[i],
                                ],
                              ],
                            );
                            return constraints.hasBoundedHeight &&
                                    !widget.inline
                                ? SingleChildScrollView(
                                    primary: false,
                                    child: list,
                                  )
                                : list;
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                      Divider(height: 1, thickness: 1, color: p.line),
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: create,
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _CategoryRailRow extends StatelessWidget {
  const _CategoryRailRow({
    super.key,
    required this.category,
    required this.label,
    required this.count,
    required this.selected,
    required this.controller,
    required this.onSelected,
    this.onRename,
    this.onDelete,
  });

  final String? category;
  final String label;
  final int count;
  final bool selected;
  final SourceCategoryController controller;
  final VoidCallback onSelected;
  final VoidCallback? onRename, onDelete;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final glass = context.isGlass;
    final radius = glass ? 13.0 : AppRadii.xs;
    final name = category;
    final keyName = name == null
        ? 'all'
        : name.isEmpty
        ? 'uncategorized'
        : const {'all', 'uncategorized'}.contains(name) ||
              name.startsWith('name:')
        ? 'name:$name'
        : name;
    return DragTarget<SourceCategoryDrag>(
      onWillAcceptWithDetails: (details) =>
          name != null &&
          !controller.busy &&
          identical(details.data.owner, controller) &&
          details.data.locations.isNotEmpty,
      onAcceptWithDetails: (details) =>
          unawaited(_moveToCategory(controller, details.data.locations, name!)),
      builder: (context, candidates, _) => Material(
        color: selected || candidates.isNotEmpty
            ? (glass ? p.ink.withValues(alpha: .15) : p.wash)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: candidates.isNotEmpty || selected
              ? glass && candidates.isEmpty
                    ? BorderSide(color: p.ink.withValues(alpha: .55))
                    : BorderSide(color: p.ink, width: 2)
              : BorderSide.none,
        ),
        child: Row(
          children: [
            Expanded(
              child: FocusOutline(
                radius: radius,
                child: Tooltip(
                  message: '$label（$count）',
                  child: Semantics(
                    button: true,
                    selected: selected,
                    child: InkWell(
                      key: ValueKey('source-category-rail:$keyName'),
                      onTap: controller.busy ? null : onSelected,
                      borderRadius: BorderRadius.circular(radius),
                      hoverColor: selected ? Colors.transparent : (glass ? GlassTokens.wash(context) : p.s2),
                      splashFactory: NoSplash.splashFactory,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 34),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: AppType.label,
                                    fontWeight: FontWeight.w500,
                                    color: selected ? p.ink : p.t2,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              if (selected && !glass) ...[
                                Icon(
                                  Icons.check_rounded,
                                  size: 15,
                                  color: p.ink,
                                ),
                                const SizedBox(width: 4),
                              ],
                              Text(
                                '$count',
                                style: TextStyle(
                                  fontSize: AppType.caption,
                                  fontFeatures: AppType.numbers,
                                  color: selected ? p.ink : p.t3,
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
            if (onRename != null || onDelete != null)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: FocusOutline(
                  radius: AppRadii.pill,
                  child: PopupMenuButton<String>(
                    key: ValueKey('source-category-menu:$name'),
                    tooltip: '$label：分类操作',
                    enabled: !controller.busy,
                    icon: const Icon(Icons.more_horiz_rounded),
                    style: sourceIconStyle(context),
                    color: p.pop,
                    onSelected: (action) => action == 'rename'
                        ? onRename?.call()
                        : onDelete?.call(),
                    itemBuilder: (_) => [
                      if (onRename != null)
                        sourceMenuItem(
                          context,
                          'rename',
                          '重命名',
                          icon: Icons.edit_outlined,
                        ),
                      if (onDelete != null)
                        sourceMenuItem(
                          context,
                          'delete',
                          '删除分类',
                          icon: Icons.delete_outline,
                          danger: true,
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> _moveToCategory(
  SourceCategoryController controller,
  Iterable<String> locations,
  String category,
) async {
  await controller.assign(locations, category);
  if (!controller.failed) controller.clear();
}

class SourceCategoryDialog extends StatefulWidget {
  final String initialCategory;
  final Iterable<String> categories;
  final Future<void> Function(String category) onSave;
  final bool createOnly;
  final int? selectionCount;
  final String? title;
  final String? originalName;

  const SourceCategoryDialog({
    super.key,
    required this.initialCategory,
    required this.categories,
    required this.onSave,
    this.createOnly = false,
    this.selectionCount,
    this.title,
    this.originalName,
  });

  @override
  State<SourceCategoryDialog> createState() => _SourceCategoryDialogState();
}

class _SourceCategoryDialogState extends State<SourceCategoryDialog> {
  static const _maxLength = 24;
  late final _controller = TextEditingController(text: widget.initialCategory);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save(String category) async {
    if (_saving) return;
    final String value;
    try {
      value = SourceCategories.validate(
        category,
        allowEmpty: !widget.createOnly,
      );
      if (widget.createOnly &&
          value != widget.originalName &&
          widget.categories.contains(value)) {
        throw const FormatException('这个分类已存在');
      }
    } on FormatException catch (error) {
      setState(() => _error = error.message);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(value);
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '分类保存失败，请重试：$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final names =
        widget.categories.where((name) => name.isNotEmpty).toSet().toList()
          ..sort();
    return EscapeClosable(
      autofocus: false,
      child: PopScope(
        canPop: !_saving,
        child: SettingsDialog(
          width: 420,
          title:
              widget.title ??
              (widget.createOnly
                  ? widget.selectionCount == null
                        ? '新建分类'
                        : '新建并移入 ${widget.selectionCount} 项'
                  : widget.selectionCount == null
                  ? '设置分类'
                  : '分配 ${widget.selectionCount} 条源'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  key: const ValueKey('source-category-input'),
                  controller: _controller,
                  autofocus: true,
                  enabled: !_saving,
                  maxLength: _maxLength,
                  maxLengthEnforcement: MaxLengthEnforcement.none,
                  style: TextStyle(
                    fontSize: AppType.label,
                    color: context.palette.textMain,
                  ),
                  decoration: InputDecoration(
                    labelText: '分类名称',
                    labelStyle: TextStyle(color: context.palette.textBody),
                    floatingLabelStyle: TextStyle(
                      color: context.palette.accentInk,
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(
                        color: context.palette.accentInk,
                        width: 2,
                      ),
                    ),
                    helperText: widget.originalName != null
                        ? '输入新的分类名称，该分类下的源会一起移动。“全部”和“未分类”为系统保留名称。'
                        : widget.createOnly
                        ? '空分类也会保留。“全部”用于查看所有源，“未分类”用于没有分类的源，两者为系统保留名称。'
                        : '输入新分类或选择已有分类；留空为未分类。“全部”和“未分类”为系统保留名称。',
                    helperMaxLines: 5,
                    errorText: _error,
                    errorMaxLines: 4,
                  ),
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: _save,
                ),
                if (!widget.createOnly && names.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    '已有分类',
                    style: TextStyle(
                      fontSize: AppType.body,
                      color: context.palette.textSub,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: [
                      for (final name in names)
                        ChoiceChip(
                          key: ValueKey('source-category-option:$name'),
                          label: Text(
                            name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          tooltip: name,
                          selected: _controller.text.trim() == name,
                          selectedColor: context.palette.accentWash,
                          backgroundColor: context.palette.card,
                          labelStyle: TextStyle(
                            fontSize: AppType.body,
                            color: context.palette.textMain,
                          ),
                          onSelected: _saving
                              ? null
                              : (_) => setState(() {
                                  _controller.text = name;
                                  _error = null;
                                }),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            if (!widget.createOnly)
              TextButton(
                onPressed: _saving ? null : () => _save(''),
                child: const Text('清空分类'),
              ),
            TextButton(
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: _saving ? null : () => _save(_controller.text),
              child: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 两个管理面板共用选择状态；地址是稳定标识，筛选改变时清空选择。
class SourceCategoryController extends ChangeNotifier {
  final Future<void> Function(Iterable<String>, String) saveAssignment;
  final Future<void> Function(String) saveCategory;
  final Iterable<String> Function() categories;
  final Set<String> selected = {};
  bool busy = false;
  bool failed = false;
  bool _closed = false;
  String? status;

  SourceCategoryController({
    required this.saveAssignment,
    required this.saveCategory,
    required this.categories,
  });

  void _changed() {
    if (!_closed) notifyListeners();
  }

  void toggle(String location) {
    if (busy) return;
    if (!selected.remove(location)) selected.add(location);
    _changed();
  }

  void clear() {
    selected.clear();
    _changed();
  }

  void selectVisible(Iterable<String> locations, bool value) {
    if (busy) return;
    value ? selected.addAll(locations) : selected.removeAll(locations);
    _changed();
  }

  Future<void> _save(
    Future<void> Function() task,
    String success, {
    bool rethrowError = false,
  }) async {
    if (busy) return;
    busy = true;
    failed = false;
    status = '正在保存分类…';
    _changed();
    try {
      await task();
      status = success;
    } catch (error) {
      failed = true;
      status = '分类未保存，原分类保持不变。请重试：$error';
      if (rethrowError) rethrow;
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<void> assign(
    Iterable<String> locations,
    String category, {
    bool rethrowError = false,
  }) {
    final ids = Set<String>.of(locations);
    return _save(
      () async {
        await saveAssignment(ids, category);
        selected.removeAll(ids);
      },
      '已保存：${ids.length} 条源已分配到「${category.isEmpty ? '未分类' : category.trim()}」',
      rethrowError: rethrowError,
    );
  }

  Future<void> edit(
    BuildContext context, {
    String? location,
    String initial = '',
    bool create = false,
  }) async {
    if (busy) return;
    final ids = location == null ? Set<String>.of(selected) : {location};
    if (!create && ids.isEmpty) return;
    await showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SourceCategoryDialog(
        initialCategory: initial,
        categories: categories().toList(),
        createOnly: create,
        selectionCount: create ? null : ids.length,
        onSave: (category) => create
            ? _save(
                () => saveCategory(category),
                '已保存分类「$category」',
                rethrowError: true,
              )
            : assign(ids, category, rethrowError: true),
      ),
    );
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}

class SourceCategoryToolbar extends StatelessWidget {
  const SourceCategoryToolbar({
    super.key,
    required this.controller,
    required this.visibleLocations,
  });
  final SourceCategoryController controller;

  /// 全选涵盖当前分类的每一页。
  final Iterable<String> visibleLocations;
  static const _newCategory = Object();

  Future<void> _createAndMove(BuildContext context) async {
    final ids = Set<String>.of(controller.selected);
    if (controller.busy || ids.isEmpty) return;
    await showAppDialog<void>(
      context: context,
      builder: (_) => SourceCategoryDialog(
        initialCategory: '',
        categories: controller.categories().toList(),
        title: '新建并移入 ${ids.length} 项',
        selectionCount: ids.length,
        onSave: (name) => controller.assign(ids, name, rethrowError: true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ids = visibleLocations.toSet();
    final selected = controller.selected.length;
    final enabled = !controller.busy && selected != 0;
    final names = controller
        .categories()
        .where((name) => name.isNotEmpty)
        .toSet();
    final left = <Widget>[
      Semantics(
        liveRegion: true,
        child: Text(
          '已选 $selected 项',
          key: const ValueKey('source-category-batch-count'),
          style: TextStyle(
            fontSize: AppType.label,
            fontFeatures: AppType.numbers,
            color: p.t2,
          ),
        ),
      ),
      FocusOutline(
        radius: AppRadii.pill,
        child: TextButton(
          key: const ValueKey('source-category-select-all'),
          onPressed: controller.busy || ids.isEmpty
              ? null
              : () => controller.selectVisible(ids, true),
          style: sourceTextActionStyle(context),
          child: const Text('全选'),
        ),
      ),
      FocusOutline(
        radius: AppRadii.pill,
        child: TextButton(
          key: const ValueKey('source-category-clear-selection'),
          onPressed: enabled ? controller.clear : null,
          style: sourceTextActionStyle(context),
          child: const Text('清除'),
        ),
      ),
    ];
    final move = FocusOutline(
      radius: AppRadii.pill,
      child: PopupMenuButton<Object>(
        key: const ValueKey('source-category-move'),
        tooltip: '移动已选源到分类',
        enabled: enabled,
        color: p.pop,
        position: PopupMenuPosition.under,
        onSelected: (value) => unawaited(
          identical(value, _newCategory)
              ? _createAndMove(context)
              : _moveToCategory(
                  controller,
                  Set<String>.of(controller.selected),
                  value as String,
                ),
        ),
        itemBuilder: (_) => [
          const PopupMenuItem<Object>(
            enabled: false,
            height: 28,
            child: Text(
              '移动已选源到分类',
              style: TextStyle(fontSize: AppType.caption),
            ),
          ),
          for (final name in ['', ...names])
            sourceMenuItem<Object>(
              context,
              name,
              name.isEmpty ? '未分类' : name,
              key: ValueKey('source-category-destination:$name'),
            ),
          const PopupMenuDivider(height: 9),
          sourceMenuItem<Object>(
            context,
            _newCategory,
            '新建并移入…',
            icon: Icons.add_rounded,
            key: const ValueKey('source-category-create-and-move'),
          ),
        ],
        child: Container(
          constraints: const BoxConstraints(minHeight: 32),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: context.isGlass ? GlassTokens.wash(context) : p.s2,
            border: Border.all(color: enabled ? p.lineStrong : p.line),
            borderRadius: BorderRadius.circular(AppRadii.pill),
          ),
          child: IconTheme.merge(
            data: IconThemeData(size: 14, color: enabled ? p.t1 : p.t3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.folder_outlined),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '移动到',
                    style: TextStyle(
                      fontSize: AppType.caption,
                      color: enabled ? p.t1 : p.t3,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.expand_more_rounded),
              ],
            ),
          ),
        ),
      ),
    );
    return DecoratedBox(
      key: const ValueKey('source-category-batch-bar'),
      decoration: context.isGlass
          ? BoxDecoration(border: Border(bottom: BorderSide(color: p.line)))
          : BoxDecoration(
              color: p.s1,
              border: Border.all(color: p.line),
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
      child: Padding(
        padding: context.isGlass
            ? const EdgeInsets.only(bottom: 10)
            : const EdgeInsets.fromLTRB(13, 9, 13, 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                Widget wrap(List<Widget> children) => Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: children,
                );
                final scale = SourceTableColumns.scale(context);
                return constraints.maxWidth >= 300 + (scale - 1) * 130
                    ? Row(
                        children: [
                          Expanded(child: wrap(left)),
                          const SizedBox(width: 8),
                          move,
                        ],
                      )
                    : wrap([...left, move]);
              },
            ),
            if (controller.status case final status?) ...[
              const SizedBox(height: 6),
              Semantics(
                liveRegion: true,
                child: Text(
                  status,
                  key: const ValueKey('source-category-status'),
                  style: TextStyle(
                    fontSize: AppType.caption,
                    color: controller.busy
                        ? p.t2
                        : controller.failed
                        ? p.danger
                        : p.success,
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

class SourceCategoryDrag {
  final SourceCategoryController owner;
  final Set<String> locations;
  SourceCategoryDrag(this.owner, Iterable<String> locations)
    : locations = Set.unmodifiable(locations);
}

/// 附属字段在窄窗中折行，但拖动手柄、选择框和操作按钮保持独立。
class SourceCategoryRow extends StatefulWidget {
  const SourceCategoryRow({
    super.key,
    required this.controller,
    required this.location,
    required this.label,
    required this.child,
    this.category = '',
    this.type,
    this.status,
    this.actions = const [],
    this.icon,
  });
  final SourceCategoryController controller;
  final String location, label, category;
  final Widget child;
  final Widget? type, status;
  final IconData? icon;
  final List<Widget> actions;

  @override
  State<SourceCategoryRow> createState() => _SourceCategoryRowState();
}

class _SourceCategoryRowState extends State<SourceCategoryRow> {
  bool _dragging = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final glass = context.isGlass;
    final controller = widget.controller;
    final selected = controller.selected.contains(widget.location);
    final ids = selected ? controller.selected : {widget.location};
    final grip = Draggable<SourceCategoryDrag>(
      data: SourceCategoryDrag(controller, ids),
      maxSimultaneousDrags: controller.busy ? 0 : 1,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () => setState(() => _dragging = true),
      onDragEnd: (_) {
        if (mounted) setState(() => _dragging = false);
      },
      feedback: Material(
        color: p.pop,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        elevation: 6,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            '${ids.length} 项',
            style: TextStyle(fontSize: AppType.label, color: p.t1),
          ),
        ),
      ),
      child: MouseRegion(
        cursor: controller.busy
            ? SystemMouseCursors.basic
            : SystemMouseCursors.grab,
        child: SizedBox(
          key: ValueKey('source-drag:${widget.location}'),
          width: 32,
          height: 32,
          child: Tooltip(
            message: '拖动 ${ids.length} 项到分类',
            child: Icon(Icons.drag_indicator_rounded, size: 16, color: p.t3),
          ),
        ),
      ),
    );
    final leading = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        grip,
        SizedBox.square(
          dimension: 32,
          child: FocusOutline(
            radius: AppRadii.xs,
            child: Checkbox(
              key: ValueKey('source-category-checkbox:${widget.location}'),
              semanticLabel: '选择 ${widget.label}',
              value: selected,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              activeColor: p.accent,
              checkColor: p.onAccent,
              side: BorderSide(color: p.ctl),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5),
              ),
              onChanged: controller.busy
                  ? null
                  : (_) => controller.toggle(widget.location),
            ),
          ),
        ),
      ],
    );
    final name = GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: controller.busy ? null : () => controller.toggle(widget.location),
      child: widget.icon == null
          ? widget.child
          : Row(
              children: [
                Icon(widget.icon, size: 16, color: p.t3),
                const SizedBox(width: 6),
                Expanded(child: widget.child),
              ],
            ),
    );
    final categoryText = widget.category.isEmpty ? '未分类' : widget.category;
    final category = Tooltip(
      message: '分类：$categoryText',
      child: glass ? SourceTableBadge(categoryText) : Text(
        categoryText,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: AppType.label,
          color: widget.category.isEmpty ? p.t3 : p.t2,
        ),
      ),
    );
    final config = widget.type != null;
    final actions = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      runSpacing: 4,
      children: widget.actions,
    );
    return Semantics(
      key: ValueKey('source-category-selection:${widget.location}'),
      container: true,
      selected: selected,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          borderRadius: glass ? BorderRadius.circular(12) : null,
          color: selected || _dragging
              ? (glass ? p.ink.withValues(alpha: .15) : p.wash)
              : _hovered
              ? (glass ? GlassTokens.wash(context) : p.s2)
              : (glass ? Colors.transparent : p.s1),
          child: Padding(
            padding: glass
                ? const EdgeInsets.symmetric(horizontal: 6, vertical: 10)
                : const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (SourceTableColumns.fits(
                  context,
                  constraints.maxWidth,
                  config: config,
                )) {
                  return ConstrainedBox(
                    constraints: BoxConstraints(minHeight: glass ? 39 : 30),
                    child: SourceTableColumns(
                      config: config,
                      leading: leading,
                      name: name,
                      category: category,
                      type: widget.type,
                      status: widget.status,
                      actions: actions,
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        leading,
                        const SizedBox(width: 8),
                        Expanded(child: name),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        start: 60,
                        top: 4,
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [?widget.type, category, ?widget.status],
                      ),
                    ),
                    if (widget.actions.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      actions,
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
