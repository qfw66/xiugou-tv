import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/settings/models/appearance_preferences.dart';
import '../../../core/settings/models/custom_theme_style.dart';
import '../../../core/settings/settings_repository.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../theme/app_theme_style.dart';
import '../../theme/liquid_glass.dart';
import '../components/curtain_panels.dart';
import 'settings_search.dart';

/// A draft belongs to this editor, never to the application-wide ThemeData.
class CustomThemeSettingsCard extends StatefulWidget {
  const CustomThemeSettingsCard({super.key, required this.settingsRepository});
  final SettingsRepository settingsRepository;

  @override
  State<CustomThemeSettingsCard> createState() =>
      _CustomThemeSettingsCardState();
}

class _CustomThemeSettingsCardState extends State<CustomThemeSettingsCard> {
  final _code = TextEditingController();
  bool _editing = false, _busy = false;
  String? _error, _message;
  CustomThemeStyle? _preview;

  SettingsRepository get _repo => widget.settingsRepository;
  CustomThemeStyle get _current => exportThemeStyle(
    _repo.activeThemePreferences,
    profile: _repo.activeAppearanceProfile,
  );

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _open({bool recover = false}) {
    if (_editing) return;
    final damaged =
        _repo.appearancePreferences.damagedThemeFields?['customTheme'];
    _code.text = recover && damaged != null
        ? JsonEncoder.withIndent('  ', (raw) => raw.toString()).convert(damaged)
        : _current.toCode();
    setState(() {
      _editing = true;
      _error = null;
      _message = null;
      _preview = recover ? null : _current;
    });
  }

  CustomThemeStyle? _validate() {
    try {
      final style = CustomThemeStyle.parse(_code.text);
      setState(() {
        _preview = style;
        _error = null;
      });
      return style;
    } on FormatException catch (error) {
      setState(() => _error = error.message.toString());
      return null;
    }
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: _current.toCode()));
      if (mounted) {
        setState(() {
          _message = '已复制当前生效样式';
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '无法复制，请重试');
    }
  }

  Future<void> _apply(
    AppThemeSelection selection,
    CustomThemeStyle? style, {
    bool reset = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await _repo.saveThemeStyle(selection, style);
      if (!mounted) return;
      setState(() {
        _message = reset ? '已恢复默认主题' : '主题已保存并应用';
        if (reset) {
          _code.text = _current.toCode();
          _preview = _current;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _error = '主题保存失败；当前主题保持不变，草稿已保留，请重试保存。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _select(AppThemeSelection selection) {
    if (selection == AppThemeSelection.custom &&
        _repo.activeThemePreferences.customTheme == null) {
      _open();
      return;
    }
    _apply(selection, _repo.activeThemePreferences.customTheme);
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<AppearancePreferences>(
    stream: _repo.appearancePreferencesStream,
    initialData: _repo.appearancePreferences,
    builder: (context, snapshot) {
      final preferences = snapshot.data ?? _repo.appearancePreferences;
      final selected = _repo.activeThemePreferences.themeSelection;
      final enabled = !_busy && !_repo.appearanceReadFailed;
      final glass = context.isGlass;
      final actions = [
        OutlinedButton(
          key: const ValueKey('theme-edit-current'),
          onPressed: enabled ? _open : null,
          child: const Text('编辑当前样式'),
        ),
        OutlinedButton(
          key: const ValueKey('theme-copy'),
          onPressed: _busy ? null : _copy,
          child: const Text('复制样式代码'),
        ),
        TextButton(
          key: const ValueKey('theme-reset'),
          onPressed: enabled
              ? () => _apply(AppThemeSelection.defaultTheme, null, reset: true)
              : null,
          child: const Text('恢复默认'),
        ),
      ];
      return Padding(
        padding: EdgeInsets.only(bottom: glass ? 15 : 24),
        child: SettingsSearchTarget(
          title: '主题样式',
          description: '编辑当前样式、复制样式代码、保存并应用、恢复默认',
          labels: const ['默认', '自定义', 'JSON', '颜色', '浅色', '深色'],
          child: CurtainSettingsCard(
            title: '主题样式',
            description: '自定义颜色保存后即时生效，预览仅在下方显示。'
                '如需玻璃材质，请在上方「界面样式」中选择 Liquid Glass 并重启应用。',
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final selection in AppThemeSelection.values)
                    ChoiceChip(
                      key: ValueKey('theme-style-${selection.name}'),
                      shape: glass ? const StadiumBorder() : null,
                      showCheckmark: glass ? false : null,
                      selectedColor: glass ? context.palette.wash : null,
                      side: glass ? BorderSide(color: context.palette.line) : null,
                      labelStyle: glass
                          ? Theme.of(context).textTheme.labelMedium?.copyWith(
                              color: selected == selection
                                  ? context.palette.ink
                                  : context.palette.t2,
                            )
                          : null,
                      label: Text(selection.label),
                      selected: selected == selection,
                      onSelected: enabled ? (_) => _select(selection) : null,
                    ),
                  if (glass) ...actions,
                ],
              ),
              if (preferences.themeWarning != null)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      preferences.themeWarning!,
                      style: TextStyle(color: context.palette.warning),
                    ),
                    if (preferences.damagedThemeFields != null)
                      TextButton(
                        onPressed: enabled ? () => _open(recover: true) : null,
                        child: const Text('编辑保留的损坏代码'),
                      ),
                  ],
                ),
              if (!glass)
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              if (_editing)
                LayoutBuilder(
                  builder: (context, constraints) {
                    final editor = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          key: const ValueKey('theme-code'),
                          controller: _code,
                          enabled: !_busy,
                          minLines: 12,
                          maxLines: 20,
                          keyboardType: TextInputType.multiline,
                          style: const TextStyle(
                            fontFamily: 'Consolas',
                            fontSize: 12,
                            height: 1.5,
                          ),
                          inputFormatters: [
                            LengthLimitingTextInputFormatter(
                              CustomThemeStyle.maxCodeLength,
                            ),
                          ],
                          decoration: const InputDecoration(
                            labelText: '样式 JSON',
                            helperText:
                                '版本 1 · #AARRGGBB / #RRGGBB · 最多 32768 字符',
                            helperMaxLines: 2,
                          ),
                          onChanged: (_) => setState(() {
                            _preview = null;
                            _message = null;
                          }),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton(
                              key: const ValueKey('theme-save'),
                              onPressed: !enabled
                                  ? null
                                  : () {
                                      final style = _validate();
                                      if (style != null) {
                                        _apply(AppThemeSelection.custom, style);
                                      }
                                    },
                              child: Text(_busy ? '正在保存…' : '保存并应用'),
                            ),
                            OutlinedButton(
                              key: const ValueKey('theme-preview'),
                              onPressed: enabled ? _validate : null,
                              child: const Text('预览样式'),
                            ),
                            TextButton(
                              key: const ValueKey('theme-cancel'),
                              onPressed: _busy
                                  ? null
                                  : () => setState(() {
                                      _editing = false;
                                      _preview = null;
                                      _error = null;
                                      _message = null;
                                    }),
                              child: const Text('取消编辑'),
                            ),
                          ],
                        ),
                      ],
                    );
                    final preview = _ThemePreview(
                      style: _preview,
                      profile: _repo.activeAppearanceProfile,
                    );
                    if (constraints.maxWidth < 760) {
                      return Column(
                        key: const ValueKey('theme-editor-narrow'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [editor, const SizedBox(height: 16), preview],
                      );
                    }
                    return Row(
                      key: const ValueKey('theme-editor-wide'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: editor),
                        const SizedBox(width: 16),
                        Expanded(flex: 2, child: preview),
                      ],
                    );
                  },
                ),
              if (_error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    key: const ValueKey('theme-error'),
                    style: TextStyle(color: context.palette.danger),
                  ),
                ),
              if (_message != null)
                Semantics(
                  liveRegion: true,
                  child: Text(_message!, key: const ValueKey('theme-message')),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _ThemePreview extends StatelessWidget {
  const _ThemePreview({required this.style, required this.profile});
  final CustomThemeStyle? style;
  final AppearanceProfile profile;

  @override
  Widget build(BuildContext context) {
    final draft = style;
    if (draft == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('点击“预览样式”查看本地预览。'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('局部预览 · 浅色 / 深色'),
        for (final brightness in [Brightness.light, Brightness.dark])
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Theme(
              data: buildAppTheme(
                brightness: brightness,
                palette: AppPalette.forProfile(profile, brightness),
                profile: profile,
                style: draft,
              ),
              child: Builder(
                builder: (context) => Container(
                  key: ValueKey('theme-preview-${brightness.name}'),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: context.palette.bg,
                    border: Border.all(color: context.palette.line),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: context.palette.s1,
                      border: Border.all(color: context.palette.line),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            brightness == Brightness.light ? '浅色主题' : '深色主题',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const Text('正文与控件保持清晰'),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton(
                                onPressed: () {},
                                child: const Text('选中'),
                              ),
                              TextButton(
                                onPressed: () {},
                                child: const Text('操作'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
