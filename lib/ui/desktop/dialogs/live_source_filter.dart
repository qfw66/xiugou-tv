import 'package:flutter/material.dart';

import '../../../core/live/live_source.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../widgets/app_select_menu.dart';

class LiveSourceFilter extends StatelessWidget {
  final List<LiveCatalogSource> sources;
  final String? selectedId;
  final ValueChanged<String?> onChanged;
  final bool enabled;
  final int? channelCount;

  const LiveSourceFilter({
    super.key,
    required this.sources,
    required this.selectedId,
    required this.onChanged,
    this.enabled = true,
    this.channelCount,
  });

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final glass = context.isGlass;
    final radius = glass ? AppRadii.pill : AppRadii.sm;
    final labels = <String, String>{'': '全部来源'};
    final used = {'全部来源'};
    final reserved = sources.map((source) => source.name).toSet();
    for (final source in sources) {
      var label = source.name;
      var suffix = 2;
      while (!used.add(label)) {
        do {
          label = '${source.name}（${suffix++}）';
        } while (reserved.contains(label));
      }
      labels[source.id] = source.serviceEnabled == false ? '$label（已停用）' : label;
    }

    final validId = selectedId != null && labels.containsKey(selectedId)
        ? selectedId!
        : '';

    return AppSelectMenu<String>(
      controlKey: const ValueKey('live-source-filter'),
      label: '直播来源',
      value: validId,
      options: labels,
      maxMenuHeight: 360,
      borderRadius: radius,
      itemTooltip: true,
      selectedBuilder: channelCount == null
          ? null
          : (context, _, label) => Row(
              children: [
                Icon(
                  Icons.signal_cellular_alt_rounded,
                  color: palette.t3,
                  size: 16,
                ),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Tooltip(
                    message: label,
                    excludeFromSemantics: true,
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: glass
                          ? Theme.of(context).textTheme.bodyMedium
                          : TextStyle(
                              color: palette.t1,
                              fontSize: AppType.label,
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  '$channelCount 个频道',
                  style: TextStyle(
                    color: palette.t3,
                    fontSize: AppType.caption,
                    fontFeatures: AppType.numbers,
                  ),
                ),
              ],
            ),
      onChanged: enabled && sources.isNotEmpty
          ? (value) => onChanged(value.isEmpty ? null : value)
          : null,
    );
  }
}
