part of 'settings_page.dart';

class _StorageCacheCard extends StatefulWidget {
  final CacheMaintenance maintenance;
  final EpgRepository? epgRepository;

  const _StorageCacheCard({required this.maintenance, this.epgRepository});

  @override
  State<_StorageCacheCard> createState() => _StorageCacheCardState();
}

class _StorageCacheCardState extends State<_StorageCacheCard> {
  Future<CacheInventory>? _future;
  late DataDirectoryStatus _dataStatus;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _dataStatus =
        DataDirectoryManager.status ??
        DataDirectoryStatus(
          activePath: DataDirectoryManager.currentPath,
          defaultPath: DataDirectoryManager.defaultDirectoryPath(),
        );
  }

  void _reload() {
    setState(() {
      _future = widget.maintenance.inspect();
    });
  }

  void _toast(String message, {AppMessageType type = AppMessageType.info}) {
    if (!mounted) return;
    showAppMessage(message, type: type);
  }

  void _clearImages() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    _toast('已清理图片内存缓存', type: AppMessageType.success);
  }

  void _clearEpg() {
    final repository = widget.epgRepository;
    if (repository == null) return;
    repository.clearCache();
    _toast('已清理节目单内存缓存', type: AppMessageType.success);
  }

  Future<void> _changeDataDirectory() async {
    String? path;
    try {
      path = await getDirectoryPath(confirmButtonText: '选择此目录');
    } catch (error) {
      _toast('无法打开目录选择器：$error', type: AppMessageType.error);
      return;
    }
    if (path == null || path.trim().isEmpty) return;
    try {
      final status = await DataDirectoryManager.requestDirectory(path);
      if (!mounted) return;
      setState(() => _dataStatus = status);
      _toast('已安排迁移到 $path；重启应用后生效，旧目录会保留', type: AppMessageType.success);
    } on DataDirectoryException catch (error) {
      _toast(error.message, type: AppMessageType.error);
    } catch (error) {
      _toast('无法切换数据目录：$error', type: AppMessageType.error);
    }
  }

  Future<void> _cancelDataDirectoryChange() async {
    final status = await DataDirectoryManager.cancelPending();
    if (!mounted) return;
    setState(() => _dataStatus = status);
    _toast('已取消数据目录迁移');
  }

  Future<void> _restoreDefaultDataDirectory() async {
    try {
      final status = await DataDirectoryManager.requestDirectory(
        DataDirectoryManager.defaultDirectoryPath(),
      );
      if (!mounted) return;
      setState(() => _dataStatus = status);
      _toast('已安排迁回默认目录；重启应用后生效', type: AppMessageType.success);
    } on DataDirectoryException catch (error) {
      _toast(error.message, type: AppMessageType.error);
    } catch (error) {
      _toast('无法恢复默认目录：$error', type: AppMessageType.error);
    }
  }

  Future<void> _forgetCustomDataDirectory() async {
    final status = await DataDirectoryManager.forgetCustomDirectory();
    if (!mounted) return;
    setState(() => _dataStatus = status);
    _toast('已停用自定义目录，继续使用默认目录', type: AppMessageType.success);
  }

  /// 旧版本数据在 `%APPDATA%/XiugouTV` 时，允许用户主动搬到安装目录下的 `user_data`。
  ///
  /// 走既有的 pending + 启动迁移流程：只复制不删除，失败保留原目录。
  Future<void> _moveToPortableDirectory() async {
    final target = DataDirectoryManager.portableDirectoryPath();
    try {
      final status = await DataDirectoryManager.requestDirectory(target);
      if (!mounted) return;
      setState(() => _dataStatus = status);
      _toast('已安排迁移到 $target；重启应用后生效，旧目录会保留', type: AppMessageType.success);
    } on DataDirectoryException catch (error) {
      _toast(error.message, type: AppMessageType.error);
    } catch (error) {
      _toast('无法迁移到安装目录：$error', type: AppMessageType.error);
    }
  }

  Future<void> _cleanTemp(CacheInventory inventory) async {
    if (_busy) return;
    if (inventory.tempFileCount == 0) {
      _toast('没有可清理的临时文件（只清理超过 24 小时的孤儿副本；写入中的副本会保留）');
      return;
    }
    final confirmed = await confirmSettingsAction(
      context,
      title: '清理临时文件',
      message:
          '将删除 ${inventory.tempFileCount} 个超过 24 小时的写入临时文件'
          '（${_formatBytes(inventory.tempBytes)}）。这些文件是保存过程中断留下的副本，'
          '删除不会影响历史、收藏、设置或配置。是否继续？',
      confirmLabel: '删除 ${inventory.tempFileCount} 个文件',
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    final result = await widget.maintenance.cleanOrphanTempFiles();
    if (!mounted) return;
    setState(() => _busy = false);
    final suffix = result.failed > 0
        ? '；${result.failed} 个文件因占用或权限跳过'
        : (result.skipped > 0 ? '；${result.skipped} 个文件已跳过' : '');
    _toast('已删除 ${result.deleted} 个临时文件$suffix', type: AppMessageType.success);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    const directoryLabel = '数据目录';
    const changeDirectory = '更改目录…';
    const restoreDirectory = '恢复默认目录';
    const directoryDescription =
        '只迁移用户数据（JSON 配置 + 壁纸 + 备份 + 弹幕缓存 + 本地包）；'
        '随包 JRE 与伴随运行时不随数据目录搬家。';
    return SettingsGroup(
      title: '存储与缓存',
      action: CurtainButton(
        key: const ValueKey('cache-refresh'),
        label: '重新盘点',
        icon: Icons.refresh_rounded,
        size: CurtainButtonSize.small,
        variant: CurtainButtonVariant.text,
        onPressed: _busy ? null : _reload,
      ),
      children: [
        SettingsSearchTarget(
          title: directoryLabel,
          description: directoryDescription,
          labels: [
            changeDirectory,
            if (_dataStatus.usesCustom) restoreDirectory,
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: p.s2,
                  borderRadius: BorderRadius.circular(AppRadii.xs),
                  border: Border.all(color: p.line),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm,
                  ),
                  child: Text(
                    '$directoryLabel：${_dataStatus.activePath}',
                    key: const ValueKey('data-dir-path'),
                    style: TextStyle(
                      fontSize: AppType.caption,
                      color: p.t2,
                      fontFeatures: AppType.numbers,
                    ),
                  ),
                ),
              ),
              if (_dataStatus.usesCustom)
                Text(
                  '默认目录：${_dataStatus.defaultPath}',
                  style: TextStyle(
                    fontSize: AppType.body,
                    color: context.palette.textSub,
                  ),
                ),
              if (_dataStatus.unavailableReason != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _dataStatus.customPath != null
                              ? '自定义数据目录不可用：${_dataStatus.unavailableReason}'
                                    '（已临时使用默认目录，新改动会写入默认目录）'
                              : '${_dataStatus.unavailableReason}。'
                                    '用户数据会继续写在这个目录，功能不受影响。',
                          key: const ValueKey('data-dir-unavailable'),
                          style: TextStyle(
                            fontSize: AppType.body,
                            color: context.palette.warning,
                          ),
                        ),
                      ),
                      if (_dataStatus.customPath != null)
                        TextButton(
                          key: const ValueKey('data-dir-forget'),
                          onPressed: _busy ? null : _forgetCustomDataDirectory,
                          child: const Text('停用自定义目录'),
                        ),
                    ],
                  ),
                ),
              if (_dataStatus.usesLegacyDefault &&
                  _dataStatus.unavailableReason == null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '检测到旧版数据目录，已继续沿用（不会自动搬家）。'
                          '可迁移到安装目录下的 user_data：只复制不删除，失败会保留原目录。',
                          key: const ValueKey('data-dir-legacy-hint'),
                          style: TextStyle(
                            fontSize: AppType.body,
                            color: context.palette.textSub,
                          ),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('data-dir-portable'),
                        onPressed: _busy ? null : _moveToPortableDirectory,
                        child: const Text('迁移到安装目录'),
                      ),
                    ],
                  ),
                ),
              if (_dataStatus.migrationPending) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '已安排迁移到 ${_dataStatus.pendingPath}；重启应用后生效',
                        style: TextStyle(
                          fontSize: AppType.body,
                          color: context.palette.textBody,
                        ),
                      ),
                    ),
                    TextButton(
                      key: const ValueKey('data-dir-cancel'),
                      onPressed: _busy ? null : _cancelDataDirectoryChange,
                      child: const Text('取消迁移'),
                    ),
                  ],
                ),
              ],
              if (_dataStatus.pendingError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '上次迁移失败：${_dataStatus.pendingError}（已继续使用原目录）',
                    style: TextStyle(
                      fontSize: AppType.body,
                      color: context.palette.warning,
                    ),
                  ),
                ),
              const SizedBox(height: 4),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  CurtainButton(
                    key: const ValueKey('data-dir-change'),
                    icon: Icons.folder_open_rounded,
                    label: changeDirectory,
                    variant: CurtainButtonVariant.secondary,
                    onPressed: _busy ? null : _changeDataDirectory,
                  ),
                  if (_dataStatus.usesCustom) ...[
                    TextButton(
                      key: const ValueKey('data-dir-restore'),
                      onPressed: _busy ? null : _restoreDefaultDataDirectory,
                      child: const Text(restoreDirectory),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Text(
                directoryDescription,
                style: TextStyle(
                  fontSize: AppType.caption,
                  color: context.palette.textSub,
                ),
              ),
            ],
          ),
        ),
        _buildInventory(context),
      ],
    );
  }

  Widget _buildInventory(BuildContext context) {
    final active = _SettingsSectionScope.maybeOf(context)?.active;
    return active == null
        ? _inventoryFor(true)
        : ValueListenableBuilder<SettingsSection>(
            valueListenable: active,
            builder: (_, section, _) =>
                _inventoryFor(section == SettingsSection.general),
          );
  }

  Widget _inventoryFor(bool active) {
    final future = active
        ? (_future ??= widget.maintenance.inspect())
        : _future;
    if (future == null) return const SizedBox(height: 26);
    return FutureBuilder<CacheInventory>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          if (!active) return const SizedBox(height: 26);
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: LinearProgressIndicator(minHeight: 2),
          );
        }
        final inventory = snapshot.data;
        if (inventory == null || !inventory.directoryReadable) {
          return Row(
            children: [
              Expanded(
                child: Text(
                  '无法读取数据目录；未执行任何清理。',
                  style: TextStyle(
                    fontSize: AppType.body,
                    color: context.palette.warning,
                  ),
                ),
              ),
              TextButton(
                onPressed: _busy ? null : _reload,
                child: const Text('重试'),
              ),
            ],
          );
        }
        const userDataDescription = '历史、收藏、设置、配置源等；清理不涉及';
        const temporaryFilesDescription = '保存过程中断留下的副本，超过 24 小时才可清理';
        const cleanTemporaryFilesLabel = '清理临时文件';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsRow(
              key: const ValueKey('cache-user-data'),
              searchDescription: userDataDescription,
              title: '用户数据',
              description:
                  '${inventory.userFileCount} 个文件 · ${_formatBytes(inventory.userDataBytes)}'
                  '\n$userDataDescription',
            ),
            const _RowDivider(),
            SettingsRow(
              key: const ValueKey('cache-temp-files'),
              searchDescription: temporaryFilesDescription,
              searchLabels: const [cleanTemporaryFilesLabel],
              title: '临时文件',
              description:
                  '${inventory.tempFileCount} 个 · ${_formatBytes(inventory.tempBytes)}'
                  '\n$temporaryFilesDescription',
              trailing: OutlinedButton(
                key: const ValueKey('cache-clean-temp'),
                style: _outlinedStyle(context),
                onPressed: _busy
                    ? null
                    : () => unawaited(_cleanTemp(inventory)),
                child: const Text(cleanTemporaryFilesLabel),
              ),
            ),
            const _RowDivider(),
            SettingsRow(
              key: const ValueKey('cache-image-memory'),
              title: '图片内存缓存',
              description: '海报 / 剧照的本次运行缓存；清理后按需重新加载',
              trailing: TextButton(
                key: const ValueKey('cache-clear-images'),
                onPressed: _busy ? null : _clearImages,
                child: const Text('清理'),
              ),
            ),
            const _RowDivider(),
            SettingsRow(
              key: const ValueKey('cache-epg-memory'),
              title: '节目单内存缓存',
              description: '节目单的本次运行缓存；清理后下次打开重新请求',
              trailing: TextButton(
                key: const ValueKey('cache-clear-epg'),
                onPressed: _busy || widget.epgRepository == null
                    ? null
                    : _clearEpg,
                child: const Text('清理'),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '随包 JRE / companion JAR、配置快照、历史、收藏与设置均不属于缓存，绝不在这里删除。',
              style: TextStyle(
                fontSize: AppType.caption,
                color: context.palette.textSub,
              ),
            ),
          ],
        );
      },
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

class _DataBackupCard extends StatefulWidget {
  final DataBackupService service;
  final bool Function()? isPlaybackActive;
  final Future<String?> Function(String suggestedName)? pickSavePath;
  final Future<String?> Function()? pickOpenPath;

  const _DataBackupCard({
    required this.service,
    this.isPlaybackActive,
    this.pickSavePath,
    this.pickOpenPath,
  });

  @override
  State<_DataBackupCard> createState() => _DataBackupCardState();
}

class _DataBackupCardState extends State<_DataBackupCard> {
  bool _busy = false;
  bool _restored = false;
  String? _status;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _restored = dataRestorePendingRestart;
  }

  void _setStatus(String message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _status = message;
      _statusIsError = error;
    });
  }

  String _suggestedName() {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return 'xiugou-tv-backup-${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}.json';
  }

  Future<String?> _pickSave(String suggestedName) async {
    final pick = widget.pickSavePath;
    if (pick != null) return pick(suggestedName);
    final location = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: const [
        XTypeGroup(label: '修狗TV 数据备份', extensions: ['json']),
      ],
    );
    return location?.path;
  }

  Future<String?> _pickOpen() async {
    final pick = widget.pickOpenPath;
    if (pick != null) return pick();
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '修狗TV 数据备份', extensions: ['json']),
      ],
    );
    return file?.path;
  }

  Future<void> _export() async {
    if (_busy || _restored) return;
    final path = await _pickSave(_suggestedName());
    if (path == null || path.trim().isEmpty || !mounted) return;

    setState(() => _busy = true);
    try {
      await widget.service.exportBackup(path);
      _setStatus('备份已保存：$path');
      if (mounted) {
        showAppMessage('数据备份已保存', type: AppMessageType.success);
      }
    } on DataBackupException catch (error) {
      _setStatus(error.message, error: true);
    } catch (error) {
      _setStatus(_errorText(error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    if (_busy || _restored) return;
    if (widget.isPlaybackActive?.call() ?? false) {
      _setStatus('请先停止播放，再恢复数据备份', error: true);
      return;
    }
    final path = await _pickOpen();
    if (path == null || path.trim().isEmpty || !mounted) return;

    setState(() => _busy = true);
    DataBackup backup;
    try {
      backup = await widget.service.readBackupFile(path);
    } on DataBackupException catch (error) {
      _setStatus(error.message, error: true);
      if (mounted) setState(() => _busy = false);
      return;
    } catch (error) {
      _setStatus(_errorText(error), error: true);
      if (mounted) setState(() => _busy = false);
      return;
    }

    if (!mounted) return;
    final confirmed = await confirmSettingsAction(
      context,
      title: '恢复数据备份？',
      message:
          '备份创建时间：${_formatTime(backup.createdAt.millisecondsSinceEpoch)}\n'
          '应用版本：${backup.appVersion ?? '未记录'}\n'
          '文件：${backup.files.length} 个 · ${_formatBytes(backup.totalBytes)}'
          '${backup.consistent ? '' : '\n注意：该备份生成时有文件正在写入，可能不是同一时刻。'}\n\n'
          '将覆盖当前的历史、收藏、设置、配置源与直播源；恢复前会自动备份当前数据。\n'
          '仅覆盖备份中包含的文件；备份未包含的文件保持现状。\n'
          '备份中可能包含订阅地址、请求头或令牌，请妥善保管。\n'
          '恢复完成后需要关闭并重新打开应用。',
      confirmLabel: '恢复并覆盖',
    );
    if (!confirmed || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }

    try {
      final result = await widget.service.restoreBackup(path, expected: backup);
      if (!mounted) return;
      dataRestorePendingRestart = true;
      _restored = true;
      _setStatus('恢复完成：${result.restoredFiles.length} 个文件；请重启应用');
      await showAppDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => SettingsDialog(
          title: '恢复完成',
          content: Text(
            '已恢复 ${result.restoredFiles.length} 个文件。\n'
            '恢复前备份：${result.preRestorePath}\n'
            '${result.preRestoreSkipped.isEmpty ? '' : '注意：恢复前有 ${result.preRestoreSkipped.length} 个文件未能备份（过大或不可读），其原内容不可还原。\n'}'
            '\n'
            '请关闭并重新打开应用后生效；在此之前请勿播放或修改设置。',
            style: TextStyle(
              color: context.palette.textBody,
              fontSize: AppType.label,
              height: 1.5,
            ),
          ),
          actions: [
            ElevatedButton(
              style: _primaryStyle(context),
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } on DataBackupException catch (error) {
      _setStatus(error.message, error: true);
    } catch (error) {
      _setStatus(_errorText(error), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const title = '数据备份与恢复';
    const description =
        '备份播放与搜索历史、收藏、轨道偏好、设置、配置源和直播源等数据。'
        '不含窗口状态、JRE / JAR、缓存或日志。备份可能包含订阅地址与令牌，请妥善保管。';
    const exportLabel = '导出备份…';
    const restoreLabel = '从备份恢复…';
    return SettingsSearchTarget(
      title: title,
      description: description,
      labels: const [exportLabel, restoreLabel],
      child: _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: AppType.label,
                fontWeight: FontWeight.bold,
                color: context.palette.textMain,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              description,
              style: TextStyle(
                fontSize: AppType.body,
                color: context.palette.textSub,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                OutlinedButton(
                  key: const ValueKey('data-backup-export'),
                  style: _outlinedStyle(context),
                  onPressed: _busy || _restored
                      ? null
                      : () => unawaited(_export()),
                  child: const Text(exportLabel),
                ),
                OutlinedButton(
                  key: const ValueKey('data-backup-restore'),
                  style: _outlinedStyle(context),
                  onPressed: _busy || _restored
                      ? null
                      : () => unawaited(_restore()),
                  child: const Text(restoreLabel),
                ),
              ],
            ),
            if (_restored) ...[
              const SizedBox(height: 8),
              Text(
                '本次会话已完成恢复；请重启应用后再操作。',
                style: TextStyle(
                  fontSize: AppType.body,
                  color: context.palette.warning,
                ),
              ),
            ],
            if (_status != null) ...[
              const SizedBox(height: 8),
              Text(
                _status!,
                key: const ValueKey('data-backup-status'),
                style: TextStyle(
                  fontSize: AppType.body,
                  color: _statusIsError
                      ? context.palette.warning
                      : context.palette.textSub,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
