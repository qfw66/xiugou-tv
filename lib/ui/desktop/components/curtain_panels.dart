import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import '../../theme/app_tokens.dart';
import 'curtain_button.dart';

class CurtainSettingsCard extends StatelessWidget {
  const CurtainSettingsCard({
    super.key,
    this.title,
    this.description,
    required this.children,
  });
  final String? title, description;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: context.isGlass ? GlassTokens.decoration(context) : BoxDecoration(
        color: p.s1,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title != null) ...[
            Semantics(
              header: true,
              child: Text(
                title!,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          if (description != null) ...[
            Text(description!, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: AppSpacing.lg),
          ],
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Divider(height: 1, color: p.line),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// 空态、错误和正在加载共用结构，动作由实际页面提供。
class CurtainStatusPanel extends StatelessWidget {
  const CurtainStatusPanel({
    super.key,
    required this.title,
    this.message,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.loading = false,
    this.action,
  });
  final String title;
  final String? message, actionLabel;
  final IconData? icon;
  final VoidCallback? onAction;
  final bool loading;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading) ...[
              ExcludeSemantics(
                child: SizedBox.square(
                  dimension: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    value: AppMotion.reduced(context) ? .65 : null,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
            ] else if (icon != null) ...[
              ExcludeSemantics(
                child: Icon(icon, size: 36, color: context.palette.t3),
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
            Semantics(
              header: true,
              liveRegion: loading,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium!.copyWith(color: context.palette.t2),
              ),
            ],
            if (action != null || (actionLabel != null && onAction != null)) ...[
              const SizedBox(height: AppSpacing.xl),
              action ?? CurtainButton(label: actionLabel!, onPressed: onAction),
            ],
          ],
        ),
      ),
    ),
  );
}

enum CurtainNoticeKind { info, warning, error }

class CurtainNotice extends StatelessWidget {
  const CurtainNotice({super.key, required this.message, required this.kind,
    this.actionLabel, this.onAction});

  final String message;
  final CurtainNoticeKind kind;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (icon, color) = switch (kind) {
      CurtainNoticeKind.info => (Icons.info_outline, p.ink),
      CurtainNoticeKind.warning => (Icons.warning_amber_rounded, p.warning),
      CurtainNoticeKind.error => (Icons.error_outline_rounded, p.danger),
    };
    return DecoratedBox(
      decoration: context.isGlass ? GlassTokens.decoration(context, radius: 18) : BoxDecoration(color: p.s1, border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(AppRadii.sm)),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.xs),
        child: Row(children: [
          ExcludeSemantics(child: Icon(icon, color: color)),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Semantics(liveRegion: true, child: Tooltip(message: message,
            excludeFromSemantics: true, child: Text(message, maxLines: 3, overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium)))),
          if (actionLabel != null) CurtainButton(label: actionLabel!, onPressed: onAction,
            size: CurtainButtonSize.small, variant: CurtainButtonVariant.text),
        ])),
    );
  }
}

class CurtainBusyLabel extends StatelessWidget {
  const CurtainBusyLabel({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(liveRegion: true, child: DecoratedBox(
    decoration: BoxDecoration(color: context.palette.pop,
      borderRadius: BorderRadius.circular(AppRadii.pill), border: Border.all(color: context.palette.line)),
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        ExcludeSemantics(child: SizedBox.square(dimension: 14,
          child: CircularProgressIndicator(strokeWidth: 2, value: AppMotion.reduced(context) ? .65 : null))),
        const SizedBox(width: AppSpacing.sm),
        Flexible(child: Text(label, style: Theme.of(context).textTheme.labelMedium)),
      ])),
  ));
}
