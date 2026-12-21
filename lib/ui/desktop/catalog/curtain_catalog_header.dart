import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../components/curtain_components.dart';
import '../widgets/filter_pill.dart';
import '../widgets/focus_ring.dart';

class CurtainCatalogHeader extends StatelessWidget {
  const CurtainCatalogHeader({
    super.key,
    this.sourceName,
    this.onSource,
    this.sourceControl,
    required this.list,
    required this.onListChanged,
    required this.ratingPick,
    required this.onRefresh,
  });

  final String? sourceName;
  final ValueChanged<BuildContext>? onSource;
  final bool list;
  final ValueChanged<bool>? onListChanged;
  final Widget ratingPick;
  final Widget? sourceControl;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final glass = context.isGlass;
    final width = MediaQuery.sizeOf(context).width;
    final leading = [
      Semantics(
        header: true,
        child: Text(
          '片库',
          style: Theme.of(context).textTheme.headlineLarge?.copyWith(
            fontSize: glass
                ? width <= 575
                      ? 23
                      : width <= 720
                      ? 26
                      : width <= 1180
                      ? 30
                      : width < 1600
                      ? 34
                      : 40
                : null,
          ),
        ),
      ),
      if (sourceName?.isNotEmpty == true && onSource != null)
        Builder(
          builder: (anchor) {
            final source = Tooltip(
              message: '切换点播站源：$sourceName',
              excludeFromSemantics: true,
              child: FilterPill(
                key: const ValueKey('curtain-browse-source'),
                label: sourceName!,
                icon: Icons.storage_rounded,
                trailingIcon: Icons.expand_more_rounded,
                isSelected: false,
                onTap: () => onSource!(anchor),
              ),
            );
            return glass ? IntrinsicWidth(child: source) : source;
          },
        ),
      if (glass) ?sourceControl,
    ];
    final actions = [
      FocusOutline(
        radius: AppRadii.pill,
        child: IconButton(
          tooltip: '刷新站源内容',
          onPressed: onRefresh,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          style: IconButton.styleFrom(
            minimumSize: const Size.square(32),
            padding: EdgeInsets.zero,
            foregroundColor: context.palette.t2,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            animationDuration: Duration.zero,
          ),
        ),
      ),
      CurtainSegmented<bool>(
        key: const ValueKey('curtain-browse-view'),
        value: list,
        onChanged: onListChanged,
        options: const [
          CurtainOption(
            value: false,
            label: '网格',
            icon: Icons.grid_view_rounded,
          ),
          CurtainOption(
            value: true,
            label: '列表',
            icon: Icons.view_list_outlined,
          ),
        ],
      ),
      ratingPick,
    ];
    return Padding(
      key: const ValueKey('curtain-browse-heading'),
      padding: glass
          ? EdgeInsets.only(top: width <= 575 ? 16 : 26, bottom: 20)
          : const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.sm),
      child: glass
          ? Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 10,
              spacing: 14,
              children: [
                for (final group in [leading, actions])
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 8,
                    children: group,
                  ),
              ],
            )
          : Row(
              spacing: AppSpacing.md,
              children: [
                ...leading,
                if (sourceControl case final control?)
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: control,
                    ),
                  )
                else
                  const Spacer(),
                ...actions,
              ],
            ),
    );
  }
}
