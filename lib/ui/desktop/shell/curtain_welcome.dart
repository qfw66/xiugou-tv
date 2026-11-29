import 'package:flutter/material.dart';

import '../../theme/app_icon_assets.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../components/curtain_button.dart';

class CurtainWelcome extends StatelessWidget {
  const CurtainWelcome({
    super.key,
    required this.onConfigure,
    required this.onLive,
    required this.onPush,
    this.onLibrary,
  });
  final VoidCallback onConfigure, onLive, onPush;
  final VoidCallback? onLibrary;

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              appIconAsset,
              width: 60,
              height: 60,
              excludeFromSemantics: true,
            ),
            const SizedBox(height: AppSpacing.lg),
            Semantics(
              header: true,
              child: Text('欢迎来到修狗TV', style: type.headlineLarge),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '尚未加载影视配置，请添加 TVBox 影视配置订阅源',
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
            if (onLibrary != null) CurtainButton(label: '我的', icon: Icons.bookmarks_outlined,
              variant: CurtainButtonVariant.text, onPressed: onLibrary),
          ],
        ),
      ),
    );
  }
}
