import 'package:flutter/material.dart';
import '../../../core/settings/models/appearance_preferences.dart';
import '../window/desktop_window_manager.dart';
import '../../theme/app_icon_assets.dart';
import '../../theme/app_palette.dart';
import 'focus_ring.dart';
import '../../theme/app_tokens.dart';
import '../../theme/app_theme.dart';
import 'site_source_icon.dart';

/// 与窗口浮层和拖动热区共用的逻辑高度。
const double kDesktopTitleBarHeight = 52;

class DesktopTitleBar extends StatelessWidget {
  final DesktopWindowManager windowManager;
  final String? activeSiteName;
  final String? activeSiteIcon;
  final Map<String, String>? activeSiteHeaders;
  final Widget? configSourceMenu;
  final VoidCallback? onSettingsPressed;
  final AppThemeMode? themeMode;
  final ValueChanged<AppThemeMode>? onThemeChanged;
  final VoidCallback? onSiteSelectorPressed;
  final Widget? searchBar;
  final VoidCallback? onRefresh;
  final bool refreshBusy;
  final bool sidebarCollapsed;
  final VoidCallback? onSidebarToggle;
  final Widget? navigation;
  final VoidCallback? onPush, onSettingsBack, onDetailBack;
  final bool welcome, overArtwork;
  static final _artworkTheme = buildAppTheme(
    brightness: Brightness.dark,
    palette: AppPalette.dark,
  );

  const DesktopTitleBar({
    super.key,
    required this.windowManager,
    this.activeSiteName,
    this.activeSiteIcon,
    this.activeSiteHeaders,
    this.configSourceMenu,
    this.onSettingsPressed,
    this.themeMode,
    this.onThemeChanged,
    this.onSiteSelectorPressed,
    this.searchBar,
    this.onRefresh,
    this.refreshBusy = false,
    this.sidebarCollapsed = false,
    this.onSidebarToggle,
    this.navigation,
    this.onPush,
    this.onSettingsBack,
    this.onDetailBack,
    this.welcome = false,
    this.overArtwork = false,
  });

  static IconData _themeIcon(AppThemeMode mode) => switch (mode) {
    AppThemeMode.light => Icons.light_mode_outlined,
    AppThemeMode.dark => Icons.dark_mode_outlined,
    AppThemeMode.system => Icons.brightness_auto_outlined,
  };

  AppThemeMode _oppositeTheme(BuildContext context, AppThemeMode current) {
    final dark = switch (current) {
      AppThemeMode.dark => true,
      AppThemeMode.light => false,
      AppThemeMode.system => MediaQuery.platformBrightnessOf(context) == Brightness.dark,
    };
    return dark ? AppThemeMode.light : AppThemeMode.dark;
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: overArtwork ? _artworkTheme : Theme.of(context),
    child: Builder(
      builder: (context) {
        final palette = context.palette;
        final width = MediaQuery.sizeOf(context).width;
        final controls = !welcome && onSettingsBack == null;
        final drag = GestureDetector(
          key: ValueKey(
            onDetailBack == null ? 'title-drag-region' : 'detail-drag-region',
          ),
          behavior: HitTestBehavior.opaque,
          onDoubleTap: windowManager.toggleMaximize,
          onPanStart: (_) => windowManager.startDragging(),
          child: const SizedBox.expand(),
        );
        return SizedBox(
          height: kDesktopTitleBarHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedOpacity(
                opacity: overArtwork ? 0 : 1,
                duration: AppMotion.durationOf(context, AppMotion.enter),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.bg,
                    border: Border(bottom: BorderSide(color: palette.line)),
                  ),
                ),
              ),
              Material(
                type: MaterialType.transparency,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const SizedBox(width: AppSpacing.lg),
                    if (onSettingsBack != null) ...[
                      _WindowButton(
                        icon: Icons.arrow_back_rounded,
                        tooltip: '返回',
                        onPressed: onSettingsBack!,
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Text(
                        '设置',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ] else ...[
                      if (onDetailBack case final onBack?)
                        _WindowButton(
                          icon: Icons.arrow_back_rounded,
                          tooltip: '返回',
                          onPressed: onBack,
                          action: true,
                          onArtwork: overArtwork,
                        ),
                      Image.asset(
                        appIconAsset,
                        width: 20,
                        height: 20,
                        excludeFromSemantics: true,
                      ),
                      if (welcome ||
                          (width >= 900 &&
                              (width > 1040 ||
                                  MediaQuery.textScalerOf(
                                        context,
                                      ).scale(AppType.title) <=
                                      18))) ...[
                        const SizedBox(width: AppSpacing.sm),
                        Text(
                          '修狗TV',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ],
                    ],
                    if (controls && navigation != null) ...[
                      const SizedBox(width: AppSpacing.lg),
                      navigation!,
                    ],
                    if (controls && onSidebarToggle != null)
                      SidebarTitleBarToggle(
                        collapsed: sidebarCollapsed,
                        onPressed: onSidebarToggle!,
                      ),
                    Expanded(child: drag),
                    if (controls && searchBar != null) searchBar!,
                    if (controls && configSourceMenu != null) ...[
                      const SizedBox(width: AppSpacing.sm),
                      SizedBox(
                        key: const ValueKey('title-source-slot'),
                        width: width <= 1040 ? 124 : 200,
                        height: 32,
                        child: configSourceMenu,
                      ),
                    ] else if (controls &&
                        (activeSiteName != null ||
                            onSiteSelectorPressed != null))
                      _SiteSourcePill(
                        siteName: activeSiteName ?? '选择站源',
                        iconUrl: activeSiteIcon,
                        headers: activeSiteHeaders,
                        maxNameWidth: 160,
                        onTap: onSiteSelectorPressed,
                      ),
                    if (controls && onPush != null)
                      _WindowButton(
                        icon: Icons.send_outlined,
                        tooltip: '直链推送',
                        action: true,
                        onArtwork: overArtwork,
                        onPressed: onPush!,
                      ),
                    if (controls &&
                        onRefresh != null &&
                        configSourceMenu == null)
                      _TitleBarIconButton(
                        icon: Icons.refresh_rounded,
                        tooltip: '刷新站源内容',
                        busy: refreshBusy,
                        onPressed: onRefresh!,
                      ),
                    if (controls && themeMode != null && onThemeChanged != null)
                      Builder(builder: (buttonContext) => _WindowButton(
                        icon: _themeIcon(themeMode!),
                        tooltip: '调整主题',
                        action: true,
                        onArtwork: overArtwork,
                        onPressed: () => onThemeChanged!(
                          _oppositeTheme(buttonContext, themeMode!),
                        ),
                      )),
                    if (controls && onSettingsPressed != null)
                      _WindowButton(
                        icon: Icons.settings_outlined,
                        tooltip: '配置与设置',
                        action: true,
                        onArtwork: overArtwork,
                        onPressed: onSettingsPressed!,
                      ),
                    ValueListenableBuilder<bool>(
                      valueListenable: windowManager.isAlwaysOnTopNotifier,
                      builder: (context, isPinned, _) {
                        return _WindowButton(
                          icon: isPinned
                              ? Icons.push_pin_rounded
                              : Icons.push_pin_outlined,
                          iconColor: isPinned ? palette.accentInk : null,
                          onArtwork: overArtwork,
                          tooltip: isPinned ? '取消置顶' : '窗口置顶',
                          onPressed: () => windowManager.toggleAlwaysOnTop(),
                        );
                      },
                    ),

                    _WindowButton(
                      icon: Icons.minimize_rounded,
                      tooltip: '最小化',
                      onArtwork: overArtwork,
                      onPressed: () => windowManager.minimize(),
                    ),

                    ValueListenableBuilder<bool>(
                      valueListenable: windowManager.isMaximizedNotifier,
                      builder: (context, isMax, _) {
                        return _WindowButton(
                          icon: isMax
                              ? Icons.filter_none_rounded
                              : Icons.crop_square_rounded,
                          tooltip: isMax ? '向下还原' : '最大化',
                          onArtwork: overArtwork,
                          onPressed: () => windowManager.toggleMaximize(),
                        );
                      },
                    ),

                    _WindowButton(
                      icon: Icons.close_rounded,
                      tooltip: '关闭',
                      isCloseButton: true,
                      onArtwork: overArtwork,
                      onPressed: windowManager.onWindowClose,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// 标题栏内的侧栏开关：收起时提供展开入口，展开时可收起。
class SidebarTitleBarToggle extends StatefulWidget {
  const SidebarTitleBarToggle({
    super.key,
    required this.collapsed,
    required this.onPressed,
  });

  final bool collapsed;
  final VoidCallback onPressed;

  @override
  State<SidebarTitleBarToggle> createState() => _SidebarTitleBarToggleState();
}

class _SidebarTitleBarToggleState extends State<SidebarTitleBarToggle> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'sidebar-toggle');

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    // 指针操作不保留键盘焦点环；Tab / Enter / Space 仍由 FocusRing 处理。
    onPointerDown: (_) => _focusNode.unfocus(),
    child: _WindowButton(
      icon: widget.collapsed ? Icons.menu_rounded : Icons.menu_open_rounded,
      tooltip: widget.collapsed ? '展开侧栏' : '收起侧栏',
      focusNode: _focusNode,
      onPressed: widget.onPressed,
    ),
  );
}

/// 顶栏微透图标按钮（用于刷新等轻量操作）
class _TitleBarIconButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool busy;

  const _TitleBarIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.busy = false,
  });

  @override
  State<_TitleBarIconButton> createState() => _TitleBarIconButtonState();
}

class _TitleBarIconButtonState extends State<_TitleBarIconButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Tooltip(
      message: widget.tooltip,
      excludeFromSemantics: true,
      child: FocusRing(
        onTap: widget.busy ? () {} : widget.onPressed,
        semanticLabel: widget.tooltip,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: MouseRegion(
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() => _isHovered = false),
          cursor: widget.busy
              ? SystemMouseCursors.basic
              : SystemMouseCursors.click,
          child: GestureDetector(
            onTap: widget.busy ? null : widget.onPressed,
            child: AnimatedContainer(
              // 2026-10-27 实机反馈：hover **不做任何过渡**。
              // 移出要直接还原，而 200ms 的渐入 / 渐隐在实机上都被
              // 看成「闪一下」（快速扫过一排按钮时更明显）。
              duration: Duration.zero,
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _isHovered
                    ? palette.hover
                    : Colors.white.withValues(alpha: 0.05),
                border: Border.all(
                  color: _isHovered ? palette.accentInk : context.glassBorder,
                  width: 0.8,
                ),
              ),
              child: Center(
                child: widget.busy
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            palette.accentInk,
                          ),
                        ),
                      )
                    : Icon(
                        widget.icon,
                        size: 16,
                        color: _isHovered ? palette.accentInk : palette.textSub,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 首页站源胶囊按钮（直接显示站源名称）
class _SiteSourcePill extends StatefulWidget {
  final String siteName;
  final String? iconUrl;
  final Map<String, String>? headers;
  final double maxNameWidth;
  final VoidCallback? onTap;

  const _SiteSourcePill({
    required this.siteName,
    this.iconUrl,
    this.headers,
    required this.maxNameWidth,
    this.onTap,
  });

  @override
  State<_SiteSourcePill> createState() => _SiteSourcePillState();
}

class _SiteSourcePillState extends State<_SiteSourcePill> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: Duration.zero,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
          decoration: BoxDecoration(
            color: _isHovered ? palette.hover : palette.raised,
            borderRadius: BorderRadius.circular(AppRadii.sm),
            border: Border.all(
              color: _isHovered ? palette.accentInk : palette.borderStrong,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SiteSourceIcon(iconUrl: widget.iconUrl, headers: widget.headers),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: widget.maxNameWidth),
                child: Text(
                  widget.siteName,
                  style: TextStyle(
                    fontSize: AppType.caption,
                    fontWeight: FontWeight.w600,
                    color: _isHovered ? palette.textTitle : palette.textBody,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.arrow_drop_down_rounded,
                size: 16,
                color: _isHovered ? palette.accentInk : palette.textSub,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 统一 Windows 按钮悬浮样式组件
class _WindowButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool isCloseButton;
  final bool action, onArtwork;
  final Color? iconColor;
  final FocusNode? focusNode;

  const _WindowButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.isCloseButton = false,
    this.action = false,
    this.onArtwork = false,
    this.iconColor,
    this.focusNode,
  });

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    Color backgroundColor = Colors.transparent;
    Color iconColor =
        widget.iconColor ??
        (widget.onArtwork ? AppOverlay.foreground : palette.t2);

    if (_isHovered) {
      if (widget.isCloseButton) {
        backgroundColor = widget.onArtwork
            ? palette.live
            : AppPalette.windowCloseHover;
        iconColor = palette.onDanger;
      } else {
        backgroundColor = widget.onArtwork ? AppOverlay.fill : palette.hover;
        iconColor = widget.iconColor ?? palette.t1;
      }
    }

    return FocusRing(
      onTap: widget.onPressed,
      focusNode: widget.focusNode,
      semanticLabel: widget.tooltip,
      borderRadius: BorderRadius.circular(
        widget.action ? AppRadii.pill : AppRadii.xs,
      ),
      child: Tooltip(
        message: widget.tooltip,
        excludeFromSemantics: true,
        waitDuration: const Duration(milliseconds: 600),
        child: MouseRegion(
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() => _isHovered = false),
          child: GestureDetector(
            onTap: widget.onPressed,
            behavior: HitTestBehavior.opaque,
            child: AnimatedContainer(
              duration: Duration.zero,
              width: widget.action ? 36 : 46,
              height: widget.action ? 36 : kDesktopTitleBarHeight,
              decoration: BoxDecoration(
                color: backgroundColor,
                shape: widget.action ? BoxShape.circle : BoxShape.rectangle,
              ),
              alignment: Alignment.center,
              child: Icon(widget.icon, size: 16, color: iconColor),
            ),
          ),
        ),
      ),
    );
  }
}
