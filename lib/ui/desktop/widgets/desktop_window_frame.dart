import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/settings/models/appearance_preferences.dart';
import '../window/desktop_window_manager.dart';
import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import '../../theme/app_appearance.dart';
import 'desktop_title_bar.dart';
import 'artwork_title_bar_style.dart';
import 'home_search_bar_host.dart' show TitleBarControlScope;

/// The detail page measures its header; the frame owns the caption's palette.
class DetailArtworkChanged extends Notification {
  const DetailArtworkChanged(this.visible);

  final bool visible;
}

class DetailArtworkPaletteChanged extends Notification {
  const DetailArtworkPaletteChanged(this.sample, {this.regions});

  final Color? sample;
  final ArtworkTitleBarSample? regions;
}

class DesktopWindowFrame extends StatelessWidget {
  final DesktopWindowManager windowManager;
  final Widget child;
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
  final VoidCallback? onDetailBack;
  final Widget? navigation;
  final VoidCallback? onPush, onSettingsBack, onFocusSearch;
  final VoidCallback? onClassicCatalog;
  final bool welcome, underlay, overArtwork;
  final Color? artworkSample;
  final ArtworkTitleBarSample? artworkRegions;
  final ValueListenable<ArtworkTitleBarSample?>? detailArtworkRegions;
  const DesktopWindowFrame({
    super.key,
    required this.windowManager,
    required this.child,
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
    this.onDetailBack,
    this.navigation,
    this.onPush,
    this.onClassicCatalog,
    this.onSettingsBack,
    this.onFocusSearch,
    this.welcome = false,
    this.underlay = false,
    this.overArtwork = false,
    this.artworkSample,
    this.artworkRegions,
    this.detailArtworkRegions,
  });
  static bool hasDetailBackButton(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DetailBackScope>()?.active ??
      false;

  /// Keep the obscured page at its usual viewport size while detail uses the full frame.
  static double detailOriginInsetOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_DetailBackScope>()
          ?.originInset ??
      0;
  Widget _titleBar(VoidCallback? detailBack, ArtworkTitleBarSample? regions) => DesktopTitleBar(
    key: const ValueKey('desktop-title-bar'),
    onDetailBack: detailBack,
    windowManager: windowManager,
    activeSiteName: activeSiteName,
    activeSiteIcon: activeSiteIcon,
    activeSiteHeaders: activeSiteHeaders,
    configSourceMenu: configSourceMenu,
    onSettingsPressed: onSettingsPressed,
    themeMode: themeMode,
    onThemeChanged: onThemeChanged,
    onSiteSelectorPressed: onSiteSelectorPressed,
    searchBar: searchBar,
    onRefresh: onRefresh,
    refreshBusy: refreshBusy,
    sidebarCollapsed: sidebarCollapsed,
    onSidebarToggle: onSidebarToggle,
    navigation: navigation,
    onPush: onPush,
    onClassicCatalog: onClassicCatalog,
    onSettingsBack: onSettingsBack,
    welcome: welcome,
    overArtwork: overArtwork,
    artworkSample: artworkSample,
    artworkRegions: regions,
  );

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final height = desktopTitleBarHeightOf(context);
    final contentUnderlay = !AppAppearance.of(context).isClassic && underlay;
    final frame = Scaffold(
      backgroundColor: palette.background,
      body: ValueListenableBuilder<bool>(
        valueListenable: windowManager.isPipNotifier,
        builder: (context, pip, _) => ValueListenableBuilder<bool>(
          valueListenable: windowManager.isImmersiveNotifier,
          builder: (context, immersive, _) {
            // §38：PiP 与「沉浸播放」都隐藏自绘标题栏（无边框）。
            //
            // 沉浸期间**不再**用「顶部热区滑出标题栏」：浮出的标题栏正好压在
            // 播放页顶栏的返回按钮上，用户点不到返回（2026-10-27 实机反馈）。
            // 现在标题栏彻底不渲染，窗口三键与拖动由播放页顶栏接管。
            final hideTitleBar = onSettingsBack == null && (pip || immersive);
            final detailBack = hideTitleBar ? null : onDetailBack;
            return CallbackShortcuts(
              bindings: {
                if (detailBack != null)
                  const SingleActivator(LogicalKeyboardKey.escape): detailBack,
                if (!hideTitleBar &&
                    onFocusSearch != null &&
                    Theme.of(context).platform != TargetPlatform.macOS)
                  const SingleActivator(LogicalKeyboardKey.keyK, control: true):
                      onFocusSearch!,
              },
              child: Focus(
                autofocus: true,
                skipTraversal: true,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 固定内容槽位，切换普通顶栏、悬浮顶栏或沉浸模式时不重新挂载页面。
                    Column(
                      children: [
                        SizedBox(
                          height:
                              hideTitleBar ||
                                  detailBack != null ||
                                  contentUnderlay
                              ? 0
                              : height,
                        ),
                        Expanded(
                          child: _DetailBackScope(
                            active: detailBack != null,
                            originInset: detailBack != null && !contentUnderlay
                                ? height
                                : 0,
                            child: child,
                          ),
                        ),
                      ],
                    ),
                    Positioned.fill(
                      child: Visibility(
                        visible: !hideTitleBar,
                        maintainState: true,
                        child: ExcludeFocus(
                          excluding: hideTitleBar,
                          child: Semantics(
                            container: true,
                            explicitChildNodes: true,
                            child: Overlay.wrap(
                              child: Align(
                                alignment: Alignment.topCenter,
                                child: TitleBarControlScope(
                                  enabled: !hideTitleBar,
                                  child: ValueListenableBuilder<
                                      ArtworkTitleBarSample?>(
                                    valueListenable: detailArtworkRegions ??
                                        AlwaysStoppedAnimation(artworkRegions),
                                    builder: (_, regions, _) =>
                                        _titleBar(detailBack, regions),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    _WindowChromeSync(windowManager: windowManager),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    return context.isGlass ? GlassScene(child: frame) : frame;
  }
}

/// 正文只在窗口没有接管返回时显示自己的按钮，独立弹窗仍可退出。
class _DetailBackScope extends InheritedWidget {
  const _DetailBackScope({
    required this.active,
    required this.originInset,
    required super.child,
  });
  final bool active;
  final double originInset;

  @override
  bool updateShouldNotify(_DetailBackScope oldWidget) =>
      active != oldWidget.active || originInset != oldWidget.originInset;
}

/// 把当前主题的窗口底色同步给原生窗口（避免浅色下缩放窗口时闪黑边）。
class _WindowChromeSync extends StatefulWidget {
  final DesktopWindowManager windowManager;

  const _WindowChromeSync({required this.windowManager});

  @override
  State<_WindowChromeSync> createState() => _WindowChromeSyncState();
}

class _WindowChromeSyncState extends State<_WindowChromeSync> {
  Color? _applied;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final color = AppPalette.of(context).background;
    if (_applied != color) {
      _applied = color;
      widget.windowManager.applyBackgroundColor(color);
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
