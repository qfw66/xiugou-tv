part of 'settings_page.dart';

/// 通用：启动与页面行为偏好
class GeneralSettingsPanel extends StatelessWidget {
  final ConfigRepository configRepository;
  final SettingsRepository settingsRepository;
  final DesktopControlsController desktopControls;
  final CacheMaintenance? cacheMaintenance;
  final EpgRepository? epgRepository;
  final DataBackupService? dataBackupService;
  final bool Function()? isPlaybackActive;
  final Future<String?> Function(String suggestedName)? pickBackupSavePath;
  final Future<String?> Function()? pickBackupOpenPath;
  final CompanionSpiderApi? companionSpiderApi;

  const GeneralSettingsPanel({
    super.key,
    required this.configRepository,
    required this.settingsRepository,
    required this.desktopControls,
    this.cacheMaintenance,
    this.epgRepository,
    this.dataBackupService,
    this.isPlaybackActive,
    this.pickBackupSavePath,
    this.pickBackupOpenPath,
    this.companionSpiderApi,
  });

  Future<void> _setNextEntry(StartupEntry entry) {
    final repository = settingsRepository;
    return _saveWithStatus(
      repository.updateStartupPreferences(
        repository.startupPreferences.copyWith(nextEntry: entry),
      ),
    );
  }

  Future<void> _setSearchDisplay(SearchDisplay display) {
    final repository = settingsRepository;
    return _saveWithStatus(
      repository.updateSearchPreferences(
        repository.searchPreferences.copyWith(display: display),
      ),
    );
  }

  Future<void> _setSearchAggregate(bool aggregate) {
    final repository = settingsRepository;
    return _saveWithStatus(
      repository.updateSearchPreferences(
        repository.searchPreferences.copyWith(aggregate: aggregate),
      ),
    );
  }

  Future<void> _setFilterBarExpanded(bool expanded) {
    final repository = settingsRepository;
    return _saveWithStatus(
      repository.updateSearchPreferences(
        repository.searchPreferences.copyWith(filterBarExpanded: expanded),
      ),
    );
  }

  Future<void> _chooseAggregateSites(BuildContext context) async {
    final repository = settingsRepository;
    final configId = configRepository.currentConfigIdentity;
    if (configId == null) return;
    final sites = configRepository.currentVodConfig.searchableSites.toList();
    final keys = sites.map((site) => site.key).toSet();
    final current = repository.searchPreferences.aggregateSitesFor(configId);
    final selected = await showAppDialog<Set<String>>(
      context: context,
      builder: (_) => SearchSiteSelectionDialog(
        sites: sites,
        selectedKeys: current?.intersection(keys) ?? keys,
      ),
    );
    if (selected == null || !context.mounted) return;
    if (configId != configRepository.currentConfigIdentity) {
      showAppMessage('配置源已切换，请重新选择搜索站点');
      return;
    }
    final available = configRepository.currentVodConfig.searchableSites
        .map((site) => site.key)
        .toSet();
    final all = keys.isNotEmpty && selected.containsAll(keys);
    await _saveWithStatus(
      repository.updateSearchPreferences(
        repository.searchPreferences.withAggregateSites(
          configId,
          all ? null : selected.intersection(available),
        ),
      ),
    );
  }

  /// 切换「站点自检」开关：先落盘，成功后再同步给本地站点服务。
  ///
  /// 顺序很重要：先持久化再下发，避免"磁盘没记住、进程却已开启"的错位状态；
  /// 服务未运行时 [CompanionSpiderApi.configureSelfCheck] 返回 false，
  /// 下次懒启动会按设置自动补发（见 SiteApi）。
  Future<void> _setSelfCheck(bool enabled) async {
    final repository = settingsRepository;
    try {
      await repository.updateSelfCheckPreferences(
        repository.selfCheckPreferences.copyWith(enabled: enabled),
      );
    } catch (_) {
      // 落盘失败：保存横幅已提示，开关保持内存旧值对应的展示
      return;
    }
    await (companionSpiderApi ?? CompanionSpiderApi()).configureSelfCheck(
      enabled,
    );
  }

  Future<void> _setHistoryLimit(BuildContext context, int value) async {
    final repository = settingsRepository;
    if (value == repository.historyPreferences.limit) return;

    if (value < repository.historyPreferences.limit) {
      final count = configRepository.historyRecords.length;
      final deleteCount = count > value ? count - value : 0;
      final confirmed = await confirmSettingsAction(
        context,
        title: '降低历史记录数量',
        message: deleteCount > 0
            ? '将最多保留 $value 条播放历史，超出上限的最旧 $deleteCount 条记录将被立即删除且不可恢复。'
            : '历史将最多保留 $value 条；当前 $count 条记录不受影响。',
        confirmLabel: '保留 $value 条',
        destructive: deleteCount > 0,
      );
      if (!confirmed || !context.mounted) return;
    }

    try {
      await repository.updateHistoryPreferences(
        repository.historyPreferences.copyWith(limit: value),
      );
    } catch (_) {
      // 偏好保存失败：保存横幅已提示；不触发裁剪（避免「设置未保存却已删数据」）
      return;
    }
    await configRepository.setHistoryLimit(value);
  }

  Widget _traySettings() => StreamBuilder<DesktopControlsPreferences>(
    stream: settingsRepository.desktopControlsPreferencesStream,
    initialData: settingsRepository.desktopControlsPreferences,
    builder: (context, _) => ValueListenableBuilder<TrayStatus>(
      valueListenable: desktopControls.trayStatus,
      builder: (context, status, _) {
        final preferences = settingsRepository.desktopControlsPreferences;
        final readFailed = settingsRepository.desktopControlsReadFailed;
        final details = _desktopNativeDetails(status.errorCode, status.message);
        return SettingsGroup(
          title: '桌面控制',
          children: [
            SettingsRow(
              title: '关闭窗口时',
              description: '选择直接退出、缩小到托盘，或恢复每次询问。托盘不可用时保留窗口。',
              controlWidth: 240,
              trailing: SettingsSelect<DesktopCloseBehavior>(
                controlKey: const ValueKey('desktop-close-behavior'),
                label: '关闭窗口时',
                value: preferences.closeBehavior,
                options: const {
                  DesktopCloseBehavior.ask: '每次询问',
                  DesktopCloseBehavior.exit: '直接关闭',
                  DesktopCloseBehavior.tray: '缩小到托盘',
                },
                onChanged: readFailed
                    ? null
                    : (value) => unawaited(
                        _saveWithStatus(
                          settingsRepository.updateDesktopControlsPreferences(
                            settingsRepository.desktopControlsPreferences
                                .copyWith(closeBehavior: value),
                          ),
                        ),
                      ),
              ),
            ),
            SettingsRow(
              title: '最小化到托盘',
              description: !preferences.minimizeToTray
                  ? '最小化时保留在任务栏。'
                  : status.available
                  ? '托盘可用，最小化时隐藏窗口。'
                  : '托盘不可用，最小化时回退到任务栏。${details.isEmpty ? '' : '\n$details'}',
              searchDescription: '最小化到托盘，托盘不可用时回退到任务栏',
              descriptionColor: preferences.minimizeToTray && !status.available
                  ? context.palette.warning
                  : null,
              controlWidth: 56,
              trailing: Switch(
                key: const ValueKey('minimize-to-tray'),
                value: preferences.minimizeToTray,
                onChanged: readFailed
                    ? null
                    : (value) => unawaited(
                        _saveWithStatus(
                          settingsRepository.updateDesktopControlsPreferences(
                            settingsRepository.desktopControlsPreferences
                                .copyWith(minimizeToTray: value),
                          ),
                        ),
                      ),
              ),
            ),
            if (readFailed)
              _DesktopControlsReadFailure(
                repository: settingsRepository,
                reloadKey: const ValueKey('reload-tray-preferences'),
              ),
          ],
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    return _PanelScaffold(
      title: '通用',
      subtitle: '启动与页面行为偏好。',
      children: [
        if (Platform.isWindows) _traySettings(),
        SettingsGroup(
          title: '启动',
          children: [
            StreamBuilder<StartupPreferences>(
              stream: settingsRepository.startupPreferencesStream,
              builder: (context, _) {
                final repository = settingsRepository;
                final preferences = repository.startupPreferences;
                final readFailed = repository.startupReadFailed;
                return SettingsRow(
                  title: '下次进入页面',
                  description: readFailed
                      ? '启动偏好读取失败，原文件已保留；当前按默认（点播首页）运行。修复文件后可重新读取。'
                      : '下次启动应用时生效；「上次入口」恢复上次使用的主入口。',
                  descriptionColor: readFailed ? context.palette.warning : null,
                  controlWidth: 240,
                  trailing: SettingsSelect<StartupEntry>(
                    controlKey: const ValueKey('startup-entry'),
                    label: '下次进入页面',
                    value: preferences.nextEntry,
                    options: const {
                      StartupEntry.vod: '点播首页',
                      StartupEntry.live: '直播',
                      StartupEntry.last: '上次入口',
                    },
                    onChanged: readFailed
                        ? null
                        : (entry) => unawaited(_setNextEntry(entry)),
                  ),
                  footer: readFailed
                      ? Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () => unawaited(
                              _saveWithStatus(
                                repository.reloadStartupPreferences(),
                              ),
                            ),
                            child: const Text('重新读取启动偏好'),
                          ),
                        )
                      : null,
                );
              },
            ),
            StreamBuilder<StartupPreferences>(
              stream: settingsRepository.startupPreferencesStream,
              builder: (context, _) {
                final repository = settingsRepository;
                final readFailed = repository.startupReadFailed;
                return SettingsRow(
                  title: '进入直播时自动预览',
                  description: readFailed ? '启动偏好读取失败，暂不可修改。' : '',
                  descriptionColor: readFailed ? context.palette.warning : null,
                  controlWidth: 56,
                  trailing: Switch.adaptive(
                    key: const ValueKey('startup-auto-preview-live'),
                    value: repository.startupPreferences.autoPreviewLive,
                    onChanged: readFailed
                        ? null
                        : (value) => unawaited(
                            _saveWithStatus(
                              repository.updateStartupPreferences(
                                repository.startupPreferences.copyWith(
                                  autoPreviewLive: value,
                                ),
                              ),
                            ),
                          ),
                  ),
                );
              },
            ),
          ],
        ),
        SettingsGroup(
          title: '搜索与筛选',
          children: [
            StreamBuilder<SearchPreferences>(
              stream: settingsRepository.searchPreferencesStream,
              builder: (context, _) {
                final repository = settingsRepository;
                final preferences = repository.searchPreferences;
                final readFailed = repository.searchReadFailed;
                return SettingsRow(
                  title: '搜索显示',
                  description: readFailed
                      ? '搜索偏好读取失败，原文件已保留；当前按默认（海报模式 / 聚合开）运行。修复文件后可重新读取。'
                      : '仅作用于搜索结果展示；切换即时生效。',
                  descriptionColor: readFailed ? context.palette.warning : null,
                  trailing: Semantics(
                    label: '搜索显示',
                    child: CurtainSegmented<SearchDisplay>(
                      key: const ValueKey('search-display'),
                      value: preferences.display,
                      options: const [
                        CurtainOption(
                          value: SearchDisplay.poster,
                          label: '海报模式',
                        ),
                        CurtainOption(value: SearchDisplay.list, label: '文字列表'),
                      ],
                      onChanged: readFailed
                          ? null
                          : (display) => unawaited(_setSearchDisplay(display)),
                    ),
                  ),
                  footer: readFailed
                      ? Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () => unawaited(
                              _saveWithStatus(
                                repository.reloadSearchPreferences(),
                              ),
                            ),
                            child: const Text('重新读取搜索偏好'),
                          ),
                        )
                      : null,
                );
              },
            ),
            StreamBuilder<SearchPreferences>(
              stream: settingsRepository.searchPreferencesStream,
              builder: (context, _) {
                final repository = settingsRepository;
                final preferences = repository.searchPreferences;
                final readFailed = repository.searchReadFailed;
                return SettingsRow(
                  title: '聚合搜索',
                  description: readFailed
                      ? '聚合搜索暂不可用（搜索偏好读取失败），修复文件后可重新读取。'
                      : '开启时并发检索所选站点；关闭后仅检索当前站源。',
                  descriptionColor: readFailed ? context.palette.warning : null,
                  trailing: Switch.adaptive(
                    key: const ValueKey('search-aggregate'),
                    value: preferences.aggregate,
                    onChanged: readFailed
                        ? null
                        : (value) => unawaited(_setSearchAggregate(value)),
                  ),
                );
              },
            ),
            StreamBuilder<VodConfig>(
              stream: configRepository.vodConfigStream,
              builder: (context, _) => StreamBuilder<SearchPreferences>(
                stream: settingsRepository.searchPreferencesStream,
                builder: (context, _) {
                  final repository = settingsRepository;
                  final preferences = repository.searchPreferences;
                  final sites =
                      configRepository.currentVodConfig.searchableSites;
                  final keys = preferences.aggregateSitesFor(
                    configRepository.currentConfigIdentity,
                  );
                  final selectedCount = keys == null
                      ? sites.length
                      : sites.where((site) => keys.contains(site.key)).length;
                  final enabled =
                      sites.isNotEmpty &&
                      preferences.aggregate &&
                      !repository.searchReadFailed;
                  return SettingsRow(
                    title: '聚合搜索站点',
                    description: keys == null
                        ? '默认搜索全部可搜索站点（$selectedCount 个）'
                        : '已选择 $selectedCount/${sites.length} 个可搜索站点',
                    descriptionColor: enabled ? null : context.palette.textDim,
                    trailing: CurtainButton(
                      key: const ValueKey('aggregate-search-sites'),
                      onPressed: enabled
                          ? () => unawaited(_chooseAggregateSites(context))
                          : null,
                      label: '选择站点',
                      variant: CurtainButtonVariant.secondary,
                    ),
                  );
                },
              ),
            ),
            // 分类页筛选条默认展开：与搜索偏好同存一个文件（search_preferences.json）。
            StreamBuilder<SearchPreferences>(
              stream: settingsRepository.searchPreferencesStream,
              builder: (context, _) {
                final repository = settingsRepository;
                final preferences = repository.searchPreferences;
                final readFailed = repository.searchReadFailed;
                return SettingsRow(
                  title: '分类页筛选条默认展开',
                  description: readFailed
                      ? '暂不可用（搜索偏好读取失败），当前按默认展开；修复文件后可重新读取。'
                      : '站源提供筛选条件时，进入分类页是否直接展开筛选行；关闭时只显示「筛选」按钮，点击可临时展开。',
                  descriptionColor: readFailed ? context.palette.warning : null,
                  trailing: Switch.adaptive(
                    key: const ValueKey('filter-bar-expanded'),
                    value: preferences.filterBarExpanded,
                    onChanged: readFailed
                        ? null
                        : (value) => unawaited(_setFilterBarExpanded(value)),
                  ),
                );
              },
            ),
          ],
        ),
        SettingsGroup(
          title: '播放历史',
          children: [
            StreamBuilder<HistoryPreferences>(
              stream: settingsRepository.historyPreferencesStream,
              builder: (context, _) {
                final repository = settingsRepository;
                final preferences = repository.historyPreferences;
                final readFailed = repository.historyReadFailed;
                final displayValues = [
                  ...HistoryPreferences.limitOptions,
                  if (!HistoryPreferences.limitOptions.contains(
                    preferences.limit,
                  ))
                    preferences.limit,
                ]..sort();
                return Column(
                  children: [
                    SettingsRow(
                      title: '历史记录数量',
                      description: readFailed
                          ? '历史偏好读取失败，原文件已保留；当前按默认（150 条）运行。修复文件后可重新读取。'
                          : '播放历史最多保留的条数；超出上限时自动删除最早的记录，降低上限会立即删除超出部分（先确认）。',
                      descriptionColor: readFailed
                          ? context.palette.warning
                          : null,
                      controlWidth: 240,
                      trailing: SettingsSelect<int>(
                        controlKey: const ValueKey('history-limit'),
                        label: '历史记录数量',
                        value: preferences.limit,
                        options: {
                          for (final option in displayValues)
                            option: option == HistoryPreferences.defaultLimit
                                ? '$option 条（默认）'
                                : '$option 条',
                        },
                        onChanged: readFailed
                            ? null
                            : (value) =>
                                  unawaited(_setHistoryLimit(context, value)),
                      ),
                      footer: readFailed
                          ? Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: () => unawaited(
                                  _saveWithStatus(
                                    repository.reloadHistoryPreferences(),
                                  ),
                                ),
                                child: const Text('重新读取历史偏好'),
                              ),
                            )
                          : null,
                    ),
                    const _RowDivider(),
                    SettingsRow(
                      title: '无痕浏览',
                      description:
                          '开启后观看不写入播放历史、也不更新续播进度；'
                          '已有历史不删除，可照常续播。仅影响本应用',
                      trailing: Switch.adaptive(
                        key: const ValueKey('history-incognito'),
                        value: preferences.incognito,
                        onChanged: readFailed
                            ? null
                            : (value) => unawaited(
                                _saveWithStatus(
                                  repository.updateHistoryPreferences(
                                    preferences.copyWith(incognito: value),
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
        SettingsGroup(
          title: '站点服务',
          children: [
            StreamBuilder<SelfCheckPreferences>(
              stream: settingsRepository.selfCheckPreferencesStream,
              builder: (context, _) {
                final repository = settingsRepository;
                final preferences = repository.selfCheckPreferences;
                final readFailed = repository.selfCheckReadFailed;
                return SettingsRow(
                  title: '站点自检',
                  description: readFailed
                      ? '自检偏好读取失败，原文件已保留；当前按默认（关闭）运行。修复文件后可重新读取。'
                      : preferences.enabled
                      ? '已开启：加载加固壳 / 载荷时会在日志打印体检结论（架构是否兼容、是否依赖 ARM-only 原生库）；'
                            '可在「配置源管理」中对当前配置执行「站点体检」。'
                      : '已关闭：不打印任何体检日志，也不允许发起体检。开启后立即同步给本地站点服务，无需重启应用。',
                  descriptionColor: readFailed ? context.palette.warning : null,
                  trailing: Switch.adaptive(
                    key: const ValueKey('site-self-check'),
                    value: preferences.enabled,
                    onChanged: readFailed
                        ? null
                        : (value) => unawaited(_setSelfCheck(value)),
                  ),
                  footer: readFailed
                      ? Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: () => unawaited(
                              _saveWithStatus(
                                repository.reloadSelfCheckPreferences(),
                              ),
                            ),
                            child: const Text('重新读取自检偏好'),
                          ),
                        )
                      : null,
                );
              },
            ),
          ],
        ),
        SettingsGroup(
          title: '网络',
          children: [
            OutboundProxySettingsCard(
              key: ObjectKey(settingsRepository),
              settingsRepository: settingsRepository,
            ),
            _SecureDnsCard(settingsRepository: settingsRepository),
          ],
        ),
        if (cacheMaintenance != null)
          _StorageCacheCard(
            maintenance: cacheMaintenance!,
            epgRepository: epgRepository,
          ),
        if (dataBackupService != null)
          _DataBackupCard(
            service: dataBackupService!,
            isPlaybackActive: isPlaybackActive,
            pickSavePath: pickBackupSavePath,
            pickOpenPath: pickBackupOpenPath,
          ),
      ],
    );
  }
}

// =====================================================================
// 安全 DNS（§14）
// =====================================================================

/// 选择 DoH 服务；「自定义」时展开地址输入框，校验通过（https）才保存。
class _SecureDnsCard extends StatefulWidget {
  final SettingsRepository settingsRepository;

  const _SecureDnsCard({required this.settingsRepository});

  @override
  State<_SecureDnsCard> createState() => _SecureDnsCardState();
}

class _SecureDnsCardState extends State<_SecureDnsCard> {
  late final TextEditingController _urlController = TextEditingController(
    text: widget.settingsRepository.networkPreferences.customDohUrl,
  );
  late final Stream<NetworkPreferences> _stream =
      widget.settingsRepository.networkPreferencesStream;

  /// 选了「自定义」但地址尚未保存时的本地选择（避免下拉框跳回原值）
  bool _customPending = false;
  String? _urlError;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  void _pick(String value) {
    final current = widget.settingsRepository.networkPreferences;
    if (value == NetworkPreferences.custom) {
      // 已有合法地址：直接启用；否则等用户填写并点「应用」
      if (NetworkPreferences.validateCustomUrl(current.customDohUrl) == null) {
        _save(current.copyWith(dohProvider: value));
      } else {
        setState(() => _customPending = true);
      }
      return;
    }
    setState(() {
      _customPending = false;
      _urlError = null;
    });
    _save(current.copyWith(dohProvider: value));
  }

  void _applyCustom() {
    final current = widget.settingsRepository.networkPreferences;
    final url = _urlController.text.trim();
    final error = NetworkPreferences.validateCustomUrl(url);
    setState(() => _urlError = error);
    if (error != null) return;
    setState(() => _customPending = false);
    _save(
      current.copyWith(
        dohProvider: NetworkPreferences.custom,
        customDohUrl: url,
      ),
    );
  }

  void _save(NetworkPreferences next) => unawaited(
    _saveWithStatus(widget.settingsRepository.updateNetworkPreferences(next)),
  );

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<NetworkPreferences>(
      stream: _stream,
      initialData: widget.settingsRepository.networkPreferences,
      builder: (context, snapshot) {
        final repository = widget.settingsRepository;
        final current = snapshot.data ?? repository.networkPreferences;
        final readFailed = repository.networkReadFailed;
        final selected = _customPending
            ? NetworkPreferences.custom
            : current.dohProvider;
        final showCustom = selected == NetworkPreferences.custom;
        return SettingsRow(
          title: '安全 DNS（DoH）',
          description: readFailed
              ? '网络偏好读取失败，原文件已保留；当前按「关闭」运行。修复文件后可重新读取。'
              : '用加密的 DNS 查询站源 / 配置 / 图片等应用内请求的域名，绕开被污染的运营商 DNS；'
                    '查询失败自动回落系统 DNS。视频流（播放器）与 Java 爬虫暂不经过此设置',
          descriptionColor: readFailed ? context.palette.warning : null,
          controlWidth: 240,
          trailing: _OptionDropdown(
            key: const ValueKey('setting-doh-provider'),
            options: [
              for (final o in NetworkPreferences.providers)
                PlayerOption(o.value, o.label),
            ],
            value: selected,
            onChanged: readFailed ? null : _pick,
          ),
          footer: readFailed
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => unawaited(
                      _saveWithStatus(repository.reloadNetworkPreferences()),
                    ),
                    child: const Text('重新读取网络偏好'),
                  ),
                )
              : showCustom
              ? SettingsFieldActions(
                  field: TextField(
                    key: const ValueKey('setting-doh-custom-url'),
                    controller: _urlController,
                    style: TextStyle(
                      fontSize: AppType.label,
                      color: context.palette.t1,
                    ),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(
                        Icons.lock_outline_rounded,
                        size: 16,
                      ),
                      prefixIconConstraints: const BoxConstraints(minWidth: 36),
                      isDense: true,
                      hintText: 'https://example.com/dns-query',
                      errorText: _urlError,
                      errorMaxLines: 3,
                    ),
                    onSubmitted: (_) => _applyCustom(),
                  ),
                  action: CurtainButton(
                    key: const ValueKey('setting-doh-custom-apply'),
                    onPressed: _applyCustom,
                    label: '应用',
                    variant: CurtainButtonVariant.secondary,
                  ),
                )
              : null,
        );
      },
    );
  }
}
