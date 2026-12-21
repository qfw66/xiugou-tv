import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import '../../theme/app_tokens.dart';
import '../widgets/focus_ring.dart';

enum CurtainButtonVariant { primary, secondary, text, danger }

enum CurtainButtonSize { small, regular, large }

/// 可点、键盘与加载态共用的按钮；文字缩放可增高，不固定裁切文本。
class CurtainButton extends StatelessWidget {
  const CurtainButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.variant = CurtainButtonVariant.primary,
    this.size = CurtainButtonSize.regular,
    this.loading = false,
    this.focusNode,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final CurtainButtonVariant variant;
  final CurtainButtonSize size;
  final bool loading, autofocus;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final enabled = onPressed != null && !loading;
    final filled =
        variant == CurtainButtonVariant.primary ||
        variant == CurtainButtonVariant.danger;
    final lens = context.isGlass && (enabled || loading) &&
        (variant == CurtainButtonVariant.primary || variant == CurtainButtonVariant.secondary);
    final foreground = switch (variant) {
      CurtainButtonVariant.primary => lens ? GlassTokens.leadInk : p.onAccent,
      CurtainButtonVariant.danger => p.onDanger,
      CurtainButtonVariant.text => p.ink,
      CurtainButtonVariant.secondary => p.t1,
    };
    final background = switch (variant) {
      CurtainButtonVariant.primary => lens ? const Color(0xFFF4F6FA) : p.accent,
      CurtainButtonVariant.danger => p.dangerFill,
      CurtainButtonVariant.secondary => p.s2,
      CurtainButtonVariant.text => Colors.transparent,
    };
    final height = switch (size) {
      CurtainButtonSize.small => 32.0,
      CurtainButtonSize.regular => 36.0,
      CurtainButtonSize.large => 44.0,
    };
    final button = FocusOutline(
      radius: AppRadii.pill,
      color: p.focus,
      child: TextButton(
        onPressed: enabled ? onPressed : null,
        autofocus: autofocus,
        focusNode: focusNode,
        style: ButtonStyle(
          animationDuration: Duration.zero,
          minimumSize: WidgetStatePropertyAll(Size(height, height)),
          padding: WidgetStatePropertyAll(
            EdgeInsets.fromLTRB(
              (size == CurtainButtonSize.small ? 12 : 16) -
                  (icon != null || loading ? 2 : 0),
              size == CurtainButtonSize.small ? 5 : 8,
              size == CurtainButtonSize.small ? 12 : 16,
              size == CurtainButtonSize.small ? 5 : 8,
            ),
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const WidgetStatePropertyAll(StadiumBorder()),
          side: WidgetStatePropertyAll(
            BorderSide(
              color: variant == CurtainButtonVariant.secondary
                  ? p.ctl
                  : Colors.transparent,
            ),
          ),
          foregroundColor: WidgetStatePropertyAll(
            enabled || loading ? foreground : p.t3,
          ),
          backgroundColor: WidgetStateProperty.fromMap({
            WidgetState.disabled: loading ? background : p.s3,
            WidgetState.pressed: filled
                ? Color.alphaBlend(
                    AppOverlay.ink.withValues(alpha: .12),
                    background,
                  )
                : p.wash,
            WidgetState.hovered: variant == CurtainButtonVariant.primary
                ? (lens ? Colors.white : p.accentHover)
                : filled
                ? background
                : p.s3,
            WidgetState.any: lens ? Colors.transparent : background,
          }),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          textStyle: WidgetStatePropertyAll(
            Theme.of(context).textTheme.labelLarge,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading) ...[
              SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: foreground,
                  value: AppMotion.reduced(context) ? .65 : null,
                  semanticsLabel: '正在处理',
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
            ] else if (icon != null) ...[
              ExcludeSemantics(child: Icon(icon, size: 18)),
              const SizedBox(width: AppSpacing.sm),
            ],
            Flexible(child: Text(label, textAlign: TextAlign.center)),
          ],
        ),
      ),
    );
    if (!lens) return button;
    return LiquidGlass(
      primary: variant == CurtainButtonVariant.primary,
      interactive: enabled,
      child: button,
    );
  }
}
