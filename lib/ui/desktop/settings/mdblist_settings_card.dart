import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../../core/api/mdblist_api_key.dart';
import '../../../core/settings/models/mdblist_preferences.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../components/curtain_button.dart';
import 'settings_search.dart';
import 'settings_group.dart';

class MdblistSettingsCard extends StatefulWidget {
  const MdblistSettingsCard({
    super.key,
    required this.preferences,
    required this.onSave,
    this.apiKeyAccount,
    this.checkAuthorization,
    this.authorize,
    this.disconnect,
    this.activeSection,
  });

  final MdblistApiKeyAccount? apiKeyAccount;
  final MdblistPreferences preferences;
  final Future<void> Function(MdblistPreferences) onSave;
  final Future<bool> Function()? checkAuthorization;
  final Future<void> Function()? authorize;
  final Future<void> Function()? disconnect;
  final ValueListenable<SettingsSection>? activeSection;

  @override
  State<MdblistSettingsCard> createState() => _MdblistSettingsCardState();
}

class _MdblistSettingsCardState extends State<MdblistSettingsCard> {
  bool _saving = false;
  bool _checking = true;
  bool _authorized = false;
  String? _message;
  bool _messageIsError = false;
  bool _authorizationCheckStarted = false;

  @override
  void initState() {
    super.initState();
    widget.activeSection?.addListener(_activateAuthorizationCheck);
    _activateAuthorizationCheck();
  }

  @override
  void didUpdateWidget(covariant MdblistSettingsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeSection != widget.activeSection) {
      oldWidget.activeSection?.removeListener(_activateAuthorizationCheck);
      widget.activeSection?.addListener(_activateAuthorizationCheck);
      _activateAuthorizationCheck();
    }
  }

  @override
  void dispose() {
    widget.activeSection?.removeListener(_activateAuthorizationCheck);
    super.dispose();
  }

  void _activateAuthorizationCheck() {
    final activeSection = widget.activeSection;
    if (_authorizationCheckStarted ||
        activeSection != null &&
            activeSection.value != SettingsSection.appearance) {
      return;
    }
    _authorizationCheckStarted = true;
    activeSection?.removeListener(_activateAuthorizationCheck);
    unawaited(_checkAuthorization());
  }

  Future<void> _checkAuthorization() async {
    try {
      final authorized = await widget.checkAuthorization?.call() ?? false;
      if (!mounted) return;
      setState(() {
        _authorized = authorized;
        _checking = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _message = 'MDBList 授权状态读取失败';
        _messageIsError = true;
      });
    }
  }

  Future<void> _saveEnabled(bool enabled) async {
    if (_saving || enabled == widget.preferences.ratingsEnabled) return;
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await widget.onSave(MdblistPreferences(ratingsEnabled: enabled));
      if (mounted) {
        setState(() {
          _message = enabled ? '已启用 MDBList 多平台评分' : '已关闭 MDBList 多平台评分';
          _messageIsError = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _message = 'MDBList 设置未保存';
          _messageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _authorize() async {
    final authorize = widget.authorize;
    if (_saving || authorize == null) return;
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await authorize();
      if (!mounted) return;
      setState(() {
        _authorized = true;
        _message = 'MDBList 已连接';
        _messageIsError = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _message = '未能连接 MDBList，请稍后重试或使用个人 API Key。';
          _messageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _disconnect() async {
    final disconnect = widget.disconnect;
    if (_saving || disconnect == null) return;
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await disconnect();
      if (mounted) {
        setState(() {
          _authorized = false;
          _message = '已断开 MDBList 授权';
          _messageIsError = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _message = 'MDBList 授权未能断开';
          _messageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final preferences = widget.preferences;
    return SettingsGroup(
      title: 'MDBList 多平台评分',
      note: const SelectableText('MDBList 官网：https://mdblist.com/'),
      children: [
        SettingsRow(
          title: '显示 MDBList 评分',
          description: '默认开启；授权后在影片详情中补充 IMDb、烂番茄、Metacritic 等来源的评分。',
          controlWidth: 56,
          trailing: Semantics(
            label: '显示 MDBList 评分',
            child: Switch.adaptive(
              value: preferences.ratingsEnabled,
              onChanged: _saving ? null : _saveEnabled,
            ),
          ),
        ),
        SettingsRow(
          title: 'MDBList 账户',
          description: _checking
              ? '正在读取本机授权状态…'
              : _authorized
              ? '已连接；访问令牌按当前 Windows 用户加密保存，不进入普通数据备份。'
              : '可通过浏览器连接账户，也可以使用下方的个人 API Key。',
          footer: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_authorized)
                CurtainButton(
                  icon: Icons.link_off_rounded,
                  label: '断开连接',
                  variant: CurtainButtonVariant.secondary,
                  onPressed: _saving || widget.disconnect == null
                      ? null
                      : _disconnect,
                )
              else
                CurtainButton(
                  icon: Icons.open_in_browser_rounded,
                  label: '连接 MDBList',
                  variant: CurtainButtonVariant.secondary,
                  loading: _saving,
                  onPressed: _saving || _checking || widget.authorize == null
                      ? null
                      : _authorize,
                ),
              if (_message case final message?) ...[
                const SizedBox(height: AppSpacing.sm),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: TextStyle(
                      fontSize: AppType.caption,
                      color: _messageIsError ? palette.danger : palette.success,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (widget.apiKeyAccount case final account?)
          _PersonalKeyRow(
            account: account,
            activeSection: widget.activeSection,
          ),
      ],
    );
  }
}

class _PersonalKeyRow extends StatefulWidget {
  const _PersonalKeyRow({required this.account, this.activeSection});

  final MdblistApiKeyAccount account;
  final ValueListenable<SettingsSection>? activeSection;

  @override
  State<_PersonalKeyRow> createState() => _PersonalKeyRowState();
}

class _PersonalKeyRowState extends State<_PersonalKeyRow> {
  final _input = TextEditingController();
  MdblistApiKeyStatus? _status;
  bool _busy = false;
  bool _obscure = true;
  String? _error;
  bool _checkStarted = false;
  @override
  void initState() {
    super.initState();
    widget.activeSection?.addListener(_activateCheck);
    _activateCheck();
  }

  @override
  void didUpdateWidget(covariant _PersonalKeyRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeSection != widget.activeSection) {
      oldWidget.activeSection?.removeListener(_activateCheck);
      widget.activeSection?.addListener(_activateCheck);
      _activateCheck();
    }
  }

  void _activateCheck() {
    final activeSection = widget.activeSection;
    if (_checkStarted ||
        activeSection != null &&
            activeSection.value != SettingsSection.appearance) {
      return;
    }
    _checkStarted = true;
    activeSection?.removeListener(_activateCheck);
    unawaited(_check());
  }

  Future<void> _check() async {
    try {
      final status = await widget.account.checkStoredKey();
      if (mounted) setState(() => _status = status);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status = MdblistApiKeyStatus.unavailable;
        _error = '无法读取本机凭据，可重新保存或清除。';
      });
    }
  }

  Future<void> _apply({required bool clear}) async {
    if (_busy || _status == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (clear) {
        await widget.account.clear();
      } else {
        await widget.account.save(_input.text);
      }
      if (!mounted) return;
      _input.clear();
      setState(
        () => _status = clear
            ? MdblistApiKeyStatus.notConfigured
            : MdblistApiKeyStatus.valid,
      );
    } on MdblistApiKeyException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '未能更新安全存储，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    widget.activeSection?.removeListener(_activateCheck);
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !_busy && _status != null;
    return SettingsRow(
      title: '个人 API Key',
      description: '保存后优先用于评分，清除后恢复使用已连接的账户。Key 仅在本机加密保存，不进入普通备份。',
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _input,
            enabled: enabled,
            obscureText: _obscure,
            enableSuggestions: false,
            autocorrect: false,
            enableIMEPersonalizedLearning: false,
            style: TextStyle(
              fontFamily: AppType.monoFamily,
              fontFamilyFallback: AppType.monoFallback,
              fontSize: AppType.label,
              color: context.palette.t1,
            ),
            decoration: InputDecoration(
              labelText: 'MDBList API Key',
              errorText: _error,
              suffixIcon: IconButton(
                tooltip: _obscure ? '显示密钥' : '隐藏密钥',
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                ),
              ),
            ),
            onSubmitted: (_) => _apply(clear: false),
          ),
          const SizedBox(height: AppSpacing.sm),
          Semantics(
            liveRegion: true,
            child: Text(switch (_status) {
              null => '正在读取个人 Key…',
              MdblistApiKeyStatus.notConfigured => '未使用个人 Key',
              MdblistApiKeyStatus.valid => '正在使用个人 Key',
              MdblistApiKeyStatus.invalid => '已保存的 Key 无效，请替换或清除',
              MdblistApiKeyStatus.unavailable => '暂时无法验证，已保存的 Key 不会被删除',
            }),
          ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              CurtainButton(
                size: CurtainButtonSize.small,
                variant: CurtainButtonVariant.secondary,
                loading: _busy,
                onPressed: enabled ? () => _apply(clear: false) : null,
                label: _busy ? '处理中…' : '验证并保存',
              ),
              if (_status != null &&
                  _status != MdblistApiKeyStatus.notConfigured)
                CurtainButton(
                  size: CurtainButtonSize.small,
                  variant: CurtainButtonVariant.text,
                  onPressed: enabled ? () => _apply(clear: true) : null,
                  label: '清除个人 Key',
                ),
            ],
          ),
        ],
      ),
    );
  }
}
