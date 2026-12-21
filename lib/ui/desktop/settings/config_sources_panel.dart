part of 'settings_page.dart';

class ConfigSourcesPanel extends StatefulWidget {
  final ConfigRepository configRepository;
  final SettingsRepository settingsRepository;
  final Future<void> Function(BuildContext context) onAddConfig;
  final DepotSelector? selectDepot;
  final Future<String?> Function(String suggestedName)? pickExportPath;
  final CompanionSpiderApi? companionSpiderApi;

  const ConfigSourcesPanel({
    super.key,
    required this.configRepository,
    required this.settingsRepository,
    required this.onAddConfig,
    this.selectDepot,
    this.pickExportPath,
    this.companionSpiderApi,
  });

  @override
  State<ConfigSourcesPanel> createState() => _ConfigSourcesPanelState();
}

class _ConfigSourcesPanelState extends State<ConfigSourcesPanel> {
  final Map<String, ConfigProbeResult> _probeResults = {};
  final Set<String> _probing = {};

  /// 正在执行的加载动作（地址 / 'reload'）；同一时间只允许一个加载
  String? _loadingKey;
  bool _exporting = false;
  String? _categoryFilter;
  late final _categories = SourceCategoryController(
    saveAssignment: (ids, category) =>
        _settings.assignConfigSourceCategory(ids, category),
    saveCategory: (name) => _settings.createConfigSourceCategory(name),
    categories: () => _settings.configSourceCategories,
  );

  @override
  void initState() {
    super.initState();
    _categories.addListener(_categoryChanged);
  }

  void _categoryChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _categories.dispose();
    super.dispose();
  }

  ConfigRepository get _repo => widget.configRepository;
  SettingsRepository get _settings => widget.settingsRepository;

  // 流只创建一次：每次 build 重新取 getter 会让 StreamBuilder 反复退订 / 重订
  late final Stream<VodConfig> _configStream = _repo.vodConfigStream;
  late final Stream<List<ConfigSourceEntry>> _sourcesStream =
      _settings.configSourcesStream;
  late final Stream<SelfCheckPreferences> _selfCheckStream =
      _settings.selfCheckPreferencesStream;
  late final _importPreferencesStream = _settings.configImportPreferencesStream;

  void _toast(String message, {AppMessageType type = AppMessageType.info}) {
    if (!mounted) return;
    // 同文案消息由 AppMessageHost 合并并重置倒计时，替代 hideCurrentSnackBar 的
    // 「替换上一条」语义。
    showAppMessage(message, type: type);
  }

  Future<void> _renameCategory(String from) async {
    await showAppDialog<void>(
      context: context,
      builder: (_) => SourceCategoryDialog(
        initialCategory: from,
        categories: _settings.configSourceCategories,
        createOnly: true,
        title: '重命名分类',
        originalName: from,
        onSave: (value) async {
          await _settings.renameConfigSourceCategory(from, value);
          if (mounted && _categoryFilter == from) {
            setState(() => _categoryFilter = value);
          }
        },
      ),
    );
  }

  Future<void> _deleteCategory(String name) async {
    final count = _settings.configSources
        .where((entry) => entry.category == name)
        .length;
    if (!await _confirmDeleteCategory(context, name, count)) return;
    try {
      await _settings.deleteConfigSourceCategory(name);
      if (!mounted) return;
      if (_categoryFilter == name) setState(() => _categoryFilter = null);
      _toast('已删除分类“$name”');
    } catch (error) {
      _toast('删除分类失败：$error', type: AppMessageType.error);
    }
  }

  Future<int?> _defaultSelectDepot(List<DepotEntry> entries) async {
    // 加载期间用户可能已离开设置中心：此时视为取消选仓
    if (!mounted) return null;
    return showAppDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DepotSelectionDialog(entries: entries),
    );
  }

  Future<void> _runLoad(
    String key,
    Future<VodConfig> Function() task,
    String successLabel,
  ) async {
    if (_loadingKey != null) return;
    setState(() => _loadingKey = key);
    try {
      final config = await task();
      _toast(
        '$successLabel：${config.sites.length} 个站点 · ${config.lives.length} 个直播',
        type: AppMessageType.success,
      );
    } on DepotSelectionCancelled {
      // 用户取消选仓：保持当前配置
    } catch (error) {
      _toast(_errorText(error), type: AppMessageType.error);
    } finally {
      if (mounted && _loadingKey == key) {
        setState(() => _loadingKey = null);
      }
    }
  }

  Future<void> _useEntry(ConfigSourceEntry entry) {
    final selectDepot = widget.selectDepot ?? _defaultSelectDepot;
    return _runLoad(
      entry.location,
      () => entry.kind == ConfigSourceKind.file
          ? _repo.loadFromFile(entry.location, selectDepot: selectDepot)
          : _repo.loadFromInput(entry.location, selectDepot: selectDepot),
      '已切换到「${entry.displayName}」',
    );
  }

  Future<void> _reload() => _runLoad('reload', _repo.reloadCurrent, '已重新加载');

  Future<void> _setHomeSite(Site? site, String identity) async {
    try {
      await _repo.setDefaultHomeSite(site, configIdentity: identity);
    } catch (error) {
      if (_repo.homeSiteSaveError == null) {
        _toast(_errorText(error), type: AppMessageType.error);
      }
    }
  }

  Widget _buildHomeSiteCard() => StreamBuilder<void>(
    stream: _repo.homeSitePreferencesStream,
    builder: (context, _) {
      final sites = _repo.availableHomeSites;
      // 下拉额外包含内置虚拟站（豆瓣热播）；footer 的失效提示仍按配置站源算（§17）
      final choices = _repo.homeSiteChoices;
      final identity = _repo.currentConfigIdentity;
      final preferred = _repo.defaultHomeSite;
      final fallback = _repo.homeSiteFallbackMessage;
      final selected = preferred == null ? -1 : choices.indexOf(preferred);
      final enabled =
          identity != null &&
          _repo.homeSiteReadError == null &&
          (choices.isNotEmpty || _repo.homeSitePreference != null);
      final row = SettingsRow(
        title: '首页默认站源',
        searchSelectLabels: false,
        searchLabels: const ['自动选择'],
        description: _repo.currentVodConfig.sites.isEmpty
            ? '请先导入包含站点的配置'
            : '下次启动或切回此配置时生效；标题栏临时切站不会修改此偏好。「自动选择」= 没有固定站源时默认落在「豆瓣热播」。',
        trailing: SettingsSelect<int>(
          controlKey: const ValueKey('default-home-site'),
          label: '首页默认站源',
          value: fallback == null ? selected : -2,
          disabledOptions: const {-2},
          options: {
            -1: '自动选择',
            if (fallback != null) -2: '已失效：${_repo.homeSitePreference!.name}',
            for (var i = 0; i < choices.length; i++)
              i:
                  choices.where((site) => site.name == choices[i].name).length >
                      1
                  ? '${choices[i].name}（${choices[i].key}）'
                  : choices[i].name,
          },
          onChanged: !enabled
              ? null
              : (index) => unawaited(
                  _setHomeSite(index == -1 ? null : choices[index], identity),
                ),
        ),
        footer:
            (sites.length < _repo.currentVodConfig.sites.length ||
                fallback != null)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (sites.length < _repo.currentVodConfig.sites.length)
                    Text(
                      '无有效请求路径或标识重复的站源不可设为默认；可选择不代表远端可用。',
                      style: TextStyle(
                        fontSize: AppType.caption,
                        color: context.palette.textSub,
                      ),
                    ),
                  if (fallback != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      fallback,
                      style: TextStyle(
                        fontSize: AppType.body,
                        color: context.palette.warning,
                      ),
                    ),
                  ],
                ],
              )
            : null,
      );
      return SettingsGroup(title: '首页', children: [row]);
    },
  );

  /// 打开站点体检：先确保本地站点服务就绪，再把开关状态推到 Java 侧，
  /// 然后逐站探测（弹窗内部负责分批与进度）。
  Future<void> _openSelfCheck(VodConfig config) async {
    final sites = config.sites.where((site) => site.usesCompanion).toList();
    if (sites.isEmpty) {
      _toast('当前配置没有需要本地站点服务的站源');
      return;
    }

    final manager = CompanionProcessManager();
    if (!manager.isRunning) {
      _toast('正在启动本地站点服务…');
      final started = await manager.start();
      if (!started || !manager.isRunning) {
        _toast('本地站点服务未启动，无法体检', type: AppMessageType.warning);
        return;
      }
    }
    // 复用全局客户端；为空时（仅测试）才临时创建
    final api =
        widget.companionSpiderApi ??
        CompanionSpiderApi(processManager: manager);
    // 服务刚启动时 Java 侧默认关闭自检：这里补一次下发，保证"能点按钮"就"能跑体检"。
    await api.configureSelfCheck(true);

    if (!mounted) return;
    await showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SiteSelfCheckDialog(sites: sites, api: api),
    );
  }

  bool _testingAll = false;

  Future<void> _probe(ConfigSourceEntry entry) async {
    if (!_probing.add(entry.location)) return;
    setState(() {});
    ConfigProbeResult result;
    try {
      result = await _repo.probeSource(entry.location);
    } catch (error) {
      result = ConfigProbeResult(
        kind: ConfigProbeKind.unreachable,
        latency: Duration.zero,
        message: _errorText(error),
      );
    }
    if (!mounted) return;
    setState(() {
      _probing.remove(entry.location);
      if (_settings.configSources.any(
        (source) => source.location == entry.location,
      )) {
        _probeResults[entry.location] = result;
      }
    });
  }

  Future<void> _probeAll(List<ConfigSourceEntry> entries) async {
    if (_testingAll) return;
    setState(() => _testingAll = true);
    try {
      await Future.wait(entries.map(_probe));
    } finally {
      if (mounted) setState(() => _testingAll = false);
    }
  }

  Future<void> _editNote(ConfigSourceEntry entry) => showAppDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SourceNoteDialog(
      initialNote: entry.note,
      onSave: (note) => _settings.updateConfigSourceNote(entry.location, note),
    ),
  );

  Future<void> _rename(ConfigSourceEntry entry) async {
    final name = await showAppDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initialName: entry.name),
    );
    if (name == null) return;
    await _saveWithStatus(_settings.renameConfigSource(entry.location, name));
  }

  Future<void> _remove(ConfigSourceEntry entry) async {
    final confirmed = await confirmSettingsAction(
      context,
      title: '移除配置源',
      message: '从历史中移除「${entry.displayName}」？\n不影响当前已加载的配置，也不会删除本地文件。',
      confirmLabel: '移除',
    );
    if (!confirmed || !mounted) return;
    await _saveWithStatus(_settings.removeConfigSource(entry.location));
    if (mounted) setState(() => _probeResults.remove(entry.location));
  }

  Future<String?> _defaultPickExportPath(String suggestedName) async {
    final location = await getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: const [
        XTypeGroup(label: 'JSON 配置', extensions: ['json']),
      ],
    );
    return location?.path;
  }

  Future<void> _export() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final picker = widget.pickExportPath ?? _defaultPickExportPath;
      var path = await picker('xiugou-tv-config.json');
      if (path == null || path.trim().isEmpty) return;
      if (!path.toLowerCase().endsWith('.json')) path = '$path.json';
      await _repo.exportCurrentConfig(path);
      _toast('已导出到 $path', type: AppMessageType.success);
    } catch (error) {
      _toast('导出失败：${_errorText(error)}', type: AppMessageType.error);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 配置来源随配置一同变化：每次配置广播后按仓库当前来源重建
    return StreamBuilder<VodConfig>(
      stream: _configStream,
      initialData: _repo.currentVodConfig,
      builder: (context, configSnap) => StreamBuilder<List<ConfigSourceEntry>>(
        stream: _sourcesStream,
        initialData: _settings.configSources,
        builder: (context, sourcesSnap) => StreamBuilder<SelfCheckPreferences>(
          stream: _selfCheckStream,
          initialData: _settings.selfCheckPreferences,
          builder: (context, selfCheckSnap) => _buildContent(
            configSnap.data ?? _repo.currentVodConfig,
            _repo.currentSourceKind,
            _repo.currentSourceLocation,
            sourcesSnap.data ?? const [],
            (selfCheckSnap.data ?? _settings.selfCheckPreferences).enabled,
          ),
        ),
      ),
    );
  }

  Widget _buildContent(
    VodConfig config,
    ConfigSourceKind? currentKind,
    String? currentLocation,
    List<ConfigSourceEntry> sources,
    bool selfCheckEnabled,
  ) {
    final hasConfig = config.sites.isNotEmpty || config.lives.isNotEmpty;
    final canReload =
        hasConfig && currentKind != null && currentLocation != null;
    final canCheck = config.sites.any((site) => site.usesCompanion);
    final current = sources
        .where((e) => e.kind == currentKind && e.location == currentLocation)
        .firstOrNull;
    final p = context.palette;
    final document = context.findAncestorStateOfType<_SettingsDocumentState>();
    _categories.selected.retainAll(sources.map((entry) => entry.location));
    final visibleSources = sources
        .where((e) => _categoryFilter == null || e.category == _categoryFilter)
        .toList();

    const addLabel = '添加配置源';
    const testAllLabel = '全部测试';
    return _PanelScaffold(
      title: '配置源管理',
      subtitle: '管理订阅地址与本地配置，测试连通性，一键切换、重新加载或导出',
      sourceSection: true,
      actions: [
        SettingsSearchTarget(
          title: addLabel,
          child: CurtainButton(
            label: addLabel,
            icon: Icons.add_rounded,
            onPressed: _loadingKey == null
                ? () => widget.onAddConfig(context)
                : null,
          ),
        ),
      ],
      children: [
        _importRow(StreamBuilder(
          stream: _importPreferencesStream,
          builder: (context, _) => SettingsRow(
            title: '多仓全量导入',
            description: '合并各子仓站点，并参与现有聚合搜索。仅影响下一次主动导入或重新加载，当前配置保持不变。',
            trailing: Switch.adaptive(
              value: _settings.configImportPreferences.aggregate,
              onChanged: _settings.configImportReadFailed || _loadingKey != null ? null : (value) async {
                try { await _settings.setAggregateImport(value); }
                catch (_) { _toast('多仓导入偏好保存失败，请重试', type: AppMessageType.error); }
              },
            ),
          ),
        )),
        if (_settings.configImportReadFailed)
          _SourceNotice('多仓导入偏好读取失败，按关闭处理并保护原文件。请修复后重启。', color: p.danger),
        if (_repo.currentImportIsAggregate) ...[
          _SourceNotice('当前为聚合快照。导出保留分仓上下文；旧版程序须先恢复导入前快照。', color: p.warning),
          TextButton(onPressed: _loadingKey != null ? null : () =>
            _runLoad('rollback', _repo.restoreBeforeAggregate, '已恢复导入前快照'),
            child: const Text('恢复导入前快照')),
        ],
        if (_repo.lastAggregateReport case final report?)
          Text('最近多仓导入：${report.leaves.length} 个成功分仓，${report.issues.length} 项失败'
            '${report.emptyBranches.isEmpty ? '' : '；无点播站点：${report.emptyBranches.join('、')}'}'),
        if (_settings.sourcesReadFailed) ...[
          _SourceNotice('配置源目录读取失败，已保护原文件。请修复后重启。', color: p.danger),
          const SizedBox(height: 16),
        ],
        _SourceManagementLayout(
          rail: SourceCategoryRail(
            inline: true,
            categories: sources.map((e) => e.category),
            directory: _settings.configSourceCategories,
            controller: _categories,
            selected: _categoryFilter,
            onSelected: (category) =>
                setState(() => _categoryFilter = category),
            onRename: (name) => unawaited(_renameCategory(name)),
            onDelete: (name) => unawaited(_deleteCategory(name)),
          ),
          collection: SourceCollectionCard(
            title: '配置源历史（${sources.length}）',
            actions: [
              SettingsSearchTarget(
                title: testAllLabel,
                child: FocusOutline(
                  radius: AppRadii.pill,
                  child: TextButton.icon(
                    key: const ValueKey('config-source-test-all'),
                    style: sourceTextActionStyle(context, secondary: true),
                    icon: const Icon(Icons.network_check_outlined, size: 14),
                    label: Text(_testingAll ? '测试中…' : testAllLabel),
                    onPressed: _testingAll || sources.isEmpty
                        ? null
                        : () => _probeAll(sources),
                  ),
                ),
              ),
            ],
            toolbar: SourceCategoryToolbar(
              controller: _categories,
              visibleLocations: visibleSources.map((e) => e.location),
            ),
            body: visibleSources.isEmpty
                ? SourceHistoryEmpty(
                    title: sources.isEmpty ? '暂无记录' : '此分类暂无源',
                    description: sources.isEmpty
                        ? '通过「添加配置源」成功加载的地址或本地文件会自动出现在这里。'
                        : '可选择其他分类中的源，再分配到这里。',
                  )
                : SourceHistoryTable(
                    key: const ValueKey('config-source-table'),
                    category: _categoryFilter,
                    itemCount: visibleSources.length,
                    itemBuilder: (context, index) {
                      final entry = visibleSources[index];
                      return _SourceRow(
                        key: ValueKey('config-source-row:${entry.location}'),
                        controller: _categories,
                        entry: entry,
                        isCurrent: entry == current,
                        probe: _probeResults[entry.location],
                        probing: _probing.contains(entry.location),
                        loading: _loadingKey == entry.location,
                        loadDisabled: _loadingKey != null,
                        onUse: () => _useEntry(entry),
                        onProbe: () => _probe(entry),
                        onRename: () => _rename(entry),
                        onNote: () => _editNote(entry),
                        onRemove: () => _remove(entry),
                      );
                    },
                  ),
          ),
        ),
        SizedBox(height: context.isGlass ? 15 : AppSpacing.xl),
        if (_repo.sourceRecoveryError case final error?) ...[
          _SourceNotice(error, color: p.warning),
          const SizedBox(height: 16),
        ],
        _SourceGroup(
          title: '当前配置',
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SourceInlineRow(
                    label: _SourceLabel(
                      name: hasConfig
                          ? current?.displayName ?? currentLocation ?? '粘贴内容'
                          : '尚未加载配置',
                      description: hasConfig && currentLocation != null
                          ? _configOrigin(currentKind, currentLocation)
                          : null,
                    ),
                    trailing: [
                      _StatChip(label: '站点', value: config.sites.length),
                      _StatChip(label: '直播', value: config.lives.length),
                      _StatChip(label: '解析', value: config.parses.length),
                    ],
                  ),
                  if (currentLocation != null) ...[
                    const SizedBox(height: 12),
                    DecoratedBox(
                      key: const ValueKey('current-config-address'),
                      decoration: BoxDecoration(
                        color: context.isGlass ? GlassTokens.wash(context) : p.s2,
                        border: Border.all(color: p.line),
                        borderRadius: BorderRadius.circular(context.isGlass ? 12 : AppRadii.sm),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: SelectableText(
                          currentLocation,
                          style: TextStyle(
                            fontSize: AppType.caption,
                            fontFamily: context.isGlass ? 'Consolas' : null,
                            color: p.t2,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      CurtainButton(
                        label: '重新加载',
                        icon: Icons.refresh_rounded,
                        variant: CurtainButtonVariant.secondary,
                        loading: _loadingKey == 'reload',
                        onPressed: canReload && _loadingKey == null
                            ? _reload
                            : null,
                      ),
                      CurtainButton(
                        label: '导出当前配置',
                        icon: Icons.file_download_outlined,
                        variant: CurtainButtonVariant.secondary,
                        loading: _exporting,
                        onPressed: hasConfig && !_exporting ? _export : null,
                      ),
                      CurtainButton(
                        key: const ValueKey('config-source-self-check'),
                        label: '站点体检',
                        icon: Icons.memory_outlined,
                        variant: CurtainButtonVariant.secondary,
                        onPressed: selfCheckEnabled && canCheck
                            ? () => _openSelfCheck(config)
                            : null,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (!selfCheckEnabled)
              _SourceGroupNote(
                '「站点体检」需先在「通用」中开启「站点自检」开关；关闭时不打印体检日志，也不发起探测。',
                action: document == null
                    ? null
                    : FocusOutline(
                        radius: AppRadii.pill,
                        child: TextButton(
                          key: const ValueKey('config-source-open-general'),
                          style: sourceTextActionStyle(context),
                          onPressed: () =>
                              document.open(SettingsSection.general),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('前往通用'),
                              Icon(Icons.chevron_right_rounded, size: 14),
                            ],
                          ),
                        ),
                      ),
              )
            else if (!canCheck)
              const _SourceGroupNote('当前配置没有需要本地站点服务的站源（csp_ / .js 等），无需体检。'),
          ],
        ),
        SizedBox(height: context.isGlass ? 15 : AppSpacing.xl),
        _buildHomeSiteCard(),
      ],
    );
  }
}

String _configOrigin(ConfigSourceKind? kind, String location) {
  if (kind != ConfigSourceKind.file) return '远程订阅';
  // Local packages are persisted as the extracted entry file, not the ZIP.
  final root = Directory(
    '${DataDirectoryManager.currentPath}${Platform.pathSeparator}catvod',
  ).absolute.uri;
  final file = File(location).absolute.uri.normalizePath();
  final base = root.normalizePath().path;
  final path = file.path;
  final inStore = Platform.isWindows
      ? path.toLowerCase().startsWith(base.toLowerCase())
      : path.startsWith(base);
  final relative = inStore ? path.substring(base.length) : '';
  return RegExp(r'^[^/]+-[a-f0-9]{10}/').hasMatch(relative) ? '本地包' : '本地文件';
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    super.key,
    required this.controller,
    required this.entry,
    required this.isCurrent,
    required this.probe,
    required this.probing,
    required this.loading,
    required this.loadDisabled,
    required this.onUse,
    required this.onProbe,
    required this.onRename,
    required this.onNote,
    required this.onRemove,
  });

  final SourceCategoryController controller;
  final ConfigSourceEntry entry;
  final ConfigProbeResult? probe;
  final bool isCurrent, probing, loading, loadDisabled;
  final VoidCallback onUse, onProbe, onRename, onNote, onRemove;

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: entry.location));
      showAppMessage('地址已复制', type: AppMessageType.success);
    } catch (_) {
      showAppMessage('复制失败，请重试', type: AppMessageType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final depot =
        entry.isDepot ??
        switch (probe?.kind) {
          ConfigProbeKind.depot => true,
          ConfigProbeKind.vodConfig || ConfigProbeKind.cmsList => false,
          _ => null,
        };
    final type = switch (depot) {
      true => const SourceTableBadge('多仓', icon: Icons.layers_outlined),
      false => const SourceTableBadge('单仓', outlined: true),
      null => SourceTableBadge(
        '待识别',
        color: p.warning,
        icon: Icons.help_outline_rounded,
      ),
    };
    return SourceCategoryRow(
      controller: controller,
      location: entry.location,
      label: entry.displayName,
      category: entry.category,
      type: Align(alignment: Alignment.centerLeft, widthFactor: 1, child: type),
      status: _ProbeLine(
        probe: probe,
        probing: probing,
        local: entry.kind == ConfigSourceKind.file,
      ),
      actions: [
        _SourceUseButton(
          key: ValueKey('config-source-use:${entry.location}'),
          label: isCurrent ? '重新使用' : '使用',
          busy: loading,
          onPressed: loadDisabled ? null : onUse,
        ),
        SourceIconButton(
          key: ValueKey('config-source-copy:${entry.location}'),
          tooltip: '复制地址',
          icon: Icons.copy_outlined,
          onPressed: loadDisabled ? null : _copy,
        ),
        FocusOutline(
          radius: AppRadii.pill,
          child: PopupMenuButton<String>(
            key: ValueKey('config-source-more:${entry.location}'),
            tooltip: '更多操作',
            enabled: !loadDisabled,
            icon: const Icon(Icons.more_horiz_rounded),
            style: sourceIconStyle(context),
            color: p.pop,
            onSelected: (action) => switch (action) {
              'test' => onProbe(),
              'note' => onNote(),
              'rename' => onRename(),
              _ => onRemove(),
            },
            itemBuilder: (_) => [
              sourceMenuItem(
                context,
                'test',
                '测试连通性',
                key: ValueKey('config-source-test:${entry.location}'),
                icon: Icons.network_check_outlined,
                enabled: !probing,
              ),
              sourceMenuItem(
                context,
                'note',
                '编辑备注',
                key: ValueKey('config-source-note:${entry.location}'),
                icon: Icons.chat_bubble_outline_rounded,
              ),
              sourceMenuItem(
                context,
                'rename',
                '重命名',
                icon: Icons.edit_outlined,
              ),
              const PopupMenuDivider(height: 9),
              sourceMenuItem(
                context,
                'remove',
                '移除',
                icon: Icons.delete_outline,
                danger: true,
              ),
            ],
          ),
        ),
      ],
      child: _SourceHistoryLabel(
        name: entry.displayName,
        current: isCurrent,
        note: entry.note.trim(),
        detail: entry.location,
        detailKey: ValueKey('config-source-label:${entry.location}'),
        tooltip:
            '${entry.location}\n${entry.siteCount} 个站点 · 上次使用 ${_formatTime(entry.lastUsedAt)}',
      ),
    );
  }
}

class _ProbeLine extends StatelessWidget {
  const _ProbeLine({
    required this.probe,
    required this.probing,
    required this.local,
  });

  final ConfigProbeResult? probe;
  final bool probing, local;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final result = probe;
    final caption = TextStyle(fontSize: AppType.caption, color: p.t2);
    Widget child;
    if (probing) {
      child = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _SourceSpinner(size: 12),
          const SizedBox(width: 6),
          Flexible(child: Text('测试中…', style: caption)),
        ],
      );
    } else if (result == null) {
      child = Text('未测试', style: caption.copyWith(color: p.t3));
    } else {
      final ms = result.latency.inMilliseconds;
      final latency = ms >= 1000
          ? '${(ms / 1000).toStringAsFixed(1)}s'
          : '${ms}ms';
      final slow = !local && ms >= 1500;
      final invalid = result.kind == ConfigProbeKind.invalid;
      child = Tooltip(
        message: '${result.message} · $latency',
        child: SourceTableBadge(
          result.ok
              ? (local ? '可读取' : latency)
              : invalid
              ? '格式无效'
              : '不可达',
          color: result.ok
              ? (slow ? p.warning : p.success)
              : invalid
              ? p.warning
              : p.danger,
          icon: result.ok
              ? (slow ? Icons.warning_amber_rounded : Icons.check_rounded)
              : invalid
              ? Icons.warning_amber_rounded
              : Icons.close_rounded,
        ),
      );
    }
    return Semantics(
      liveRegion: true,
      child: Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        child: child,
      ),
    );
  }
}

Widget _importRow(Widget child) => Builder(
  builder: (context) => context.isGlass
      ? Padding(
          padding: const EdgeInsets.only(bottom: 15),
          child: DecoratedBox(
            decoration: GlassTokens.decoration(context),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: SettingsPane.narrow(context) ? 13 : 18,
                vertical: 11,
              ),
              child: child,
            ),
          ),
        )
      : child,
);
