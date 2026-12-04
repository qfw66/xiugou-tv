import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/settings/models/appearance_preferences.dart';
import '../window/desktop_window_manager.dart';
import '../../theme/app_icon_assets.dart';
import '../../theme/app_appearance.dart';
import '../../theme/app_input_density.dart';
import '../../theme/app_palette.dart';
import 'focus_ring.dart';
import '../../theme/app_tokens.dart';
import '../../theme/app_theme.dart';
import '../shell/curtain_navigation.dart';
import 'home_search_bar_host.dart';
import 'home_title_suggestions.dart';
import 'site_source_icon.dart';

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
    this.onClassicCatalog,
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
      AppThemeMode.system =>
        MediaQuery.platformBrightnessOf(context) == Brightness.dark,
    };
    return dark ? AppThemeMode.light : AppThemeMode.dark;
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: overArtwork && !AppAppearance.of(context).isClassic
        ? _artworkTheme
        : Theme.of(context),
    child: Builder(
      builder: (context) {
        final palette = context.palette;
        final width = MediaQuery.sizeOf(context).width;
        final controls = !welcome && onSettingsBack == null;
        final classic = AppAppearance.of(context).isClassic;
        final artwork = overArtwork && !classic;
        final height = desktopTitleBarHeightOf(context);
        final mac = Theme.of(context).platform == TargetPlatform.macOS;
        final drag = GestureDetector(
          key: ValueKey(
            onDetailBack == null ? 'title-drag-region' : 'detail-drag-region',
          ),
          behavior: HitTestBehavior.opaque,
          onDoubleTap: windowManager.toggleMaximize,
          onPanStart: (_) => windowManager.startDragging(),
          child: const SizedBox.expand(),
        );
        return Container(
          height: height,
          // The classic caption's divider occupies its own bottom pixel.
          decoration: classic
              ? BoxDecoration(
                  border: Border(bottom: BorderSide(color: palette.divider)),
                )
              : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedOpacity(
                opacity: artwork ? 0 : 1,
                duration: AppMotion.durationOf(context, AppMotion.enter),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: classic ? palette.panel : palette.bg,
                    border: classic
                        ? null
                        : Border(bottom: BorderSide(color: palette.line)),
                  ),
                ),
              ),
              Material(
                type: MaterialType.transparency,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(width: classic ? 14 : AppSpacing.lg),
                    if (onSettingsBack != null) ...[
                      _WindowButton(
                        icon: mac
                            ? Icons.chevron_left_rounded
                            : Icons.arrow_back_rounded,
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
                          icon: mac
                              ? Icons.chevron_left_rounded
                              : Icons.arrow_back_rounded,
                          tooltip: '返回',
                          onPressed: onBack,
                          action: true,
                          onArtwork: artwork,
                        ),
                      if (classic || !mac || welcome) ...[
                        Image.asset(
                          appIconAsset,
                          width: classic ? 26 : 20,
                          height: classic ? 26 : 20,
                          filterQuality: classic
                              ? FilterQuality.high
                              : FilterQuality.medium,
                          excludeFromSemantics: true,
                        ),
                        if (classic) const SizedBox(width: 10),
                        if (!classic &&
                            (welcome ||
                                (width >= 900 &&
                                    (width > 1040 ||
                                        MediaQuery.textScalerOf(
                                              context,
                                            ).scale(AppType.title) <=
                                            18)))) ...[
                          const SizedBox(width: AppSpacing.sm),
                          Text(
                            '修狗TV',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ],
                      ],
                    ],
                    if (controls && !classic && navigation != null) ...[
                      const SizedBox(width: AppSpacing.lg),
                      navigation!,
                    ],
                    if ((controls || classic && welcome) &&
                        onSidebarToggle != null) ...[
                      SidebarTitleBarToggle(
                        collapsed: sidebarCollapsed,
                        onPressed: onSidebarToggle!,
                      ),
                      if (classic) const SizedBox(width: 4),
                    ],
                    if (classic && onSettingsBack == null) ...[
                      if (onSiteSelectorPressed != null ||
                          activeSiteName != null)
                        _SiteSourcePill(
                          siteName: activeSiteName ?? '选择站源',
                          iconUrl: activeSiteIcon,
                          headers: activeSiteHeaders,
                          maxNameWidth: (width - 875).clamp(48.0, 160.0),
                          onTap: onSiteSelectorPressed,
                        ),
                      if (configSourceMenu != null) ...[
                        const SizedBox(width: 6),
                        SizedBox(
                          key: const ValueKey('title-source-slot'),
                          width: 44,
                          height: 32,
                          child: configSourceMenu,
                        ),
                      ],
                    ],
                    if (classic && controls && onClassicCatalog != null)
                      _WindowButton(
                        icon: Icons.video_library_outlined,
                        tooltip: '浏览片库',
                        action: true,
                        onPressed: onClassicCatalog!,
                      ),
                    Expanded(child: mac ? const SizedBox.shrink() : drag),
                    if (controls && searchBar != null) ...[
                      searchBar!,
                      if (classic) const SizedBox(width: 8),
                    ],
                    if (controls && !classic && configSourceMenu != null) ...[
                      const SizedBox(width: AppSpacing.sm),
                      SizedBox(
                        key: const ValueKey('title-source-slot'),
                        width: width <= 1040 ? 124 : 200,
                        height: 32,
                        child: configSourceMenu,
                      ),
                    ] else if (controls &&
                        !classic &&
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
                        onArtwork: artwork,
                        onPressed: onPush!,
                      ),
                    if (controls &&
                        onRefresh != null &&
                        (classic || configSourceMenu == null)) ...[
                      _TitleBarIconButton(
                        icon: Icons.refresh_rounded,
                        tooltip: '刷新站源内容',
                        busy: refreshBusy,
                        onPressed: onRefresh!,
                      ),
                      if (classic) const SizedBox(width: 6),
                    ],
                    if (controls && themeMode != null && onThemeChanged != null)
                      Builder(
                        builder: (buttonContext) => _WindowButton(
                          icon: _themeIcon(themeMode!),
                          tooltip: '调整主题',
                          action: true,
                          onArtwork: artwork,
                          onPressed: () => onThemeChanged!(
                            _oppositeTheme(buttonContext, themeMode!),
                          ),
                        ),
                      ),
                    if ((controls || classic && welcome) &&
                        onSettingsPressed != null)
                      _WindowButton(
                        icon: classic
                            ? Icons.settings_suggest_rounded
                            : Icons.settings_outlined,
                        tooltip: '配置与设置',
                        action: true,
                        onArtwork: artwork,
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
                          onArtwork: artwork,
                          tooltip: isPinned ? '取消置顶' : '窗口置顶',
                          onPressed: () => windowManager.toggleAlwaysOnTop(),
                        );
                      },
                    ),

                    if (!mac) ...[
                      _WindowButton(
                        icon: Icons.minimize_rounded,
                        tooltip: '最小化',
                        onArtwork: artwork,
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
                            onArtwork: artwork,
                            onPressed: () => windowManager.toggleMaximize(),
                          );
                        },
                      ),

                      _WindowButton(
                        icon: Icons.close_rounded,
                        tooltip: '关闭',
                        isCloseButton: true,
                        onArtwork: artwork,
                        onPressed: windowManager.onWindowClose,
                      ),
                    ] else
                      const SizedBox(width: AppSpacing.sm),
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
  final String? semanticLabel;
  final double iconSize, spinnerSize;
  final String tooltip;
  final VoidCallback onPressed;
  final bool busy;

  const _TitleBarIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.busy = false,
    this.semanticLabel,
    this.iconSize = 16,
    this.spinnerSize = 14,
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
        onTap: widget.busy ? null : widget.onPressed,
        semanticLabel: widget.semanticLabel ?? widget.tooltip,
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
                    ? SizedBox.square(
                        dimension: widget.spinnerSize,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            palette.accentInk,
                          ),
                        ),
                      )
                    : Icon(
                        widget.icon,
                        size: widget.iconSize,
                        color: widget.semanticLabel != null || _isHovered
                            ? palette.accentInk
                            : palette.textSub,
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
    return classic && widget.onTap != null
        ? FocusRing(
            onTap: widget.onTap,
            semanticLabel: '选择站源：${widget.siteName}',
            borderRadius: BorderRadius.circular(ClassicTokens.smallRadius),
            child: pill,
          )
        : pill;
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
    final classic = AppAppearance.of(context).isClassic;
    final action = widget.action && !classic;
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
        iconColor = classic
            ? palette.textTitle
            : widget.iconColor ?? palette.t1;
      }
    }

    return FocusRing(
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
              child: Icon(widget.icon, size: 16, color: iconColor),
            ),
          ),
        ),
      ),
    );
  }
}

/// v1.2.0 的独立搜索键与紧凑输入框，仍使用当前主视图的搜索与热门片名。
class ClassicHomeSearchBarHost extends ConsumerWidget {
  const ClassicHomeSearchBarHost({super.key, this.loadHotTitles});

  final Future<List<String>> Function()? loadHotTitles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.watch(homeSearchBridgeProvider);
    final controller = bridge.searchController;
    final focus = bridge.searchFocusNode;
    if (!bridge.visible || controller == null || focus == null) {
      return const SizedBox.shrink();
    }
    final submit = bridge.onSearch ?? (_) {};
    Widget field(
      ValueChanged<String> search,
      Map<ShortcutActivator, VoidCallback> shortcuts,
    ) => _ClassicSearchInput(bridge, controller, focus, search, shortcuts);
    final load = loadHotTitles;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (bridge.onSearchBack case final back?)
          FocusOutline(
            child: IconButton(
              key: const ValueKey('search-back-to-catalog'),
              tooltip: '停止搜索并返回片库',
              onPressed: back,
              icon: const Icon(Icons.arrow_back_rounded, size: 16),
              style: IconButton.styleFrom(
                minimumSize: Size.zero,
                fixedSize: const Size(28, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.standard,
                padding: EdgeInsets.zero,
              ),
            ),
          ),
        if (load != null &&
            bridge.destination == CurtainDestination.home &&
            !bridge.isSearching &&
            bridge.onDetailBack == null)
          HomeTitleSuggestions(
            controller: controller,
            focusNode: focus,
            load: load,
            submit: submit,
            field: field,
          )
        else
          field(submit, const {}),
      ],
    );
  }
}

class _ClassicSearchInput extends StatefulWidget {
  const _ClassicSearchInput(
    this.bridge,
    this.controller,
    this.focus,
    this.submit,
    this.shortcuts,
  );

  final HomeSearchBridge bridge;
  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> submit;
  final Map<ShortcutActivator, VoidCallback> shortcuts;

  @override
  State<_ClassicSearchInput> createState() => _ClassicSearchInputState();
}

class _ClassicSearchInputState extends State<_ClassicSearchInput> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.controller, widget.focus]),
    builder: (context, _) {
      final focused = widget.focus.hasFocus;
      final p = context.palette;
      final dark = Theme.of(context).brightness == Brightness.dark;
      final width = MediaQuery.sizeOf(context).width;
      final clear = widget.bridge.onClear;
      final style = TextStyle(
        fontSize: ClassicTokens.body,
        color: p.textMain,
        height: 1.2,
        leadingDistribution: TextLeadingDistribution.even,
      );
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MouseRegion(
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: AnimatedContainer(
              key: const ValueKey('classic-title-search-field'),
              duration: AppMotion.durationOf(
                context,
                focused ? AppMotion.enter : ClassicTokens.motionExit,
              ),
              curve: ClassicTokens.ease,
              width: (width - 720).clamp(96.0, 240.0),
              height: 30,
              decoration: BoxDecoration(
                color: focused || !dark ? p.raised : const Color(0x14FFFFFF),
                borderRadius: BorderRadius.circular(AppRadii.pill),
                border: Border.all(
                  color: focused
                      ? p.accentInk
                      : _hovered
                      ? p.borderStrong
                      : context.glassBorder,
                  width: focused ? 1.4 : .8,
                ),
                boxShadow: focused
                    ? [
                        BoxShadow(
                          color: p.accentInk.withValues(alpha: .22),
                          blurRadius: 8,
                          offset: const Offset(0, 1),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                children: [
                  const SizedBox(width: 8),
                  Icon(
                    Icons.search_rounded,
                    size: 15,
                    color: focused ? p.accentInk : p.textDim,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: CallbackShortcuts(
                      bindings: {
                        const SingleActivator(LogicalKeyboardKey.escape):
                            widget.focus.unfocus,
                        ...widget.shortcuts,
                      },
                      child: AppInputDensity(
                        child: TextField(
                          controller: widget.controller,
                          focusNode: widget.focus,
                          style: style,
                          strutStyle: const StrutStyle(
                            fontSize: ClassicTokens.body,
                            height: 1.2,
                            forceStrutHeight: true,
                            leadingDistribution: TextLeadingDistribution.even,
                          ),
                          textAlignVertical: TextAlignVertical.center,
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: widget.bridge.isAggregate
                                ? '搜索全网影片…'
                                : '搜索当前站源…',
                            hintStyle: style.copyWith(color: p.textDim),
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.zero,
                          ),
                          onSubmitted: widget.submit,
                        ),
                      ),
                    ),
                  ),
                  if (widget.controller.text.isNotEmpty && clear != null)
                    FocusRing(
                      onTap: clear,
                      semanticLabel: '清空搜索',
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      child: GestureDetector(
                        onTap: clear,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Icon(
                            Icons.close_rounded,
                            size: 14,
                            color: p.textSub,
                          ),
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 6),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          _TitleBarIconButton(
            icon: Icons.arrow_forward_rounded,
            tooltip: widget.bridge.isAggregate ? '全网聚合搜索' : '搜索当前站源',
            semanticLabel: '执行搜索',
            busy: widget.bridge.searchBusy,
            iconSize: 15,
            spinnerSize: 13,
            onPressed: () => widget.submit(widget.controller.text),
          ),
        ],
      );
    },
  );
}
