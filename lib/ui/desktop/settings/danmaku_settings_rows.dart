part of 'settings_page.dart';

/// §43 弹幕外观与屏蔽（设置页「弹幕」分组的其余行）。改动即时落盘，播放中实时生效。
class _DanmakuSettingsRows extends StatelessWidget {
  const _DanmakuSettingsRows({required this.value, required this.onChanged});

  final DanmakuSettings value;
  final ValueChanged<DanmakuSettings> onChanged;

  static String _areaLabel(double v) {
    for (final o in DanmakuSettings.areaOptions) {
      if ((o.$1 - v).abs() < 0.01) return o.$2;
    }
    return '${(v * 100).round()}%';
  }

  Widget _areaDropdown(
    String key,
    double current,
    ValueChanged<double> onPick,
  ) {
    final options = [
      for (final o in DanmakuSettings.areaOptions)
        PlayerOption(o.$1.toStringAsFixed(4), o.$2),
    ];
    final match = DanmakuSettings.areaOptions.firstWhere(
      (o) => (o.$1 - current).abs() < 0.01,
      orElse: () => DanmakuSettings.areaOptions[3],
    );
    return _OptionDropdown(
      key: ValueKey(key),
      options: options,
      value: match.$1.toStringAsFixed(4),
      onChanged: (v) => onPick(double.parse(v)),
    );
  }

  Widget _slider(
    String key,
    double current,
    double min,
    double max,
    int divisions,
    String Function(double) format,
    ValueChanged<double> onCommit,
  ) => _SliderControl(
    key: ValueKey(key),
    value: current,
    min: min,
    max: max,
    divisions: divisions,
    format: format,
    onCommit: onCommit,
  );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final d = value;
    final blocks = <(String, String, bool, DanmakuSettings Function(bool))>[
      ('scroll', '滚动', d.blockScroll, (b) => d.copyWith(blockScroll: b)),
      ('top', '顶部', d.blockTop, (b) => d.copyWith(blockTop: b)),
      ('bottom', '底部', d.blockBottom, (b) => d.copyWith(blockBottom: b)),
      ('colorful', '彩色', d.blockColorful, (b) => d.copyWith(blockColorful: b)),
      ('advanced', '高级', d.blockAdvanced, (b) => d.copyWith(blockAdvanced: b)),
    ];
    String px(double v) => '${v.round()}';
    String sec(double v) => '${v.toStringAsFixed(v % 1 == 0 ? 0 : 1)} 秒';
    return Column(
      children: [
        SettingsRow(
          title: '屏蔽类型',
          description: '选中的类型不显示；「高级」指定位 / 代码类特殊弹幕（桌面端无法还原其动画，默认屏蔽）',
          trailing: Wrap(
            spacing: 6,
            runSpacing: AppSpacing.xs,
            children: [
              for (final b in blocks)
                FilterChip(
                  key: ValueKey('setting-danmaku-block-${b.$1}'),
                  label: Text(b.$2),
                  selected: b.$3,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: const StadiumBorder(),
                  labelStyle: TextStyle(
                    fontSize: AppType.caption,
                    color: b.$3 ? p.ink : p.t2,
                  ),
                  backgroundColor: p.s1,
                  selectedColor: p.wash,
                  side: BorderSide(
                    color: b.$3 ? p.selectionOutline : p.lineStrong,
                  ),
                  onSelected: (sel) => onChanged(b.$4(sel)),
                ),
            ],
          ),
        ),
        const _RowDivider(),
        SettingsRow(
          title: '弹幕密度',
          description: '弹幕太多时只显示其中一部分（按条均匀抽取，拖动进度后显示的仍是同一批）',
          trailing: _OptionDropdown(
            key: const ValueKey('setting-danmaku-density'),
            options: [
              for (final o in DanmakuSettings.densityOptions)
                PlayerOption('${o.$1}', o.$2),
            ],
            value: '${d.density}',
            onChanged: (v) => onChanged(d.copyWith(density: int.parse(v))),
          ),
        ),
        const _RowDivider(),
        SettingsRow(
          title: '合并重复弹幕',
          description:
              '${DanmakuSettings.mergeWindow.round()} 秒内内容相同的弹幕只显示一条，并标出条数（如「哈哈 x 3」）；'
              '全角半角、叠字、末尾标点不同也算相同',
          trailing: Switch(
            key: const ValueKey('setting-danmaku-merge'),
            value: d.mergeDuplicates,
            onChanged: (v) => onChanged(d.copyWith(mergeDuplicates: v)),
          ),
        ),
        const _RowDivider(),
        SettingsRow(
          title: '显示区域',
          description: '弹幕占用画面的范围（自上而下），当前：${_areaLabel(d.area)}',
          trailing: _areaDropdown(
            'setting-danmaku-area',
            d.area,
            (v) => onChanged(d.copyWith(area: v)),
          ),
        ),
        const _RowDivider(),
        SettingsRow(
          title: '画中画显示区域',
          description: '画中画小窗里弹幕的范围（小窗字号自动缩小）',
          trailing: _areaDropdown(
            'setting-danmaku-pip-area',
            d.pipArea,
            (v) => onChanged(d.copyWith(pipArea: v)),
          ),
        ),
        const _RowDivider(),
        SettingsRow(
          title: '不透明度',
          description: '数值越小越透明',
          trailing: _slider(
            'setting-danmaku-opacity',
            d.opacity,
            DanmakuSettings.minOpacity,
            DanmakuSettings.maxOpacity,
            18,
            (v) => '${(v * 100).round()}%',
            (v) => onChanged(d.copyWith(opacity: v)),
          ),
        ),
        const _RowDivider(),
        SettingsRow(
          title: '字体粗细',
          description: '弹幕文字的字重',
          trailing: _OptionDropdown(
            key: const ValueKey('setting-danmaku-font-weight'),
            options: [
              for (final o in DanmakuSettings.fontWeightOptions)
                PlayerOption('${o.$1}', o.$2),
            ],
            value: '${d.fontWeight}',
            onChanged: (v) => onChanged(d.copyWith(fontWeight: int.parse(v))),
          ),
        ),
        const _RowDivider(),
        SettingsRow(
          title: '描边粗细',
          description: '文字外圈黑色描边，0 为不描边',
          trailing: _slider(
            'setting-danmaku-stroke',
            d.strokeWidth,
            DanmakuSettings.minStroke,
            DanmakuSettings.maxStroke,
            8,
            (v) => v == 0 ? '无' : v.toStringAsFixed(1),
            (v) => onChanged(d.copyWith(strokeWidth: v)),
          ),
        ),
        const _RowDivider(),
        SettingsRow(
          title: '字体大小',
          description: '窗口播放时的字号',
          trailing: _slider(
            'setting-danmaku-font-size',
            d.fontSize,
            DanmakuSettings.minFontSize,
            DanmakuSettings.maxFontSize,
            36,
            px,
            (v) => onChanged(d.copyWith(fontSize: v.roundToDouble())),
          ),
        ),
        const _RowDivider(),
        SettingsRow(
          title: '全屏字体大小',
          description: '全屏播放时的字号',
          trailing: _slider(
            'setting-danmaku-fullscreen-font-size',
            d.fullscreenFontSize,
            DanmakuSettings.minFontSize,
            DanmakuSettings.maxFontSize,
            36,
            px,
            (v) => onChanged(d.copyWith(fullscreenFontSize: v.roundToDouble())),
          ),
        ),
        const _RowDivider(),
        SettingsRow(
          title: '滚动弹幕时长',
          description: '滚动弹幕横穿屏幕的时间，越小越快',
          trailing: _slider(
            'setting-danmaku-scroll-duration',
            d.scrollDuration,
            DanmakuSettings.minScroll,
            DanmakuSettings.maxScroll,
            34,
            sec,
            (v) => onChanged(d.copyWith(scrollDuration: v)),
          ),
        ),
        const _RowDivider(),
        SettingsRow(
          title: '静态弹幕时长',
          description: '顶部 / 底部弹幕停留的时间',
          trailing: _slider(
            'setting-danmaku-fixed-duration',
            d.fixedDuration,
            DanmakuSettings.minFixed,
            DanmakuSettings.maxFixed,
            18,
            sec,
            (v) => onChanged(d.copyWith(fixedDuration: v)),
          ),
        ),
        const _RowDivider(),
        SettingsRow(
          title: '弹幕行高',
          description: '每行占用的高度（字号的倍数），越大行间距越宽',
          trailing: _slider(
            'setting-danmaku-line-height',
            d.lineHeight,
            DanmakuSettings.minLineHeight,
            DanmakuSettings.maxLineHeight,
            15,
            (v) => '${v.toStringAsFixed(1)}×',
            (v) => onChanged(d.copyWith(lineHeight: v)),
          ),
        ),
      ],
    );
  }
}
