import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import 'player_glass.dart';

List<PopupMenuEntry<String>> subtitleScaleMenuItems({
  required double? current,
  required ValueChanged<double> onSelected,
}) => [
  const PopupMenuDivider(),
  PopupMenuItem<String>(
    enabled: false,
    height: 28,
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
    child: Text(
      current == null ? '字号仅适用于文本字幕' : '字幕字号',
      style: TextStyle(
        fontSize: AppType.caption,
        color: AppPalette.dark.t3,
      ),
    ),
  ),
  if (current != null)
    for (final factor in const [0.75, 1.0, 1.25, 1.5, 2.0])
      PlayerSelectMenuItem<String>(
        height: 36,
        checked: (factor - current).abs() < 0.001,
        onTap: () => onSelected(factor),
        child: Text(
          factor == 1 ? '100%（默认）' : '${(factor * 100).round()}%',
        ),
      ),
];
