import 'package:flutter/material.dart';

import '../dialogs/app_dialog.dart';
import 'settings_controls.dart';

/// Shared surface and action layout for settings dialogs. The route still
/// owns Escape, barrier behavior and the closed focus loop.
class SettingsDialog extends StatelessWidget {
  const SettingsDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.width = 460,
    this.scrollable = true,
  });

  final String title;
  final Widget content;
  final List<Widget> actions;
  final double width;
  final bool scrollable;

  @override
  Widget build(BuildContext context) => SettingsFormTheme(
    child: CurtainDialog(
      title: title,
      width: width < 480 ? 480 : width,
      body: content,
      scroll: scrollable,
      actions: actions,
    ),
  );
}

Future<bool> confirmSettingsAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  Key? confirmKey,
  bool destructive = true,
}) => confirmCurtainAction(
  context: context,
  title: title,
  message: message,
  confirmLabel: confirmLabel,
  confirmKey: confirmKey,
  destructive: destructive,
);
