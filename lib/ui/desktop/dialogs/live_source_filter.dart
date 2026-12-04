import 'package:flutter/material.dart';

import '../../../core/live/live_source.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../widgets/focus_ring.dart';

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

    Widget sourceLabel(String label) => Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );

    final validId = selectedId != null && labels.containsKey(selectedId)
        ? selectedId!
        : '';

    return Semantics(
      label: '直播来源',
      child: FocusOutline(
        radius: AppRadii.sm,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.s2,
            border: Border.all(color: palette.ctl),
            borderRadius: BorderRadius.circular(AppRadii.sm),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              key: const ValueKey('live-source-filter'),
              value: validId,
              isExpanded: true,
              menuMaxHeight: 360,
              padding: const EdgeInsets.fromLTRB(12, 0, 10, 0),
              dropdownColor: palette.pop,
              borderRadius: BorderRadius.circular(AppRadii.md),
              focusColor: palette.s3,
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 16),
              iconEnabledColor: palette.t3,
              iconDisabledColor: palette.t3,
              style: TextStyle(color: palette.t1, fontSize: AppType.label),
              selectedItemBuilder: channelCount == null
                  ? null
                  : (_) => [
                      for (final label in labels.values)
                        Row(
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
                                child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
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
                            const SizedBox(width: 10),
                          ],
                        ),
                    ],
              items: [
                for (final label in labels.entries)
                  DropdownMenuItem(
                    value: label.key,
                    child: sourceLabel(label.value),
                  ),
              ],
              onChanged: enabled && sources.isNotEmpty
                  ? (id) => onChanged(id == '' ? null : id)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
