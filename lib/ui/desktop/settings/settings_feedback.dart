part of 'settings_page.dart';

class _SettingsSaveStatus extends StatefulWidget {
  const _SettingsSaveStatus({
    super.key,
    required this.repository,
    required this.configRepository,
  });

  final SettingsRepository repository;
  final ConfigRepository configRepository;

  @override
  State<_SettingsSaveStatus> createState() => _SettingsSaveStatusState();
}

class _SettingsSaveStatusState extends State<_SettingsSaveStatus> {
  late final _stream = widget.repository.saveStateStream;

  Widget? _homeSiteStatus() {
    final repository = widget.configRepository;
    final readError = repository.homeSiteReadError;
    final saveError = repository.homeSiteSaveError;
    final saving = repository.isSavingHomeSite;
    if (readError != null) {
      return _SettingsStatusMessage(
        readError,
        actionLabel: '重新读取首页站源',
        onAction: () =>
            unawaited(_saveWithStatus(repository.reloadHomeSitePreferences())),
      );
    }
    if (saveError != null) {
      return _SettingsStatusMessage(
        saveError,
        actionLabel: '重试保存首页站源',
        onAction: saving
            ? null
            : () => unawaited(_saveWithStatus(repository.retryHomeSiteSave())),
      );
    }
    return saving ? const _SettingsStatusMessage('正在保存首页站源…') : null;
  }

  Widget? _settingsStatus(SettingsSaveState state) {
    if (!state.hasFailure) {
      return state.isSaving ? const _SettingsStatusMessage('正在保存设置…') : null;
    }
    final targets = state.failedTargets;
    final names = [
      if (targets.contains(SettingsSaveTarget.player)) '播放器设置',
      if (targets.contains(SettingsSaveTarget.sources)) '配置源历史',
      if (targets.contains(SettingsSaveTarget.startup)) '启动偏好',
      if (targets.contains(SettingsSaveTarget.search)) '搜索设置',
      if (targets.contains(SettingsSaveTarget.history)) '历史记录数量',
      if (targets.contains(SettingsSaveTarget.selfCheck)) '自检偏好',
      if (targets.contains(SettingsSaveTarget.playSkip)) '片头片尾',
      if (targets.contains(SettingsSaveTarget.appearance)) '外观',
      if (targets.contains(SettingsSaveTarget.network)) '网络偏好',
      if (targets.contains(SettingsSaveTarget.desktopControls)) '桌面控制',
    ].join('、');
    final sourceFailure = targets.contains(SettingsSaveTarget.sources);
    final onlySources = sourceFailure && targets.length == 1;
    final failure = dataRestorePendingRestart
        ? '$names 未保存：数据已恢复，请重启应用后再修改（本次修改不会写入磁盘）。'
        : onlySources
        ? '配置源历史保存失败，已保留原记录。请在源管理中重新提交修改。'
        : sourceFailure
        ? '$names 保存失败。源历史保留原记录，请重新提交源管理操作；其他设置可重试保存。'
        : targets.length == 1 && targets.contains(SettingsSaveTarget.network)
        ? '网络偏好保存失败，仍使用上次保存的设置。'
        : '$names 尚未保存到磁盘，修改暂留本次会话。';
    return _SettingsStatusMessage(
      failure,
      actionLabel: onlySources ? '检查存储' : '重试保存',
      onAction: state.isSaving
          ? null
          : () => unawaited(
              _saveWithStatus(widget.repository.retryFailedSaves()),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textSize = MediaQuery.textScalerOf(context).scale(AppType.body);
    // Keep the viewport and its anchors stable when a save starts or fails.
    return SizedBox(
      height: (textSize * 2.5 + AppSpacing.sm).clamp(44.0, double.infinity),
      child: StreamBuilder<SettingsSaveState>(
        stream: _stream,
        initialData: widget.repository.saveState,
        builder: (context, snapshot) => StreamBuilder<void>(
          stream: widget.configRepository.homeSitePreferencesStream,
          builder: (context, _) {
            final status = [
              ?_settingsStatus(snapshot.data ?? widget.repository.saveState),
              ?_homeSiteStatus(),
            ];
            if (status.isEmpty) return const SizedBox.shrink();
            return DecoratedBox(
              decoration: BoxDecoration(
                color: context.palette.s1,
                border: Border(top: BorderSide(color: context.palette.line)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Row(
                  children: [
                    for (final message in status) Expanded(child: message),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SettingsStatusMessage extends StatelessWidget {
  const _SettingsStatusMessage(this.message, {this.actionLabel, this.onAction});

  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final p = context.palette;
      final label = actionLabel;
      final textSize = MediaQuery.textScalerOf(context).scale(AppType.body);
      return Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Tooltip(
                message: message,
                excludeFromSemantics: true,
                child: Text(
                  message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppType.body,
                    color: label == null ? p.t2 : p.warning,
                  ),
                ),
              ),
            ),
          ),
          if (label != null)
            FocusOutline(
              color: p.focus,
              child: constraints.maxWidth >= 22 * textSize
                  ? TextButton(onPressed: onAction, child: Text(label))
                  : IconButton(
                      tooltip: label,
                      onPressed: onAction,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
            ),
        ],
      );
    },
  );
}

Future<void> _saveWithStatus(Future<void> save) async {
  try {
    await save;
  } catch (_) {
    // 仓库保留失败状态，UI 统一通过状态栏反馈，而非抛出未处理异常。
  }
}

String _desktopNativeDetails(int? code, String? message) =>
    [if (code != null) '错误码 $code', if (message != null) message].join(' · ');

String _desktopControlLabel(DesktopControlAction action) => switch (action) {
  DesktopControlAction.playPause => '播放 / 暂停',
  DesktopControlAction.previousEpisode => '上一集',
  DesktopControlAction.nextEpisode => '下一集',
  DesktopControlAction.toggleWindow => '显示 / 隐藏窗口',
};

class _DesktopControlsReadFailure extends StatelessWidget {
  const _DesktopControlsReadFailure({
    required this.repository,
    required this.reloadKey,
  });
  final SettingsRepository repository;
  final Key reloadKey;

  @override
  Widget build(BuildContext context) => SettingsRow(
    title: '桌面控制读取失败',
    description: '原文件已保留；修复文件后重新读取，当前不可修改或覆盖。',
    descriptionColor: context.palette.warning,
    trailing: TextButton(
      key: reloadKey,
      onPressed: () => unawaited(
        _saveWithStatus(repository.reloadDesktopControlsPreferences()),
      ),
      child: const Text('重新读取桌面控制'),
    ),
  );
}
