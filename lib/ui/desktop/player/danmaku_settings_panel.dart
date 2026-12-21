import 'package:flutter/material.dart';

import '../../../core/danmaku/danmaku_api.dart';
import '../../../core/danmaku/danmaku_protocol.dart';
import '../../../core/danmaku/danmaku_settings.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import 'danmaku_font_picker.dart';
import 'danmaku_source_dropdown.dart';
import '../widgets/app_select_menu.dart';
import 'player_side_drawer.dart';

/// 播放页「弹幕设置」抽屉内容（§43 二期验收反馈：播放中直接调，不用退到设置中心）。
///
/// 与设置中心「弹幕」分组是同一份 [DanmakuSettings]：这里改了会落盘，设置中心也同步。
/// - 选项类（屏蔽 / 区域 / 字重）点了立即生效；
/// - 滑块拖动时只更新抽屉内数值，**松手**才提交（避免拖动中每帧都落盘）。
///
/// 抽屉是独立路由，宿主重建不会刷新这里，所以面板自己持有一份当前值。
class DanmakuSettingsPanel extends StatefulWidget {
  const DanmakuSettingsPanel({
    super.key,
    required this.initial,
    required this.onChanged,
    required this.enabled,
    required this.onToggle,
    this.showSourceSelector = true,
    this.scrollingOnly = false,
    this.inline = false,
    this.header,
    this.onEditWords,
  });

  final DanmakuSettings initial;
  final ValueChanged<DanmakuSettings> onChanged;

  /// 本次播放是否显示弹幕（与控制条「弹幕」按钮 / D 键同一个开关）
  final bool enabled;
  final VoidCallback onToggle;

  /// 直播聊天不使用点播弹幕 API，不显示此项。
  final bool showSourceSelector;
  final bool scrollingOnly;
  final bool inline;
  final Widget? header;
  final VoidCallback? onEditWords;

  @override
  State<DanmakuSettingsPanel> createState() => _DanmakuSettingsPanelState();
}

class _DanmakuSettingsPanelState extends State<DanmakuSettingsPanel> {
  late DanmakuSettings _value = widget.initial;
  late bool _enabled = widget.enabled;

  /// 正在拖动的滑块：键 → 临时值（松手前不提交）
  final Map<String, double> _dragging = {};

  @override
  void didUpdateWidget(covariant DanmakuSettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initial != widget.initial) _value = widget.initial;
    if (oldWidget.enabled != widget.enabled) _enabled = widget.enabled;
  }

  void _commit(DanmakuSettings next) {
    if (next == _value) return;
    setState(() => _value = next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final d = _value;
    final sources = configuredDanmakuSources(customBase: d.customApiUrl);
    // 接口地址属于「连接」而不是「外观」，恢复默认不把它清掉。
    final defaults = DanmakuSettings.defaults.copyWith(
      customApiUrl: d.customApiUrl,
      blocklist: d.blocklist,
    );
    final footer = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          key: const ValueKey('danmaku-drawer-reset'),
          onPressed: d == defaults ? null : () => _commit(defaults),
          child: const Text('恢复默认'),
        ),
      ),
    );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _switchRow(),
        if (widget.header != null) widget.header!,
        if (widget.showSourceSelector) ...[
          _customApiRow(d),
          _protocolRow(d),
          if (sources.length > 1)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  SizedBox(
                    width: _labelWidth,
                    child: Text(
                      '弹幕接口',
                      style: TextStyle(
                        color: context.palette.playerText,
                        fontSize: AppType.body,
                      ),
                    ),
                  ),
                  Expanded(
                    child: DanmakuSourceDropdown(
                      onPlayerOverlay: true,
                      key: const ValueKey('danmaku-drawer-source'),
                      source: d.source,
                      customBase: d.customApiUrl,
                      onChanged: (source) =>
                          _commit(_value.copyWith(source: source)),
                    ),
                  ),
                ],
              ),
            ),
        ],
        // 2026-10-27 验收反馈：与下方滑块统一成「左标签 / 中控件 / 右数值」一行一项。
        // 屏蔽是开关量，不适合滑块，同样一行一项，控件用开关。
        if (widget.onEditWords != null)
          ListTile(title: const Text('个人屏蔽词'), trailing: const Icon(Icons.chevron_right), onTap: widget.onEditWords),
        _section('屏蔽类型'),
        _toggleRow(
          'block-scroll',
          '滚动弹幕',
          d.blockScroll,
          (v) => d.copyWith(blockScroll: v),
        ),
        if (!widget.scrollingOnly) ...[
          _toggleRow(
            'block-top',
            '顶部弹幕',
            d.blockTop,
            (v) => d.copyWith(blockTop: v),
          ),
          _toggleRow(
            'block-bottom',
            '底部弹幕',
            d.blockBottom,
            (v) => d.copyWith(blockBottom: v),
          ),
        ],
        _toggleRow(
          'block-colorful',
          '屏蔽彩色弹幕',
          d.blockColorful,
          (v) => d.copyWith(blockColorful: v),
        ),
        if (!widget.scrollingOnly)
          _toggleRow(
            'block-advanced',
            '高级弹幕',
            d.blockAdvanced,
            (v) => d.copyWith(blockAdvanced: v),
          ),
        _section('显示'),
        _optionSlider<int>(
          'density',
          '弹幕密度',
          DanmakuSettings.densityOptions,
          (v) => v == d.density,
          (v) => d.copyWith(density: v),
        ),
        _toggleRow(
          'merge',
          '合并重复',
          d.mergeDuplicates,
          (v) => d.copyWith(mergeDuplicates: v),
          on: '合并',
          off: '关闭',
        ),
        _optionSlider<double>(
          'area',
          '显示区域',
          DanmakuSettings.areaOptions,
          (v) => (v - d.area).abs() < 0.01,
          (v) => d.copyWith(area: v),
        ),
        _slider(
          'max-lines',
          '固定行数',
          d.maxLines.toDouble(),
          DanmakuSettings.minMaxLines.toDouble(),
          DanmakuSettings.maxMaxLines.toDouble(),
          DanmakuSettings.maxMaxLines,
          (v) => v.round() == 0 ? '不限' : '${v.round()} 行',
          (v) => d.copyWith(maxLines: v.round()),
        ),
        _toggleRow(
          'hide-in-pip',
          '小窗隐藏',
          d.hideInPip,
          (v) => d.copyWith(hideInPip: v),
          on: '隐藏',
          off: '显示',
        ),
        _optionSlider<double>(
          'pip-area',
          '画中画区域',
          DanmakuSettings.areaOptions,
          (v) => (v - d.pipArea).abs() < 0.01,
          (v) => d.copyWith(pipArea: v),
          enabled: !d.hideInPip,
        ),
        _optionSlider<int>(
          'weight',
          '字体粗细',
          DanmakuSettings.fontWeightOptions,
          (v) => v == d.fontWeight,
          (v) => d.copyWith(fontWeight: v),
        ),
        _section('外观'),
        _slider(
          'opacity',
          '不透明度',
          d.opacity,
          DanmakuSettings.minOpacity,
          DanmakuSettings.maxOpacity,
          18,
          (v) => '${(v * 100).round()}%',
          (v) => d.copyWith(opacity: v),
        ),
        _slider(
          'stroke',
          '描边粗细',
          d.strokeWidth,
          DanmakuSettings.minStroke,
          DanmakuSettings.maxStroke,
          8,
          (v) => v == 0 ? '无' : v.toStringAsFixed(1),
          (v) => d.copyWith(strokeWidth: v),
        ),
        _slider(
          'font-size',
          '字体大小',
          d.fontSize,
          DanmakuSettings.minFontSize,
          DanmakuSettings.maxFontSize,
          36,
          (v) => '${v.round()}',
          (v) => d.copyWith(fontSize: v.roundToDouble()),
        ),
        _fontRow(d),
        _slider(
          'fullscreen-font-size',
          '全屏字体大小',
          d.fullscreenFontSize,
          DanmakuSettings.minFontSize,
          DanmakuSettings.maxFontSize,
          36,
          (v) => '${v.round()}',
          (v) => d.copyWith(fullscreenFontSize: v.roundToDouble()),
        ),
        _slider(
          'line-height',
          '行高',
          d.lineHeight,
          DanmakuSettings.minLineHeight,
          DanmakuSettings.maxLineHeight,
          15,
          (v) => '${v.toStringAsFixed(1)}×',
          (v) => d.copyWith(lineHeight: v),
        ),
        _section('速度'),
        _slider(
          'scroll-duration',
          '滚动弹幕时长',
          d.scrollDuration,
          DanmakuSettings.minScroll,
          DanmakuSettings.maxScroll,
          34,
          _sec,
          (v) => d.copyWith(scrollDuration: v),
        ),
        _slider(
          'fixed-duration',
          '静态弹幕时长',
          d.fixedDuration,
          DanmakuSettings.minFixed,
          DanmakuSettings.maxFixed,
          18,
          _sec,
          (v) => d.copyWith(fixedDuration: v),
        ),
        const SizedBox(height: 8),
      ],
    );
    if (widget.inline) {
      return Column(children: [content, const Divider(height: 1), footer]);
    }
    return PlayerSideDrawerFrame(
      key: const ValueKey('danmaku-settings-drawer'),
      icon: Icons.tune_rounded,
      title: '弹幕设置',
      closeTooltip: '关闭弹幕设置',
      footer: footer,
      child: content,
    );
  }

  static String _sec(double v) => '${v.toStringAsFixed(v % 1 == 0 ? 0 : 1)} 秒';

  /// 自定义弹幕接口地址（§43）：留空只用内置接口；填了就能用自己的服务。
  Widget _customApiRow(DanmakuSettings d) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: _labelWidth,
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              '自定义接口',
              style: TextStyle(
                color: context.palette.playerText,
                fontSize: AppType.body,
              ),
            ),
          ),
        ),
        Expanded(
          child: _CustomApiField(
            value: d.customApiUrl,
            onCommit: (url) => _commit(_value.copyWith(customApiUrl: url)),
          ),
        ),
      ],
    ),
  );

  /// 自定义接口的协议方言：同一地址的两种部署形态路径不同，必须让用户选。
  Widget _protocolRow(DanmakuSettings d) => _row(
    '接口协议',
    AppSelectMenu<DanmakuProtocol>(
      controlKey: const ValueKey('danmaku-drawer-protocol'),
      label: '接口协议',
      value: d.customApiProtocol,
      dense: true,
      onPlayerOverlay: true,
      options: {
        for (final protocol in DanmakuProtocol.values)
          protocol: protocol.label,
      },
      onChanged: (protocol) {
        if (protocol == d.customApiProtocol) return;
        _commit(_value.copyWith(customApiProtocol: protocol));
      },
    ),
  );

  /// 弹幕字体（§43 扩展）：选一个本地字体文件，空 = 系统默认。
  Widget _fontRow(DanmakuSettings d) => _row(
    '弹幕字体',
    Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        key: const ValueKey('danmaku-drawer-font-pick'),
        onPressed: () async {
          final path = await pickDanmakuFontFile();
          if (path == null || path.isEmpty || !mounted) return;
          _commit(_value.copyWith(fontFamilyPath: path));
        },
        child: Text(
          danmakuFontDisplayName(d.fontFamilyPath),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ),
    value: null,
  );

  Widget _switchRow() {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 10, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '本次播放显示弹幕',
              style: TextStyle(
                color: palette.playerText,
                fontSize: AppType.label,
              ),
            ),
          ),
          Switch(
            key: const ValueKey('danmaku-drawer-enabled'),
            value: _enabled,
            onChanged: (_) {
              widget.onToggle();
              setState(() => _enabled = !_enabled);
            },
          ),
        ],
      ),
    );
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
    child: Text(
      title,
      style: TextStyle(
        color: context.palette.textDim,
        fontSize: AppType.caption,
        letterSpacing: 0.5,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  /// 一行一项的统一骨架：左标签（固定宽）· 中控件 · 右数值（固定宽，开关行为空）。
  Widget _row(String label, Widget control, {String? value}) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 8, 0),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            SizedBox(
              width: _labelWidth,
              child: Text(
                label,
                style: TextStyle(
                  color: palette.playerText,
                  fontSize: AppType.body,
                ),
              ),
            ),
            Expanded(child: control),
            SizedBox(
              width: _valueWidth,
              child: value == null
                  ? null
                  : Text(
                      value,
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      style: TextStyle(
                        color: palette.textSub,
                        fontSize: AppType.body,
                        fontFeatures: AppType.numbers,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  static const double _labelWidth = 84;
  static const double _valueWidth = 52;

  /// 开关行：开关靠右贴着数值列，与滑块行的末端对齐；右侧文字默认是屏蔽类的「屏蔽 / 显示」。
  Widget _toggleRow(
    String key,
    String label,
    bool value,
    DanmakuSettings Function(bool) apply, {
    String on = '屏蔽',
    String off = '显示',
  }) => _row(
    label,
    Align(
      alignment: Alignment.centerRight,
      child: Transform.scale(
        scale: 0.8,
        alignment: Alignment.centerRight,
        child: Switch(
          key: ValueKey('danmaku-drawer-$key'),
          value: value,
          onChanged: (v) => _commit(apply(v)),
        ),
      ),
    ),
    value: value ? on : off,
  );

  /// 档位滑块：选项按顺序排成离散刻度，右侧显示档位名；松手提交（与数值滑块同一节奏）。
  Widget _optionSlider<T>(
    String key,
    String label,
    List<(T, String)> options,
    bool Function(T) isCurrent,
    DanmakuSettings Function(T) apply, {
    bool enabled = true,
  }) {
    var index = options.indexWhere((o) => isCurrent(o.$1));
    if (index < 0) index = 0;
    final shown = (_dragging[key] ?? index.toDouble()).round().clamp(
      0,
      options.length - 1,
    );
    return _row(
      label,
      Slider(
        key: ValueKey('danmaku-drawer-$key'),
        value: shown.toDouble(),
        min: 0,
        max: (options.length - 1).toDouble(),
        divisions: options.length - 1,
        onChanged: enabled ? (v) => setState(() => _dragging[key] = v) : null,
        onChangeEnd: enabled
            ? (v) {
                _dragging.remove(key);
                _commit(apply(options[v.round().clamp(0, options.length - 1)].$1));
              }
            : null,
      ),
      value: enabled ? options[shown].$2 : '已隐藏',
    );
  }

  Widget _slider(
    String key,
    String label,
    double current,
    double min,
    double max,
    int divisions,
    String Function(double) format,
    DanmakuSettings Function(double) apply,
  ) {
    final shown = (_dragging[key] ?? current).clamp(min, max).toDouble();
    return _row(
      label,
      Slider(
        key: ValueKey('danmaku-drawer-$key'),
        value: shown,
        min: min,
        max: max,
        divisions: divisions,
        onChanged: (v) => setState(() => _dragging[key] = v),
        onChangeEnd: (v) {
          _dragging.remove(key);
          _commit(apply(v));
        },
      ),
      value: format(shown),
    );
  }
}

/// 自定义弹幕接口输入框：输入过程中不落盘，按回车或失焦才提交
/// （输入即落盘会让每次按键都读写一遍 `player_settings.json`）。
class _CustomApiField extends StatefulWidget {
  const _CustomApiField({required this.value, required this.onCommit});

  final String value;
  final ValueChanged<String> onCommit;

  @override
  State<_CustomApiField> createState() => _CustomApiFieldState();
}

class _CustomApiFieldState extends State<_CustomApiField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.value,
  );
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant _CustomApiField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && widget.value != _controller.text) {
      _controller.text = widget.value;
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChanged);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!_focus.hasFocus) _commit();
  }

  void _commit() {
    final raw = _controller.text.trim();
    if (raw == widget.value) return;
    widget.onCommit(raw);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final raw = _controller.text.trim();
    return TextField(
      key: const ValueKey('danmaku-custom-url'),
      controller: _controller,
      focusNode: _focus,
      autocorrect: false,
      enableSuggestions: false,
      onSubmitted: (_) => _commit(),
      onChanged: (_) => setState(() {}),
      style: TextStyle(color: palette.playerText, fontSize: AppType.label),
      decoration: InputDecoration(
        isDense: true,
        hintText: 'https://你的弹幕服务/令牌',
        hintStyle: TextStyle(color: palette.textDim, fontSize: AppType.label),
        errorText: raw.isNotEmpty && !isValidDanmakuBase(raw) ? '地址无效' : null,
        errorStyle: const TextStyle(fontSize: AppType.caption),
      ),
    );
  }
}
