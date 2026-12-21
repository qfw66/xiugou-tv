import 'package:flutter/material.dart';

import '../../theme/app_appearance.dart';
import '../../theme/app_icon_assets.dart';
import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import '../../theme/app_tokens.dart';
import '../components/curtain_button.dart';

class CurtainWelcome extends StatelessWidget {
  const CurtainWelcome({
    super.key,
    required this.onConfigure,
    required this.onLive,
    required this.onPush,
    this.onLibrary,
    this.onEmby,
    this.embyConnected = false,
  });
  final VoidCallback onConfigure, onLive, onPush;
  final VoidCallback? onLibrary;
  final VoidCallback? onEmby;
  final bool embyConnected;

  Widget _embyButton() => CurtainButton(
    key: const ValueKey('welcome-emby'),
    onPressed: onEmby,
    icon: Icons.video_library_outlined,
    variant: CurtainButtonVariant.secondary,
    label: embyConnected ? '打开 Emby 媒体库' : '连接 Emby 服务器',
  );

  @override
  Widget build(BuildContext context) {
    if (AppAppearance.of(context).isClassic) return _buildClassic(context);
    final type = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              appIconAsset,
              width: context.isGlass ? 90 : 60,
              height: context.isGlass ? 90 : 60,
              excludeFromSemantics: true,
            ),
            SizedBox(height: context.isGlass ? AppSpacing.xl : AppSpacing.lg),
            Semantics(
              header: true,
              child: Text('欢迎来到修狗TV', style: type.headlineLarge),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              onEmby == null ? '尚未加载影视配置，请添加 TVBox 影视配置订阅源' : '添加 TVBox 影视源，或打开你的 Emby 媒体库',
              textAlign: TextAlign.center,
              style: type.bodyMedium?.copyWith(color: context.palette.t2),
            ),
            const SizedBox(height: AppSpacing.xl),
            CurtainButton(
              label: '立即配置影视源',
              icon: Icons.add_rounded,
              onPressed: onConfigure,
              size: CurtainButtonSize.large,
            ),
            const SizedBox(height: AppSpacing.lg),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                CurtainButton(
                  label: '打开电视直播',
                  icon: Icons.live_tv_outlined,
                  onPressed: onLive,
                  variant: CurtainButtonVariant.secondary,
                ),
                CurtainButton(
                  label: '打开直链推送',
                  icon: Icons.send_outlined,
                  onPressed: onPush,
                  variant: CurtainButtonVariant.secondary,
                ),
              ],
            ),
            if (onEmby != null) ...[const SizedBox(height: 8), _embyButton()],
            if (onLibrary != null)
              CurtainButton(
                label: '我的',
                icon: Icons.bookmarks_outlined,
                variant: CurtainButtonVariant.text,
                onPressed: onLibrary,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildClassic(BuildContext context) {
    final p = context.palette;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.pill),
    );
    final secondary = OutlinedButton.styleFrom(
      side: BorderSide(color: context.glassBorder),
      shape: shape,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Container(
          key: const ValueKey('classic-welcome'),
          constraints: const BoxConstraints(maxWidth: 460),
          padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 32),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(ClassicTokens.largeRadius),
            border: Border.all(color: context.glassBorder),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1F000000),
                blurRadius: 20,
                offset: Offset(2, 0),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  color: p.accentWash,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: p.accentInk.withValues(alpha: .35),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: p.accentInk.withValues(alpha: .15),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Icon(Icons.tv_rounded, size: 42, color: p.accentInk),
              ),
              const SizedBox(height: 18),
              Semantics(
                header: true,
                child: Text(
                  '修狗TV',
                  style: TextStyle(
                    fontSize: ClassicTokens.pageTitle,
                    fontWeight: FontWeight.bold,
                    color: p.textTitle,
                    letterSpacing: .8,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                onEmby != null ? '添加 TVBox 影视源，或打开你的 Emby 媒体库' :
                '尚未加载影视配置，请添加 TVBox 影视配置订阅源',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: ClassicTokens.body,
                  color: p.textSub,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: p.accent,
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 26,
                    vertical: 13,
                  ),
                  shape: shape,
                  elevation: 2,
                  shadowColor: p.accentInk.withValues(alpha: .3),
                ),
                icon: const Icon(Icons.settings_rounded, size: 18),
                label: const Text(
                  '立即配置影视源',
                  style: TextStyle(
                    fontSize: ClassicTokens.title,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onPressed: onConfigure,
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    style: secondary,
                    onPressed: onLive,
                    icon: const Icon(Icons.live_tv_rounded, size: 16),
                    label: const Text(
                      '打开电视直播',
                      style: TextStyle(fontSize: ClassicTokens.body),
                    ),
                  ),
                  OutlinedButton.icon(
                    style: secondary,
                    onPressed: onPush,
                    icon: const Icon(Icons.send_rounded, size: 16),
                    label: const Text(
                      '打开直链推送',
                      style: TextStyle(fontSize: ClassicTokens.body),
                    ),
                  ),
                ],
              ),
              if (onEmby != null) ...[const SizedBox(height: 8), _embyButton()],
              if (onLibrary != null)
                TextButton(onPressed: onLibrary, child: const Text('我的')),
            ],
          ),
        ),
      ),
    );
  }
}
