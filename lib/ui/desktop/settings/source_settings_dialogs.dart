part of 'settings_page.dart';

Future<bool> _confirmDeleteCategory(
  BuildContext context,
  String name,
  int count,
) => confirmSettingsAction(
  context,
  title: '删除分类',
  message: count == 0
      ? '删除空分类“$name”？'
      : '删除分类“$name”？该分类下的 $count 条源会回到“未分类”，源本身不会删除。',
  confirmLabel: '删除',
);

class _SourceNoteDialog extends StatefulWidget {
  final String initialNote;
  final Future<void> Function(String note) onSave;

  const _SourceNoteDialog({required this.initialNote, required this.onSave});

  @override
  State<_SourceNoteDialog> createState() => _SourceNoteDialogState();
}

class _SourceNoteDialogState extends State<_SourceNoteDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialNote,
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save(String note) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(note);
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '备注保存失败：${_errorText(error)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: CurtainDialog(
      width: 440,
      title: '编辑备注',
      onClose: _saving ? null : () => Navigator.of(context).pop(),
      body: TextField(
        key: const ValueKey('source-note-input'),
        controller: _controller,
        autofocus: true,
        enabled: !_saving,
        minLines: 2,
        maxLines: 4,
        style: TextStyle(fontSize: AppType.label, color: context.palette.t1),
        decoration: InputDecoration(
          labelText: '备注',
          helperText: '用于记录用途或提示，不改变源名称和地址',
          helperMaxLines: 2,
          errorText: _error,
          errorMaxLines: 3,
        ),
      ),
      actions: [
        CurtainButton(
          label: '清空备注',
          variant: CurtainButtonVariant.text,
          onPressed: _saving ? null : () => _save(''),
        ),
        CurtainButton(
          label: '取消',
          variant: CurtainButtonVariant.secondary,
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
        ),
        CurtainButton(
          label: '保存',
          loading: _saving,
          onPressed: () => _save(_controller.text),
        ),
      ],
    ),
  );
}

/// 重命名弹窗：自行持有输入控制器，避免关闭动画期间控制器已被释放
class _RenameDialog extends StatefulWidget {
  final String initialName;

  const _RenameDialog({required this.initialName});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    void cancel() => Navigator.of(context).pop();
    void save() => Navigator.of(context).pop(_controller.text);
    return CurtainDialog(
      title: '重命名配置源',
      width: 440,
      onClose: cancel,
      body: TextField(
        key: const ValueKey('source-rename-input'),
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        style: TextStyle(fontSize: AppType.label, color: context.palette.t1),
        decoration: const InputDecoration(labelText: '名称', hintText: '留空则显示地址'),
        onSubmitted: (_) => save(),
      ),
      actions: [
        CurtainButton(
          label: '取消',
          variant: CurtainButtonVariant.secondary,
          onPressed: cancel,
        ),
        CurtainButton(label: '保存', onPressed: save),
      ],
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({required this.label, required this.value});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      constraints: const BoxConstraints(minHeight: 26),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: p.s2,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(AppRadii.xs),
      ),
      child: Text.rich(
        TextSpan(
          text: '$label ',
          children: [
            TextSpan(
              text: '$value',
              style: TextStyle(color: p.t1, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        style: TextStyle(
          fontSize: AppType.caption,
          color: p.t2,
          fontFeatures: AppType.numbers,
        ),
      ),
    );
  }
}
