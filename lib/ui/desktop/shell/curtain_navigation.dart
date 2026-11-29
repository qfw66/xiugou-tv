import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../widgets/desktop_title_bar.dart';
import '../widgets/focus_ring.dart';

enum CurtainDestination {
  home('首页'),
  catalog('片库'),
  live('直播'),
  library('我的');

  const CurtainDestination(this.label);
  final String label;
}

class CurtainNavigation extends StatelessWidget {
  const CurtainNavigation({
    super.key,
    required this.current,
    required this.onSelect,
  });

  final CurtainDestination current;
  final ValueChanged<CurtainDestination> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final compact = MediaQuery.sizeOf(context).width <= 1040;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: AppSpacing.xs,
      children: [
        for (final target in CurtainDestination.values)
          Semantics(
            selected: current == target,
            child: FocusOutline(
              radius: AppRadii.xs,
              child: TextButton(
                onPressed: () => onSelect(target),
                style: ButtonStyle(
                  animationDuration: AppMotion.hover,
                  minimumSize: const WidgetStatePropertyAll(
                    Size(24, kDesktopTitleBarHeight),
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: WidgetStatePropertyAll(
                    EdgeInsets.symmetric(
                      horizontal: compact ? AppSpacing.sm : AppSpacing.md,
                    ),
                  ),
                  textStyle: const WidgetStatePropertyAll(
                    TextStyle(
                      fontSize: AppType.body,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  foregroundColor: WidgetStateProperty.fromMap({
                    WidgetState.hovered: palette.t1,
                    WidgetState.any: current == target
                        ? palette.t1
                        : palette.t2,
                  }),
                  overlayColor: WidgetStateProperty.fromMap({
                    WidgetState.pressed: palette.wash,
                    WidgetState.any: Colors.transparent,
                  }),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      height: kDesktopTitleBarHeight,
                      child: Center(
                        widthFactor: 1,
                        child: Text(target.label, maxLines: 1),
                      ),
                    ),
                    Positioned(
                      bottom: 10,
                      child: AnimatedScale(
                        scale: current == target ? 1 : 0,
                        duration: AppMotion.durationOf(
                          context,
                          AppMotion.enter,
                        ),
                        curve: AppMotion.ease,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: palette.ink,
                            borderRadius: BorderRadius.circular(
                              AppRadii.hairline,
                            ),
                          ),
                          child: const SizedBox(width: 20, height: 2),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
