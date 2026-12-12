import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/config/config_repository.dart';
import '../components/curtain_button.dart';
import 'app_dialog.dart';

/// One import surface for dialogs, source history switches and explicit reloads.
class AggregateImportHost extends StatefulWidget {
  const AggregateImportHost({super.key, required this.repository});
  final ConfigRepository repository;
  @override
  State<AggregateImportHost> createState() => _AggregateImportHostState();
}

class _AggregateImportHostState extends State<AggregateImportHost> {
  AggregateImportSession? _session;
  StreamSubscription<void>? _subscription;
  final _focus = FocusScopeNode(debugLabel: 'Aggregate import');
  @override
  void initState() {
    super.initState();
    widget.repository.onAggregateImport = _start;
  }
  void _start(AggregateImportSession session) {
    _subscription?.cancel();
    setState(() => _session = session);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_session, session)) _focus.requestFocus();
    });
    _subscription = session.changes.listen((_) {
      if (mounted) setState(() { if (session.finished) _session = null; });
    });
  }
  @override
  void dispose() {
    widget.repository.onAggregateImport = null;
    _session?.cancel();
    _subscription?.cancel();
    _focus.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final session = _session;
    if (session == null) return const SizedBox.shrink();
    final report = session.report;
    return Positioned.fill(child: Material(color: Colors.black54, child: PopScope(
      canPop: false,
      child: FocusScope(node: _focus, autofocus: true, onKeyEvent: (_, event) {
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
          session.cancel();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }, child: CurtainDialog(
        title: report?.needsReview == true ? '多仓导入结果' : '正在导入全部子仓',
        width: 560,
        body: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('已访问 ${session.documents} 个文档 · ${session.sites} 个站点 · ${(session.bytes / 1048576).toStringAsFixed(1)} MiB'),
            if (report == null) ...[
              const SizedBox(height: 16), const LinearProgressIndicator(),
            ],
            if (report != null) ...[
              const SizedBox(height: 12),
              Text('成功 ${report.leaves.length} 个分仓，失败 ${report.issues.length} 项。'),
              for (final leaf in report.leaves) Text('成功：${leaf.label}'),
              for (final issue in report.issues) Text('${issue.label}：${issue.reason}'),
              for (final name in report.emptyBranches) Text('$name：无点播站点，未合并直播资料'),
              if (report.retainedBranches.isNotEmpty)
                Text('以下旧分仓未更新，应用成功部分将保留其旧内容：${report.retainedBranches.join('、')}'),
            ],
          ]),
        actions: [
          CurtainButton(label: session.committing ? '正在保存…' : '取消',
            variant: CurtainButtonVariant.secondary,
            onPressed: session.committing ? null : session.cancel),
          if (report?.needsReview == true)
            CurtainButton(label: '应用成功部分', onPressed: session.committing ? null : session.applySuccessful),
        ],
      )),
    )));
  }
}

class AggregateImportSwitch extends StatefulWidget {
  const AggregateImportSwitch({super.key, required this.repository, this.enabled = true});
  final ConfigRepository repository;
  final bool enabled;
  @override
  State<AggregateImportSwitch> createState() => _AggregateImportSwitchState();
}
class _AggregateImportSwitchState extends State<AggregateImportSwitch> {
  bool _saving = false;
  String? _error;
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
    SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      title: const Text('多仓全量导入'),
      subtitle: const Text('合并各子仓站点，并参与现有聚合搜索。下次主动导入或重新加载时生效。'),
      value: widget.repository.aggregateImportEnabled,
      onChanged: !widget.enabled || _saving || widget.repository.saveAggregatePreference == null ? null : (value) async {
        setState(() { _saving = true; _error = null; });
        try { await widget.repository.setAggregateImportEnabled(value); }
        catch (_) { if (mounted) setState(() => _error = '导入偏好保存失败，请在设置中重试'); }
        finally { if (mounted) setState(() => _saving = false); }
      },
    ),
    if (_error != null) Text(_error!),
  ]);
}
