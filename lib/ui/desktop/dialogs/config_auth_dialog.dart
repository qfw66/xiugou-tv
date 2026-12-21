import 'package:flutter/material.dart';

import '../../../core/config/config_credentials.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../components/curtain_button.dart';
import 'app_dialog.dart';

/// 配置源要求认证时出现的账号密码弹窗。
///
/// 只在加载真的拿到 401 时才出现（不做独立页面）：与 Fongmi 壳子的行为一致，
/// 用户看到的仍然只是「填地址 → 加载」这一条路径。
class ConfigAuthDialog extends StatefulWidget {
  const ConfigAuthDialog({
    super.key,
    required this.host,
    this.rejected = false,
    this.initialUsername,
    this.initialPassword,
  });

  /// 需要认证的主机名（不含端口）。
  final String host;

  /// 上一轮输入被服务端拒绝：标题与提示改为「账号或密码错误」。
  final bool rejected;

  /// 回填上次用过的用户名；为空时默认 `guest`。
  final String? initialUsername;

  /// 回填上次用过的密码（明文，仅本机使用）。
  final String? initialPassword;

  @override
  State<ConfigAuthDialog> createState() => _ConfigAuthDialogState();
}

class _ConfigAuthDialogState extends State<ConfigAuthDialog> {
  late final TextEditingController _username;
  late final TextEditingController _password;
  bool _obscurePassword = true;
  String? _usernameError;
  @override
  void initState() {
    super.initState();
    final username = widget.initialUsername?.trim();
    _username = TextEditingController(
      text: (username == null || username.isEmpty) ? 'guest' : username,
    );
    _password = TextEditingController(text: widget.initialPassword ?? '');
  }

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    final username = _username.text.trim();
    if (username.isEmpty) {
      setState(() => _usernameError = '请输入用户名');
      return;
    }
    Navigator.of(context).pop(
      ConfigCredentials(
        host: widget.host,
        username: username,
        password: _password.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CurtainDialog(
      title: widget.rejected ? '账号或密码错误' : '需要账号密码',
      onClose: () => Navigator.of(context).maybePop(),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${widget.host} 返回 401，需要 HTTP 认证。'
            '小雅可用的用户名是 dav 或 guest，密码见 guestpass.txt（默认 guest_Api789）。',
          ),
          const SizedBox(height: AppSpacing.lg),
          TextField(
            controller: _username,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '用户名',
              floatingLabelBehavior: FloatingLabelBehavior.always,
              errorText: _usernameError,
            ),
            onChanged: (text) {
              if (_usernameError != null && text.trim().isNotEmpty) {
                setState(() => _usernameError = null);
              }
            },
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: AppSpacing.lg),
          TextField(
            controller: _password,
            obscureText: _obscurePassword,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            style: TextStyle(
              fontFamily: AppType.monoFamily,
              fontFamilyFallback: AppType.monoFallback,
              color: context.palette.t1,
            ),
            decoration: InputDecoration(
              labelText: '密码',
              floatingLabelBehavior: FloatingLabelBehavior.always,
              suffixIcon: IconButton(
                tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                ),
              ),
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        CurtainButton(
          label: '取消',
          variant: CurtainButtonVariant.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
        CurtainButton(label: '连接', onPressed: _submit),
      ],
    );
  }
}
