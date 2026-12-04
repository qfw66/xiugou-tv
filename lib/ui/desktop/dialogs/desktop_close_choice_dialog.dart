import 'package:flutter/material.dart';

import '../../../core/settings/models/desktop_controls_preferences.dart';
import '../window/desktop_controls_controller.dart';
import 'app_dialog.dart';

/// The application's root navigator also hosts choices for native close events.
final desktopCloseNavigatorKey = GlobalKey<NavigatorState>();
AppDialogRoute<DesktopCloseChoice>? _closeChoiceRoute;

Future<DesktopCloseChoice?> showDesktopCloseChoiceDialog(
  bool canRemember,
) async {
  final navigator = desktopCloseNavigatorKey.currentState;
  final context = navigator?.overlay?.context;
  if (navigator == null || context == null) return null;
  final existing = _closeChoiceRoute;
  if (existing != null) return existing.popped;
  final route = AppDialogRoute<DesktopCloseChoice>(
    context: context,
    builder: (_) => DesktopCloseChoiceDialog(canRemember: canRemember),
  );
  _closeChoiceRoute = route;
  try {
    return await navigator.push(route);
  } finally {
    if (identical(_closeChoiceRoute, route)) _closeChoiceRoute = null;
  }
}

/// Remove only this route when an explicit Exit supersedes an open choice.
void dismissDesktopCloseChoiceDialog() {
  final route = _closeChoiceRoute;
  if (route?.isActive ?? false) route!.navigator?.removeRoute(route);
}

class DesktopCloseChoiceDialog extends StatefulWidget {
  const DesktopCloseChoiceDialog({super.key, this.canRemember = true});

  final bool canRemember;

  @override
  State<DesktopCloseChoiceDialog> createState() =>
      _DesktopCloseChoiceDialogState();
}

class _DesktopCloseChoiceDialogState extends State<DesktopCloseChoiceDialog> {
  bool _remember = false;

  void _choose(DesktopCloseBehavior behavior) {
    Navigator.of(context).pop(
      DesktopCloseChoice(behavior, remember: widget.canRemember && _remember),
    );
  }

  @override
  Widget build(BuildContext context) => CurtainDialog(
    title: '关闭窗口',
    body: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('直接关闭将退出修狗TV，并停止播放和本地服务。\n缩小到托盘会隐藏窗口，播放和服务继续运行；可从托盘重新打开。'),
        CheckboxListTile(
          key: const ValueKey('remember-close-choice'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('记住我的选择'),
          subtitle: Text(
            widget.canRemember
                ? '可在“设置 → 通用 → 关闭窗口时”修改或恢复每次询问。'
                : '桌面偏好读取失败，本次选择无法记忆；请在设置中重新读取。',
          ),
          value: _remember,
          onChanged: widget.canRemember
              ? (value) => setState(() => _remember = value ?? false)
              : null,
        ),
      ],
    ),
    actions: [
      TextButton(
        autofocus: true,
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      OutlinedButton(
        onPressed: () => _choose(DesktopCloseBehavior.exit),
        child: const Text('直接关闭'),
      ),
      FilledButton(
        onPressed: () => _choose(DesktopCloseBehavior.tray),
        child: const Text('缩小到托盘'),
      ),
    ],
  );
}
