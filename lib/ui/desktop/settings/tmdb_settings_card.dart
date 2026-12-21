import 'package:flutter/material.dart';

import '../../../core/settings/models/tmdb_preferences.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../components/curtain_button.dart';
import 'settings_controls.dart';
import 'settings_group.dart';

class TmdbSettingsCard extends StatefulWidget {
  const TmdbSettingsCard({
    super.key,
    required this.preferences,
    required this.onSave,
  });
  final TmdbPreferences preferences;
  final Future<void> Function(TmdbPreferences) onSave;

  @override
  State<TmdbSettingsCard> createState() => _TmdbSettingsCardState();
}

class _TmdbSettingsCardState extends State<TmdbSettingsCard> {
  late final _key = TextEditingController(text: widget.preferences.apiKey);
  bool _saving = false;
  bool _obscureKey = true;
  String? _error, _feedback;
  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save({
    bool? cinematic,
    int? imageProbeMinutes,
    bool applyKey = false,
  }) async {
    if (_saving) return;
    final old = widget.preferences;
    final key = applyKey ? _key.text.trim() : old.apiKey;
    if (!TmdbPreferences.acceptsKey(key)) {
      setState(() {
        _error = '请输入 32 位 TMDB v3 API Key，或留空使用内置密钥';
        _feedback = null;
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _feedback = null;
    });
    try {
      await widget.onSave(
        TmdbPreferences(
          cinematic: cinematic ?? old.cinematic,
          endpoint: old.endpoint,
          imageEndpoint: old.imageEndpoint,
          imageProbeMinutes: imageProbeMinutes ?? old.imageProbeMinutes,
          apiKey: key,
        ),
      );
      if (mounted && applyKey) {
        setState(() => _feedback = key.isEmpty ? '已恢复内置密钥' : '个人密钥已保存');
      }
    } catch (_) {
      if (mounted) setState(() => _feedback = '影片详情设置未保存');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = widget.preferences;
    final p = context.palette;
    return SettingsGroup(
      title: '影片详情',
      note: const SelectableText('TMDB 官网：https://www.themoviedb.org/'),
      children: [
        SettingsRow(
          title: '补充 TMDB 在线资料',
          description: '关闭后仍可查看站源和豆瓣提供的影片资料。',
          controlWidth: 56,
          trailing: Semantics(
            label: '补充 TMDB 在线资料',
            child: Switch.adaptive(
              value: prefs.cinematic,
              onChanged: _saving ? null : (value) => _save(cinematic: value),
            ),
          ),
        ),
        if (prefs.cinematic)
          SettingsRow(
            title: 'TMDB 线路复测间隔',
            description: '资料及图片独立使用代理或镜像线路，自动测速选快，不受全局代理或直连设置影响。',
            controlWidth: 240,
            trailing: SettingsSelect<int>(
              value: prefs.imageProbeMinutes,
              label: 'TMDB 线路复测间隔',
              options: {
                for (final minutes in TmdbPreferences.imageProbeIntervals)
                  minutes: '$minutes 分钟',
              },
              onChanged: _saving ? null : (v) => _save(imageProbeMinutes: v),
            ),
          ),
        SettingsRow(
          title: '个人 TMDB API Key',
          description: '留空使用内置密钥',
          footer: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsFieldActions(
                field: Semantics(
                  label: '个人 TMDB API Key',
                  child: TextField(
                    controller: _key,
                    obscureText: _obscureKey,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    style: TextStyle(
                      fontFamily: AppType.monoFamily,
                      fontFamilyFallback: AppType.monoFallback,
                      fontSize: AppType.label,
                      color: context.palette.t1,
                    ),
                    onSubmitted: (_) => _save(applyKey: true),
                    onChanged: (_) {
                      if (_feedback != null || _error != null) {
                        setState(() {
                          _feedback = null;
                          _error = null;
                        });
                      }
                    },
                    decoration: InputDecoration(
                      labelText: 'TMDB v3 API Key',
                      hintText: '32 位 v3 API Key',
                      errorText: _error,
                      errorMaxLines: 3,
                      suffixIcon: IconButton(
                        tooltip: _obscureKey ? '显示密钥' : '隐藏密钥',
                        onPressed: () =>
                            setState(() => _obscureKey = !_obscureKey),
                        icon: Icon(
                          _obscureKey
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                ),
                action: Tooltip(
                  message: '保存密钥',
                  excludeFromSemantics: true,
                  child: CurtainButton(
                    icon: Icons.save_outlined,
                    label: '保存密钥',
                    variant: CurtainButtonVariant.secondary,
                    onPressed: _saving ? null : () => _save(applyKey: true),
                  ),
                ),
              ),
              if (_feedback case final message?)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      message,
                      style: TextStyle(
                        fontSize: AppType.caption,
                        color: message == '影片详情设置未保存' ? p.danger : p.success,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
