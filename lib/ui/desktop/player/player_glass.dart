import 'package:flutter/material.dart';

import '../../../core/settings/models/appearance_preferences.dart';
import '../../theme/app_appearance.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';

/// Video chrome uses the same dark lens in both application brightness modes.
/// Everything here is painted independently of the video surface.
abstract final class PlayerGlass {
  // Unified with the neutral obsidian glass + luminous sky accent system.
  static const mint = Color(0xFF7CC0FF);
  static const selectedText = Color(0xFFB8DCFF);
  static const muted = Color(0xFFBFC5D0);
  static const text = Color(0xFFF6F7F9);
  static const line = Color(0x22FFFFFF);
  static const wash = Color(0x10FFFFFF);
  static const hover = Color(0x22FFFFFF);
  static const track = Color(0x36FFFFFF);
  static const live = Color(0xFFFF5A67);
  static const popup = Color(0xF012151C);
  static const header = Color(0x820D1016);
  static const menuShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(20)),
    side: BorderSide(color: Color(0x2EFFFFFF)),
  );

  static const _palette = AppPalette(
    bg: Color(0xFF0A0C10),
    s1: Color(0xFF181C24),
    s2: wash,
    s3: hover,
    pop: popup,
    raise: Color(0xFF212631),
    line: line,
    lineStrong: Color(0x38FFFFFF),
    ctl: Color(0x52FFFFFF),
    t1: text,
    t2: muted,
    t3: Color(0xFF9EA6B4),
    accent: mint,
    accentHover: selectedText,
    onAccent: Color(0xFF081426),
    ink: mint,
    wash: Color(0x2660A5FA),
    danger: Color(0xFFFF9CA3),
    dangerFill: Color(0xFFD63B48),
    onDanger: Colors.white,
    success: Color(0xFF5DD8A0),
    warning: Color(0xFFFFCA6B),
    live: live,
    scrim: Color(0xBA05070B),
    sourceInputSelection: Color(0xFF2D5B8E),
  );
  // buildAppTheme(profile: liquidGlass) normally installs the page palette.
  // Build the controls with the cinema palette, then retain the glass profile
  // for descendants, including the inline drawers and popup routes.
  static final theme = buildAppTheme(
    brightness: Brightness.dark,
    palette: _palette,
  ).copyWith(
    extensions: [_palette, const AppAppearance(AppearanceProfile.liquidGlass)],
    hoverColor: hover,
    dividerTheme: const DividerThemeData(color: line, thickness: 1),
    listTileTheme: const ListTileThemeData(
      textColor: text,
      iconColor: muted,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12))),
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: popup,
      shape: menuShape,
      surfaceTintColor: Colors.transparent,
      textStyle: TextStyle(color: text, fontSize: 13),
    ),
  );

  static BoxDecoration lens({
    double radius = 999,
    Color tint = const Color(0xD612151C),
    bool shadow = true,
  }) => BoxDecoration(
    gradient: LinearGradient(
      begin: const Alignment(-.65, -1),
      end: const Alignment(.65, 1),
      stops: const [0, .48, 1],
      colors: [
        Color.alphaBlend(const Color(0x18FFFFFF), tint),
        tint,
        Color.alphaBlend(const Color(0x08FFFFFF), tint),
      ],
    ),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: const Color(0x36FFFFFF)),
    boxShadow: shadow
        ? const [BoxShadow(color: Color(0x66000000), offset: Offset(0, 12), blurRadius: 38)]
        : null,
  );

  static BoxDecoration chip({
    required bool selected,
    double radius = 999,
    bool hovered = false,
    bool focused = false,
  }) => BoxDecoration(
    borderRadius: BorderRadius.circular(radius),
    color: selected ? null : hovered ? hover : wash,
    gradient: selected
        ? const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0x3060A5FA), Color(0x1660A5FA)],
          )
        : null,
    border: Border.all(
      color: focused ? mint : selected ? const Color(0x5282B8FF) : const Color(0x18FFFFFF),
      width: focused ? 2 : 1,
    ),
  );

  static const play = BoxDecoration(
    shape: BoxShape.circle,
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Colors.white, Color(0xFFE4E8F0)],
    ),
    boxShadow: [BoxShadow(color: Color(0x47000000), offset: Offset(0, 2), blurRadius: 10)],
  );

  static const EdgeInsets popupPadding = EdgeInsets.all(6);

  static Color popupColor(BuildContext context) =>
      context.isGlass ? popup : AppPalette.dark.pop;

  static ShapeBorder popupShape(BuildContext context) => context.isGlass
      ? menuShape
      : RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          side: BorderSide(color: AppPalette.dark.lineStrong),
        );
}

/// 与 [AppSelectMenu] 视觉对齐的播放器勾选菜单项。
///
/// 继承自 [CheckedPopupMenuItem] 以保留菜单语义与回归测试兼容，
/// 渲染为圆角高亮项 + 主题色勾选标记，取代旧版 Material 默认样式。
class PlayerSelectMenuItem<T> extends CheckedPopupMenuItem<T> {
  const PlayerSelectMenuItem({
    super.key,
    super.value,
    super.checked = false,
    super.enabled = true,
    super.height = 36,
    super.onTap,
    super.child,
  });

  @override
  PopupMenuItemState<T, CheckedPopupMenuItem<T>> createState() =>
      _PlayerSelectMenuItemState<T>();
}

class _PlayerSelectMenuItemState<T>
    extends PopupMenuItemState<T, CheckedPopupMenuItem<T>> {
  static Widget _checkMark(bool chosen, Color color) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: 16,
      child: chosen ? Icon(Icons.check_rounded, size: 16, color: color) : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final glass = context.isGlass;
    final theme = Theme.of(context);
    final mac = theme.platform == TargetPlatform.macOS;
    final chosen = widget.checked;
    final enabled = widget.enabled;
    final accentColor = glass ? PlayerGlass.mint : AppPalette.dark.ink;
    final textColor = glass ? PlayerGlass.text : AppPalette.dark.t1;
    final disabledColor = glass
        ? PlayerGlass.muted.withValues(alpha: 0.5)
        : AppPalette.dark.t3;
    final hoverColor = glass
        ? Colors.white.withValues(alpha: 0.14)
        : AppPalette.dark.s3;
    final pressedColor = glass
        ? PlayerGlass.mint.withValues(alpha: 0.18)
        : AppPalette.dark.wash;
    final fg = chosen
        ? accentColor
        : (enabled ? textColor : disabledColor);
    final radius = BorderRadius.circular(glass ? 12 : AppRadii.xs);
    final baseStyle = (theme.textTheme.labelLarge ?? const TextStyle())
        .copyWith(
          fontFamily: glass ? AppType.family : null,
          fontFamilyFallback: glass ? AppType.fallback : null,
          fontSize: AppType.label,
          color: fg,
          fontWeight: chosen ? FontWeight.w600 : FontWeight.w400,
        );
    return Semantics(
      selected: chosen,
      enabled: enabled,
      button: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: enabled ? handleTap : null,
            borderRadius: radius,
            hoverColor: hoverColor,
            focusColor: hoverColor,
            highlightColor: pressedColor,
            splashColor: Colors.transparent,
            hoverDuration: AppMotion.hover,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: widget.height),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.xs,
                ),
                child: IconTheme.merge(
                  data: IconThemeData(color: fg, size: 16),
                  child: DefaultTextStyle.merge(
                    style: baseStyle,
                    child: Row(
                      children: [
                        if (mac) ...[
                          _checkMark(chosen, fg),
                          const SizedBox(width: AppSpacing.sm),
                        ],
                        Expanded(child: widget.child ?? const SizedBox.shrink()),
                        if (!mac) ...[
                          const SizedBox(width: AppSpacing.sm),
                          _checkMark(chosen, fg),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 与 [AppSelectMenu] 视觉对齐的播放器动作菜单项（右键菜单 / 顶栏动作等）。
class PlayerActionMenuItem<T> extends PopupMenuItem<T> {
  const PlayerActionMenuItem({
    super.key,
    super.value,
    super.enabled = true,
    super.height = 36,
    super.onTap,
    required super.child,
  });

  @override
  PopupMenuItemState<T, PopupMenuItem<T>> createState() =>
      _PlayerActionMenuItemState<T>();
}

class _PlayerActionMenuItemState<T>
    extends PopupMenuItemState<T, PopupMenuItem<T>> {
  @override
  Widget build(BuildContext context) {
    final glass = context.isGlass;
    final theme = Theme.of(context);
    final enabled = widget.enabled;
    final textColor = glass ? PlayerGlass.text : AppPalette.dark.t1;
    final disabledColor = glass
        ? PlayerGlass.muted.withValues(alpha: 0.5)
        : AppPalette.dark.t3;
    final hoverColor = glass
        ? Colors.white.withValues(alpha: 0.14)
        : AppPalette.dark.s3;
    final pressedColor = glass
        ? PlayerGlass.mint.withValues(alpha: 0.18)
        : AppPalette.dark.wash;
    final fg = enabled ? textColor : disabledColor;
    final radius = BorderRadius.circular(glass ? 12 : AppRadii.xs);
    final baseStyle = (theme.textTheme.labelLarge ?? const TextStyle())
        .copyWith(
          fontFamily: glass ? AppType.family : null,
          fontFamilyFallback: glass ? AppType.fallback : null,
          fontSize: AppType.label,
          color: fg,
          fontWeight: FontWeight.w400,
        );
    return Semantics(
      enabled: enabled,
      button: enabled,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: enabled ? handleTap : null,
            borderRadius: radius,
            hoverColor: hoverColor,
            focusColor: hoverColor,
            highlightColor: pressedColor,
            splashColor: Colors.transparent,
            hoverDuration: AppMotion.hover,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: widget.height),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.xs,
                ),
                child: IconTheme.merge(
                  data: IconThemeData(color: fg, size: 16),
                  child: DefaultTextStyle.merge(
                    style: baseStyle,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: widget.child ?? const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
