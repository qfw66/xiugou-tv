import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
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

  // 四个双字标签先按常规内边距留位，实际折叠仍按字体实测宽度判断。
  static double preferredWidth(TextScaler scaler) =>
      (scaler.scale(AppType.body) * 2 + 2 * AppSpacing.md) *
          CurtainDestination.values.length +
      AppSpacing.xs * (CurtainDestination.values.length - 1);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return LayoutBuilder(
      builder: (context, constraints) {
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
          requiredWidth += painter.width + AppSpacing.md * 2;
          painter.dispose();
        }
        final compact = constraints.maxWidth < requiredWidth;
        if (compact) {
          requiredWidth -= (AppSpacing.md - AppSpacing.sm) *
              2 * CurtainDestination.values.length;
        }
        if (constraints.maxWidth < requiredWidth) {
          return ArtworkForeground(
            builder: (context, ink) => PopupMenuButton<CurtainDestination>(
              tooltip: '页面导航',
              onSelected: onSelect,
              initialValue: current,
              itemBuilder: (menuContext) {
                final mp = menuContext.palette;
                return [
                  for (final target in CurtainDestination.values)
                    PopupMenuItem(
                      value: target,
                      height: 36,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              target.label,
                              style: TextStyle(
                                color: target == current ? mp.ink : mp.t1,
                                fontWeight: target == current
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                          if (target == current)
                            Icon(Icons.check_rounded, size: 15, color: mp.ink),
                        ],
                      ),
                    ),
                ];
              },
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
        if (context.isGlass) {
          return ArtworkForeground(
            builder: (context, ink) =>
                _glassNavigation(context, constraints, ink?.isArtwork == true),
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

  Widget _glassNavigation(
    BuildContext context,
    BoxConstraints constraints,
    bool artwork,
  ) {
    const font = AppType.title;
    const inset = AppSpacing.lg;
    const height = 40.0;
    const frame = 3.0;
    final count = CurtainDestination.values.length;
    final desired =
        (MediaQuery.textScalerOf(context).scale(font) * 2 + inset * 2) * count +
        2 * frame;
    final width = desired.clamp(0.0, constraints.maxWidth);
    return LiquidGlass(
      artwork: artwork,
      child: RepaintBoundary(
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.all(frame),
                  child: IgnorePointer(
                    child: _NavigationLens(
                      index: current.index,
                      child: const DecoratedBox(
                        key: ValueKey('glass-navigation-lens'),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.all(
                            Radius.circular(AppRadii.pill),
                          ),
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.white,
                              Color(0xFFF2F4F8),
                            ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Color(0x28000000),
                              blurRadius: 8,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(frame),
                child: Row(
                  children: [
                    for (final target in CurtainDestination.values)
                      Expanded(
                        child: Semantics(
                          selected: target == current,
                          child: FocusOutline(
                            radius: AppRadii.pill,
                            child: TextButton(
                              onPressed: () => onSelect(target),
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: Size(
                                  double.infinity,
                                  height - 2 * frame,
                                ),
                                visualDensity: VisualDensity.standard,
                                alignment: Alignment.center,
                                shape: const StadiumBorder(),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                foregroundColor: current == target
                                    ? GlassTokens.leadInk
                                    : artwork
                                    ? Colors.white
                                    : context.palette.t1,
                                overlayColor: context.palette.t1.withValues(alpha: .08),
                                textStyle: TextStyle(
                                  fontSize: font,
                                  height: 1.2,
                                  leadingDistribution:
                                      TextLeadingDistribution.even,
                                  fontWeight: target == current
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  fontFamily: AppType.family,
                                  fontFamilyFallback: AppType.fallback,
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(target.label, maxLines: 1),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Listen in paint so animation ticks never schedule the title bar's
/// LayoutBuilder or repaint the static artwork behind the navigation.
class _NavigationLens extends StatefulWidget {
  const _NavigationLens({required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  State<_NavigationLens> createState() => _NavigationLensState();
}

class _NavigationLensState extends State<_NavigationLens>
    with SingleTickerProviderStateMixin {
  late final _position = AnimationController.unbounded(
    vsync: this,
    value: widget.index.toDouble(),
    duration: const Duration(milliseconds: 180),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) _position.value = widget.index.toDouble();
  }

  @override
  void didUpdateWidget(_NavigationLens oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    if (AppMotion.reduced(context)) {
      _position.value = widget.index.toDouble();
    } else {
      _position.animateTo(widget.index.toDouble(), curve: AppMotion.ease);
    }
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Flow(
    delegate: _LensPosition(_position, Directionality.of(context)),
    clipBehavior: Clip.none,
    children: [widget.child],
  );
}

class _LensPosition extends FlowDelegate {
  _LensPosition(this.position, this.direction) : super(repaint: position);
  final Animation<double> position;
  final TextDirection direction;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.tightFor(
        width: constraints.maxWidth / CurtainDestination.values.length,
        height: constraints.maxHeight,
      );

  @override
  void paintChildren(FlowPaintingContext context) {
    final dx = context.getChildSize(0)!.width * position.value;
    final x = direction == TextDirection.ltr
        ? dx
        : context.size.width - context.getChildSize(0)!.width - dx;
    context.paintChild(0, transform: Matrix4.translationValues(x, 0, 0));
  }

  @override
  bool shouldRepaint(_LensPosition oldDelegate) =>
      oldDelegate.position != position || oldDelegate.direction != direction;
}
