import 'dart:async';

import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../components/curtain_button.dart';
import '../widgets/desktop_config_loading.dart';
import 'app_dialog.dart';

/// 等待可放弃的加载；取消不会被当作空结果或加载失败。
/// 点片详情可用 [useLoadingGif] 启用随机 GIF；其他调用默认保留圆形指示器。
Future<({T? value, bool cancelled})> loadWithDialog<T>({
  required BuildContext context,
  required Future<T?> Function() load,
  String label = '正在获取详情…',
  bool useLoadingGif = false,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final result = Completer<({T? value, bool cancelled})>();
  void cancel() {
    if (!result.isCompleted) result.complete((value: null, cancelled: true));
  }

  final route = AppDialogRoute<void>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder: (_) => PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) cancel();
      },
      child: useLoadingGif
          ? _DetailGifLoading(label: label, onCancel: cancel)
          : CurtainDialogSurface(
              key: const ValueKey('detail-loading'),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox.square(
                      dimension: 28,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        semanticsLabel: label,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    CurtainButton(
                      label: '取消',
                      variant: CurtainButtonVariant.secondary,
                      onPressed: cancel,
                    ),
                  ],
                ),
              ),
            ),
    ),
  );
  unawaited(navigator.push(route).then((_) => cancel()));
  unawaited(Future<T?>.sync(load).then<void>((value) {
    if (!result.isCompleted) result.complete((value: value, cancelled: false));
  }, onError: (Object error, StackTrace stack) {
    if (!result.isCompleted) result.completeError(error, stack);
  }));

  try {
    return await result.future;
  } finally {
    // invariant: 站源可在其上方弹出扫码窗口，只移除本次加载持有的路由。
    if (navigator.mounted && route.isActive) navigator.removeRoute(route);
  }
}

class _DetailGifLoading extends StatelessWidget {
  const _DetailGifLoading({required this.label, required this.onCancel});

  final String label;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => Dialog(
    key: const ValueKey('detail-loading'),
    backgroundColor: Colors.transparent,
    elevation: 0,
    constraints: const BoxConstraints(),
    insetPadding: const EdgeInsets.all(AppSpacing.xl),
    // 与配置切换等待面板相同的收缩尺寸、表面和文字按钮。
    child: Material(
      color: context.palette.pop,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.lg),
        side: BorderSide(color: context.palette.lineStrong),
      ),
      shadowColor: AppShadows.level3(Theme.of(context).brightness).first.color,
      elevation: 4,
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DesktopConfigLoading(label: label),
            const SizedBox(height: AppSpacing.xs),
            TextButton(onPressed: onCancel, child: const Text('取消')),
          ],
        ),
      ),
    ),
  );
}
