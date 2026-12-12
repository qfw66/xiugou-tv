import 'package:flutter/material.dart';

import '../../../core/danmaku/danmaku_blocklist.dart';
import '../../../core/settings/settings_repository.dart';
import '../dialogs/app_dialog.dart';

Future<void> showDanmakuBlocklist(
  BuildContext context,
  SettingsRepository settings, {
  String? draft,
}) => showAppDialog<void>(
  context: context,
  barrierLabel: '关闭个人屏蔽词',
  builder: (_) => _BlocklistEditor(settings: settings, draft: draft),
);

class _BlocklistEditor extends StatefulWidget {
  const _BlocklistEditor({required this.settings, this.draft});
  final SettingsRepository settings;
  final String? draft;

  @override
  State<_BlocklistEditor> createState() => _BlocklistEditorState();
}

class _BlocklistEditorState extends State<_BlocklistEditor> {
  late final _field = TextEditingController(text: widget.draft);
  late final _changes = widget.settings.playerSettingsStream
      .map((s) => s.danmaku.blocklist)
      .distinct();
  String? _previous;
  bool? _wasEnabled;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _select(String? word, bool? enabled) {
    setState(() {
      _previous = word;
      _wasEnabled = enabled;
      _field.text = word ?? '';
      _field.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _field.text.length,
      );
      _error = null;
    });
  }

  Future<void> _save({
    String? previous,
    bool? wasEnabled,
    String? word,
    bool enabled = true,
    bool clear = false,
  }) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.settings.editDanmakuWord(
        previous: previous,
        wasEnabled: wasEnabled,
        word: word,
        enabled: enabled,
      );
      if (mounted && (clear || (previous != null && _previous == previous))) {
        _select(null, null);
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _submit() => _save(
    previous: _previous,
    wasEnabled: _wasEnabled,
    word: _field.text,
    enabled: _wasEnabled ?? true,
    clear: true,
  );

  @override
  Widget build(BuildContext context) => StreamBuilder<DanmakuBlocklist>(
    stream: _changes,
    initialData: widget.settings.playerSettings.danmaku.blocklist,
    builder: (context, snapshot) {
      final entries = snapshot.requireData.words.entries.toList();
      return CurtainDialogSurface(
        child: SizedBox(
          width: 480,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '个人屏蔽词',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭个人屏蔽词',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                TextField(
                  controller: _field,
                  autofocus: true,
                  enabled: !_saving,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: '屏蔽词',
                    hintText: '隐藏包含此文字的弹幕',
                    errorText: _error,
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (_previous != null)
                      TextButton(
                        onPressed: () => _select(null, null),
                        child: const Text('取消修改'),
                      ),
                    TextButton(
                      onPressed: _saving ? null : _submit,
                      child: Text(_previous == null ? '添加' : '保存修改'),
                    ),
                  ],
                ),
                Flexible(
                  child: SizedBox(
                    height: 240,
                    child: entries.isEmpty
                        ? const Center(child: Text('暂无个人屏蔽词'))
                        : ListView.builder(
                            itemCount: entries.length,
                            itemBuilder: (_, index) {
                              final entry = entries[index];
                              return ListTile(
                                title: Text(entry.key),
                                leading: Switch(
                                  value: entry.value,
                                  onChanged: _saving
                                      ? null
                                      : (v) => _save(
                                          previous: entry.key,
                                          wasEnabled: entry.value,
                                          word: entry.key,
                                          enabled: v,
                                        ),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: '修改',
                                      onPressed: _saving
                                          ? null
                                          : () =>
                                                _select(entry.key, entry.value),
                                      icon: const Icon(Icons.edit_outlined),
                                    ),
                                    IconButton(
                                      tooltip: '删除',
                                      onPressed: _saving
                                          ? null
                                          : () => _save(
                                              previous: entry.key,
                                              wasEnabled: entry.value,
                                            ),
                                      icon: const Icon(Icons.delete_outline),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
