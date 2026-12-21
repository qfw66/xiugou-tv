part of 'settings_page.dart';

/// 设置页「网盘登录」分区：统一管理 11 项网盘/账号与挂载直链，供导入的源自动复用。
class CloudAccountsPanel extends StatefulWidget {
  const CloudAccountsPanel({
    super.key,
    required this.repository,
  });

  final CloudDriveRepository repository;

  @override
  State<CloudAccountsPanel> createState() => _CloudAccountsPanelState();
}

class _CloudAccountsPanelState extends State<CloudAccountsPanel> {
  final Set<CloudDriveProvider> _verifying = {};
  String? _bannerMessage;
  bool _bannerError = false;

  CloudDriveRepository get _repo => widget.repository;

  void _setMessage(String text, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _bannerMessage = text;
      _bannerError = error;
    });
  }

  Future<void> _openQrLogin(CloudDriveProvider provider) async {
    final result = await showAppDialog<_QrDialogOutcome>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CloudQrLoginDialog(
        provider: provider,
        authService: _repo.authService,
      ),
    );
    if (!mounted || result == null) return;
    if (result.fallbackToManual) {
      await _openManualDialog(provider);
      return;
    }
    if (result.credential case final credential?) {
      try {
        await _repo.saveCredential(credential);
        _setMessage('${provider.fullName}扫码登录成功，已同步至站源服务');
      } catch (error) {
        _setMessage('$error', error: true);
      }
    }
  }

  Future<void> _openPasswordLogin(CloudDriveProvider provider) async {
    final credential = await showAppDialog<CloudDriveCredential>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CloudPasswordLoginDialog(
        provider: provider,
        existing: _repo.credentialOf(provider),
        authService: _repo.authService,
      ),
    );
    if (!mounted || credential == null) return;
    try {
      await _repo.saveCredential(credential);
      _setMessage('${provider.fullName}登录成功，已同步至站源服务');
    } catch (error) {
      _setMessage('$error', error: true);
    }
  }

  Future<void> _openManualDialog(CloudDriveProvider provider) async {
    final result = await showAppDialog<_ManualCredentialOutcome>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CloudManualCredentialDialog(
        provider: provider,
        existing: _repo.credentialOf(provider),
      ),
    );
    if (!mounted || result == null) return;
    try {
      await _repo.saveCredential(result.credential, verify: result.verify);
      final saved = _repo.credentialOf(provider);
      if (result.verify && saved.verified == false) {
        _setMessage(
          '${provider.fullName}凭据已保存，但校验未通过：${saved.statusMessage ?? ''}',
          error: true,
        );
      } else {
        _setMessage(
          saved.statusMessage?.isNotEmpty == true
              ? '${saved.statusMessage}，已同步至站源服务'
              : '${provider.fullName}凭据已保存并同步至站源服务',
        );
      }
    } catch (error) {
      _setMessage('$error', error: true);
    }
  }

  Future<void> _openMountDialog() async {
    final result = await showAppDialog<_ManualCredentialOutcome>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CloudMountConfigDialog(
        existing: _repo.credentialOf(CloudDriveProvider.mount),
        authService: _repo.authService,
      ),
    );
    if (!mounted || result == null) return;
    try {
      await _repo.saveCredential(result.credential, verify: result.verify);
      final saved = _repo.credentialOf(CloudDriveProvider.mount);
      if (result.verify && saved.verified == false) {
        _setMessage(
          '挂载直链已保存，但连通测试未通过：${saved.statusMessage ?? ''}',
          error: true,
        );
      } else {
        _setMessage('挂载直链已保存并同步至站源服务');
      }
    } catch (error) {
      _setMessage('$error', error: true);
    }
  }

  Future<void> _verify(CloudDriveProvider provider) async {
    if (_verifying.contains(provider)) return;
    setState(() => _verifying.add(provider));
    try {
      final result = await _repo.verifyProvider(provider);
      _setMessage(result.message, error: !result.valid);
    } catch (error) {
      _setMessage('$error', error: true);
    } finally {
      if (mounted) setState(() => _verifying.remove(provider));
    }
  }

  Future<void> _remove(CloudDriveProvider provider) async {
    final confirmed = await confirmCurtainAction(
      context: context,
      title: provider.isMount ? '清除挂载直链配置' : '退出 ${provider.fullName}',
      message: provider.isMount
          ? '清除后将移除本机保存的 AList / OpenList / WebDAV 地址与凭据。'
          : '退出后将清除本机保存的 ${provider.fullName} Cookie 与同步状态，不影响源配置内自带的凭据。',
      confirmLabel: provider.isMount ? '清除' : '退出登录',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await _repo.removeCredential(provider);
      _setMessage(
        provider.isMount ? '已清除挂载直链配置' : '已退出 ${provider.fullName}',
      );
    } catch (error) {
      _setMessage('$error', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _repo,
      builder: (context, _) {
        final p = context.palette;
        final configured = _repo.configuredCount;
        final total = CloudDriveProvider.values.length;
        return _PanelScaffold(
          title: '网盘登录',
          subtitle:
              '统一登录常用网盘、账号与挂载直链。导入的源未自带 Cookie 时将自动复用这里的登录态；源自带凭据优先。凭据仅通过系统加密保存在本机。',
          sourceSection: true,
          actions: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: p.s2,
                borderRadius: BorderRadius.circular(AppRadii.pill),
                border: Border.all(color: p.line),
              ),
              child: Text(
                '已登录 $configured / $total',
                key: const ValueKey('cloud-accounts-summary'),
                style: TextStyle(
                  fontSize: AppType.caption,
                  color: p.t2,
                  fontFeatures: AppType.numbers,
                ),
              ),
            ),
          ],
          children: [
            if (_repo.loadError case final loadError?)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: _CloudStatusBanner(
                  message: loadError,
                  isError: true,
                ),
              ),
            if (_bannerMessage case final message?)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: _CloudStatusBanner(
                  message: message,
                  isError: _bannerError,
                ),
              ),
            LayoutBuilder(
              builder: (context, constraints) {
                final twoColumns = constraints.maxWidth >= 680;
                const spacing = 12.0;
                final cardWidth = twoColumns
                    ? (constraints.maxWidth - spacing) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final provider in CloudDriveProvider.values)
                      SizedBox(
                        width: cardWidth,
                        child: _buildAccountCard(
                          context,
                          provider,
                          _repo.credentialOf(provider),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildAccountCard(
    BuildContext context,
    CloudDriveProvider provider,
    CloudDriveCredential credential,
  ) {
    final p = context.palette;
    final configured = credential.isConfigured;
    final verifying = _verifying.contains(provider);
    final statusColor = !configured
        ? p.t3
        : credential.verified == false
        ? p.warning
        : p.success;
    final statusLabel = !configured
        ? '未登录'
        : credential.verified == false
        ? '需检查'
        : provider.isMount
        ? '已配置'
        : '已登录';

    final searchLabels = <String>[
      provider.label,
      provider.fullName,
      '网盘',
      'Cookie',
      if (provider.isMount) ...['AList', 'OpenList', 'WebDAV', '挂载直链'],
      if (provider.supportsQrLogin) '扫码登录',
    ];

    return SettingsSearchTarget(
      title: provider.fullName,
      description: provider.description,
      labels: searchLabels,
      child: Container(
        key: ValueKey('cloud-account-card-${provider.id}'),
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: context.isGlass ? GlassTokens.wash(context) : p.s1,
          borderRadius: BorderRadius.circular(
            context.isGlass ? 16 : AppRadii.md,
          ),
          border: Border.all(color: p.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  _providerIcon(provider),
                  size: 20,
                  color: configured ? p.ink : p.t2,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    provider.label,
                    style: TextStyle(
                      fontSize: AppType.body,
                      fontWeight: FontWeight.w600,
                      color: p.t1,
                    ),
                  ),
                ),
                Container(
                  key: ValueKey('cloud-account-status-${provider.id}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: AppType.caption,
                      color: statusColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              configured ? credential.displaySummary : provider.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppType.caption,
                color: configured ? p.t2 : p.t3,
                height: 1.4,
              ),
            ),
            if (configured &&
                credential.statusMessage != null &&
                credential.statusMessage!.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                credential.statusMessage!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppType.caption,
                  color: credential.verified == false ? p.warning : p.t3,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (provider.isMount)
                  CurtainButton(
                    key: ValueKey('cloud-account-mount-${provider.id}'),
                    size: CurtainButtonSize.small,
                    variant: configured
                        ? CurtainButtonVariant.secondary
                        : CurtainButtonVariant.primary,
                    label: configured ? '编辑挂载' : '配置挂载',
                    onPressed: _openMountDialog,
                  )
                else ...[
                  if (provider.supportsQrLogin)
                    CurtainButton(
                      key: ValueKey('cloud-account-qr-${provider.id}'),
                      size: CurtainButtonSize.small,
                      variant: configured
                          ? CurtainButtonVariant.secondary
                          : CurtainButtonVariant.primary,
                      label: '扫码登录',
                      onPressed: () => _openQrLogin(provider),
                    ),
                  if (provider.supportsPasswordLogin)
                    CurtainButton(
                      key: ValueKey('cloud-account-pwd-${provider.id}'),
                      size: CurtainButtonSize.small,
                      variant: configured
                          ? CurtainButtonVariant.secondary
                          : CurtainButtonVariant.primary,
                      label: '账号登录',
                      onPressed: () => _openPasswordLogin(provider),
                    ),
                  CurtainButton(
                    key: ValueKey('cloud-account-manual-${provider.id}'),
                    size: CurtainButtonSize.small,
                    variant:
                        (!provider.supportsQrLogin &&
                            !provider.supportsPasswordLogin &&
                            !configured)
                        ? CurtainButtonVariant.primary
                        : CurtainButtonVariant.secondary,
                    label: provider.supportsTokenField
                        ? 'Cookie / Token'
                        : '手动 Cookie',
                    onPressed: () => _openManualDialog(provider),
                  ),
                ],
                if (configured) ...[
                  CurtainButton(
                    key: ValueKey('cloud-account-verify-${provider.id}'),
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.text,
                    label: verifying
                        ? '校验中…'
                        : (provider.isMount ? '测试连接' : '验证'),
                    onPressed: verifying ? null : () => _verify(provider),
                  ),
                  CurtainButton(
                    key: ValueKey('cloud-account-logout-${provider.id}'),
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.text,
                    label: provider.isMount ? '清除' : '退出',
                    onPressed: verifying ? null : () => _remove(provider),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  IconData _providerIcon(CloudDriveProvider provider) => switch (provider) {
    CloudDriveProvider.quark => Icons.cloud_outlined,
    CloudDriveProvider.uc => Icons.cloud_circle_outlined,
    CloudDriveProvider.baidu => Icons.cloud_queue_rounded,
    CloudDriveProvider.p115 => Icons.storage_rounded,
    CloudDriveProvider.bilibili => Icons.ondemand_video_rounded,
    CloudDriveProvider.xunlei => Icons.bolt_rounded,
    CloudDriveProvider.guangya => Icons.folder_shared_outlined,
    CloudDriveProvider.tianyi => Icons.cloud_upload_outlined,
    CloudDriveProvider.p123 => Icons.drive_file_move_outlined,
    CloudDriveProvider.yun139 => Icons.cell_tower_rounded,
    CloudDriveProvider.mount => Icons.link_rounded,
  };
}

class _CloudStatusBanner extends StatelessWidget {
  const _CloudStatusBanner({required this.message, required this.isError});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final accent = isError ? p.warning : p.success;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.warning_amber_rounded : Icons.check_circle_outline,
            size: 16,
            color: accent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: AppType.label, color: p.t1),
            ),
          ),
        ],
      ),
    );
  }
}

class _QrDialogOutcome {
  const _QrDialogOutcome({this.credential, this.fallbackToManual = false});

  final CloudDriveCredential? credential;
  final bool fallbackToManual;
}

class _CloudQrLoginDialog extends StatefulWidget {
  const _CloudQrLoginDialog({
    required this.provider,
    required this.authService,
  });

  final CloudDriveProvider provider;
  final CloudDriveAuthService authService;

  @override
  State<_CloudQrLoginDialog> createState() => _CloudQrLoginDialogState();
}

class _CloudQrLoginDialogState extends State<_CloudQrLoginDialog> {
  CloudQrSession? _session;
  Timer? _pollTimer;
  bool _loading = true;
  bool _polling = false;
  bool _expired = false;
  String _statusText = '正在获取二维码…';

  @override
  void initState() {
    super.initState();
    unawaited(_loadQr());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadQr() async {
    _pollTimer?.cancel();
    setState(() {
      _loading = true;
      _expired = false;
      _session = null;
      _statusText = '正在获取${widget.provider.fullName}二维码…';
    });
    try {
      final session = await widget.authService.startQrLogin(widget.provider);
      if (!mounted) return;
      setState(() {
        _session = session;
        _loading = false;
        _statusText = session.hint.isEmpty ? '请打开对应手机 App 扫码登录' : session.hint;
      });
      _pollTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => unawaited(_poll()),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _expired = true;
        _statusText = '$error';
      });
    }
  }

  Future<void> _poll() async {
    final session = _session;
    if (session == null || _polling || !mounted) return;
    _polling = true;
    try {
      final result = await widget.authService.pollQrLogin(session);
      if (!mounted) return;
      switch (result.status) {
        case CloudQrPollStatus.waiting:
        case CloudQrPollStatus.scanned:
          if (result.message.isNotEmpty) {
            setState(() => _statusText = result.message);
          }
        case CloudQrPollStatus.expired:
        case CloudQrPollStatus.failed:
          _pollTimer?.cancel();
          setState(() {
            _expired = true;
            _statusText = result.message.isNotEmpty
                ? result.message
                : '二维码已失效，请刷新或改用手动 Cookie';
          });
        case CloudQrPollStatus.confirmed:
          _pollTimer?.cancel();
          Navigator.of(
            context,
          ).pop(_QrDialogOutcome(credential: result.credential));
      }
    } catch (_) {
      // 单次网络抖动忽略，下个周期继续轮询
    } finally {
      _polling = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return CurtainDialogSurface(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${widget.provider.fullName}扫码登录',
                      style: TextStyle(
                        fontSize: AppType.heading,
                        fontWeight: FontWeight.w600,
                        color: p.t1,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              if (_loading)
                const SizedBox(
                  height: 232,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_session != null)
                Stack(
                  alignment: Alignment.center,
                  children: [
                    QrCodeView(
                      key: ValueKey('cloud-qr-${widget.provider.id}'),
                      data: _session!.qrContent,
                      imageUrl: _session!.qrImageUrl,
                      imageHeaders: _session!.qrImageHeaders.isEmpty
                          ? null
                          : _session!.qrImageHeaders,
                      size: 232,
                    ),
                    if (_expired)
                      Container(
                        width: 232,
                        height: 232,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Center(
                          child: CurtainButton(
                            size: CurtainButtonSize.small,
                            variant: CurtainButtonVariant.primary,
                            label: '刷新二维码',
                            onPressed: _loadQr,
                          ),
                        ),
                      ),
                  ],
                )
              else
                Container(
                  width: 216,
                  height: 160,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: p.s2,
                    borderRadius: BorderRadius.circular(AppRadii.md),
                    border: Border.all(color: p.line),
                  ),
                  child: Icon(
                    Icons.qr_code_2_rounded,
                    size: 48,
                    color: p.t3,
                  ),
                ),
              const SizedBox(height: AppSpacing.md),
              Text(
                _statusText,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppType.label,
                  color: _expired ? p.warning : p.t2,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  CurtainButton(
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.text,
                    label: '改用手动 Cookie',
                    onPressed: () => Navigator.of(
                      context,
                    ).pop(const _QrDialogOutcome(fallbackToManual: true)),
                  ),
                  const SizedBox(width: 8),
                  CurtainButton(
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.secondary,
                    label: '刷新二维码',
                    onPressed: _loading ? null : _loadQr,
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

class _CloudPasswordLoginDialog extends StatefulWidget {
  const _CloudPasswordLoginDialog({
    required this.provider,
    required this.existing,
    required this.authService,
  });

  final CloudDriveProvider provider;
  final CloudDriveCredential existing;
  final CloudDriveAuthService authService;

  @override
  State<_CloudPasswordLoginDialog> createState() =>
      _CloudPasswordLoginDialogState();
}

class _CloudPasswordLoginDialogState extends State<_CloudPasswordLoginDialog> {
  late final _passportController = TextEditingController(
    text: widget.existing.username,
  );
  final _passwordController = TextEditingController();
  bool _obscure = true;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _passportController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final credential = await widget.authService.login123WithPassword(
        passport: _passportController.text,
        password: _passwordController.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(credential);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return CurtainDialogSurface(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${widget.provider.fullName}账号登录',
                style: TextStyle(
                  fontSize: AppType.heading,
                  fontWeight: FontWeight.w600,
                  color: p.t1,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '登录成功后仅加密保存获取到的授权 Token，不会明文展示密码。',
                style: TextStyle(fontSize: AppType.caption, color: p.t3),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _passportController,
                decoration: const InputDecoration(
                  labelText: '手机号或邮箱',
                  hintText: '输入 123 云盘账号',
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _passwordController,
                obscureText: _obscure,
                decoration: InputDecoration(
                  labelText: '密码',
                  suffixIcon: IconButton(
                    tooltip: _obscure ? '显示密码' : '隐藏密码',
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
                onSubmitted: (_) => _submit(),
              ),
              if (_error case final error?) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  error,
                  style: TextStyle(fontSize: AppType.caption, color: p.danger),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  CurtainButton(
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.text,
                    label: '取消',
                    onPressed: _submitting
                        ? null
                        : () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 8),
                  CurtainButton(
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.primary,
                    label: _submitting ? '登录中…' : '登录',
                    onPressed: _submitting ? null : _submit,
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

class _ManualCredentialOutcome {
  const _ManualCredentialOutcome({
    required this.credential,
    required this.verify,
  });

  final CloudDriveCredential credential;
  final bool verify;
}

class _CloudManualCredentialDialog extends StatefulWidget {
  const _CloudManualCredentialDialog({
    required this.provider,
    required this.existing,
  });

  final CloudDriveProvider provider;
  final CloudDriveCredential existing;

  @override
  State<_CloudManualCredentialDialog> createState() =>
      _CloudManualCredentialDialogState();
}

class _CloudManualCredentialDialogState
    extends State<_CloudManualCredentialDialog> {
  late final _cookieController = TextEditingController(
    text: widget.existing.cookie,
  );
  late final _tokenController = TextEditingController(
    text: widget.existing.token,
  );
  String? _error;

  @override
  void dispose() {
    _cookieController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  void _submit({required bool verify}) {
    final rawCookie = normalizeCookieHeader(_cookieController.text);
    final rawToken = _tokenController.text.trim();
    if (rawCookie.isEmpty && rawToken.isEmpty) {
      setState(() => _error = '请填写 Cookie 或 Token');
      return;
    }
    Navigator.of(context).pop(
      _ManualCredentialOutcome(
        verify: verify,
        credential: widget.existing.copyWith(
          cookie: rawCookie,
          token: rawToken,
          clearVerified: true,
          clearStatusMessage: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return CurtainDialogSurface(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${widget.provider.fullName}手动凭据',
                style: TextStyle(
                  fontSize: AppType.heading,
                  fontWeight: FontWeight.w600,
                  color: p.t1,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                widget.provider.description,
                style: TextStyle(fontSize: AppType.caption, color: p.t3),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: ValueKey('cloud-cookie-input-${widget.provider.id}'),
                controller: _cookieController,
                maxLines: 4,
                minLines: 2,
                decoration: InputDecoration(
                  labelText: 'Cookie',
                  hintText: widget.provider.cookieHint,
                ),
              ),
              if (widget.provider.supportsTokenField) ...[
                const SizedBox(height: AppSpacing.md),
                TextField(
                  key: ValueKey('cloud-token-input-${widget.provider.id}'),
                  controller: _tokenController,
                  maxLines: 2,
                  minLines: 1,
                  decoration: InputDecoration(
                    labelText: 'Token / Authorization',
                    hintText: widget.provider.tokenHint,
                  ),
                ),
              ],
              if (_error case final error?) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  error,
                  style: TextStyle(fontSize: AppType.caption, color: p.danger),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  CurtainButton(
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.text,
                    label: '取消',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 8),
                  CurtainButton(
                    key: ValueKey('cloud-save-only-${widget.provider.id}'),
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.secondary,
                    label: '仅保存',
                    onPressed: () => _submit(verify: false),
                  ),
                  const SizedBox(width: 8),
                  CurtainButton(
                    key: ValueKey('cloud-save-verify-${widget.provider.id}'),
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.primary,
                    label: '保存并验证',
                    onPressed: () => _submit(verify: true),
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

class _CloudMountConfigDialog extends StatefulWidget {
  const _CloudMountConfigDialog({
    required this.existing,
    required this.authService,
  });

  final CloudDriveCredential existing;
  final CloudDriveAuthService authService;

  @override
  State<_CloudMountConfigDialog> createState() =>
      _CloudMountConfigDialogState();
}

class _CloudMountConfigDialogState extends State<_CloudMountConfigDialog> {
  late MountProtocol _protocol = widget.existing.mountProtocol;
  late final _urlController = TextEditingController(
    text: widget.existing.mountUrl,
  );
  late final _tokenController = TextEditingController(
    text: widget.existing.token,
  );
  late final _userController = TextEditingController(
    text: widget.existing.username,
  );
  late final _passController = TextEditingController(
    text: widget.existing.password,
  );
  bool _obscurePass = true;
  bool _testing = false;
  String? _status;
  bool _statusError = false;

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    _userController.dispose();
    _passController.dispose();
    super.dispose();
  }

  CloudDriveCredential? _buildDraft() {
    final url = _urlController.text.trim();
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.isScheme('http') || uri.isScheme('https')) ||
        uri.host.isEmpty) {
      setState(() {
        _status = '请输入以 http:// 或 https:// 开头的有效服务地址';
        _statusError = true;
      });
      return null;
    }
    return widget.existing.copyWith(
      mountProtocol: _protocol,
      mountUrl: url,
      token: _tokenController.text.trim(),
      username: _userController.text.trim(),
      password: _passController.text,
      clearVerified: true,
      clearStatusMessage: true,
    );
  }

  Future<void> _testConnection() async {
    final draft = _buildDraft();
    if (draft == null || _testing) return;
    setState(() {
      _testing = true;
      _status = '正在测试连接…';
      _statusError = false;
    });
    final res = await widget.authService.verifyCredential(draft);
    if (!mounted) return;
    if (res.updatedToken != null && res.updatedToken!.isNotEmpty) {
      _tokenController.text = res.updatedToken!;
    }
    setState(() {
      _testing = false;
      _status = res.message;
      _statusError = !res.valid;
    });
  }

  void _save({required bool verify}) {
    final draft = _buildDraft();
    if (draft == null) return;
    Navigator.of(
      context,
    ).pop(_ManualCredentialOutcome(credential: draft, verify: verify));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return CurtainDialogSurface(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '配置挂载直链（AList / OpenList / WebDAV）',
                style: TextStyle(
                  fontSize: AppType.heading,
                  fontWeight: FontWeight.w600,
                  color: p.t1,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: 8,
                children: [
                  for (final protocol in MountProtocol.values)
                    ChoiceChip(
                      key: ValueKey('cloud-mount-proto-${protocol.id}'),
                      label: Text(protocol.label),
                      selected: _protocol == protocol,
                      onSelected: (_) => setState(() => _protocol = protocol),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey('cloud-mount-url-input'),
                controller: _urlController,
                decoration: InputDecoration(
                  labelText: '${_protocol.label} 地址',
                  hintText: _protocol == MountProtocol.webdav
                      ? 'https://example.com/dav/'
                      : 'http://127.0.0.1:5244',
                ),
              ),
              if (_protocol != MountProtocol.webdav) ...[
                const SizedBox(height: AppSpacing.md),
                TextField(
                  key: const ValueKey('cloud-mount-token-input'),
                  controller: _tokenController,
                  decoration: const InputDecoration(
                    labelText: '令牌（Token，可选）',
                    hintText: '填写 AList / OpenList Token，或下方填账密自动登录',
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('cloud-mount-user-input'),
                      controller: _userController,
                      decoration: const InputDecoration(
                        labelText: '用户名（可选）',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('cloud-mount-pass-input'),
                      controller: _passController,
                      obscureText: _obscurePass,
                      decoration: InputDecoration(
                        labelText: '密码（可选）',
                        suffixIcon: IconButton(
                          tooltip: _obscurePass ? '显示密码' : '隐藏密码',
                          icon: Icon(
                            _obscurePass
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            size: 18,
                          ),
                          onPressed: () =>
                              setState(() => _obscurePass = !_obscurePass),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (_status case final status?) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  status,
                  style: TextStyle(
                    fontSize: AppType.caption,
                    color: _statusError ? p.danger : p.success,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  CurtainButton(
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.text,
                    label: '取消',
                    onPressed: _testing
                        ? null
                        : () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 8),
                  CurtainButton(
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.secondary,
                    label: _testing ? '测试中…' : '测试连接',
                    onPressed: _testing ? null : _testConnection,
                  ),
                  const SizedBox(width: 8),
                  CurtainButton(
                    key: const ValueKey('cloud-mount-save'),
                    size: CurtainButtonSize.small,
                    variant: CurtainButtonVariant.primary,
                    label: '保存',
                    onPressed: _testing ? null : () => _save(verify: false),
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
