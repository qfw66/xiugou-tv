part of 'settings_page.dart';

/// 版本与更新、项目链接、错误日志、重置和互动彩蛋。
class AboutPanel extends StatefulWidget {
  /// 播放引擎（保留参数：宿主仍会传入；新版关于页不再展示引擎信息）
  final PlayerEngine? playerEngine;

  /// 更新相关行的构造器（宿主注入，保持设置页与更新控制器解耦）。
  /// 参数是要插在「当前版本」与「自动检查」之间的构建信息。
  /// 为空时（测试 / 未接入更新）只显示静态版本号。
  final Widget Function(Widget buildInfo)? updateSection;

  /// 重置所有设置（宿主注入：重置后重启应用）；为空时该行不显示。
  final Future<void> Function()? onResetAll;

  /// 打开外部链接 / 文件（可注入以便测试；缺省调系统默认程序）。
  final Future<bool> Function(String target)? openExternal;

  /// 错误日志（可注入以便测试；缺省 [ErrorLog.instance]）。
  final ErrorLog? errorLog;

  final VoidCallback? onBack;
  final FocusNode? headingFocusNode;
  final bool visible;

  const AboutPanel({
    super.key,
    this.playerEngine,
    this.updateSection,
    this.onResetAll,
    this.openExternal,
    this.errorLog,
    this.onBack,
    this.headingFocusNode,
    this.visible = true,
  });

  static const String sourceCodeUrl = 'https://github.com/qfw66/xiugou-tv';
  static const String issuesUrl = 'https://github.com/qfw66/xiugou-tv/issues';
  static const String telegramUrl = 'https://t.me/+Z-8NGECyhdkzMDVl';
  static const String qqGroupNumber = '906197618';
  static const String qqGroupUrl =
      'http://qm.qq.com/cgi-bin/qm/qr?_wv=1027'
      '&k=VSWhghwvdB4F5lcQIxg3upTLWUxiKM44'
      '&authKey=1uRA6fyah9OH9e9Qd%2BL18uHlDO9m6Kcm0IVHAWPoR9yqXywtRgjC83EItHLe4IkG'
      '&noverify=0&group_code=906197618';

  @override
  State<AboutPanel> createState() => _AboutPanelState();
}

class _AboutPanelState extends State<AboutPanel> {
  double get _contentWidth => context.isGlass ? 640 : 560;
  final _scroll = ScrollController(keepScrollOffset: false);

  String? _version;
  bool _versionFailed = false;
  bool _resetting = false;
  bool _loadingVersion = false;

  ErrorLog get _log => widget.errorLog ?? ErrorLog.instance;

  @override
  void initState() {
    super.initState();
    _loadVersionIfVisible();
  }

  @override
  void didUpdateWidget(AboutPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadVersionIfVisible();
  }

  void _loadVersionIfVisible() {
    if (!widget.visible ||
        _loadingVersion ||
        _version != null ||
        _versionFailed) {
      return;
    }
    _loadingVersion = true;
    unawaited(_load());
  }

  Future<void> _load() async {
    String? version;
    var versionFailed = false;
    try {
      // 版本来自构建注入的 exe 版本资源（package_info_plus 读取），不硬编码
      final info = await PackageInfo.fromPlatform();
      version = info.version;
    } catch (_) {
      versionFailed = true;
    }
    if (!mounted) return;
    setState(() {
      _loadingVersion = false;
      _version = version;
      _versionFailed = versionFailed;
    });
  }

  String get _versionText => _versionFailed ? '读取失败' : (_version ?? '…');

  Future<void> _open(String target) async {
    final open = widget.openExternal ?? _defaultOpen;
    final ok = await open(target);
    if (!ok && mounted) {
      showAppMessage('无法打开：$target', type: AppMessageType.error);
    }
  }

  static Future<bool> _defaultOpen(String target) async {
    try {
      await Process.start('rundll32.exe', [
        'url.dll,FileProtocolHandler',
        target,
      ], mode: ProcessStartMode.detached);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _copyQQGroupNumber() async {
    try {
      await Clipboard.setData(
        const ClipboardData(text: AboutPanel.qqGroupNumber),
      );
      if (mounted) {
        showAppMessage('QQ群号已复制：${AboutPanel.qqGroupNumber}');
      }
    } catch (_) {
      if (mounted) {
        showAppMessage('群号复制失败，请重试', type: AppMessageType.error);
      }
    }
  }

  /// 点击：应用内查看本次运行的错误日志（关闭软件即清空，不落盘）。
  void _openErrorLog() => unawaited(showErrorLogDialog(context, _log));

  Future<void> _confirmReset() async {
    final onResetAll = widget.onResetAll;
    if (onResetAll == null || _resetting) return;
    final confirmed = await confirmSettingsAction(
      context,
      title: '重置所有设置',
      message:
          '将清空修狗TV 的全部数据并恢复到刚安装的状态：所有设置、播放历史、收藏、配置源、直播源、'
          '片头片尾记录、壁纸、本地备份与缓存，以及各站源里的网盘登录状态（需重新扫码）都会被删除，且无法恢复。\n应用随后自动重启。是否继续？',
      confirmLabel: '全部清空并重启',
      confirmKey: const ValueKey('about-reset-confirm'),
    );
    if (!confirmed || !mounted) return;
    setState(() => _resetting = true);
    try {
      await onResetAll();
    } catch (e) {
      if (mounted) showAppMessage('重置失败：$e', type: AppMessageType.error);
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _buildInfo(BuildContext context) {
    final style = TextStyle(
      fontSize: AppType.body,
      color: context.palette.textSub,
      fontFeatures: const [FontFeature.tabularFigures()],
      height: 1.6,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: SelectableText(
        'Build Time: ${BuildInfo.buildTime}\nCommit Hash: ${BuildInfo.commit}',
        key: const ValueKey('about-build-info'),
        style: style,
      ),
    );
  }

  Widget _heading(Widget child) =>
      context.isGlass ? _GlassHeading(child: child) : child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: context.isGlass ? const EdgeInsets.symmetric(horizontal: 16) : const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.sm,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: _contentWidth),
            child: _heading(Row(
              children: [
                if (widget.onBack case final onBack?) ...[
                  FocusOutline(
                    color: context.palette.focus,
                    child: IconButton(
                      key: const ValueKey('settings-about-back'),
                      tooltip: '返回设置',
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: onBack,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                ],
                Expanded(
                  child: _PanelTitle('关于', focusNode: widget.headingFocusNode),
                ),
              ],
            )),
          ),
        ),
      ),
      Expanded(
        child: LayoutBuilder(
          builder: (context, constraints) {
            const inset = AppSpacing.lg;
            final idealSize = constraints.maxWidth < 520 ? 72.0 : 104.0;
            final size = (constraints.biggest.shortestSide - 2 * inset).clamp(
              0.0,
              idealSize,
            );
            final gutter = inset + size + AppSpacing.sm;
            final fitsBesideContent =
                constraints.maxWidth >= _contentWidth + 2 * gutter;
            // Reserve real space, not just scroll padding: no row can scroll
            // behind the dog and lose its pointer target on a narrow window.
            final reserveBottom =
                !fitsBesideContent && constraints.maxHeight >= gutter + 124;
            return Stack(
              fit: StackFit.expand,
              children: [
                Padding(
                  padding: EdgeInsets.only(
                    right: !fitsBesideContent && !reserveBottom ? gutter : 0,
                    bottom: reserveBottom ? gutter : 0,
                  ),
                  child: _SettingsScrollbar(
                    controller: _scroll,
                    child: SingleChildScrollView(
                      key: const ValueKey('settings-about-scroll'),
                      controller: _scroll,
                      primary: false,
                      padding: const EdgeInsets.fromLTRB(
                        inset,
                        AppSpacing.sm,
                        inset,
                        AppSpacing.xl,
                      ),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: _contentWidth,
                          ),
                          child: _buildContent(context),
                        ),
                      ),
                    ),
                  ),
                ),
                if (widget.visible && size > 0)
                  Positioned(
                    right: inset,
                    bottom: inset,
                    width: size,
                    height: size,
                    child: const AboutEasterEgg(),
                  ),
              ],
            );
          },
        ),
      ),
    ],
  );

  Widget _buildContent(BuildContext context) {
    final palette = context.palette;
    final buildInfo = _buildInfo(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: context.isGlass
              ? GlassTokens.decoration(context)
              : BoxDecoration(
                  color: palette.s1,
                  border: Border.all(color: palette.line),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
          child: Padding(
            padding: EdgeInsets.all(context.isGlass ? (SettingsPane.narrow(context) ? 12 : 20) : AppSpacing.xl),
            child: Row(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: context.isGlass ? GlassTokens.wash(context) : palette.s2,
                    border: Border.all(color: palette.lineStrong),
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Image.asset(appIconAsset, excludeFromSemantics: true),
                ),
                const SizedBox(width: AppSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '修狗TV',
                        style: TextStyle(
                          fontSize: context.isGlass ? 21 : AppType.h2,
                          fontWeight: FontWeight.w600,
                          color: palette.t1,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        Theme.of(context).platform == TargetPlatform.macOS
                            ? '面向 macOS 的影视桌面客户端'
                            : '面向 Windows 10/11 的影视桌面客户端',
                        style: TextStyle(
                          fontSize: AppType.label,
                          color: palette.t2,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: context.isGlass ? 15 : AppSpacing.xl),
        SettingsGroup(
          title: '版本与更新',
          children: [
            if (widget.updateSection != null)
              widget.updateSection!(buildInfo)
            else ...[
              AboutLine(
                label: '当前版本',
                trailing: Text(
                  _versionFailed || _version == null
                      ? _versionText
                      : 'v$_versionText',
                  key: const ValueKey('about-version'),
                  style: TextStyle(
                    fontSize: AppType.label,
                    color: palette.t1,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              buildInfo,
            ],
          ],
        ),
        SettingsGroup(
          title: '支持与维护',
          children: [
            AboutLine(
              key: const ValueKey('about-source-code'),
              label: 'Source Code',
              leadingIcon: Icons.code_rounded,
              onTap: () => unawaited(_open(AboutPanel.sourceCodeUrl)),
              trailing: Text(
                'GitHub',
                style: TextStyle(
                  fontSize: AppType.body,
                  color: palette.textSub,
                ),
              ),
              tooltip: AboutPanel.sourceCodeUrl,
            ),
            AboutLine(
              key: const ValueKey('about-issues'),
              label: '问题反馈',
              leadingIcon: Icons.bug_report_outlined,
              onTap: () => unawaited(_open(AboutPanel.issuesUrl)),
              trailing: Text(
                'Issues',
                style: TextStyle(
                  fontSize: AppType.body,
                  color: palette.textSub,
                ),
              ),
              tooltip: AboutPanel.issuesUrl,
            ),
            AboutLine(
              key: const ValueKey('about-telegram'),
              label: 'Telegram 反馈群',
              leadingIcon: Icons.send_rounded,
              onTap: () => unawaited(_open(AboutPanel.telegramUrl)),
              tooltip: AboutPanel.telegramUrl,
            ),
            AboutLine(
              key: const ValueKey('about-qq-group'),
              label: 'QQ 反馈群',
              description: '左键打开群聊，右键复制群号',
              leadingIcon: Icons.groups_outlined,
              onTap: () => unawaited(_open(AboutPanel.qqGroupUrl)),
              onSecondaryTap: () => unawaited(_copyQQGroupNumber()),
              trailing: Text(
                AboutPanel.qqGroupNumber,
                style: TextStyle(
                  fontSize: AppType.body,
                  color: palette.textSub,
                ),
              ),
              tooltip: '打开 QQ 反馈群；右键复制群号 ${AboutPanel.qqGroupNumber}',
            ),
            SettingsRow(
              title: '错误日志',
              description: '仅记录本次运行，关闭软件后清空。',
              trailing: ListenableBuilder(
                listenable: _log,
                builder: (context, _) => Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.sm,
                  children: [
                    Text(
                      _log.isEmpty ? '无' : '${_log.entries.length} 条',
                      key: const ValueKey('about-error-log-count'),
                      style: TextStyle(
                        fontSize: AppType.body,
                        color: _log.isEmpty ? palette.t2 : palette.warning,
                        fontFeatures: AppType.numbers,
                      ),
                    ),
                    CurtainButton(
                      key: const ValueKey('about-error-log-clear'),
                      label: '清除日志',
                      size: CurtainButtonSize.small,
                      variant: CurtainButtonVariant.text,
                      onPressed: _log.isEmpty
                          ? null
                          : () =>
                                unawaited(confirmClearErrorLog(context, _log)),
                    ),
                    CurtainButton(
                      key: const ValueKey('about-error-log'),
                      label: '查看',
                      size: CurtainButtonSize.small,
                      variant: CurtainButtonVariant.secondary,
                      onPressed: _openErrorLog,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (widget.onResetAll != null)
          SettingsGroup(
            title: '重置',
            children: [
              SettingsRow(
                title: '重置所有设置',
                description: '清空全部数据并恢复到刚安装的状态，应用随后自动重启',
                titleColor: palette.danger,
                trailing: CurtainButton(
                  key: const ValueKey('about-reset-all'),
                  label: '重置…',
                  variant: CurtainButtonVariant.secondary,
                  loading: _resetting,
                  onPressed: _resetting
                      ? null
                      : () => unawaited(_confirmReset()),
                ),
              ),
            ],
          ),
      ],
    );
  }
}
