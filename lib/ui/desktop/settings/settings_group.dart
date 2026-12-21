import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../widgets/focus_ring.dart';
import 'settings_controls.dart';
import 'settings_glass.dart';
import 'settings_search.dart';

class SettingsGroup extends StatelessWidget {
  const SettingsGroup({
    super.key,
    required this.title,
    required this.children,
    this.action,
    this.note,
    this.searchDescription = '',
    this.searchLabels = const [],
  });

  final String title;
  final List<Widget> children;
  final Widget? action;
  final Widget? note;
  final String searchDescription;
  final List<String> searchLabels;

  @override
  Widget build(BuildContext context) {
    if (context.isGlass) {
      return GlassSettingsGroup(
        title: title,
        action: action,
        note: note,
        searchDescription: searchDescription,
        searchLabels: searchLabels,
        children: children,
      );
    }
    return _standardGroup(context);
  }

  Widget _standardGroup(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.xs, 0, 0, AppSpacing.sm),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.xs,
          children: [
            SettingsSearchTarget(
              title: title,
              description: searchDescription,
              labels: searchLabels,
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w600,
                    color: context.palette.t3,
                  ),
                ),
              ),
            ),
            if (action != null) action!,
          ],
        ),
      ),
      DecoratedBox(
        decoration: BoxDecoration(
          color: context.palette.s1,
          border: Border.all(color: context.palette.line),
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        child: Padding(
          padding: const EdgeInsets.all(1),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0)
                  Divider(height: 1, thickness: 1, color: context.palette.line),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: 10,
                  ),
                  child: children[i],
                ),
              ],
              if (note case final note?) ...[
                if (children.isNotEmpty)
                  Divider(height: 1, thickness: 1, color: context.palette.line),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: context.palette.s2,
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(AppRadii.md - 1),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(
                        fontSize: AppType.caption,
                        height: 1.5,
                        color: context.palette.t3,
                      ),
                      child: note,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      const SizedBox(height: AppSpacing.xl),
    ],
  );
}

/// Defers expensive form controls while their document section is off screen.
class SettingsControlScope extends InheritedWidget {
  const SettingsControlScope({
    super.key,
    required this.enabled,
    required super.child,
  });

  final bool enabled;

  static bool enabledOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<SettingsControlScope>()
          ?.enabled ??
      true;

  @override
  bool updateShouldNotify(SettingsControlScope oldWidget) =>
      enabled != oldWidget.enabled;
}

/// The control moves below the description when there isn't room for both.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.description = '',
    this.titleColor,
    this.descriptionColor,
    this.trailing,
    this.footer,
    this.controlWidth = 300,
    this.searchDescription,
    this.searchLabels = const [],
    this.searchSelectLabels = true,
  });

  final String title, description;
  final Color? titleColor, descriptionColor;
  final Widget? trailing, footer;
  final double controlWidth;
  // A row with interpolated user data supplies its application copy separately.
  final String? searchDescription;
  final List<String> searchLabels;
  final bool searchSelectLabels;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final glass = context.isGlass;
    final narrow = glass && SettingsPane.narrow(context);
    final label = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: AppType.body,
            fontWeight: FontWeight.w600,
            color: titleColor ?? p.t1,
          ),
        ),
        if (glass && description.isNotEmpty) const SizedBox(height: 3),
        if (description.isNotEmpty)
          Text(
            description,
            style: TextStyle(
              fontSize: glass ? 12.5 : AppType.caption,
              height: glass ? 1.6 : 1.5,
              color: descriptionColor ?? (glass ? p.t2 : p.t3),
              fontFeatures: AppType.numbers,
            ),
          ),
      ],
    );
    final control = trailing;
    final controlsEnabled = SettingsControlScope.enabledOf(context);
    return SettingsSearchTarget(
      title: title,
      description: searchDescription ?? description,
      labels: [
        ...searchLabels,
        if (searchSelectLabels && control is SettingsOptionLabels)
          ...(control as SettingsOptionLabels).optionLabels,
      ],
      child: ConstrainedBox(
        // Group rows add 10px above and below this 36px minimum content.
        constraints: BoxConstraints(minHeight: glass ? 29 : 36),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (control == null)
              label
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final scale =
                      MediaQuery.textScalerOf(context).scale(AppType.label) /
                      AppType.label;
                  final preferredWidth = control is Switch
                      ? 56.0
                      : controlWidth;
                  final gap = glass ? (narrow ? 8.0 : 18.0) : AppSpacing.lg;
                  final inline =
                      constraints.maxWidth >=
                      preferredWidth + gap + 155 * scale &&
                      (!narrow || control is Switch);
                  final stretch = glass && !inline && control is SettingsSelect;
                  final field = ConstrainedBox(
                    constraints: stretch
                        ? BoxConstraints.tightFor(width: constraints.maxWidth)
                        : BoxConstraints(maxWidth: preferredWidth),
                    child: !controlsEnabled
                        ? SizedBox(width: preferredWidth, height: 36)
                        : control is SettingsSelect
                        ? control
                        : FocusOutline(color: p.focus, child: control),
                  );
                  return Flex(
                    direction: inline ? Axis.horizontal : Axis.vertical,
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: inline
                        ? CrossAxisAlignment.center
                        : CrossAxisAlignment.start,
                    children: [
                      if (inline) Expanded(child: label) else label,
                      SizedBox(
                        width: inline ? gap : 0,
                        height: inline ? 0 : AppSpacing.sm,
                      ),
                      Align(
                        alignment: glass && !inline
                            ? Alignment.centerLeft
                            : Alignment.centerRight,
                        widthFactor: inline ? 1 : null,
                        child: field,
                      ),
                    ],
                  );
                },
              ),
            if (footer != null) ...[
              const SizedBox(height: AppSpacing.sm),
              footer!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Non-modal feedback for context such as playback confirmation or key capture.
class SettingsInfo extends StatelessWidget {
  const SettingsInfo({
    super.key,
    required this.icon,
    required this.child,
    this.color,
  });

  final IconData icon;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: DecoratedBox(
        decoration: context.isGlass
            ? GlassTokens.decoration(context)
            : BoxDecoration(
                color: p.s1,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: p.line),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Icon(icon, size: 16, color: color ?? (context.isGlass ? p.ink : p.t3)),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: DefaultTextStyle.merge(
                  style: TextStyle(
                    fontSize: AppType.caption,
                    height: 1.5,
                    color: p.t2,
                  ),
                  child: child,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
