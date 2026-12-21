part of 'desktop_title_bar.dart';

extension _CaptionControls on DesktopTitleBar {
  List<Widget> _quickActions(BuildContext context) => [
    _WindowButton(
      key: const ValueKey('title-theme-slot'),
      icon: DesktopTitleBar._themeIcon(themeMode ?? AppThemeMode.system),
      tooltip: '调整主题',
      action: true,
      onPressed: themeMode == null || onThemeChanged == null
          ? null
          : () => onThemeChanged!(_oppositeTheme(context, themeMode!)),
    ),
    _WindowButton(
      key: const ValueKey('title-settings-slot'),
      icon: AppAppearance.of(context).isClassic
          ? Icons.settings_suggest_rounded
          : Icons.settings_outlined,
      tooltip: '配置与设置',
      action: true,
      onPressed: onSettingsPressed,
    ),
  ];

  List<Widget> _windowActions(BuildContext context) => [
    ValueListenableBuilder<bool>(
      valueListenable: windowManager.isAlwaysOnTopNotifier,
      builder: (context, pinned, _) => _WindowButton(
        key: const ValueKey('title-pin-slot'),
        icon: pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
        selected: pinned,
        iconColor: pinned ? context.palette.accentInk : null,
        tooltip: pinned ? '取消置顶' : '窗口置顶',
        onPressed: windowManager.toggleAlwaysOnTop,
      ),
    ),
    if (Theme.of(context).platform != TargetPlatform.macOS) ...[
      _WindowButton(
        key: const ValueKey('title-minimize-slot'),
        icon: context.isGlass ? Icons.remove_rounded : Icons.minimize_rounded,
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
  ];

  Widget _glassBar(BuildContext context, double height) {
    final p = context.palette;
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    final back = onSettingsBack ?? onDetailBack;
    final settings = onSettingsBack != null;
    final foreground = overArtwork ? Colors.white : p.t1;
    return ArtworkTitleBarScope(
      active: overArtwork,
      height: height,
      plainForeground: foreground,
      child: SizedBox(
        height: height,
        child: DecoratedBox(
          key: const ValueKey('title-bar-background'),
          decoration: BoxDecoration(
            color: overArtwork ? null : p.bg.withValues(alpha: .94),
            gradient: overArtwork
                ? const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x8A080A0F), Colors.transparent],
                  )
                : null,
            border: overArtwork
                ? null
                : Border(bottom: BorderSide(color: p.line)),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                final small = w <= 1100;
                final gap = (w * .008).clamp(7.0, 14.0);
                final margin = (w * .018).clamp(12.0, 36.0);
                final logo = small ? 26.0 : 30.0;
                final capsule = GlassTokens.capsuleHeight(w);
                final tiny = w < 850;
                final scaler = MediaQuery.textScalerOf(context);
                // Keep four characters visible alongside the fixed icons.
                final minSearch = GlassTokens.searchWidthFor(w, scaler, 4)
                    .clamp(156.0, 212.0);
                final minSource = GlassTokens.sourceWidthFor(scaler, 4)
                    .clamp(124.0, 164.0);
                final search = (w * .17).clamp(minSearch, 300.0);
                final source = tiny
                    ? capsule
                    : (w * .13).clamp(minSource, 212.0);
                final tool = GlassTokens.captionButtonSize(w);
                final window = small ? tool : tool + 4;
                final hasSearch = !settings && w >= 680;
                final brandText =
                    w >= 960 &&
                    (back == null || w >= 1140) &&
                    scaler.scale(18) <= 24;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    if (!mac)
                      GestureDetector(
                        key: ValueKey(
                          onDetailBack == null
                              ? 'title-drag-region'
                              : 'detail-drag-region',
                        ),
                        behavior: HitTestBehavior.opaque,
                        onDoubleTap: windowManager.toggleMaximize,
                        onPanStart: (_) => windowManager.startDragging(),
                      ),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: margin),
                      child: Row(
                        spacing: gap,
                        children: [
                          if (back != null)
                            _WindowButton(
                              icon: mac
                                  ? Icons.chevron_left_rounded
                                  : Icons.arrow_back_rounded,
                              tooltip: '返回',
                              onPressed: back,
                              action: true,
                            ),
                          Expanded(
                            child: Row(
                              children: [
                                if (!settings && w >= 490)
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.asset(
                                      appIconAsset,
                                      width: logo,
                                      height: logo,
                                      excludeFromSemantics: true,
                                    ),
                                  ),
                                if (settings || brandText) ...[
                                  SizedBox(width: small ? 7 : 10),
                                  Flexible(
                                    flex: 1,
                                    child: Text(
                                      settings ? '设置' : '修狗TV',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: foreground,
                                        fontWeight: FontWeight.w700,
                                        fontSize: (w * .0125).clamp(16.0, 20.0),
                                        letterSpacing: -.5,
                                      ),
                                    ),
                                  ),
                                ],
                                if (!settings &&
                                    !welcome &&
                                    navigation != null) ...[
                                  SizedBox(width: small ? 10 : gap + 4),
                                  Flexible(flex: 4, child: navigation!),
                                ],
                              ],
                            ),
                          ),
                          if (hasSearch)
                            SizedBox(
                              key: const ValueKey('title-search-slot'),
                              width: search + kTitleSearchBackWidth,
                              height: capsule,
                              child: TitleBarControlScope(
                                enabled:
                                    !welcome &&
                                    TitleBarControlScope.enabledOf(context),
                                child: searchBar ?? const InactiveTitleSearch(),
                              ),
                            ),
                          if (!settings && w >= 490)
                            SizedBox(
                              key: const ValueKey('title-source-slot'),
                              width: source,
                              height: capsule,
                              child:
                                  configSourceMenu ??
                                  _SiteSourcePill(
                                    siteName: activeSiteName ?? '选择站源',
                                    iconUrl: activeSiteIcon,
                                    headers: activeSiteHeaders,
                                    maxNameWidth: source - 56,
                                    onTap: welcome
                                        ? null
                                        : onSiteSelectorPressed,
                                  ),
                            ),
                          if (!settings)
                            LiquidGlass(
                              artwork: overArtwork,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                height: capsule,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: small ? 0 : 2,
                                  children: [
                                    for (final item in [
                                      _WindowButton(
                                        key: const ValueKey('title-push-slot'),
                                        icon: Icons.send_outlined,
                                        tooltip: '直链推送',
                                        action: true,
                                        onPressed: welcome ? null : onPush,
                                      ),
                                      ..._quickActions(context),
                                    ])
                                      SizedBox.square(
                                        dimension: tool,
                                        child: item,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          Row(
                            key: const ValueKey('title-window-actions'),
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final item in _windowActions(context))
                                SizedBox(
                                  width: window,
                                  child: Center(child: item),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
