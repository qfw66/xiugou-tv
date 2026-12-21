import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../player/player_glass.dart';
import 'focus_ring.dart';

/// 统一的桌面端下拉选择器（与设置中心 `SettingsSelect` 风格一致）。
///
/// 支持普通亮/暗色、液态玻璃以及播放器深色浮层（[onPlayerOverlay]）。
class AppSelectMenu<T> extends StatefulWidget {
  const AppSelectMenu({
    super.key,
    this.controlKey,
    this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.disabledOptions = const {},
    this.onPlayerOverlay = false,
    this.dense = false,
    this.maxMenuHeight = 320,
    this.borderRadius,
    this.leading,
    this.selectedBuilder,
    this.itemKeyBuilder,
    this.itemTooltip = false,
  });

  final Key? controlKey;
  final String? label;
  final T? value;
  final Map<T, String> options;
  final Set<T> disabledOptions;
  final ValueChanged<T>? onChanged;
  final bool onPlayerOverlay;
  final bool dense;
  final double maxMenuHeight;
  final double? borderRadius;
  final Widget? leading;
  final Widget Function(BuildContext context, T? value, String label)?
      selectedBuilder;
  final Key Function(T value)? itemKeyBuilder;
  final bool itemTooltip;

  @override
  State<AppSelectMenu<T>> createState() => _AppSelectMenuState<T>();
}

class _AppSelectMenuState<T> extends State<AppSelectMenu<T>> {
  static const _edge = AppSpacing.sm;
  static const _menuPadding = 6.0;

  final _controller = MenuController();
  final _focus = FocusNode();
  late double _menuHeight = widget.maxMenuHeight;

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
    final anchor = anchorContext.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.maybeOf(anchorContext)?.context.findRenderObject() as RenderBox?;
    if (anchor != null && overlay != null) {
      final y = anchor.localToGlobal(Offset.zero, ancestor: overlay).dy;
      final padding = MediaQuery.paddingOf(anchorContext);
      final above = y - padding.top;
      final below =
          overlay.size.height - padding.bottom - (y + anchor.size.height);
      final room = math.max(above, below) - 2 * _edge;
      if (room <= 2 * _menuPadding) return;
      setState(() => _menuHeight = math.min(widget.maxMenuHeight, room));
    } else {
      setState(() => _menuHeight = widget.maxMenuHeight);
    }
    _focus.requestFocus();
    _controller.open();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final glass = context.isGlass;
    final overlay = widget.onPlayerOverlay;
    final enabled = _enabled;
    final mac = theme.platform == TargetPlatform.macOS;
    final controlHeight = widget.dense
        ? (mac ? 28.0 : 32.0)
        : (mac ? 30.0 : 36.0);

    final bgColor = overlay
        ? (glass
            ? Colors.white.withValues(alpha: 0.08)
            : AppPalette.dark.s2)
        : (glass ? GlassTokens.wash(context) : p.s2);
    final hoverBgColor = overlay
        ? (glass
            ? Colors.white.withValues(alpha: 0.14)
            : AppPalette.dark.s3)
        : (glass ? p.ink.withValues(alpha: .1) : p.s3);
    final pressedBgColor = overlay
        ? (glass
            ? PlayerGlass.mint.withValues(alpha: 0.18)
            : AppPalette.dark.wash)
        : p.wash;
    final menuBgColor = overlay
        ? (glass ? PlayerGlass.popup : AppPalette.dark.pop)
        : p.pop;
    final menuBorderColor = overlay
        ? (glass
            ? Colors.white.withValues(alpha: 0.14)
            : AppPalette.dark.lineStrong)
        : p.lineStrong;
    final controlBorderColor = overlay
        ? (glass
            ? Colors.white.withValues(alpha: 0.14)
            : AppPalette.dark.ctl)
        : (glass ? p.line : (enabled ? p.ctl : p.lineStrong));
    final textColor = overlay
        ? (glass ? PlayerGlass.text : p.playerText)
        : p.t1;
    final mutedColor = overlay
        ? (glass
            ? PlayerGlass.muted
            : p.playerText.withValues(alpha: 0.65))
        : p.t2;
    final disabledColor = overlay
        ? (glass
            ? PlayerGlass.muted.withValues(alpha: 0.5)
            : AppPalette.dark.t3)
        : p.t3;
    final accentColor = overlay
        ? (glass ? PlayerGlass.mint : AppPalette.dark.ink)
        : p.ink;
    final focusColor = overlay
        ? (glass ? PlayerGlass.mint : AppPalette.dark.focus)
        : p.focus;

    final radius = widget.borderRadius ?? (glass ? 18.0 : AppRadii.sm);
    final menuRadius = glass ? 18.0 : AppRadii.md;
    final currentValue = widget.value;
    final currentLabel = currentValue != null
        ? widget.options[currentValue]
        : null;
    final displayLabel = currentLabel ?? widget.options.values.firstOrNull ?? '—';
    final firstEnabled = widget.options.keys
        .where((option) => !widget.disabledOptions.contains(option))
        .firstOrNull;
    final focusValue =
        currentValue != null &&
            currentLabel != null &&
            !widget.disabledOptions.contains(currentValue)
        ? currentValue
        : firstEnabled;
    final textStyle = (theme.textTheme.labelLarge ?? const TextStyle()).copyWith(
      fontFamily: glass ? AppType.family : null,
      fontFamilyFallback: glass ? AppType.fallback : null,
      fontSize: widget.dense ? AppType.caption : AppType.label,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite ? constraints.maxWidth : 220.0;
        return Theme(
          data: theme.copyWith(
            scrollbarTheme: theme.scrollbarTheme.copyWith(
              thickness: const WidgetStatePropertyAll(6),
              radius: const Radius.circular(3),
              thumbColor: WidgetStateProperty.fromMap({
                WidgetState.dragged: mutedColor,
                WidgetState.hovered: mutedColor.withValues(alpha: 0.8),
                WidgetState.any: controlBorderColor,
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
              minimumSize: WidgetStatePropertyAll(Size(width, 0)),
              maximumSize: WidgetStatePropertyAll(Size(width, _menuHeight)),
              padding: const WidgetStatePropertyAll(
                EdgeInsets.all(_menuPadding),
              ),
              backgroundColor: WidgetStatePropertyAll(menuBgColor),
              surfaceTintColor: const WidgetStatePropertyAll(
                Colors.transparent,
              ),
              shadowColor: WidgetStatePropertyAll(
                AppShadows.level2(
                  overlay ? Brightness.dark : theme.brightness,
                ).first.color,
              ),
              elevation: const WidgetStatePropertyAll(8),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(menuRadius),
                ),
              ),
              side: WidgetStatePropertyAll(BorderSide(color: menuBorderColor)),
            ),
            menuChildren: [
              for (final option in widget.options.entries)
                Builder(
                  key: widget.itemKeyBuilder?.call(option.key) ??
                      ValueKey(option.key),
                  builder: (itemContext) {
                    final chosen = option.key == currentValue;
                    final disabled =
                        !enabled || widget.disabledOptions.contains(option.key);
                    final color = disabled
                        ? disabledColor
                        : chosen
                        ? accentColor
                        : textColor;
                    Widget labelChild = Text(
                      option.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textStyle.copyWith(
                        color: color,
                        fontWeight: chosen ? FontWeight.w600 : FontWeight.w400,
                      ),
                    );
                    if (widget.itemTooltip) {
                      labelChild = Tooltip(
                        message: option.value,
                        excludeFromSemantics: true,
                        child: labelChild,
                      );
                    }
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
                                      widget.options.containsKey(option.key) &&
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
                              WidgetState.focused: BorderSide(color: focusColor),
                              WidgetState.any: BorderSide.none,
                            }),
                            backgroundColor: WidgetStateProperty.fromMap({
                              WidgetState.pressed: pressedBgColor,
                              WidgetState.hovered: hoverBgColor,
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
                          child: labelChild,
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
                    radius: radius,
                    color: focusColor,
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
                        padding: WidgetStatePropertyAll(
                          EdgeInsets.symmetric(
                            horizontal: widget.dense ? 10 : AppSpacing.md,
                            vertical: AppSpacing.xs,
                          ),
                        ),
                        shape: WidgetStatePropertyAll(
                          RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(radius),
                          ),
                        ),
                        side: glass && !overlay
                            ? WidgetStateProperty.fromMap({
                                WidgetState.focused: BorderSide(
                                  color: focusColor,
                                ),
                                WidgetState.hovered: BorderSide(
                                  color: accentColor.withValues(alpha: .55),
                                ),
                                WidgetState.any: BorderSide(
                                  color: controlBorderColor,
                                ),
                              })
                            : WidgetStatePropertyAll(
                                BorderSide(color: controlBorderColor),
                              ),
                        backgroundColor: WidgetStateProperty.fromMap({
                          WidgetState.pressed: pressedBgColor,
                          WidgetState.hovered: hoverBgColor,
                          WidgetState.any: bgColor,
                        }),
                        overlayColor: const WidgetStatePropertyAll(
                          Colors.transparent,
                        ),
                      ),
                      child: Row(
                        spacing: AppSpacing.sm,
                        children: [
                          if (widget.leading case final leading?) leading,
                          Expanded(
                            child: widget.selectedBuilder != null
                                ? widget.selectedBuilder!(
                                    context,
                                    currentValue,
                                    displayLabel,
                                  )
                                : Text(
                                    displayLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textStyle.copyWith(
                                      color: enabled ? textColor : disabledColor,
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
                              size: glass || widget.dense ? 16 : 18,
                              color: enabled ? mutedColor : disabledColor,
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
    );
  }
}
