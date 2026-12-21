import 'dart:async';

import 'package:flutter/material.dart';
import '../../../core/emby/emby_repository.dart';
import '../../../core/settings/models/appearance_preferences.dart';
import '../../../core/settings/settings_repository.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../components/curtain_button.dart';
import '../components/curtain_panels.dart';
import '../dialogs/app_dialog.dart';
import '../settings/settings_group.dart';
import '../settings/settings_search.dart';
class EmbySettingsPanel extends StatefulWidget {
  const EmbySettingsPanel({
    super.key,
    required this.repository,
    required this.onOpen,
    this.settingsRepository,
  });
  final EmbyRepository repository;
  final VoidCallback onOpen;
  final SettingsRepository? settingsRepository;
  @override
  State<EmbySettingsPanel> createState() => _EmbySettingsPanelState();
}

class _EmbySettingsPanelState extends State<EmbySettingsPanel> {
  bool busy = false;
  String? message;
  EmbyRepository get repo => widget.repository;
  Future<void> _run(Future<void> Function() operation) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await operation();
    } catch (e) {
      message = embyMessage(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _login([EmbyAccount? account]) async {
    if (busy) return;
    final result = await showAppDialog<EmbyAccount>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ServerForm(repo, account),
    );
    if (mounted && result != null) {
      setState(
        () => message =
            '${result.name} · ${result.username} · ${repo.status[result.key] ?? '已登录'}',
      );
    }
  }

  Future<void> _remove(EmbyAccount account, bool delete) => _run(() async {
    final confirm = await confirmCurtainAction(
      context: context,
      title: delete ? '删除本机服务器账号' : '退出此账号',
      message:
          '${account.name} · ${account.username}\n'
          '${delete ? '移除此账号的本机登录信息和最近播放记录，不删除服务器上的媒体或进度' : '撤销本机登录，保留服务器地址和本机最近播放记录'}',
      confirmLabel: delete ? '删除' : '退出登录',
      destructive: true,
    );
    if (confirm) await repo.remove(account, delete: delete);
  });
  Widget _row(BuildContext context, EmbyAccount a) {
    final p = context.palette;
    final active = repo.defaultKey == a.key;
    final statusText = a.loggedIn
        ? repo.status[a.key] ?? '已保存登录，尚未测试'
        : '需要重新登录';
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: SettingsGroup(
        title: [
          a.name,
          if (a.version.isNotEmpty) 'v${a.version}',
          if (a.username.isNotEmpty) a.username,
          if (active) '默认',
        ].join(' · '),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                a.address,
                style: TextStyle(
                  color: p.t2,
                  fontSize: AppType.label,
                  fontFamily: AppType.monoFamily,
                  fontFamilyFallback: AppType.monoFallback,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                statusText,
                style: TextStyle(
                  color: a.loggedIn ? p.t3 : p.warning,
                  fontSize: AppType.caption,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  if (a.loggedIn)
                    CurtainButton(
                      size: CurtainButtonSize.small,
                      variant: CurtainButtonVariant.secondary,
                      onPressed: busy
                          ? null
                          : () {
                              repo.select(a.key);
                              widget.onOpen();
                            },
                      label: '打开媒体库',
                    ),
                  if (!a.loggedIn)
                    CurtainButton(
                      size: CurtainButtonSize.small,
                      onPressed: busy ? null : () => _login(a),
                      label: a.userId.isEmpty ? '登录' : '重新登录',
                    ),
                  CurtainButton(
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.secondary,
                    onPressed: busy ? null : () => _run(() => repo.test(a)),
                    label: '测试连接',
                  ),
                  if (!active && a.loggedIn)
                    CurtainButton(
                      size: CurtainButtonSize.small,
                      variant: CurtainButtonVariant.text,
                      onPressed: busy
                          ? null
                          : () => _run(() => repo.makeDefault(a)),
                      label: '设为默认',
                    ),
                  if (a.loggedIn)
                    CurtainButton(
                      size: CurtainButtonSize.small,
                      variant: CurtainButtonVariant.text,
                      onPressed: busy ? null : () => _remove(a, false),
                      label: '退出登录',
                    ),
                  CurtainButton(
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.text,
                    onPressed: busy ? null : () => _remove(a, true),
                    label: '删除服务器',
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: repo,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSearchTarget(
            title: '添加 Emby 服务器',
            description: '登录账号，跨设备继续观看、同步收藏和已看状态',
            labels: const ['媒体库', '服务器', '账号', '继续观看'],
            child: Align(
              alignment: Alignment.centerLeft,
              child: CurtainButton(
                key: const ValueKey('emby-add'),
                onPressed: busy || repo.loading || repo.error != null
                    ? null
                    : _login,
                icon: Icons.add_rounded,
                label: '添加服务器',
              ),
            ),
          ),
          if (busy || repo.loading)
            const Padding(
              padding: EdgeInsets.only(top: AppSpacing.sm),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (repo.error != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: CurtainNotice(
                kind: CurtainNoticeKind.error,
                message: repo.error!,
                actionLabel: '重试读取',
                onAction: repo.reload,
              ),
            ),
          if (message != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  message!,
                  style: TextStyle(color: p.t2, fontSize: AppType.label),
                ),
              ),
            ),
          for (final a in repo.accounts) _row(context, a),
          if (widget.settingsRepository case final settingsRepo?)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.lg),
              child: StreamBuilder<AppearancePreferences>(
                stream: settingsRepo.appearancePreferencesStream,
                initialData: settingsRepo.appearancePreferences,
                builder: (context, snapshot) {
                  final prefs =
                      snapshot.data ?? settingsRepo.appearancePreferences;
                  return SettingsGroup(
                    title: '浏览显示',
                    children: [
                      SettingsSearchTarget(
                        title: '默认展开继续观看',
                        description:
                            '进入 Emby 媒体库时自动展开「继续观看」横条；关闭时默认收起',
                        labels: const ['Emby', '继续观看', '收起', '展开'],
                        child: SettingsRow(
                          title: '默认展开继续观看',
                          description:
                              '进入 Emby 媒体库时自动展开「继续观看」横条；关闭时默认收起',
                          trailing: Switch.adaptive(
                            key: const ValueKey(
                              'setting-emby-continue-expanded',
                            ),
                            value: prefs.embyContinueExpanded,
                            onChanged: (value) => unawaited(
                              settingsRepo.updateAppearancePreferences(
                                settingsRepo.appearancePreferences
                                    .withEmbyContinueExpanded(value),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _ServerForm extends StatefulWidget {
  const _ServerForm(this.repo, this.account);
  final EmbyRepository repo;
  final EmbyAccount? account;
  @override
  State<_ServerForm> createState() => _ServerFormState();
}

class _ServerFormState extends State<_ServerForm> {
  late final address = TextEditingController(text: widget.account?.address);
  late final user = TextEditingController(text: widget.account?.username);
  final password = TextEditingController();
  final focus = FocusNode();
  bool busy = false, obscure = true;
  String? server, error;
  @override
  void dispose() {
    address.dispose();
    user.dispose();
    password.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (server == null) {
        final info = await widget.repo.probe(address.text.trim());
        if (!mounted) return;
        server = [
          textOf(info['ServerName']),
          textOf(info['Version']),
        ].where((e) => e.isNotEmpty).join(' · ');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) focus.requestFocus();
        });
      } else if (user.text.trim().isEmpty) {
        error = '请输入用户名';
      } else {
        final result = await widget.repo.login(
          address.text.trim(),
          user.text,
          password.text,
          replacing: widget.account,
        );
        password.clear();
        if (mounted) Navigator.pop(context, result);
      }
    } catch (e) {
      error = embyMessage(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return PopScope(
      canPop: !busy,
      child: CurtainDialog(
        title: server == null ? '连接 Emby 服务器' : '登录 Emby',
        width: 460,
        onClose: busy ? null : () => Navigator.pop(context),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('emby-address'),
              controller: address,
              enabled: !busy,
              readOnly: server != null || widget.account != null,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => submit(),
              decoration: const InputDecoration(
                labelText: '服务器地址',
                hintText: 'https://media.example.com/emby',
              ),
            ),
            if (address.text.trim().toLowerCase().startsWith('http:'))
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  'HTTP 会明文传输密码和登录凭据，仅在可信局域网内使用',
                  style: TextStyle(color: p.warning, fontSize: AppType.caption),
                ),
              ),
            if (server != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                '已连接 · $server',
                style: TextStyle(color: p.t2, fontSize: AppType.label),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey('emby-username'),
                focusNode: focus,
                controller: user,
                enabled: !busy,
                readOnly: widget.account?.userId.isNotEmpty == true,
                autofillHints: const [AutofillHints.username],
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: '用户名'),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey('emby-password'),
                controller: password,
                enabled: !busy,
                autofillHints: const [AutofillHints.password],
                obscureText: obscure,
                enableSuggestions: false,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                style: TextStyle(
                  fontFamily: AppType.monoFamily,
                  fontFamilyFallback: AppType.monoFallback,
                  color: p.t1,
                ),
                onSubmitted: (_) => submit(),
                decoration: InputDecoration(
                  labelText: '密码',
                  suffixIcon: IconButton(
                    tooltip: obscure ? '显示密码' : '隐藏密码',
                    onPressed: () => setState(() => obscure = !obscure),
                    icon: Icon(
                      obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '登录后在当前本机用户下加密保存账号和访问令牌，不保存密码',
                style: TextStyle(color: p.t3, fontSize: AppType.caption),
              ),
            ],
            if (busy)
              const Padding(
                padding: EdgeInsets.only(top: AppSpacing.sm),
                child: LinearProgressIndicator(minHeight: 2),
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    style: TextStyle(color: p.danger, fontSize: AppType.label),
                  ),
                ),
              ),
          ],
        ),
        actions: [
          if (server != null && widget.account == null)
            CurtainButton(
              variant: CurtainButtonVariant.text,
              onPressed: busy
                  ? null
                  : () => setState(() {
                      server = null;
                      error = null;
                      password.clear();
                    }),
              label: '更改地址',
            ),
          CurtainButton(
            variant: CurtainButtonVariant.secondary,
            onPressed: busy ? null : () => Navigator.pop(context),
            label: '取消',
          ),
          CurtainButton(
            onPressed: busy ? null : submit,
            loading: busy,
            label: server == null ? '下一步' : '登录',
          ),
        ],
      ),
    );
  }
}
