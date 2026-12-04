import 'package:flutter/material.dart';

import '../../theme/app_appearance.dart';
import 'desktop_sidebar.dart';

/// 适配 v1.2.0 的 112px 侧栏和 14px 内容间隔，业务页面由当前宿主提供。
class ClassicDesktopLayout extends StatelessWidget {
  const ClassicDesktopLayout({
    super.key,
    required this.child,
    required this.onHome,
    required this.onCatalog,
    required this.onHistory,
    required this.onLive,
    required this.onPush,
    required this.onFavorites,
    required this.onSettings,
    this.collapsed = false,
  });

  final Widget child;
  final VoidCallback onHome,
      onCatalog,
      onHistory,
      onLive,
      onPush,
      onFavorites,
      onSettings;
  final bool collapsed;

  @override
  Widget build(BuildContext context) {
    if (!AppAppearance.of(context).isClassic) return child;
    return Row(
      key: const ValueKey('classic-desktop-layout'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!collapsed) ...[
          DesktopSidebar(
            onHomeTap: onHome,
            onCatalogTap: onCatalog,
            onHistoryTap: onHistory,
            onLiveTap: onLive,
            onPushTap: onPush,
            onFavoritesTap: onFavorites,
            onSettingsTap: onSettings,
          ),
          const SizedBox(width: 14),
        ],
        Expanded(key: const ValueKey('classic-content-slot'), child: child),
      ],
    );
  }
}
