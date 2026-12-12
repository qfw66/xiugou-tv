import 'package:flutter/material.dart';

import '../../../core/companion/java_firewall_service.dart';
import 'app_dialog.dart';

/// Supply this to one application-owned JavaFirewallRecovery. The service
/// coalesces all sites before calling the UI and owns consent/revalidation.
Future<JavaFirewallChoice> showJavaFirewallRecoveryDialog(
  BuildContext context,
  JavaFirewallSnapshot snapshot,
) async {
  if (!context.mounted || snapshot.matchingRules.isEmpty) {
    return JavaFirewallChoice.notNow;
  }
  return await showAppDialog<JavaFirewallChoice>(
    context: context,
    builder: (_) => JavaFirewallRecoveryDialog(snapshot: snapshot),
  ) ?? JavaFirewallChoice.notNow;
}

class JavaFirewallRecoveryDialog extends StatelessWidget {
  const JavaFirewallRecoveryDialog({super.key, required this.snapshot});

  final JavaFirewallSnapshot snapshot;

  @override
  Widget build(BuildContext context) => CurtainDialog(
    title: '恢复 Java 网络访问',
    width: 620,
    body: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('本次站点连接或加载失败，Windows 防火墙中存在以下 Java 阻止规则。'
            '这些规则可能与失败有关；修复后将重新执行本次请求。'),
        const SizedBox(height: 12),
        const Text('当前 Java 程序'),
        SelectableText(snapshot.target.javaPath,
            key: const ValueKey('java-firewall-path')),
        const SizedBox(height: 12),
        const Text('修复范围：将下列本地阻止规则改为允许，保留原有方向、网络类型、'
            '地址、端口和接口限制。Windows 可能要求管理员确认；原始规则会保留恢复记录。'),
        const SizedBox(height: 8),
        for (final rule in snapshot.matchingRules)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(rule.displayName.isEmpty ? rule.name : rule.displayName,
                    style: Theme.of(context).textTheme.titleSmall),
                SelectableText(rule.scope),
                Text('规则来源：${rule.policySourceType}'),
              ],
            ),
          ),
        if (snapshot.policyRestricted || snapshot.matchingRules.any(
            (rule) => rule.policySourceType.toLowerCase() != 'local'))
          const Text('检测到系统策略限制。应用无法覆盖组织策略，可打开系统设置查看，'
              '或联系系统管理员后再次重试。'),
        const Text('选择“暂不允许”仅结束本次修复，下次主动加载或重试仍可重新选择。'),
      ],
    ),
    actions: [
      TextButton(
        key: const ValueKey('java-firewall-not-now'),
        autofocus: true,
        onPressed: () => Navigator.of(context).pop(JavaFirewallChoice.notNow),
        child: const Text('暂不允许'),
      ),
      OutlinedButton(
        key: const ValueKey('java-firewall-settings'),
        onPressed: () => Navigator.of(context).pop(JavaFirewallChoice.openSettings),
        child: const Text('打开系统设置'),
      ),
      FilledButton(
        key: const ValueKey('java-firewall-allow'),
        onPressed: () => Navigator.of(context).pop(JavaFirewallChoice.allowAndRetry),
        child: const Text('允许并重试'),
      ),
    ],
  );
}

/// Present onResult through the root navigator so cancelling UAC or a policy
/// refusal remains visible while SiteApi keeps the original source failure.
Future<void> showJavaFirewallRecoveryResult(
  BuildContext context,
  JavaFirewallRecoveryResult result,
) async {
  if (!context.mounted) return;
  final repair = result.repair;
  if (repair == null) return;
  final message = switch (repair.status) {
    JavaFirewallStatus.repaired => '已回读确认当前 Java 的阻止规则已解除，将重试本次请求。',
    JavaFirewallStatus.none => '阻止规则已经变化，回读时已无匹配规则，将重试本次请求。',
    JavaFirewallStatus.policy => 'Windows 系统或组织策略限制了修改。请在系统设置查看，'
        '或联系系统管理员后再次重试。',
    JavaFirewallStatus.uacCancelled => '已取消管理员确认。下次主动加载或重试时仍可重新选择允许。',
    JavaFirewallStatus.noPrivilege => '没有修改这些防火墙规则的管理员权限。'
        '可打开系统设置，或取得管理员权限后再次重试。',
    JavaFirewallStatus.stale => 'Java 程序或防火墙规则已变化，本次授权已失效。请再次加载或重试以确认新的修复范围。',
    _ => '未能确认防火墙恢复成功。请稍后重试或打开 Windows 防火墙设置查看。',
  };
  if (result.canRetry) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      duration: const Duration(seconds: 12),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message),
          if (repair.rollbackRecord.isNotEmpty)
            SelectableText('规则恢复记录：${repair.rollbackRecord}'),
        ],
      ),
    ));
    return;
  }
  await showAppDialog<void>(
    context: context,
    builder: (dialogContext) => CurtainDialog(
      title: 'Java 网络访问尚未恢复',
      width: 620,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message),
          if (repair.rollbackRecord.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('规则恢复记录（供系统管理员回滚本次修改）'),
            SelectableText(repair.rollbackRecord),
          ],
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}
