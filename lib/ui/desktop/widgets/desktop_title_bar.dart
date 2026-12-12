import 'package:flutter/material.dart';

import '../../../core/settings/models/appearance_preferences.dart';
import '../window/desktop_window_manager.dart';
import '../../theme/app_icon_assets.dart';
import '../../theme/app_appearance.dart';
import '../../theme/app_palette.dart';
import 'focus_ring.dart';
import '../../theme/app_tokens.dart';
import 'artwork_title_bar_style.dart';
import 'home_search_bar_host.dart';
import 'home_title_suggestions.dart';

/// 与窗口浮层和拖动热区共用的逻辑高度。
const double kDesktopTitleBarHeight = 52;
const double kClassicDesktopTitleBarHeight = 44;

double desktopTitleBarHeightOf(BuildContext context) =>
    AppAppearance.of(context).isClassic
    ? kClassicDesktopTitleBarHeight
    : kDesktopTitleBarHeight;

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
  final VoidCallback? onClassicCatalog;
  final bool welcome, overArtwork;
  final Color? artworkSample;
  final ArtworkTitleBarSample? artworkRegions;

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
    this.onClassicCatalog,
    this.onSettingsBack,
    this.onDetailBack,
    this.welcome = false,
    this.overArtwork = false,
    this.artworkSample,
    this.artworkRegions,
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
      AppThemeMode.system =>
        MediaQuery.platformBrightnessOf(context) == Brightness.dark,
    };
    return dark ? AppThemeMode.light : AppThemeMode.dark;
  }

  @override
  Widget build(BuildContext context) {
    final classic = AppAppearance.of(context).isClassic;
    final artwork = overArtwork && !classic;
    final palette = context.palette;
    final height = desktopTitleBarHeightOf(context);
    final controls = !welcome && onSettingsBack == null;
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    return ArtworkTitleBarScope(
      active: artwork,
      sample: artworkSample,
      regions: artworkRegions,
      plainForeground: palette.t1,
      height: height,
      child: SizedBox(
        height: height,
        child: DecoratedBox(
          key: const ValueKey('title-bar-background'),
          decoration: BoxDecoration(
            color: artwork
                ? Colors.transparent
                : classic
                ? palette.panel
                : palette.bg,
            border: artwork
                ? null
                : Border(
                    bottom: BorderSide(
                      color: classic ? palette.divider : palette.line,
                    ),
                  ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Row(
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final viewport = MediaQuery.sizeOf(context).width;
                      final searchWidth =
                          titleSearchCapsuleWidth(viewport) + kTitleSearchBackWidth;
                      final sourceWidth = viewport < 1100
                          ? 124.0
                          : viewport < 1280
                          ? 180.0
                          : 200.0;
                      final showSearch =
                          constraints.maxWidth >= searchWidth + sourceWidth + 144;
                      final roomy =
                          viewport >= 1280 &&
                          MediaQuery.textScalerOf(
                                context,
                              ).scale(AppType.body) <=
                              AppType.body * 1.5;
                      final drag = GestureDetector(
                        key: ValueKey(
                          onDetailBack == null
                              ? 'title-drag-region'
                              : 'detail-drag-region',
                        ),
                        behavior: HitTestBehavior.opaque,
                        onDoubleTap: windowManager.toggleMaximize,
                        onPanStart: (_) => windowManager.startDragging(),
                        child: const SizedBox.expand(),
                      );
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          if (!mac) drag,
                          Row(
                            children: [
                              Expanded(
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: classic ? 12 : AppSpacing.lg,
                                    ),
                                    if (onSettingsBack != null ||
                                        onDetailBack != null)
                                      _WindowButton(
                                        icon: mac
                                            ? Icons.chevron_left_rounded
                                            : Icons.arrow_back_rounded,
                                        tooltip: '返回',
                                        onPressed:
                                            onSettingsBack ?? onDetailBack,
                                        action: true,
                                      ),
                                    if (onSettingsBack != null)
                                      Flexible(
                                        child: ArtworkForeground(
                                          builder: (context, ink) => Text(
                                            '设置',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium
                                                ?.copyWith(
                                                  color: ink?.foreground,
                                                  shadows: ink?.shadows,
                                                ),
                                          ),
                                        ),
                                      )
                                    else ...[
                                      Image.asset(
                                        appIconAsset,
                                        width: classic ? 26 : 20,
                                        height: classic ? 26 : 20,
                                        filterQuality: classic
                                            ? FilterQuality.high
                                            : FilterQuality.medium,
                                        excludeFromSemantics: true,
                                      ),
                                      if (welcome ||
                                          (!classic &&
                                              roomy &&
                                              navigation == null)) ...[
                                        const SizedBox(width: AppSpacing.sm),
                                        Flexible(
                                          child: ArtworkForeground(
                                            builder: (context, ink) => Text(
                                              '修狗TV',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleMedium
                                                  ?.copyWith(
                                                    color: ink?.foreground,
                                                    shadows: ink?.shadows,
                                                  ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                    if (controls &&
                                        !classic &&
                                        (onDetailBack == null || viewport >= 1100) &&
                                        navigation != null) ...[
                                      const SizedBox(width: AppSpacing.md),
                                      Flexible(flex: 3, child: navigation!),
                                    ],
                                    if ((controls || classic && welcome) &&
                                        onSidebarToggle != null)
                                      SidebarTitleBarToggle(
                                        collapsed: sidebarCollapsed,
                                        onPressed: onSidebarToggle!,
                                      ),
                                    if (classic &&
                                        viewport >= 1100 &&
                                        (onDetailBack == null || viewport >= 1280) &&
                                        controls &&
                                        onClassicCatalog != null)
                                      _WindowButton(
                                        icon: Icons.video_library_outlined,
                                        tooltip: '浏览片库',
                                        action: true,
                                        onPressed: onClassicCatalog,
                                      ),
                                    if (controls &&
                                        viewport >= 1100 &&
                                        (onDetailBack == null || viewport >= 1280) &&
                                        onRefresh != null &&
                                        (classic || configSourceMenu == null))
                                      _TitleBarIconButton(
                                        icon: Icons.refresh_rounded,
                                        tooltip: '刷新站源内容',
                                        busy: refreshBusy,
                                        onPressed: onRefresh!,
                                      ),
                                    const SizedBox(width: 8),
                                  ],
                                ),
                              ),
                              if (showSearch) ...[
                                SizedBox(
                                  key: const ValueKey('title-search-slot'),
                                  width: searchWidth,
                                  height: 36,
                                  child: Center(
                                    child: TitleBarControlScope(
                                      enabled: !welcome &&
                                          TitleBarControlScope.enabledOf(context),
                                      child: searchBar ?? const InactiveTitleSearch(),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.sm),
                              ],
                              SizedBox(
                                key: const ValueKey('title-source-slot'),
                                width: sourceWidth,
                                height: 32,
                                child: TitleBarControlScope(
                                  enabled: onSettingsBack == null,
                                  child:
                                      configSourceMenu ??
                                      _SiteSourcePill(
                                        siteName: activeSiteName ?? '选择站源',
                                        iconUrl: activeSiteIcon,
                                        headers: activeSiteHeaders,
                                        maxNameWidth: sourceWidth - 56,
                                        onTap: controls
                                            ? onSiteSelectorPressed
                                            : null,
                                      ),
                                ),
                              ),
                              SizedBox(
                                key: const ValueKey('title-push-slot'),
                                width: classic ? 44 : 36,
                                child: _WindowButton(
                                  icon: Icons.send_outlined,
                                  tooltip: '直链推送',
                                  action: true,
                                  onPressed: controls ? onPush : null,
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
                SizedBox(
                  key: const ValueKey('title-window-actions'),
                  width: mac ? (classic ? 132 : 118) : (classic ? 264 : 256),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _WindowButton(
                        key: const ValueKey('title-theme-slot'),
                        icon: _themeIcon(themeMode ?? AppThemeMode.system),
                        tooltip: '调整主题',
                        action: true,
                        onPressed: themeMode == null || onThemeChanged == null
                            ? null
                            : () => onThemeChanged!(
                                _oppositeTheme(context, themeMode!),
                              ),
                      ),
                      _WindowButton(
                        key: const ValueKey('title-settings-slot'),
                        icon: classic
                            ? Icons.settings_suggest_rounded
                            : Icons.settings_outlined,
                        tooltip: '配置与设置',
                        action: true,
                        onPressed: onSettingsPressed,
                      ),
                      ValueListenableBuilder<bool>(
                        valueListenable: windowManager.isAlwaysOnTopNotifier,
                        builder: (context, pinned, _) => _WindowButton(
                          key: const ValueKey('title-pin-slot'),
                          icon: pinned
                              ? Icons.push_pin_rounded
                              : Icons.push_pin_outlined,
                          selected: pinned,
                          iconColor: pinned ? palette.accentInk : null,
                          tooltip: pinned ? '取消置顶' : '窗口置顶',
                          onPressed: windowManager.toggleAlwaysOnTop,
                        ),
                      ),
                      if (!mac) ...[
                        _WindowButton(
                          key: const ValueKey('title-minimize-slot'),
                          icon: Icons.minimize_rounded,
                          tooltip: '最小化',
                          onPressed: windowManager.minimize,
                        ),
                        ValueListenableBuilder<bool>(
                          valueListenable: windowManager.isMaximizedNotifier,
                          builder: (context, maximized, _) => _WindowButton(
                            key: const ValueKey('title-maximize-slot'),
                            icon: maximized
                                ? Icons.filter_none_rounded
                                : Icons.crop_square_rounded,
                            tooltip: maximized ? '向下还原' : '最大化',
                            onPressed: windowManager.toggleMaximize,
                          ),
                        ),
                        _WindowButton(
                          key: const ValueKey('title-close-slot'),
                          icon: Icons.close_rounded,
                          tooltip: '关闭',
                          isCloseButton: true,
                          onPressed: windowManager.onWindowClose,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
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
  final VoidCallback? onPressed;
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
  Widget build(BuildContext context) => ArtworkForeground(builder: _button);

  Widget _button(BuildContext context, ArtworkTitleBarStyle? ink) {
    final palette = AppPalette.of(context);
    final available = widget.onPressed != null && !widget.busy;
    final foreground = ink?.foreground ?? palette.t1;
    return Tooltip(
      message: widget.tooltip,
      excludeFromSemantics: true,
      child: FocusRing(
        color: ink?.foreground,
        onTap: widget.busy ? null : widget.onPressed,
        semanticLabel: widget.tooltip,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: MouseRegion(
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() => _isHovered = false),
          cursor: available
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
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
                    ? SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            ink?.foreground ?? palette.accentInk,
                          ),
                        ),
                      )
                    : Icon(
                        widget.icon,
                        size: 16,
                        color: available
                            ? foreground
                            : foreground.withValues(alpha: .38),
                        shadows: ink?.shadows,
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
  Widget build(BuildContext context) => ArtworkForeground(
    builder: (context, ink) {
      final palette = AppPalette.of(context);
      final classic = AppAppearance.of(context).isClassic;
      final pill = MouseRegion(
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
              borderRadius: BorderRadius.circular(
                classic ? ClassicTokens.smallRadius : AppRadii.sm,
              ),
              border: Border.all(
                color: _isHovered ? palette.accentInk : palette.borderStrong,
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TitleBarSourceIcon(
                  iconUrl: widget.iconUrl,
                  headers: widget.headers,
                  color: widget.onTap == null
                      ? (ink?.foreground ?? palette.t1).withValues(alpha: .38)
                      : ink?.foreground ?? palette.t1,
                  shadows: ink?.shadows,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.siteName,
                    style: TextStyle(
                      fontSize: AppType.caption,
                      fontWeight: FontWeight.w600,
                      color: widget.onTap == null
                          ? (ink?.foreground ?? palette.t1).withValues(
                              alpha: .38,
                            )
                          : ink?.foreground ?? palette.t1,
                      shadows: ink?.shadows,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.arrow_drop_down_rounded,
                  size: 16,
                  color: widget.onTap == null
                      ? (ink?.foreground ?? palette.t1).withValues(alpha: .38)
                      : ink?.foreground ?? palette.t1,
                  shadows: ink?.shadows,
                ),
              ],
            ),
          ),
        ),
      );
      return Semantics(
        enabled: widget.onTap != null,
        child: FocusRing(
          onTap: widget.onTap,
          color: ink?.foreground,
          semanticLabel: '选择站源：${widget.siteName}',
          borderRadius: BorderRadius.circular(ClassicTokens.smallRadius),
          child: pill,
        ),
      );
    },
  );
}

/// 统一 Windows 按钮悬浮样式组件
class _WindowButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool isCloseButton;
  final bool action, selected;
  final Color? iconColor;
  final FocusNode? focusNode;

  const _WindowButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.isCloseButton = false,
    this.action = false,
    this.selected = false,
    this.iconColor,
    this.focusNode,
  });

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) =>
      ArtworkForeground(builder: (context, ink) => _button(context, ink));

  Widget _button(BuildContext context, ArtworkTitleBarStyle? ink) {
    final palette = AppPalette.of(context);
    final classic = AppAppearance.of(context).isClassic;
    final action = widget.action && !classic;
    final enabled = widget.onPressed != null;
    final artwork = ink?.isArtwork == true;
    final semanticInk = widget.iconColor == null || !artwork
        ? widget.iconColor
        : MediaQuery.highContrastOf(context)
        ? ink!.foreground
        : Color.lerp(ink!.foreground, widget.iconColor, .2);
    Color backgroundColor = Colors.transparent;
    Color iconColor = semanticInk ?? ink?.foreground ?? palette.t2;
    if (_isHovered && enabled) {
      if (widget.isCloseButton) {
        backgroundColor = AppPalette.windowCloseHover;
        iconColor = Colors.white;
      } else {
        backgroundColor = artwork
            ? ink!.foreground.withValues(alpha: .10)
            : palette.hover;
        iconColor = semanticInk ?? ink?.foreground ?? palette.t1;
      }
    }
    if (!enabled) iconColor = iconColor.withValues(alpha: .38);

    return Semantics(
      enabled: enabled,
      selected: widget.selected,
      child: FocusRing(
        color: ink?.foreground,
        onTap: widget.onPressed,
        focusNode: widget.focusNode,
        semanticLabel: widget.tooltip,
        borderRadius: BorderRadius.circular(
          action
              ? AppRadii.pill
              : classic
              ? ClassicTokens.xsRadius
              : AppRadii.xs,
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
                width: action
                    ? 36
                    : classic
                    ? 44
                    : 46,
                height: action ? 36 : desktopTitleBarHeightOf(context),
                decoration: BoxDecoration(
                  color: backgroundColor,
                  shape: action ? BoxShape.circle : BoxShape.rectangle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  widget.icon,
                  size: 16,
                  color: iconColor,
                  shadows: _isHovered && widget.isCloseButton
                      ? null
                      : ink?.shadows,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compatibility entry point; both appearances share one input and popup.
class ClassicHomeSearchBarHost extends StatelessWidget {
  const ClassicHomeSearchBarHost({
    super.key,
    this.loadHotTitles,
    this.loadHotTitlePage,
    this.enabled = true,
  });

  final bool enabled;
  final Future<List<String>> Function()? loadHotTitles;
  final HotTitlePageLoader? loadHotTitlePage;

  @override
  Widget build(BuildContext context) => HomeSearchBarHost(
    loadHotTitles: loadHotTitles,
    loadHotTitlePage: loadHotTitlePage,
    enabled: enabled,
  );
}
