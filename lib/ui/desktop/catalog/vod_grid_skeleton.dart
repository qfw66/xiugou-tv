import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../widgets/app_motion.dart';
import 'vod_grid_view.dart' show VodGridMetrics;

class VodGridSkeleton extends StatelessWidget {
  const VodGridSkeleton({
    super.key,
    this.count = 12,
    this.asSliver = false,
    this.horizontal = false,
  });
  final int count;
  final bool asSliver, horizontal;

  @override
  Widget build(BuildContext context) {
    Widget grid(BuildContext context, double width) {
      final layout = VodGridMetrics.layout(
        context,
        width,
        search: horizontal,
        inPage: asSliver,
      );
      final palette = context.palette;
      final glass = context.isGlass;
      Widget card(BuildContext context, int index) {
        final image = ClipRRect(
          borderRadius: BorderRadius.circular(
            glass
                ? (horizontal ? 11 : GlassTokens.coverRadius(width))
                : (horizontal ? AppRadii.xs : AppRadii.sm),
          ),
          child: ColoredBox(color: palette.s2),
        );
        final caption = Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.xs,
          children: [
            FractionallySizedBox(
              widthFactor: .7,
              child: Container(
                height: AppType.label,
                decoration: BoxDecoration(
                  color: palette.s3,
                  borderRadius: BorderRadius.circular(AppRadii.xs),
                ),
              ),
            ),
            FractionallySizedBox(
              widthFactor: .35,
              child: Container(
                height: AppType.caption,
                decoration: BoxDecoration(
                  color: palette.s3,
                  borderRadius: BorderRadius.circular(AppRadii.xs),
                ),
              ),
            ),
          ],
        );
        final child = horizontal
            ? Padding(
                padding: EdgeInsets.all(glass && width > 720 ? 12 : 9),
                child: Row(
                  spacing: AppSpacing.lg,
                  children: [
                    SizedBox.fromSize(size: layout.posterSize, child: image),
                    Expanded(child: caption),
                  ],
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: image),
                  SizedBox(height: layout.caption, child: caption),
                ],
              );
        return AppEntrance(
          child: horizontal && glass
              ? DecoratedBox(decoration: GlassTokens.decoration(context), child: child)
              : child,
        );
      }

      if (asSliver) {
        return SliverPadding(
          padding: layout.padding,
          sliver: SliverGrid.builder(
            gridDelegate: layout.delegate,
            itemCount: count,
            itemBuilder: card,
          ),
        );
      }
      return GridView.builder(
        padding: layout.padding,
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: layout.delegate,
        itemCount: count,
        itemBuilder: card,
      );
    }

    return asSliver
        ? SliverLayoutBuilder(
            builder: (context, c) => grid(context, c.crossAxisExtent),
          )
        : LayoutBuilder(builder: (context, c) => grid(context, c.maxWidth));
  }
}
