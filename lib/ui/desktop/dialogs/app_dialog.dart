import 'package:animations/animations.dart';
import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import '../../theme/app_tokens.dart';
import '../widgets/focus_ring.dart';
import '../components/curtain_button.dart';
import 'escape_closable.dart';

/// Uses DialogRoute so barrier, focus traversal, PopScope and route observers
/// retain their normal behavior. Only the visual transition is replaced.
class AppDialogRoute<T> extends DialogRoute<T> {
  AppDialogRoute({
    required super.context,
    required WidgetBuilder builder,
    super.themes,
    Color? barrierColor,
    super.barrierDismissible = true,
    super.barrierLabel,
    super.useSafeArea,
    super.settings,
    super.anchorPoint,
    super.traversalEdgeBehavior = TraversalEdgeBehavior.closedLoop,
    super.requestFocus,
  }) : _reduced = AppMotion.reduced(context),
       super(
         builder: (context) =>
             EscapeClosable(autofocus: false, child: builder(context)),
         barrierColor: barrierColor ?? AppPalette.of(context).scrim,
       );

  final bool _reduced;

  @override
  Duration get transitionDuration => _reduced ? Duration.zero : AppMotion.enter;

  @override
  Duration get reverseTransitionDuration =>
      _reduced ? Duration.zero : AppMotion.exit;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeScaleTransition(
      animation: _reduced || AppMotion.reduced(context)
          ? const AlwaysStoppedAnimation(1.0)
          : animation,
      child: child,
    );
  }
}

Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
  TraversalEdgeBehavior traversalEdgeBehavior =
      TraversalEdgeBehavior.closedLoop,
  bool? requestFocus,
}) {
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  return navigator.push(
    AppDialogRoute<T>(
      context: context,
      builder: builder,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierDismissible: barrierDismissible,
      barrierColor:
          barrierColor ??
          DialogTheme.of(context).barrierColor ??
          Theme.of(context).dialogTheme.barrierColor ??
          context.palette.scrim,
      barrierLabel: barrierLabel,
      useSafeArea: useSafeArea,
      settings: routeSettings,
      anchorPoint: anchorPoint,
      traversalEdgeBehavior: traversalEdgeBehavior,
      requestFocus: requestFocus,
    ),
  );
}

/// Shared surface for dialogs whose body already owns its layout and scrolling.
class CurtainDialogSurface extends StatelessWidget {
  const CurtainDialogSurface({
    super.key,
    required this.child,
    this.insetPadding,
  });
  final Widget child;
  final EdgeInsets? insetPadding;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final radius = BorderRadius.circular(context.isGlass ? 28 : AppRadii.lg);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: insetPadding ?? const EdgeInsets.all(AppSpacing.xl),
      child: DecoratedBox(
        decoration: context.isGlass
            ? GlassTokens.decoration(context, radius: 28, tint: p.pop)
            : BoxDecoration(
          borderRadius: radius,
          boxShadow: AppShadows.level3(Theme.of(context).brightness),
        ),
        child: Material(
          color: context.isGlass ? Colors.transparent : p.pop,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(color: p.lineStrong),
          ),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      ),
    );
  }
}

class CurtainDialog extends StatelessWidget {
  const CurtainDialog({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.width = 480,
    this.onClose,
    this.scroll = true,
  });
  final String title;
  final Widget body;
  final List<Widget> actions;
  final double width;
  final VoidCallback? onClose;
  final bool scroll;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final content = DefaultTextStyle.merge(
      style: text.bodyMedium?.copyWith(color: p.t2),
      child: body,
    );
    return CurtainDialogSurface(
      child: SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xl,
                20,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(title, style: text.titleLarge),
                    ),
                  ),
                  if (onClose != null) ...[
                    const SizedBox(width: AppSpacing.md),
                    FocusOutline(
                      radius: AppRadii.pill,
                      child: SizedBox.square(
                        dimension: 32,
                        child: IconButton(
                          tooltip: '关闭',
                          onPressed: onClose,
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.close_rounded, size: 18),
                          color: p.t3,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Flexible(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.xl,
                  AppSpacing.xs,
                  AppSpacing.xl,
                  actions.isEmpty ? AppSpacing.xl : AppSpacing.lg,
                ),
                child: scroll
                    ? SingleChildScrollView(primary: false, child: content)
                    : content,
              ),
            ),
            if (actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.xl,
                  AppSpacing.md,
                  AppSpacing.xl,
                  AppSpacing.xl,
                ),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: actions,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Compact form field with an external label; used by the import dialogs.
class CurtainDialogField extends StatelessWidget {
  const CurtainDialogField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.helper,
    this.icon,
    this.minLines = 1,
    this.maxLines = 1,
    this.enabled = true,
    this.readOnly = false,
  });

  final String label;
  final TextEditingController controller;
  final String? hint, helper;
  final IconData? icon;
  final int minLines, maxLines;
  final bool enabled, readOnly;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(context.isGlass ? 13 : AppRadii.sm),
      borderSide: BorderSide(color: color),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        ExcludeSemantics(child: Text(label, style: TextStyle(
          color: p.t1, fontSize: AppType.label, fontWeight: FontWeight.w500,
        ))),
        Semantics(
          label: label,
          child: TextField(
            controller: controller,
            enabled: enabled,
            readOnly: readOnly,
            minLines: minLines,
            maxLines: maxLines,
            style: TextStyle(color: p.t1, fontSize: AppType.label, height: 1.4),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(color: p.t3),
              prefixIcon: icon == null ? null : Icon(icon, size: 16),
              prefixIconColor: p.t3,
              prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 36),
              constraints: const BoxConstraints(minHeight: 36),
              isDense: true,
              filled: true,
              fillColor: p.s2,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              border: border(p.ctl),
              enabledBorder: border(p.ctl),
              disabledBorder: border(p.lineStrong),
              focusedBorder: border(p.focus),
            ),
          ),
        ),
        if (helper case final text?)
          Text(text, style: TextStyle(color: p.t3, fontSize: AppType.caption, height: 1.5)),
      ],
    );
  }
}

Future<bool> confirmCurtainAction({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  Key? confirmKey,
  bool destructive = true,
}) async {
  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialog) => CurtainDialog(
      title: title,
      width: destructive ? 400 : 480,
      body: Text(message),
      actions: [
        CurtainButton(
          label: '取消',
          autofocus: true,
          variant: CurtainButtonVariant.secondary,
          onPressed: () => Navigator.of(dialog).pop(false),
        ),
        CurtainButton(
          key: confirmKey,
          label: confirmLabel,
          variant: destructive
              ? CurtainButtonVariant.danger
              : CurtainButtonVariant.primary,
          onPressed: () => Navigator.of(dialog).pop(true),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
