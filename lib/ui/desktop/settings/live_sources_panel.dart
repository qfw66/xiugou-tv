part of 'settings_page.dart';

class LiveSourcesPanel extends StatefulWidget {
  final LiveRepository liveRepository;
  final Future<String?> Function()? pickImportPath;
  final ValueListenable<SettingsSection>? activeSection;

  const LiveSourcesPanel({
    super.key,
    required this.liveRepository,
    this.pickImportPath,
    this.activeSection,
  });

  @override
  State<LiveSourcesPanel> createState() => _LiveSourcesPanelState();
}

class _LiveSourcesPanelState extends State<LiveSourcesPanel> {
  final TextEditingController _input = TextEditingController();
  final TextEditingController _note = TextEditingController();

  /// 正在执行的动作（'apply' / 'main' / 历史地址）；同一时间只允许一个
  String? _busyKey;
  String? _inputError;
  String? _categoryFilter;
  late final _categories = SourceCategoryController(
    saveAssignment: (ids, category) =>
        _repo.assignSourceCategory(ids, category),
    saveCategory: (name) => _repo.createSourceCategory(name),
    categories: () => _repo.sourceCategories,
  );
  StreamSubscription<void>? _historyChanges;
  StreamSubscription<void>? _sourceChanges;
  bool _activated = false;

  void _categoryChanged() {
    if (mounted) setState(() {});
  }

  LiveRepository get _repo => widget.liveRepository;

  @override
  void initState() {
    super.initState();
    _categories.addListener(_categoryChanged);
    widget.activeSection?.addListener(_activate);
    _activate();
  }

  @override
  void didUpdateWidget(covariant LiveSourcesPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeSection != widget.activeSection) {
      oldWidget.activeSection?.removeListener(_activate);
      widget.activeSection?.addListener(_activate);
      _activate();
    }
    if (oldWidget.liveRepository != widget.liveRepository) {
      _categories.clear();
      _categoryFilter = null;
      if (_activated) {
        unawaited(_loadHistory());
        _listenSourceChanges();
      } else {
        _activate();
      }
    }
  }

  void _activate() {
    final activeSection = widget.activeSection;
    if (_activated ||
        activeSection != null &&
            activeSection.value != SettingsSection.liveSources) {
      return;
    }
    _activated = true;
    activeSection?.removeListener(_activate);
    _listenSourceChanges();
    unawaited(_loadHistory());
  }

  @override
  void dispose() {
    widget.activeSection?.removeListener(_activate);
    unawaited(_sourceChanges?.cancel());
    unawaited(_historyChanges?.cancel());
    _categories.dispose();
    _input.dispose();
    _note.dispose();
    super.dispose();
  }

  void _listenSourceChanges() {
    unawaited(_sourceChanges?.cancel());
    unawaited(_historyChanges?.cancel());
    _historyChanges = _repo.sourceHistoryChanges.listen(
      (_) => _categoryChanged(),
    );
    _sourceChanges = _repo.sourceChanges.listen((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _loadHistory() async {
    await _repo.loadSourceHistory();
    if (mounted) setState(() {});
  }

  void _toast(String message, {AppMessageType type = AppMessageType.info}) {
    if (!mounted) return;
    showAppMessage(message, type: type);
  }

  Future<void> _renameCategory(String from) async {
    await showAppDialog<void>(
      context: context,
      builder: (_) => SourceCategoryDialog(
        initialCategory: from,
        categories: _repo.sourceCategories,
        createOnly: true,
        title: '重命名分类',
        originalName: from,
        onSave: (value) async {
          await _repo.renameSourceCategory(from, value);
          if (mounted && _categoryFilter == from) {
            setState(() => _categoryFilter = value);
          }
        },
      ),
    );
  }

  Future<void> _deleteCategory(String name) async {
    final count = _repo.sourceHistory.entries
        .where((entry) => entry.category == name)
        .length;
    if (!await _confirmDeleteCategory(context, name, count)) return;
    try {
      await _repo.deleteSourceCategory(name);
      if (!mounted) return;
      if (_categoryFilter == name) setState(() => _categoryFilter = null);
      _toast('已删除分类“$name”');
    } catch (error) {
      _toast('删除分类失败：$error', type: AppMessageType.error);
    }
  }

  Future<void> _run(String key, Future<void> Function() task) async {
    if (_busyKey != null) return;
    setState(() => _busyKey = key);
    try {
      await task();
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Future<void> _manageServices([String? location]) async {
    final source = await showLiveServiceDialog(
      context: context,
      repository: _repo,
      initialPath: location,
    );
    if (!mounted || source == null) return;
    _toast(
      _repo.isServiceEnabled(source)
          ? '已启用直播服务：${source.name}'
          : '已保存直播服务：${source.name}（已停用，启用后才运行和加载频道）',
      type: AppMessageType.success,
    );
  }

  Future<void> _apply() => _run('apply', () async {
    setState(() => _inputError = null);
    final repository = _repo;
    try {
      final input = _input.text.trim();
      if (LocalLiveServices.isSupported &&
          PreparedLiveService.isScriptLocation(input)) {
        await _manageServices(input);
        return;
      }
      final result = await repository.applySourceInput(_input.text, note: _note.text);
      if (!mounted || !identical(repository, _repo)) return;
      _input.clear();
      _note.clear();
      if (result.source case final source?) {
        _toast(
          '已切换直播源：${source.displayName}（${source.channelCount} 个频道）',
          type: AppMessageType.success,
        );
      } else if (result.channel case final channel?) {
        // 单个地址不替换当前直播源：明确告诉用户频道去了哪里、在哪管理。
        _toast(
          result.updated
              ? '已更新直播频道列表「${LiveRepository.manualSourceName}」分组里的频道：${channel.name}'
              : '已添加到直播频道列表的「${LiveRepository.manualSourceName}」分组：${channel.name}（当前直播源未替换，可在下方「手动添加的频道」删除）',
          type: AppMessageType.success,
        );
      }
    } on DataRestorePendingRestartException catch (error) {
      _toast(error.message, type: AppMessageType.warning);
    } catch (error) {
      if (mounted) {
        setState(() => _inputError = '${_errorText(error)}（当前直播源未改变）');
      }
    }
  });

  Future<String?> _defaultPickImportPath() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: '直播清单或脚本',
          extensions: [
            'txt',
            'm3u',
            'm3u8',
            'json',
            'js',
            'mjs',
            'cjs',
            'py',
            'php',
          ],
        ),
      ],
    );
    return file?.path;
  }

  Future<void> _importFile() => _run('import', () async {
    final repository = _repo;
    try {
      final path = await (widget.pickImportPath ?? _defaultPickImportPath)();
      if (path == null || !mounted || !identical(repository, _repo)) return;
      setState(() => _inputError = null);
      if (LocalLiveServices.isSupported &&
          PreparedLiveService.isLocalScriptPath(path)) {
        await _manageServices(path);
        return;
      }
      final source = await repository.useSourceEntry(
        File(path).absolute.uri.toString(),
        note: _note.text,
      );
      if (!mounted || !identical(repository, _repo)) return;
      _note.clear();
      _toast(
        '已导入直播源：${source.displayName}（${source.channelCount} 个频道）',
        type: AppMessageType.success,
      );
    } catch (error) {
      if (mounted && identical(repository, _repo)) {
        setState(() => _inputError = '${_errorText(error)}（当前直播源未改变）');
      }
    }
  });

  Future<void> _editNote(LiveSourceEntry entry) =>
      _run('note:${entry.location}', () async {
        final repository = _repo;
        await showAppDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _SourceNoteDialog(
            initialNote: entry.note,
            onSave: (note) => repository.updateSourceNote(entry.location, note),
          ),
        );
      });

  Future<void> _use(LiveSourceEntry entry) => _run(entry.location, () async {
    try {
      final used = await _repo.useSourceEntry(entry.location);
      _toast(
        '已切换直播源：${used.displayName}（${used.channelCount} 个频道）',
        type: AppMessageType.success,
      );
    } catch (error) {
      _toast('切换失败：${_errorText(error)}（当前直播源未改变）', type: AppMessageType.error);
    }
  });

  Future<void> _followMain() => _run('main', () async {
    try {
      await _repo.clearActiveSource();
      _toast('直播已改用主配置源', type: AppMessageType.success);
    } catch (error) {
      _toast('操作失败：${_errorText(error)}', type: AppMessageType.error);
    }
  });

  Future<void> _remove(LiveSourceEntry entry) async {
    if (_busyKey != null) return;
    final isActive = _repo.sourceHistory.active == entry.location;
    final confirmed = await confirmSettingsAction(
      context,
      title: '删除直播源',
      message: isActive
          ? '从历史中删除「${entry.displayName}」？\n它是当前直播源，删除后直播改用主配置源。'
          : '从历史中删除「${entry.displayName}」？',
      confirmLabel: '删除',
    );
    if (!confirmed || !mounted) return;
    await _run(entry.location, () async {
      try {
        await _repo.removeSourceEntry(entry.location);
        _toast(
          isActive ? '已删除，直播已改用主配置源' : '已从历史中删除',
          type: AppMessageType.success,
        );
      } catch (error) {
        _toast('删除失败：${_errorText(error)}', type: AppMessageType.error);
      }
    });
  }

  /// 删除「手动添加」里的一个频道（确认后）；删空后该分组自动消失。
  Future<void> _removeManual(Live channel) async {
    if (_busyKey != null) return;
    final confirmed = await confirmSettingsAction(
      context,
      title: '删除频道',
      message:
          '从「${LiveRepository.manualSourceName}」删除「${channel.name}」？\n${channel.url}',
      confirmLabel: '删除',
    );
    if (!confirmed || !mounted) return;
    await _run('manual:${channel.url}', () async {
      try {
        await _repo.removeManualChannel(channel.url);
        _toast('已删除频道：${channel.name}', type: AppMessageType.success);
      } on DataRestorePendingRestartException catch (error) {
        _toast(error.message, type: AppMessageType.warning);
      } catch (error) {
        _toast('删除失败：${_errorText(error)}', type: AppMessageType.error);
      }
    });
  }

  ConfigRepository? _mainConfig;
  Stream<VodConfig>? _mainConfigStream;

  @override
  Widget build(BuildContext context) {
    final repo = context
        .findAncestorWidgetOfExactType<SettingsPage>()
        ?.configRepository;
    if (!identical(repo, _mainConfig)) {
      _mainConfig = repo;
      _mainConfigStream = repo?.vodConfigStream;
    }
    return StreamBuilder<VodConfig>(
      stream: _mainConfigStream,
      initialData: repo?.currentVodConfig,
      builder: (context, snapshot) =>
          _buildContent(context, snapshot.data?.lives.length),
    );
  }

  Widget _buildContent(BuildContext context, int? mainLiveCount) {
    final p = context.palette;
    final history = _repo.sourceHistory;
    _categories.selected.retainAll(
      history.entries.map((entry) => entry.location),
    );
    final visibleSources = history.entries
        .where(
          (entry) =>
              _categoryFilter == null || entry.category == _categoryFilter,
        )
        .toList();
    final active = history.activeEntry;
    final manualChannels = _repo.manualChannels;

    return _PanelScaffold(
      title: '直播源',
      subtitle: '单独指定直播的频道来源；只影响直播，点播始终使用主配置源',
      sourceSection: true,
      children: [
        if (_repo.sourceHistoryWarning != null) ...[
          _SourceNotice('直播源目录读取失败，已保护原文件。请修复后重启。', color: p.danger),
          const SizedBox(height: 16),
        ],
        _SourceManagementLayout(
          rail: SourceCategoryRail(
            inline: true,
            categories: history.entries.map((e) => e.category),
            directory: _repo.sourceCategories,
            controller: _categories,
            selected: _categoryFilter,
            onSelected: (category) =>
                setState(() => _categoryFilter = category),
            onRename: (name) => unawaited(_renameCategory(name)),
            onDelete: (name) => unawaited(_deleteCategory(name)),
          ),
          collection: SourceCollectionCard(
            title: '直播源历史（${history.entries.length}）',
            toolbar: SourceCategoryToolbar(
              controller: _categories,
              visibleLocations: visibleSources.map((e) => e.location),
            ),
            body: visibleSources.isEmpty
                ? SourceHistoryEmpty(
                    title: history.entries.isEmpty ? '暂无记录' : '此分类暂无源',
                    description: history.entries.isEmpty
                        ? '成功设置的直播源会出现在这里，可随时切换或删除。'
                        : '可选择其他分类中的源，再分配到这里。',
                  )
                : SourceHistoryTable(
                    key: const ValueKey('live-source-table'),
                    scrollKey: const ValueKey('live-source-table-scroll'),
                    config: false,
                    category: _categoryFilter,
                    itemCount: visibleSources.length,
                    itemBuilder: (context, index) {
                      final entry = visibleSources[index];
                      return _LiveSourceRow(
                        key: ValueKey('live-source-row:${entry.location}'),
                        controller: _categories,
                        entry: entry,
                        isCurrent: entry.location == history.active,
                        busy: _busyKey == entry.location,
                        disabled: _busyKey != null,
                        serviceEnabled: entry.serviceId == null
                            ? null
                            : switch (_repo.serviceForEntry(entry)) {
                                final service? => _repo.isServiceEnabled(
                                  service,
                                ),
                                _ => false,
                              },
                        onUse: () => unawaited(_use(entry)),
                        onNote: () => unawaited(_editNote(entry)),
                        onRemove: () => unawaited(_remove(entry)),
                      );
                    },
                  ),
          ),
        ),
        SizedBox(height: context.isGlass ? 15 : 24),
        _SourceGroup(
          title: '当前直播源',
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 36),
                child: _SourceInlineRow(
                  label: _SourceLabel(
                    name: active?.displayName ?? '跟随主配置源',
                    description: active == null
                        ? '使用主配置里的直播（lives）'
                        : '${_liveSourceKindLabel(active.kind)} · ${active.location}',
                    selectAddress: active != null,
                  ),
                  trailing: [
                    if ((active?.channelCount ?? mainLiveCount)
                        case final count?)
                      _StatChip(label: '频道', value: count),
                    if (active != null)
                      CurtainButton(
                        key: const ValueKey('live-source-follow-main'),
                        label: '改用主配置源',
                        variant: CurtainButtonVariant.secondary,
                        loading: _busyKey == 'main',
                        onPressed: _busyKey == null ? _followMain : null,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: context.isGlass ? 15 : 24),
        if (LocalLiveServices.isSupported) ...[
          _SourceGroup(
            title: '直播脚本服务',
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: SettingsSearchTarget(
                  title: '管理 JS / Python / PHP 本地服务',
                  description:
                      '直播脚本 远程 本地 直接填写 部署 启用 停用 端口 自动更新 局域网共享 UA 代理 启动参数 环境变量',
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: CurtainButton(
                      key: const ValueKey('live-service-manage'),
                      label: '管理 JS / Python / PHP 本地服务',
                      icon: Icons.code_rounded,
                      variant: CurtainButtonVariant.secondary,
                      onPressed: _busyKey == null
                          ? () => _run('services', () => _manageServices())
                          : null,
                    ),
                  ),
                ),
              ),
              const _SourceGroupNote(
                '部署后，本地订阅链接自动加入上方直播源历史，默认停用；点击“启用并使用”即可启动服务并应用订阅。',
              ),
            ],
          ),
          SizedBox(height: context.isGlass ? 15 : 24),
        ],
        _buildInput(context),
        SizedBox(height: context.isGlass ? 15 : 24),
        _SourceGroup(
          title: '$_manualChannelsTitle（${manualChannels.length}）',
          searchTitle: _manualChannelsTitle,
          children: [
            if (manualChannels.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Text(
                  '暂无。在上方填写单个播放地址（如 .m3u8 / rtmp 地址），或「名称,地址」即可添加。',
                  style: TextStyle(fontSize: AppType.caption, color: p.t3),
                ),
              )
            else
              for (final channel in manualChannels)
                _ManualChannelRow(
                  channel: channel,
                  busy: _busyKey == 'manual:${channel.url}',
                  disabled: _busyKey != null,
                  onRemove: () => unawaited(_removeManual(channel)),
                ),
            const _SourceGroupNote(
              '单个播放地址加入直播频道列表的「${LiveRepository.manualSourceName}」分组，和当前直播源的频道一起显示。',
            ),
          ],
        ),
      ],
    );
  }

  static const _manualChannelsTitle = '手动添加的频道';

  Widget _buildInput(BuildContext context) {
    final p = context.palette;
    final error = _inputError;
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(context.isGlass ? 13 : AppRadii.sm),
      borderSide: BorderSide(color: color),
    );
    const addressLabel = '直播源地址';
    const addressHint = '频道清单地址、本地路径或播放地址';
    const sourceDescription =
        '填写 txt / m3u / m3u8 频道清单地址，或完整配置 JSON 地址（只读取其中的直播）；也可以填本地文件路径。'
        '单个播放地址会加入「${LiveRepository.manualSourceName}」分组，不替换当前直播源。';
    final field = SettingsSearchTarget(
      title: addressLabel,
      description: addressHint,
      child: Semantics(
        label: addressLabel,
        child: TextField(
          key: const ValueKey('live-source-input'),
          controller: _input,
          readOnly: _busyKey != null,
          style: TextStyle(fontSize: AppType.label, color: p.t1),
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            isDense: true,
            hintText: addressHint,
            hintStyle: TextStyle(fontSize: AppType.label, color: p.t3),
            prefixIcon: Icon(Icons.link_rounded, size: 16, color: p.t3),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 36,
              minHeight: 34,
            ),
            contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            filled: true,
            fillColor: context.isGlass ? GlassTokens.wash(context) : p.s2,
            enabledBorder: border(error == null ? p.lineStrong : p.danger),
            focusedBorder: border(error == null ? p.focus : p.danger),
          ),
          onChanged: (_) {
            if (_inputError != null) setState(() => _inputError = null);
          },
          onSubmitted: (_) => unawaited(_apply()),
        ),
      ),
    );
    const noteLabel = '备注（可选）';
    const noteHint = '备注（可选），例如：央视卫视、备用清单；留空时保留同地址已有备注';
    final noteField = Semantics(
      label: noteLabel,
      child: TextField(
        key: const ValueKey('live-source-note-input'),
        controller: _note,
        readOnly: _busyKey != null,
        style: TextStyle(fontSize: AppType.label, color: p.t1),
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          isDense: true,
          hintText: noteHint,
          hintStyle: TextStyle(fontSize: AppType.label, color: p.t3),
          prefixIcon: Icon(Icons.edit_note_rounded, size: 16, color: p.t3),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 36,
            minHeight: 34,
          ),
          contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          filled: true,
          fillColor: context.isGlass ? GlassTokens.wash(context) : p.s2,
          enabledBorder: border(p.lineStrong),
          focusedBorder: border(p.focus),
        ),
        onSubmitted: (_) => unawaited(_apply()),
      ),
    );
    final apply = CurtainButton(
      key: const ValueKey('live-source-apply'),
      label: '应用',
      loading: _busyKey == 'apply',
      onPressed: _busyKey == null ? _apply : null,
    );
    const importLabel = '导入本地文件';
    final import = SettingsSearchTarget(
      title: importLabel,
      child: CurtainButton(
        key: const ValueKey('live-source-import'),
        label: importLabel,
        icon: Icons.folder_open_outlined,
        variant: CurtainButtonVariant.secondary,
        loading: _busyKey == 'import',
        onPressed: _busyKey == null ? _importFile : null,
      ),
    );

    return _SourceGroup(
      title: '设置直播源',
      searchDescription: sourceDescription,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                sourceDescription,
                style: TextStyle(
                  fontSize: AppType.caption,
                  height: 1.5,
                  color: p.t3,
                ),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth >=
                      440 * SourceTableColumns.scale(context)) {
                    return Row(
                      children: [
                        Expanded(child: field),
                        const SizedBox(width: 10),
                        apply,
                        const SizedBox(width: 10),
                        import,
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      field,
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [apply, import],
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              noteField,
              if (error != null) ...[
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: TextStyle(
                      fontSize: AppType.caption,
                      color: p.danger,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

String _liveSourceKindLabel(LiveSourceKind kind) =>
    kind == LiveSourceKind.config ? '配置 JSON' : '频道清单';

class _ManualChannelRow extends StatelessWidget {
  const _ManualChannelRow({
    required this.channel,
    required this.busy,
    required this.disabled,
    required this.onRemove,
  });

  final Live channel;
  final bool busy, disabled;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 52),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _sourceTextCell(context, channel.name, strong: true),
                const SizedBox(height: 2),
                _sourceTextCell(context, channel.url),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (busy)
            const SizedBox.square(
              dimension: 28,
              child: Center(child: _SourceSpinner()),
            )
          else
            SourceIconButton(
              key: ValueKey('live-manual-remove:${channel.url}'),
              tooltip: '删除频道 ${channel.name}',
              onPressed: disabled ? null : onRemove,
              icon: Icons.delete_outline,
            ),
        ],
      ),
    ),
  );
}

class _LiveSourceRow extends StatelessWidget {
  const _LiveSourceRow({
    super.key,
    required this.controller,
    required this.entry,
    required this.isCurrent,
    required this.busy,
    required this.disabled,
    required this.onUse,
    required this.onNote,
    required this.onRemove,
    this.serviceEnabled,
  });

  final SourceCategoryController controller;
  final LiveSourceEntry entry;
  final bool isCurrent, busy, disabled;
  final bool? serviceEnabled;
  final VoidCallback onUse, onNote, onRemove;

  @override
  Widget build(BuildContext context) => SourceCategoryRow(
    controller: controller,
    location: entry.location,
    label: entry.displayName,
    category: entry.category,
    child: _SourceHistoryLabel(
      name: entry.displayName,
      current: isCurrent,
      note: entry.note.trim(),
      detail: serviceEnabled == null
          ? '${_liveSourceKindLabel(entry.kind)} · ${entry.channelCount} 个频道 · 上次使用 ${_formatTime(entry.lastUsedAt)}'
          : '本地服务 · ${serviceEnabled! ? '已启用' : '已停用'} · ${entry.location}',
      tooltip: entry.location,
    ),
    actions: [
      _SourceUseButton(
        key: ValueKey('live-source-use:${entry.location}'),
        label: serviceEnabled == false
            ? '启用并使用'
            : isCurrent
            ? '重新加载'
            : '使用',
        busy: busy,
        onPressed: disabled ? null : onUse,
      ),
      SourceIconButton(
        key: ValueKey('live-source-note:${entry.location}'),
        tooltip: '编辑备注',
        icon: Icons.chat_bubble_outline_rounded,
        onPressed: disabled ? null : onNote,
      ),
      SourceIconButton(
        key: ValueKey('live-source-remove:${entry.location}'),
        tooltip: '删除',
        icon: Icons.delete_outline,
        onPressed: disabled ? null : onRemove,
      ),
    ],
  );
}
