import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../widgets/desktop_title_bar.dart';
import '../widgets/focus_ring.dart';
import '../widgets/artwork_title_bar_style.dart';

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
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 340;
        final horizontalPadding = compact ? AppSpacing.sm : AppSpacing.md;
        final style = Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: AppType.body,
          fontWeight: FontWeight.w500,
        );
        var requiredWidth =
            AppSpacing.xs * (CurtainDestination.values.length - 1);
        for (final target in CurtainDestination.values) {
          final painter = TextPainter(
            text: TextSpan(text: target.label, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          requiredWidth += painter.width + horizontalPadding * 2;
          painter.dispose();
        }
        if (constraints.maxWidth < requiredWidth) {
          return ArtworkForeground(
            builder: (context, ink) => PopupMenuButton<CurtainDestination>(
              tooltip: '页面导航',
              onSelected: onSelect,
              initialValue: current,
              itemBuilder: (_) => [
                for (final target in CurtainDestination.values)
                  PopupMenuItem(value: target, child: Text(target.label)),
              ],
              child: SizedBox(
                height: kDesktopTitleBarHeight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        current.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style?.copyWith(
                          color: ink?.foreground ?? palette.t1,
                          shadows: ink?.shadows,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.expand_more_rounded,
                      size: 18,
                      color: ink?.foreground,
                      shadows: ink?.shadows,
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacing.xs,
          children: [
            for (final target in CurtainDestination.values)
              ArtworkForeground(
                builder: (context, ink) => Semantics(
                  selected: current == target,
                  child: FocusOutline(
                    radius: AppRadii.xs,
                    color: ink?.foreground,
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
                          WidgetState.hovered: ink?.foreground ?? palette.t1,
                          WidgetState.any: ink?.foreground ?? palette.t1,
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
                              child: Text(
                                target.label,
                                maxLines: 1,
                                style: TextStyle(shadows: ink?.shadows),
                              ),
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
                                  color: ink?.foreground ?? palette.ink,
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
              ),
          ],
        );
      },
    );
  }
}
