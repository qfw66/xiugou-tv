import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/diagnostics/error_log.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../widgets/app_message.dart';
import '../dialogs/app_dialog.dart';
import '../components/curtain_button.dart';
import 'settings_dialog.dart';

/// 关于页「错误日志」查看器（应用内弹窗；只含本次打开期间的记录，关闭软件即清空）。
Future<void> showErrorLogDialog(BuildContext context, ErrorLog log) =>
    showAppDialog<void>(
      context: context,
      builder: (ctx) => _ErrorLogDialog(log: log),
    );

Future<void> confirmClearErrorLog(BuildContext context, ErrorLog log) async {
  if (!await confirmSettingsAction(
    context,
    title: '清除错误日志？',
    message: '将清除本次运行的所有错误记录，无法恢复。',
    confirmLabel: '确认清除',
  )) {
    return;
  }
  if (!context.mounted) return;
  log.clear();
  showAppMessage('错误日志已清除', type: AppMessageType.success);
}

class _ErrorLogDialog extends StatelessWidget {
  const _ErrorLogDialog({required this.log});
  final ErrorLog log;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: log,
    builder: (context, _) {
      final entries = log.entries.reversed.toList();
      final palette = context.palette;
      return SettingsDialog(
        key: const ValueKey('error-log-dialog'),
        title: '错误日志',
        width: 720,
        scrollable: false,
        content: SizedBox(
          height: entries.isEmpty
              ? 128
              : (MediaQuery.sizeOf(context).height * .5).clamp(150.0, 360.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                entries.isEmpty
                    ? '本次运行暂无错误'
                    : '本次运行 ${entries.length} 条（关闭软件后清空）',
                style: TextStyle(fontSize: AppType.body, color: palette.t2),
              ),
              const SizedBox(height: AppSpacing.sm),
              Expanded(
                child: entries.isEmpty
                    ? Center(
                        child: Text(
                          '没有错误，一切正常',
                          style: TextStyle(
                            fontSize: AppType.label,
                            color: palette.t2,
                          ),
                        ),
                      )
                    : ListView.separated(
                        primary: false,
                        itemCount: entries.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: palette.line),
                        itemBuilder: (context, i) =>
                            _EntryTile(entry: entries[i]),
                      ),
              ),
            ],
          ),
        ),
        actions: [
          CurtainButton(
            key: const ValueKey('error-log-copy'),
            label: '复制全部',
            icon: Icons.copy_rounded,
            variant: CurtainButtonVariant.text,
            onPressed: entries.isEmpty
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: log.text));
                    showAppMessage('已复制错误日志', type: AppMessageType.success);
                  },
          ),
          CurtainButton(
            key: const ValueKey('error-log-clear'),
            label: '清除',
            icon: Icons.delete_outline_rounded,
            variant: CurtainButtonVariant.text,
            onPressed: entries.isEmpty
                ? null
                : () => confirmClearErrorLog(context, log),
          ),
          Tooltip(
            message: '关闭',
            excludeFromSemantics: true,
            child: CurtainButton(
              label: '关闭',
              variant: CurtainButtonVariant.secondary,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      );
    },
  );
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry});
  final ErrorLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final mono = TextStyle(
      fontSize: AppType.caption,
      color: palette.textSub,
      fontFamily: AppType.monoFamily,
      fontFamilyFallback: AppType.monoFallback,
      height: 1.45,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              Text(
                entry.timeText,
                style: TextStyle(
                  fontSize: AppType.body,
                  color: palette.textSub,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: palette.danger.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppRadii.xs),
                ),
                child: Text(
                  entry.source,
                  style: TextStyle(
                    fontSize: AppType.caption,
                    color: palette.danger,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SelectableText(
            entry.message,
            style: TextStyle(fontSize: AppType.body, color: palette.textMain),
          ),
          if (entry.stack != null)
            Theme(
              data: Theme.of(
                context,
              ).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                dense: true,
                visualDensity: VisualDensity.compact,
                title: Text(
                  '堆栈',
                  style: TextStyle(
                    fontSize: AppType.caption,
                    color: palette.textSub,
                  ),
                ),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SelectableText(entry.stack!, style: mono),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
