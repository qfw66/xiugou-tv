import 'package:flutter/material.dart';

import '../../../core/danmaku/danmaku_api.dart';
import '../../../core/danmaku/danmaku_source.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';

/// 设置中心与播放弹窗共用的接口选择器，只展示名称，不展示私有地址。
///
/// [customBase] 是用户填的自定义接口地址：非空时多一项「自定义接口」。
class DanmakuSourceDropdown extends StatelessWidget {
  const DanmakuSourceDropdown({
    super.key,
    required this.source,
    required this.onChanged,
    this.customBase = '',
  });

  final DanmakuSource source;
  final ValueChanged<DanmakuSource> onChanged;
  final String customBase;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final configured = configuredDanmakuSources(customBase: customBase);
    // 保留真实偏好：配置缺失时不能把另一个接口显示为已选，尤其不能禁用唯一可用的自定义项。
    final sources = <DanmakuSource>{
      DanmakuSource.automatic,
      ...configured,
      source,
    }.toList(growable: false);
    return DropdownButtonHideUnderline(
      child: DropdownButton<DanmakuSource>(
        value: source,
        isExpanded: true,
        dropdownColor: palette.panel,
        borderRadius: BorderRadius.circular(AppRadii.md),
        iconEnabledColor: palette.textSub,
        style: TextStyle(color: palette.textMain, fontSize: AppType.label),
        items: [
          for (final source in sources)
            DropdownMenuItem(
              value: source,
              child: Text(
                source.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: sources.length < 2
            ? null
            : (value) {
                if (value != null && value != source) onChanged(value);
              },
      ),
    );
  }
}
