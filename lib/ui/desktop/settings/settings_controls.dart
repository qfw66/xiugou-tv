import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../widgets/focus_ring.dart';

/// Non-source settings keep Material's switch and checkbox interaction, but
/// use the same selected ink on wash as the rest of the settings document.
class SettingsFormTheme extends StatelessWidget {
  const SettingsFormTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final glass = context.isGlass;
    return Theme(
      data: theme.copyWith(
        switchTheme: theme.switchTheme.copyWith(
          thumbColor: WidgetStateProperty.fromMap({
            WidgetState.disabled: p.t3,
            WidgetState.selected: glass ? p.onAccent : p.ink,
            WidgetState.any: p.t2,
          }),
          trackColor: WidgetStateProperty.fromMap({
            WidgetState.disabled: p.s2,
            WidgetState.selected: glass ? p.accent : p.wash,
            WidgetState.any: glass ? GlassTokens.wash(context) : p.s2,
          }),
          trackOutlineColor: WidgetStateProperty.fromMap({
            WidgetState.disabled: p.lineStrong,
            WidgetState.selected: p.ink,
            WidgetState.any: glass ? p.lineStrong : p.ctl,
          }),
          trackOutlineWidth: const WidgetStatePropertyAll(1),
        ),
        checkboxTheme: theme.checkboxTheme.copyWith(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.xs),
          ),
          side: WidgetStateBorderSide.fromMap({
            WidgetState.disabled: BorderSide(color: p.lineStrong),
            WidgetState.selected: BorderSide(color: p.ink),
            WidgetState.any: BorderSide(color: p.ctl),
          }),
          fillColor: WidgetStateProperty.fromMap({
            WidgetState.disabled: p.s2,
            WidgetState.selected: glass ? p.accent : p.wash,
            WidgetState.any: Colors.transparent,
          }),
          checkColor: WidgetStatePropertyAll(glass ? p.onAccent : p.ink),
        ),
      ),
      child: child,
    );
  }
}

/// Application-defined option copy that can be searched without reading a value.
abstract interface class SettingsOptionLabels {
  Iterable<String> get optionLabels;
}

/// An A-outline field with an anchored, keyboard-operable Material menu.
class SettingsSelect<T> extends StatefulWidget implements SettingsOptionLabels {
  const SettingsSelect({
    super.key,
    this.controlKey,
    this.label,
    this.width = 240,
    required this.value,
    required this.options,
    this.disabledOptions = const {},
    required this.onChanged,
  });

  final Key? controlKey;
  final String? label;
  final double width;
  final T value;
  final Map<T, String> options;
  final Set<T> disabledOptions;
  final ValueChanged<T>? onChanged;

  @override
  Iterable<String> get optionLabels => [
    if (label case final text?) text,
    ...options.values,
  ];

  @override
  State<SettingsSelect<T>> createState() => _SettingsSelectState<T>();
}

class _SettingsSelectState<T> extends State<SettingsSelect<T>> {
  static const _edge = AppSpacing.sm;
  static const _menuPadding = 6.0;
  static const _maxHeight = 296.0;

  final _controller = MenuController();
  final _focus = FocusNode();
  double _menuHeight = _maxHeight;

  bool get _enabled =>
      widget.onChanged != null &&
      widget.options.keys.any(
        (option) => !widget.disabledOptions.contains(option),
      );

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  static Widget _selectionMark(bool chosen, Color color) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: 16,
      child: chosen ? Icon(Icons.check_rounded, size: 16, color: color) : null,
    ),
  );

  void _toggle(BuildContext anchorContext) {
    if (_controller.isOpen) {
      _controller.close();
      return;
    }
    final anchor = anchorContext.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(anchorContext).context.findRenderObject()! as RenderBox;
    final y = anchor.localToGlobal(Offset.zero, ancestor: overlay).dy;
    final padding = MediaQuery.paddingOf(anchorContext);
    final above = y - padding.top;
    final below =
        overlay.size.height - padding.bottom - (y + anchor.size.height);
    final room = math.max(above, below) - 2 * _edge;
    if (room <= 2 * _menuPadding) return;
    setState(() => _menuHeight = math.min(_maxHeight, room));
    _focus.requestFocus();
    _controller.open();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final glass = context.isGlass;
    final enabled = _enabled;
    final mac = theme.platform == TargetPlatform.macOS;
    final controlHeight = mac ? 30.0 : 36.0;
    final current = widget.options[widget.value];
    final firstEnabled = widget.options.keys
        .where((option) => !widget.disabledOptions.contains(option))
        .firstOrNull;
    final focusValue =
        current != null && !widget.disabledOptions.contains(widget.value)
        ? widget.value
        : firstEnabled;
    final textStyle = theme.textTheme.labelLarge?.copyWith(
      fontSize: AppType.label,
    );
    return SizedBox(
      width: widget.width,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return Theme(
            data: theme.copyWith(
              scrollbarTheme: theme.scrollbarTheme.copyWith(
                thickness: const WidgetStatePropertyAll(6),
                radius: const Radius.circular(3),
                thumbColor: WidgetStateProperty.fromMap({
                  WidgetState.dragged: p.t2,
                  WidgetState.hovered: p.t3,
                  WidgetState.any: p.ctl,
                }),
              ),
            ),
            child: MenuAnchor(
              controller: _controller,
              childFocusNode: _focus,
              consumeOutsideTap: true,
              crossAxisUnconstrained: false,
              alignmentOffset: const Offset(0, _edge),
              reservedPadding: const EdgeInsets.all(_edge),
              clipBehavior: Clip.antiAlias,
              style: MenuStyle(
                alignment: AlignmentDirectional.bottomStart,
                visualDensity: VisualDensity.standard,
                // A fixed infinite height is clamped to maximumSize by Material,
                // which would stretch even a one-item menu to the height limit.
                minimumSize: WidgetStatePropertyAll(Size(width, 0)),
                maximumSize: WidgetStatePropertyAll(Size(width, _menuHeight)),
                padding: const WidgetStatePropertyAll(
                  EdgeInsets.all(_menuPadding),
                ),
                backgroundColor: WidgetStatePropertyAll(p.pop),
                surfaceTintColor: const WidgetStatePropertyAll(
                  Colors.transparent,
                ),
                shadowColor: WidgetStatePropertyAll(
                  AppShadows.level2(theme.brightness).first.color,
                ),
                elevation: const WidgetStatePropertyAll(8),
                shape: WidgetStatePropertyAll(
                  RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(glass ? 18 : AppRadii.md),
                  ),
                ),
                side: WidgetStatePropertyAll(BorderSide(color: p.lineStrong)),
              ),
              menuChildren: [
                for (final option in widget.options.entries)
                  Builder(
                    key: ValueKey(option.key),
                    builder: (itemContext) {
                      final chosen = option.key == widget.value;
                      final disabled =
                          !enabled ||
                          widget.disabledOptions.contains(option.key);
                      final color = disabled
                          ? p.t3
                          : chosen
                          ? p.ink
                          : p.t1;
                      return SizedBox(
                        width: math.max(0, width - 2 * _menuPadding - _edge),
                        child: Semantics(
                          selected: chosen,
                          child: MenuItemButton(
                            autofocus: option.key == focusValue,
                            requestFocusOnHover: false,
                            onFocusChange: (focused) {
                              if (focused) {
                                Scrollable.ensureVisible(itemContext);
                              }
                            },
                            onPressed: disabled
                                ? null
                                : () {
                                    if (mounted &&
                                        widget.options.containsKey(
                                          option.key,
                                        ) &&
                                        !widget.disabledOptions.contains(
                                          option.key,
                                        )) {
                                      widget.onChanged?.call(option.key);
                                    }
                                  },
                            style: ButtonStyle(
                              animationDuration: AppMotion.hover,
                              visualDensity: VisualDensity.standard,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              minimumSize: WidgetStatePropertyAll(
                                Size(0, controlHeight),
                              ),
                              padding: const WidgetStatePropertyAll(
                                EdgeInsets.symmetric(
                                  horizontal: AppSpacing.sm,
                                  vertical: AppSpacing.xs,
                                ),
                              ),
                              shape: WidgetStatePropertyAll(
                                RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    glass ? 12 : AppRadii.xs,
                                  ),
                                ),
                              ),
                              side: WidgetStateProperty.fromMap({
                                WidgetState.focused: BorderSide(color: p.focus),
                                WidgetState.any: BorderSide.none,
                              }),
                              backgroundColor: WidgetStateProperty.fromMap({
                                WidgetState.pressed: p.wash,
                                WidgetState.hovered: p.s3,
                                WidgetState.any: Colors.transparent,
                              }),
                              overlayColor: const WidgetStatePropertyAll(
                                Colors.transparent,
                              ),
                            ),
                            leadingIcon: mac
                                ? _selectionMark(chosen, color)
                                : null,
                            trailingIcon: mac
                                ? null
                                : _selectionMark(chosen, color),
                            child: Text(
                              option.value,
                              style: textStyle?.copyWith(
                                color: color,
                                fontWeight: chosen
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
              builder: (anchorContext, menu, _) {
                void toggle() => _toggle(anchorContext);
                return Semantics(
                  label: widget.label,
                  expanded: menu.isOpen,
                  child: CallbackShortcuts(
                    bindings: enabled && !menu.isOpen
                        ? {
                            const SingleActivator(LogicalKeyboardKey.arrowDown):
                                toggle,
                            const SingleActivator(LogicalKeyboardKey.arrowUp):
                                toggle,
                          }
                        : const {},
                    child: FocusOutline(
                      color: p.focus,
                      child: TextButton(
                        key: widget.controlKey,
                        focusNode: _focus,
                        onPressed: enabled ? toggle : null,
                        style: ButtonStyle(
                          animationDuration: AppMotion.hover,
                          visualDensity: VisualDensity.standard,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          minimumSize: WidgetStatePropertyAll(
                            Size(0, controlHeight),
                          ),
                          padding: const WidgetStatePropertyAll(
                            EdgeInsets.symmetric(
                              horizontal: AppSpacing.md,
                              vertical: AppSpacing.xs,
                            ),
                          ),
                          shape: WidgetStatePropertyAll(
                            RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(glass ? 18 : AppRadii.sm),
                            ),
                          ),
                          side: glass
                              ? WidgetStateProperty.fromMap({
                                  WidgetState.focused: BorderSide(color: p.focus),
                                  WidgetState.hovered: BorderSide(color: p.ink.withValues(alpha: .55)),
                                  WidgetState.any: BorderSide(color: p.line),
                                })
                              : WidgetStatePropertyAll(
                                  BorderSide(color: enabled ? p.ctl : p.lineStrong),
                                ),
                          backgroundColor: WidgetStateProperty.fromMap({
                            WidgetState.pressed: p.wash,
                            WidgetState.hovered: glass ? p.ink.withValues(alpha: .1) : p.s3,
                            WidgetState.any: glass ? GlassTokens.wash(context) : p.s2,
                          }),
                          overlayColor: const WidgetStatePropertyAll(
                            Colors.transparent,
                          ),
                        ),
                        child: Row(
                          spacing: AppSpacing.sm,
                          children: [
                            Expanded(
                              child: Text(
                                current ??
                                    widget.options.values.firstOrNull ??
                                    '—',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textStyle?.copyWith(
                                  color: enabled ? p.t1 : p.t3,
                                ),
                              ),
                            ),
                            ExcludeSemantics(
                              child: Icon(
                                mac
                                    ? Icons.unfold_more_rounded
                                    : menu.isOpen
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: glass ? 16 : 18,
                                color: enabled ? p.t2 : p.t3,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// Stack an action below a field when the two no longer fit side by side.
class SettingsFieldActions extends StatelessWidget {
  const SettingsFieldActions({
    super.key,
    required this.field,
    required this.action,
  });

  final Widget field;
  final Widget action;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final inline =
          constraints.maxWidth >=
          24 * MediaQuery.textScalerOf(context).scale(AppType.label);
      return Flex(
        direction: inline ? Axis.horizontal : Axis.vertical,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Do not reparent editable fields when a resize crosses the breakpoint.
          Flexible(flex: inline ? 1 : 0, fit: FlexFit.tight, child: field),
          SizedBox(
            width: inline ? AppSpacing.md : 0,
            height: inline ? 0 : AppSpacing.sm,
          ),
          action,
        ],
      );
    },
  );
}
