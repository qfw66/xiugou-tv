import 'package:flutter/material.dart';

import '../../../core/api/models/vod_models.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/app_tokens.dart';
import '../catalog/vod_grid_skeleton.dart';
import '../catalog/vod_grid_view.dart';
import '../dialogs/app_dialog.dart';
import '../settings/settings_group.dart';
import '../widgets/app_message.dart';
import '../widgets/filter_pill.dart';
import '../widgets/focus_ring.dart';
import '../widgets/netflix_title_search_bar.dart';
import 'curtain_components.dart';

Future<void> showCurtainGallery(BuildContext context) => showAppDialog<void>(
  context: context,
  builder: (_) => const CurtainGallery(),
);

class CurtainGallery extends StatefulWidget {
  const CurtainGallery({super.key});

  @override
  State<CurtainGallery> createState() => _CurtainGalleryState();
}

class _CurtainGalleryState extends State<CurtainGallery> {
  bool _light = false;
  bool _switch = false;
  bool _checked = true;
  int _tab = 0;
  int _chip = 0;
  int _choice = 0;
  double _volume = 65;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _message() => showAppMessage('已保存', type: AppMessageType.success);

  @override
  Widget build(BuildContext context) {
    final p = _light ? AppPalette.light : AppPalette.dark;
    final theme = buildAppTheme(
      brightness: _light ? Brightness.light : Brightness.dark,
      palette: p,
    );
    return Theme(
      data: theme,
      child: Builder(
        builder: (sheet) => CurtainDialog(
          title: '幕布组件总览',
          width: 1024,
          onClose: () => Navigator.of(sheet).pop(),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: CurtainSegmented<bool>(
                  options: const [
                    CurtainOption(value: false, label: '深色'),
                    CurtainOption(value: true, label: '浅色'),
                  ],
                  value: _light,
                  onChanged: (v) => setState(() => _light = v),
                ),
              ),
              SettingsGroup(
                title: '颜色令牌',
                children: [
                  Wrap(
                    spacing: AppSpacing.md,
                    runSpacing: AppSpacing.sm,
                    children: [
                      for (final (label, color) in [
                        ('页面', p.bg),
                        ('面板', p.s1),
                        ('卡片', p.s2),
                        ('浮起', p.s3),
                        ('主操作', p.accent),
                        ('强调', p.ink),
                        ('选中', p.wash),
                        ('成功', p.success),
                        ('警告', p.warning),
                        ('危险', p.danger),
                      ])
                        _Swatch(label: label, color: color),
                    ],
                  ),
                ],
              ),
              SettingsGroup(
                title: '操作控件',
                children: [
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: [
                      CurtainButton(
                        label: '播放',
                        icon: Icons.play_arrow_rounded,
                        size: CurtainButtonSize.large,
                        onPressed: _message,
                      ),
                      CurtainButton(
                        label: '选择来源',
                        variant: CurtainButtonVariant.secondary,
                        onPressed: _message,
                      ),
                      CurtainButton(
                        label: '更多信息',
                        variant: CurtainButtonVariant.text,
                        size: CurtainButtonSize.small,
                        onPressed: _message,
                      ),
                      CurtainButton(
                        label: '清除',
                        variant: CurtainButtonVariant.danger,
                        onPressed: () => confirmCurtainAction(
                          context: sheet,
                          title: '清除示例？',
                          message: '不影响实际记录。',
                          confirmLabel: '确认清除',
                        ),
                      ),
                      const CurtainButton(
                        label: '加载中',
                        loading: true,
                        onPressed: null,
                      ),
                      const CurtainButton(label: '不可用', onPressed: null),
                      FocusOutline(
                        radius: AppRadii.pill,
                        child: IconButton(
                          tooltip: '收藏',
                          isSelected: _checked,
                          selectedIcon: const Icon(Icons.star_rounded),
                          icon: const Icon(Icons.star_outline_rounded),
                          onPressed: () => setState(() => _checked = !_checked),
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: [
                      for (final item in [
                        (0, '全部', 12),
                        (1, '电影', 12),
                        (2, '纪录片', 0),
                      ])
                        FilterPill(
                          label: item.$2,
                          count: item.$3,
                          isSelected: _chip == item.$1,
                          noResults: item.$3 == 0,
                          onTap: () => setState(() => _chip = item.$1),
                        ),
                    ],
                  ),
                  CurtainTabs<int>(
                    options: const [
                      CurtainOption(value: 0, label: '选集'),
                      CurtainOption(value: 1, label: '演职员'),
                      CurtainOption(value: 2, label: '短评', enabled: false),
                    ],
                    value: _tab,
                    onChanged: (v) => setState(() => _tab = v),
                  ),
                ],
              ),
              SettingsGroup(
                title: '字段与设置行',
                children: [
                  const TextField(
                    decoration: InputDecoration(
                      labelText: '搜索影片',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                  ),
                  const TextField(
                    decoration: InputDecoration(
                      labelText: '来源地址',
                      errorText: '请输入有效地址',
                    ),
                  ),
                  const TextField(
                    enabled: false,
                    decoration: InputDecoration(labelText: '不可用输入'),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: NetflixTitleSearchBar(
                      controller: _search,
                      focusNode: _searchFocus,
                      onSearch: (_) => _message(),
                      onClear: _search.clear,
                    ),
                  ),
                  SettingsRow(
                    title: '主题来源',
                    trailing: DropdownButton<int>(
                      value: _choice,
                      isExpanded: true,
                      items: const [
                        DropdownMenuItem(value: 0, child: Text('跟随系统')),
                        DropdownMenuItem(value: 1, child: Text('使用应用偏好')),
                      ],
                      onChanged: (value) =>
                          setState(() => _choice = value ?? _choice),
                    ),
                  ),
                  SettingsRow(
                    title: '自动连播',
                    controlWidth: 48,
                    trailing: Switch(
                      value: _switch,
                      onChanged: (value) => setState(() => _switch = value),
                    ),
                  ),
                  SettingsRow(
                    title: '显示已收藏',
                    controlWidth: 48,
                    trailing: Checkbox(
                      value: _checked,
                      onChanged: (value) =>
                          setState(() => _checked = value ?? false),
                    ),
                  ),
                  SettingsRow(
                    title: '音量',
                    trailing: Row(
                      children: [
                        Expanded(
                          child: Slider(
                            label: '${_volume.round()}%',
                            value: _volume,
                            max: 100,
                            divisions: 100,
                            onChanged: (value) =>
                                setState(() => _volume = value),
                          ),
                        ),
                        Text(
                          '${_volume.round()}%',
                          style: const TextStyle(fontFeatures: AppType.numbers),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SettingsGroup(
                title: '加载、空态与失败',
                children: [
                  const LinearProgressIndicator(
                    value: .65,
                    semanticsLabel: '搜索进度',
                  ),
                  CurtainNotice(
                    message: '有站点没有响应',
                    kind: CurtainNoticeKind.warning,
                    actionLabel: '重试',
                    onAction: _message,
                  ),
                  CurtainNotice(
                    message: '影片暂时无法加载',
                    kind: CurtainNoticeKind.error,
                    actionLabel: '重试',
                    onAction: _message,
                  ),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: [
                      for (final (label, kind) in [
                        ('信息', AppMessageType.info),
                        ('成功', AppMessageType.success),
                        ('警告', AppMessageType.warning),
                        ('失败', AppMessageType.error),
                      ])
                        CurtainButton(
                          label: label,
                          variant: CurtainButtonVariant.secondary,
                          onPressed: () => showAppMessage(label, type: kind),
                        ),
                    ],
                  ),
                  CurtainStatusPanel(
                    icon: Icons.movie_outlined,
                    title: '暂无播放记录',
                    message: '播放过的影片会显示在这里。',
                    actionLabel: '浏览片库',
                    onAction: _message,
                  ),
                ],
              ),
              SettingsGroup(
                title: '海报与骨架',
                children: [
                  SizedBox(
                    height: 310,
                    child: VodGridView(
                      items: const [
                        VodItem(
                          id: 'example',
                          name: '片名示例',
                          pic: '',
                          year: '2026',
                        ),
                      ],
                      onItemTap: (_) => _message(),
                    ),
                  ),
                  const SizedBox(height: 310, child: VodGridSkeleton(count: 3)),
                  SizedBox(
                    height: 260,
                    child: VodGridView(
                      items: const [
                        VodItem(
                          id: 'result',
                          name: '搜索影片',
                          pic: '',
                          siteName: '示例来源',
                          year: '2026',
                        ),
                      ],
                      onItemTap: (_) => _message(),
                      searchResults: true,
                      searchQuery: '搜索',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 60,
    child: Column(
      spacing: AppSpacing.xs,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            border: Border.all(color: context.palette.lineStrong),
            borderRadius: BorderRadius.circular(AppRadii.sm),
          ),
          child: const SizedBox(width: 60, height: 32),
        ),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );
}
