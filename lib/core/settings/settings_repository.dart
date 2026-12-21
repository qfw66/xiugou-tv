import 'dart:async';
import '../config/config_repository.dart';
import '../player/models/player_settings.dart';
import 'models/config_source_entry.dart';
import 'models/config_source_catalog.dart';
import 'models/source_categories.dart';
import 'models/appearance_preferences.dart';
import 'models/custom_theme_style.dart';
import 'models/desktop_controls_preferences.dart';
import 'models/history_preferences.dart';
import 'models/network_preferences.dart';
import 'models/play_skip_preferences.dart';
import 'models/player_shortcut_bindings.dart';
import 'models/search_preferences.dart';
import 'models/self_check_preferences.dart';
import 'models/startup_preferences.dart';
import 'settings_storage.dart';
import 'models/config_import_preferences.dart';

enum SettingsSaveTarget { player, sources, startup, search, history, selfCheck, playSkip, appearance, network, desktopControls, configImport }

/// 磁盘保存状态，与内存值及播放器参数应用结果相互独立。
class SettingsSaveState {
  final bool isSaving;
  final Set<SettingsSaveTarget> failedTargets;
  const SettingsSaveState({this.isSaving = false, this.failedTargets = const {}});
  bool get hasFailure => failedTargets.isNotEmpty;
}

/// 设置中心仓库：播放器首选项与配置源历史的内存状态、广播与串行落盘
class SettingsRepository {
  /// 配置源历史最多保留条数
  static const int maxConfigSources = 30;

  final SettingsStorage _storage;
  final int Function() _now;

  PlayerSettings _playerSettings = PlayerSettings.defaults;
  List<ConfigSourceEntry> _configSources = const [];
  SourceCategories _configSourceCategories = SourceCategories();
  bool _sourcesReadFailed = false;
  StartupPreferences _startupPreferences = const StartupPreferences();
  bool _startupReadFailed = false;
  SearchPreferences _searchPreferences = const SearchPreferences();
  bool _searchReadFailed = false;
  HistoryPreferences _historyPreferences = const HistoryPreferences();
  bool _historyReadFailed = false;
  SelfCheckPreferences _selfCheckPreferences = const SelfCheckPreferences();
  bool _selfCheckReadFailed = false;
  PlaySkipPreferences _playSkipPreferences = const PlaySkipPreferences();
  bool _playSkipReadFailed = false;
  Future<void> _playSkipSaveChain = Future.value();
  AppearancePreferences _appearancePreferences = AppearancePreferences.none;
  AppearancePreferences _activeThemePreferences = AppearancePreferences.none;
  AppearancePreferences? _pendingThemePreferences;
  AppearanceProfile? _activeAppearanceProfile;
  AppearanceProfile? _savedAppearanceProfile;
  bool _appearanceReadFailed = false;
  Future<void> _appearanceSaveChain = Future.value();
  NetworkPreferences _networkPreferences = const NetworkPreferences();
  NetworkPreferences? _pendingNetworkPreferences;
  bool _networkReadFailed = false;
  Future<void> _networkSaveChain = Future.value();
  DesktopControlsPreferences _desktopControlsPreferences = DesktopControlsPreferences.defaults;
  bool _desktopControlsReadFailed = false;
  Future<void> _desktopControlsSaveChain = Future.value();
  ConfigImportPreferences _configImportPreferences = const ConfigImportPreferences();
  bool configImportReadFailed = false;
  Future<void> _configImportSaveChain = Future.value();
  final _configImportController = StreamController<ConfigImportPreferences>.broadcast();
  ConfigImportPreferences get configImportPreferences => _configImportPreferences;
  Stream<ConfigImportPreferences> get configImportPreferencesStream async* {
    yield _configImportPreferences;
    yield* _configImportController.stream;
  }
  Future<void> setAggregateImport(bool enabled) async {
    if (_disposed || configImportReadFailed) throw StateError('导入偏好不可写；请修复文件后重启');
    _configImportPreferences = ConfigImportPreferences(aggregate: enabled);
    _configImportController.add(_configImportPreferences);
    await _persistConfigImport();
  }
  Future<void> _persistConfigImport() {
    final storage = _storage;
    if (storage is! ConfigImportPreferencesStorage) return Future.error(StateError('存储不支持导入偏好'));
    final snapshot = _configImportPreferences;
    return _configImportSaveChain = _enqueueSave(SettingsSaveTarget.configImport,
        _configImportSaveChain, () => (storage as ConfigImportPreferencesStorage).saveConfigImportPreferences(snapshot));
  }

  final _playerSettingsController = StreamController<PlayerSettings>.broadcast();
  final _configSourcesController = StreamController<List<ConfigSourceEntry>>.broadcast();
  final _startupPreferencesController = StreamController<StartupPreferences>.broadcast();
  final _searchPreferencesController = StreamController<SearchPreferences>.broadcast();
  final _historyPreferencesController = StreamController<HistoryPreferences>.broadcast();
  final _selfCheckPreferencesController = StreamController<SelfCheckPreferences>.broadcast();
  final _playSkipPreferencesController = StreamController<PlaySkipPreferences>.broadcast();
  final _appearancePreferencesController = StreamController<AppearancePreferences>.broadcast();
  final _activeThemeController = StreamController<AppearancePreferences>.broadcast();
  final _networkPreferencesController = StreamController<NetworkPreferences>.broadcast();
  final _desktopControlsPreferencesController = StreamController<DesktopControlsPreferences>.broadcast();

  final _saveStateController = StreamController<SettingsSaveState>.broadcast();
  final _failedSaves = <SettingsSaveTarget>{};
  int _pendingSaves = 0;
  bool _disposed = false;

  SettingsSaveState get saveState => SettingsSaveState(
    isSaving: _pendingSaves > 0,
    failedTargets: Set.unmodifiable(_failedSaves),
  );

  Stream<SettingsSaveState> get saveStateStream async* {
    yield saveState;
    yield* _saveStateController.stream;
  }

  void _notifySaveState() {
    if (!_disposed) _saveStateController.add(saveState);
  }

  Future<void> _enqueueSave(SettingsSaveTarget target, Future<void> previous,
      Future<void> Function() save) {
    _pendingSaves++;
    _notifySaveState();
    return previous.catchError((_) {}).then((_) async {
      try {
        await save();
        if (target != SettingsSaveTarget.appearance || _pendingThemePreferences == null) {
          _failedSaves.remove(target);
        }
      } catch (_) {
        _failedSaves.add(target);
        rethrow;
      } finally {
        _pendingSaves--;
        _notifySaveState();
      }
    });
  }

  /// 重试当前失败文件的最新内存快照，不重放旧的失败参数。
  Future<void> retryFailedSaves() async {
    if (_pendingSaves > 0) return;
    final failed = Set.of(_failedSaves);
    await Future.wait([
      if (failed.contains(SettingsSaveTarget.player)) _persistPlayer(),
      if (failed.contains(SettingsSaveTarget.sources)) _persistSources(),
      if (failed.contains(SettingsSaveTarget.startup)) _persistStartupPreferences(),
      if (failed.contains(SettingsSaveTarget.search)) _persistSearchPreferences(),
      if (failed.contains(SettingsSaveTarget.history)) _persistHistoryPreferences(),
      if (failed.contains(SettingsSaveTarget.selfCheck)) _persistSelfCheckPreferences(),
      if (failed.contains(SettingsSaveTarget.playSkip)) _persistPlaySkipPreferences(),
      if (failed.contains(SettingsSaveTarget.appearance))
        _pendingThemePreferences != null
            ? saveThemeStyle(_pendingThemePreferences!.themeSelection, _pendingThemePreferences!.customTheme)
            : _persistAppearancePreferences(),
      if (failed.contains(SettingsSaveTarget.network)) _persistNetworkPreferences(),
      if (failed.contains(SettingsSaveTarget.desktopControls)) _persistDesktopControlsPreferences(),
      if (failed.contains(SettingsSaveTarget.configImport)) _persistConfigImport(),
    ]);
  }

  Future<void> _playerSaveChain = Future<void>.value();
  Future<void> _sourcesSaveChain = Future<void>.value();
  Future<void> _startupPreferencesSaveChain = Future<void>.value();
  Future<void> _searchPreferencesSaveChain = Future<void>.value();
  Future<void> _historyPreferencesSaveChain = Future<void>.value();
  Future<void> _selfCheckPreferencesSaveChain = Future<void>.value();

  SettingsRepository({SettingsStorage? storage, int Function()? clock})
      : _storage = storage ?? SettingsStorage.windows(),
        _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  PlayerSettings get playerSettings => _playerSettings;
  List<ConfigSourceEntry> get configSources => _configSources;
  List<String> get configSourceCategories => _configSourceCategories.names;
  bool get sourcesReadFailed => _sourcesReadFailed;

  Stream<PlayerSettings> get playerSettingsStream => Stream.multi((events) {
        // Subscribe before replaying the snapshot so an immediate edit is kept.
        final subscription = _playerSettingsController.stream.listen(
          events.addSync,
          onError: events.addErrorSync,
          onDone: events.closeSync,
        );
        events.onCancel = subscription.cancel;
        events.addSync(_playerSettings);
      }, isBroadcast: true);

  Stream<List<ConfigSourceEntry>> get configSourcesStream async* {
    yield _configSources;
    yield* _configSourcesController.stream;
  }

  StartupPreferences get startupPreferences => _startupPreferences;

  /// 启动偏好文件读取失败（结构损坏等）；修复文件前禁止覆盖写入
  bool get startupReadFailed => _startupReadFailed;

  /// 本次启动解析出的有效主入口
  StartupEntry get effectiveStartupEntry => _startupPreferences.effectiveEntry;

  Stream<StartupPreferences> get startupPreferencesStream async* {
    yield _startupPreferences;
    yield* _startupPreferencesController.stream;
  }

  SearchPreferences get searchPreferences => _searchPreferences;

  /// 搜索偏好文件读取失败（结构损坏等）；修复文件前禁止覆盖写入
  bool get searchReadFailed => _searchReadFailed;

  Stream<SearchPreferences> get searchPreferencesStream async* {
    yield _searchPreferences;
    yield* _searchPreferencesController.stream;
  }

  HistoryPreferences get historyPreferences => _historyPreferences;

  /// 历史偏好文件读取失败（结构损坏等）；修复文件前禁止覆盖写入
  bool get historyReadFailed => _historyReadFailed;

  Stream<HistoryPreferences> get historyPreferencesStream async* {
    yield _historyPreferences;
    yield* _historyPreferencesController.stream;
  }

  SelfCheckPreferences get selfCheckPreferences => _selfCheckPreferences;

  /// 自检偏好文件读取失败（结构损坏等）；修复文件前禁止覆盖写入
  bool get selfCheckReadFailed => _selfCheckReadFailed;

  Stream<SelfCheckPreferences> get selfCheckPreferencesStream async* {
    yield _selfCheckPreferences;
    yield* _selfCheckPreferencesController.stream;
  }

  PlaySkipPreferences get playSkipPreferences => _playSkipPreferences;

  /// 片头片尾偏好文件读取失败（结构损坏等）；修复文件前禁止覆盖写入
  bool get playSkipReadFailed => _playSkipReadFailed;

  Stream<PlaySkipPreferences> get playSkipPreferencesStream async* {
    yield _playSkipPreferences;
    yield* _playSkipPreferencesController.stream;
  }

  NetworkPreferences get networkPreferences => _networkPreferences;

  /// Base for edits so a proxy choice and a DoH change in flight compose.
  NetworkPreferences get editableNetworkPreferences =>
      _pendingNetworkPreferences ?? _networkPreferences;

  /// 网络偏好文件读取失败（结构损坏等）；修复文件前禁止覆盖写入，按「关闭」运行
  bool get networkReadFailed => _networkReadFailed;

  Stream<NetworkPreferences> get networkPreferencesStream async* {
    yield _networkPreferences;
    yield* _networkPreferencesController.stream;
  }

  DesktopControlsPreferences get desktopControlsPreferences => _desktopControlsPreferences;

  bool get desktopControlsReadFailed => _desktopControlsReadFailed;

  Stream<DesktopControlsPreferences> get desktopControlsPreferencesStream => Stream.multi((events) {
        final subscription = _desktopControlsPreferencesController.stream.listen(
          events.addSync,
          onError: events.addErrorSync,
          onDone: events.closeSync,
        );
        events.onCancel = subscription.cancel;
        events.addSync(_desktopControlsPreferences);
      }, isBroadcast: true);

  AppearancePreferences get appearancePreferences => _appearancePreferences;

  /// Only successful atomic saves (or explicit disk reloads) publish a theme.
  AppearancePreferences get activeThemePreferences => _activeThemePreferences;
  Stream<AppearancePreferences> get activeThemePreferencesStream => Stream.multi((events) {
    final subscription = _activeThemeController.stream.listen(
      events.addSync, onError: events.addErrorSync, onDone: events.closeSync,
    );
    events.onCancel = subscription.cancel;
    events.addSync(_activeThemePreferences);
  }, isBroadcast: true);

  void _publishActiveTheme(AppearancePreferences preferences) {
    _activeThemePreferences = preferences;
    if (!_disposed) _activeThemeController.add(preferences);
  }

  /// 本次启动采用的样式；保存或重新读取偏好不会热切换主界面。
  AppearanceProfile get activeAppearanceProfile =>
      _activeAppearanceProfile ?? AppearanceProfile.popular;

  bool get appearanceRestartRequired =>
      _appearancePreferences.profile != activeAppearanceProfile;

  /// 当前选中的下次启动样式是否已落盘，独立于深浅色等其他外观设置。
  bool get appearanceProfileSaved =>
      _appearancePreferences.profile == _savedAppearanceProfile;

  /// 外观偏好文件读取失败（结构损坏等）；修复文件前禁止覆盖写入
  bool get appearanceReadFailed => _appearanceReadFailed;

  Stream<AppearancePreferences> get appearancePreferencesStream async* {
    yield _appearancePreferences;
    yield* _appearancePreferencesController.stream;
  }

  /// 从磁盘恢复设置。
  ///
  /// 首次运行（设置文件尚不存在）时：
  /// - 播放器解码方式从旧版窗口配置 [legacyHwdec] 迁移；
  /// - 配置源历史以当前订阅地址 [legacyConfigUrl] 作为首条。
  Future<void> initialize({String? legacyHwdec, String? legacyConfigUrl}) async {
    try {
      final storage = _storage;
      _configImportPreferences = storage is ConfigImportPreferencesStorage
          ? await (storage as ConfigImportPreferencesStorage).readConfigImportPreferences() ?? const ConfigImportPreferences()
          : const ConfigImportPreferences();
      configImportReadFailed = false;
    } catch (_) {
      _configImportPreferences = const ConfigImportPreferences();
      configImportReadFailed = true;
    }
    _configImportController.add(_configImportPreferences);
    final storedPlayer = await _storage.readPlayerSettings();
    _playerSettings = storedPlayer ??
        PlayerSettings.defaults.copyWith(hwdec: PlayerSettings.normalizeHwdec(legacyHwdec));
    _playerSettingsController.add(_playerSettings);

    List<ConfigSourceEntry>? storedSources;
    try {
      final storage = _storage;
      if (storage is ConfigSourceCatalogStorage) {
        final catalog = await (storage as ConfigSourceCatalogStorage).readConfigSourceCatalog();
        storedSources = catalog?.entries;
        _configSourceCategories = catalog?.categories ?? SourceCategories();
      } else {
        storedSources = await storage.readConfigSources();
        _configSourceCategories = SourceCategories(storedSources?.map((e) => e.category) ?? []);
      }
    } catch (_) {
      _sourcesReadFailed = true;
      storedSources = const [];
    }
    if (storedSources != null) {
      _configSources = List.unmodifiable(
          _dedupe(storedSources).take(maxConfigSources));
    } else if (legacyConfigUrl != null && legacyConfigUrl.trim().isNotEmpty) {
      _configSources = List.unmodifiable([
        ConfigSourceEntry(kind: ConfigSourceKind.url, location: legacyConfigUrl.trim(), lastUsedAt: _now()),
      ]);
      unawaited(_persistSources().catchError((_) {}));
    }
    _configSourcesController.add(_configSources);

    // Files are independent. Capture each failure before awaiting the group,
    // then publish in the same order regardless of disk completion order.
    Future<({T value, bool failed})> load<T extends Object>(
      Future<T?> Function() read, T fallback,
    ) async {
      try {
        return (value: await read() ?? fallback, failed: false);
      } catch (_) {
        return (value: fallback, failed: true);
      }
    }

    final (startup, search, history, selfCheck, skip, appearance, network, controls) = await (
      load(_storage.readStartupPreferences, const StartupPreferences()),
      load(_storage.readSearchPreferences, const SearchPreferences()),
      load(_storage.readHistoryPreferences, const HistoryPreferences()),
      load(_storage.readSelfCheckPreferences, const SelfCheckPreferences()),
      load(_storage.readPlaySkipPreferences, const PlaySkipPreferences()),
      load(_storage.readAppearancePreferences, AppearancePreferences.none),
      load(_storage.readNetworkPreferences, const NetworkPreferences()),
      load(_storage.readDesktopControlsPreferences, DesktopControlsPreferences.defaults),
    ).wait;

    _startupPreferences = startup.value;
    _startupReadFailed = startup.failed;
    _startupPreferencesController.add(_startupPreferences);
    _searchPreferences = search.value;
    _searchReadFailed = search.failed;
    _searchPreferencesController.add(_searchPreferences);
    _historyPreferences = history.value;
    _historyReadFailed = history.failed;
    _historyPreferencesController.add(_historyPreferences);
    _selfCheckPreferences = selfCheck.value;
    _selfCheckReadFailed = selfCheck.failed;
    _selfCheckPreferencesController.add(_selfCheckPreferences);
    _playSkipPreferences = skip.value;
    _playSkipReadFailed = skip.failed;
    _playSkipPreferencesController.add(_playSkipPreferences);
    _appearancePreferences = appearance.value;
    _appearanceReadFailed = appearance.failed;
    _savedAppearanceProfile = _appearanceReadFailed ? null : _appearancePreferences.profile;
    _activeAppearanceProfile ??= _appearancePreferences.profile;
    _publishActiveTheme(_appearancePreferences);
    _appearancePreferencesController.add(_appearancePreferences);
    _networkPreferences = network.value;
    _networkReadFailed = network.failed;
    _networkPreferencesController.add(_networkPreferences);
    _desktopControlsPreferences = controls.value;
    _desktopControlsReadFailed = controls.failed;
    _desktopControlsPreferencesController.add(_desktopControlsPreferences);
  }

  List<ConfigSourceEntry> _dedupe(List<ConfigSourceEntry> entries) {
    final seen = <String>{};
    return [for (final e in entries) if (seen.add(e.location)) e];
  }

  // ---------------- 播放器设置 ----------------

  /// 更新播放器设置（先规范化再广播，随后串行落盘）
  Future<void> updatePlayerSettings(PlayerSettings settings) => _replacePlayerSettings(
      settings.copyWith(danmaku: settings.danmaku.copyWith(blocklist: _playerSettings.danmaku.blocklist)));

  Future<void> editDanmakuWord({String? previous, bool? wasEnabled, String? word, bool enabled = true}) async {
    final current = _playerSettings.danmaku;
    final next = current.blocklist.edit(previous: previous, wasEnabled: wasEnabled, word: word, enabled: enabled);
    await _replacePlayerSettings(_playerSettings.copyWith(danmaku: current.copyWith(blocklist: next)));
  }

  Future<void> _replacePlayerSettings(PlayerSettings settings) async {
    final normalized = settings.normalized();
    if (normalized == _playerSettings) return;
    _playerSettings = normalized;
    _playerSettingsController.add(normalized);
    await _persistPlayer();
  }

  Future<void> resetPlayerSettings() => updatePlayerSettings(PlayerSettings.defaults);

  Future<void> setPlayerShortcut(
      PlayerShortcutAction action, PlayerKeyBinding binding) async {
    final shortcuts = _playerSettings.shortcuts.replace(action, binding);
    await updatePlayerSettings(_playerSettings.copyWith(shortcuts: shortcuts));
  }

  Future<void> resetPlayerShortcuts() => updatePlayerSettings(
      _playerSettings.copyWith(shortcuts: PlayerShortcutBindings.defaults));

  Future<void> _persistPlayer() {
    final snapshot = _playerSettings;
    final next = _enqueueSave(SettingsSaveTarget.player, _playerSaveChain,
        () => _storage.savePlayerSettings(snapshot));
    _playerSaveChain = next;
    return next;
  }

  // ---------------- 配置源历史 ----------------

  /// 所有源历史变更在同一队列中读取最新快照，保存成功后才发布。
  Future<void> recordConfigLoad(ConfigLoadEvent event) {
    final location = event.location.trim();
    if (location.isEmpty) return Future.value();
    final usedAt = _now();
    final trimmedNote = event.note?.trim();
    return _commitSources((current) {
      final existing = current.entries.where((e) => e.location == location).firstOrNull;
      final updated = (existing ?? ConfigSourceEntry(kind: event.kind, location: location)).copyWith(
        note: trimmedNote != null && trimmedNote.isNotEmpty ? trimmedNote : null,
        lastUsedAt: usedAt, siteCount: event.siteCount, liveCount: event.liveCount,
        isDepot: event.isDepot,
        icon: event.icon, clearIcon: event.icon == null,
      );
      return ConfigSourceCatalog([
        updated, ...current.entries.where((e) => e.location != location),
      ].take(maxConfigSources), current.categories);
    });
  }

  Future<void> renameConfigSource(String location, String name) =>
      _changeSource(location, (entry) => entry.copyWith(name: name.trim()));

  Future<void> updateConfigSourceNote(String location, String note) =>
      _changeSource(location, (entry) => entry.copyWith(note: note.trim()));

  Future<void> _changeSource(String location, ConfigSourceEntry Function(ConfigSourceEntry) change) =>
      _commitSources((current) => ConfigSourceCatalog(current.entries.map((entry) =>
          entry.location == location ? change(entry) : entry), current.categories));

  Future<void> createConfigSourceCategory(String name) =>
      _commitSources((current) => ConfigSourceCatalog(
          current.entries, current.categories.create(name)));

  /// 重命名分类：目录与全部条目归属在同一次写入内完成。
  Future<void> renameConfigSourceCategory(String from, String name) =>
      _commitSources((current) {
        final value = SourceCategories.validate(name);
        final categories = current.categories.rename(from, value);
        return ConfigSourceCatalog(
            current.entries.map((entry) => entry.category == from
                ? entry.copyWith(category: value) : entry),
            categories);
      });

  /// 删除分类：其下条目回到「未分类」，源本身保留，目录项移除。
  Future<void> deleteConfigSourceCategory(String name) =>
      _commitSources((current) {
        final value = SourceCategories.validate(name);
        return ConfigSourceCatalog(
            current.entries.map((entry) => entry.category == value
                ? entry.copyWith(category: '') : entry),
            current.categories.remove(value));
      });

  /// 批量分配只产生一次原子写入，不参与当前配置或播放状态。
  Future<void> assignConfigSourceCategory(Iterable<String> locations, String category) {
    final ids = locations.toSet();
    return _commitSources((current) {
      final value = SourceCategories.validate(category, allowEmpty: true);
      if (ids.isEmpty || !ids.every((id) => current.entries.any((e) => e.location == id))) {
        throw StateError('所选源已变化，请重新选择后再分配');
      }
      return ConfigSourceCatalog(current.entries.map((entry) => ids.contains(entry.location)
          ? entry.copyWith(category: value) : entry), current.categories.include([value]));
    });
  }

  Future<void> updateConfigSourceCategory(String location, String category) =>
      assignConfigSourceCategory([location], category);

  /// 从历史中移除（不影响当前配置）；空分类仍保留在独立目录中。
  Future<void> removeConfigSource(String location) =>
      _commitSources((current) => ConfigSourceCatalog(
          current.entries.where((entry) => entry.location != location), current.categories));

  Future<void> _commitSources(ConfigSourceCatalog Function(ConfigSourceCatalog) change) {
    if (_disposed) return Future.error(StateError('设置仓库已关闭'));
    final next = _enqueueSave(SettingsSaveTarget.sources, _sourcesSaveChain, () async {
      if (_sourcesReadFailed) throw StateError('配置源目录读取失败，请修复文件后重启再保存');
      final candidate = change(ConfigSourceCatalog(_configSources, _configSourceCategories));
      final storage = _storage;
      if (storage is ConfigSourceCatalogStorage) {
        await (storage as ConfigSourceCatalogStorage).saveConfigSourceCatalog(candidate);
      } else {
        // 兼容只实现旧条目接口的注入存储；正式文件存储使用上面的目录事务。
        await storage.saveConfigSources(candidate.entries);
      }
      _configSources = candidate.entries;
      _configSourceCategories = candidate.categories;
      _configSourcesController.add(_configSources);
    });
    _sourcesSaveChain = next;
    return next;
  }

  Future<void> _persistSources() => _commitSources((current) => current);

  // ---------------- 启动偏好（下次进入页面 / 上次入口） ----------------

  /// 更新「下次进入页面」偏好（先归一化再广播，随后串行落盘）。
  ///
  /// 以传入快照整体替换当前偏好；调用方应基于 [startupPreferences] 构造，避免丢弃「上次入口」记录。
  Future<void> updateStartupPreferences(StartupPreferences preferences) async {
    if (_startupReadFailed) {
      throw StateError('启动偏好读取失败，请先修复文件并重新读取');
    }
    final normalized = preferences.normalized();
    if (normalized == _startupPreferences) return;
    _startupPreferences = normalized;
    _startupPreferencesController.add(normalized);
    await _persistStartupPreferences();
  }

  /// 记录「上次入口」；仅接受点播 / 直播。
  ///
  /// 与偏好保存共用串行写链，但写入失败保持静默（不进入失败横幅、不抛出）；
  /// 成功写入后磁盘已含最新快照，会清除该目标此前残留的失败标记；
  /// 后续任意成功写入都会落盘包含最新记录的快照。
  Future<void> recordLastEntry(StartupEntry entry) async {
    if (_startupReadFailed) return;
    if (entry != StartupEntry.vod && entry != StartupEntry.live) return;
    if (_startupPreferences.lastEntry == entry) return;
    _startupPreferences = _startupPreferences.copyWith(lastEntry: entry);
    _startupPreferencesController.add(_startupPreferences);
    final snapshot = _startupPreferences;
    _startupPreferencesSaveChain = _startupPreferencesSaveChain
        .catchError((_) {})
        .then((_) async {
          await _storage.saveStartupPreferences(snapshot);
          // 该快照包含此前全部内存修改：写入成功即磁盘与内存一致，清除残留失败标记
          if (_failedSaves.remove(SettingsSaveTarget.startup)) {
            _notifySaveState();
          }
        })
        .catchError((_) {});
    await _startupPreferencesSaveChain;
  }

  /// 重新读取启动偏好（读取失败修复后的恢复入口）。
  ///
  /// 成功时以磁盘内容整体替换内存；失败保持原文件与失败状态。
  Future<void> reloadStartupPreferences() async {
    if (_failedSaves.contains(SettingsSaveTarget.startup)) {
      throw StateError('请先重试保存启动偏好，避免丢失本次修改');
    }
    try {
      _startupPreferences = await _storage.readStartupPreferences() ?? const StartupPreferences();
      _startupReadFailed = false;
    } catch (_) {
      _startupReadFailed = true;
    }
    _startupPreferencesController.add(_startupPreferences);
  }

  Future<void> _persistStartupPreferences() {
    final snapshot = _startupPreferences;
    final next = _enqueueSave(SettingsSaveTarget.startup, _startupPreferencesSaveChain,
        () => _storage.saveStartupPreferences(snapshot));
    _startupPreferencesSaveChain = next;
    return next;
  }

  // ---------------- 搜索偏好（显示方式 / 聚合开关） ----------------

  /// 更新搜索偏好（整体快照替换，随后串行落盘）。
  ///
  /// 调用方应基于 [searchPreferences] 构造，避免丢弃另一字段。
  Future<void> updateSearchPreferences(SearchPreferences preferences) async {
    if (_searchReadFailed) {
      throw StateError('搜索偏好读取失败，请先修复文件并重新读取');
    }
    if (preferences == _searchPreferences) return;
    _searchPreferences = preferences;
    _searchPreferencesController.add(preferences);
    await _persistSearchPreferences();
  }

  /// 配置刷新只清理自身已保存的范围，写入失败仍由设置页的重试入口处理。
  Future<void> reconcileSearchSites(String? configId, Iterable<String> validKeys) async {
    final selected = _searchPreferences.aggregateSitesFor(configId);
    if (_searchReadFailed || configId == null || selected == null || selected.isEmpty) return;
    final remaining = selected.intersection(validKeys.toSet());
    if (remaining.length == selected.length) return;
    try {
      await updateSearchPreferences(_searchPreferences.withAggregateSites(configId, remaining));
    } catch (_) {
      // _queueSave 已记录失败目标，重试时会写入最新内存快照。
    }
  }

  /// 重新读取搜索偏好（读取失败修复后的恢复入口）。
  ///
  /// 成功时以磁盘内容整体替换内存；失败保持原文件与失败状态。
  Future<void> reloadSearchPreferences() async {
    if (_failedSaves.contains(SettingsSaveTarget.search)) {
      throw StateError('请先重试保存搜索偏好，避免丢失本次修改');
    }
    try {
      _searchPreferences = await _storage.readSearchPreferences() ?? const SearchPreferences();
      _searchReadFailed = false;
    } catch (_) {
      _searchReadFailed = true;
    }
    _searchPreferencesController.add(_searchPreferences);
  }

  Future<void> _persistSearchPreferences() {
    final snapshot = _searchPreferences;
    final next = _enqueueSave(SettingsSaveTarget.search, _searchPreferencesSaveChain,
        () => _storage.saveSearchPreferences(snapshot));
    _searchPreferencesSaveChain = next;
    return next;
  }

  // ---------------- 历史记录数量偏好（播放历史上限） ----------------

  /// 更新历史记录数量偏好（整体快照替换，随后串行落盘）。
  ///
  /// 调用方在保存成功后应将新上限同步到 `ConfigRepository`（设置页负责触发立即裁剪）。
  Future<void> updateHistoryPreferences(HistoryPreferences preferences) async {
    if (_historyReadFailed) {
      throw StateError('历史偏好读取失败，请先修复文件并重新读取');
    }
    if (preferences == _historyPreferences) return;
    _historyPreferences = preferences;
    _historyPreferencesController.add(preferences);
    await _persistHistoryPreferences();
  }

  /// 重新读取历史偏好（读取失败修复后的恢复入口）。
  ///
  /// 成功时以磁盘内容整体替换内存；失败保持原文件与失败状态。
  Future<void> reloadHistoryPreferences() async {
    if (_failedSaves.contains(SettingsSaveTarget.history)) {
      throw StateError('请先重试保存历史偏好，避免丢失本次修改');
    }
    try {
      _historyPreferences = await _storage.readHistoryPreferences() ?? const HistoryPreferences();
      _historyReadFailed = false;
    } catch (_) {
      _historyReadFailed = true;
    }
    _historyPreferencesController.add(_historyPreferences);
  }

  Future<void> _persistHistoryPreferences() {
    final snapshot = _historyPreferences;
    final next = _enqueueSave(SettingsSaveTarget.history, _historyPreferencesSaveChain,
        () => _storage.saveHistoryPreferences(snapshot));
    _historyPreferencesSaveChain = next;
    return next;
  }

  // ---------------- 站点自检偏好（体检总开关） ----------------

  /// 更新站点自检偏好（整体快照替换，随后串行落盘）。
  ///
  /// 落盘成功后由调用方把新状态同步给伴随服务（见设置页的开关处理），
  /// 本方法只负责内存状态与磁盘一致性。
  Future<void> updateSelfCheckPreferences(SelfCheckPreferences preferences) async {
    if (_selfCheckReadFailed) {
      throw StateError('自检偏好读取失败，请先修复文件并重新读取');
    }
    if (preferences == _selfCheckPreferences) return;
    _selfCheckPreferences = preferences;
    _selfCheckPreferencesController.add(preferences);
    await _persistSelfCheckPreferences();
  }

  /// 重新读取自检偏好（读取失败修复后的恢复入口）。
  ///
  /// 成功时以磁盘内容整体替换内存；失败保持原文件与失败状态。
  Future<void> reloadSelfCheckPreferences() async {
    if (_failedSaves.contains(SettingsSaveTarget.selfCheck)) {
      throw StateError('请先重试保存自检偏好，避免丢失本次修改');
    }
    try {
      _selfCheckPreferences = await _storage.readSelfCheckPreferences() ?? const SelfCheckPreferences();
      _selfCheckReadFailed = false;
    } catch (_) {
      _selfCheckReadFailed = true;
    }
    _selfCheckPreferencesController.add(_selfCheckPreferences);
  }

  Future<void> _persistSelfCheckPreferences() {
    final snapshot = _selfCheckPreferences;
    final next = _enqueueSave(SettingsSaveTarget.selfCheck, _selfCheckPreferencesSaveChain,
        () => _storage.saveSelfCheckPreferences(snapshot));
    _selfCheckPreferencesSaveChain = next;
    return next;
  }

  // ---------------- 片头 / 片尾偏好 ----------------

  /// Apply one online control without replacing other windows' marker edits.
  Future<void> updateIntroDb(bool selected, {String? category}) {
    final current = playSkipPreferences;
    if (category == null) {
      return updatePlaySkipPreferences(current.copyWith(introDbEnabled: selected));
    }
    final choice = PlaySkipPreferences.introDbCategories.firstWhere((c) => c.key == category);
    final auto = current.introDbAuto.toSet();
    if (selected) {
      auto.add(choice);
    } else {
      auto.remove(choice);
    }
    return updatePlaySkipPreferences(current.copyWith(introDbAuto: auto));
  }

  /// 更新片头片尾偏好（整体快照替换，随后串行落盘）。
  /// 保存失败会抛给调用方（播放器内面板负责提示与重试），内存值保持最新。
  Future<void> updatePlaySkipPreferences(PlaySkipPreferences preferences) async {
    if (_playSkipReadFailed) {
      throw StateError('片头片尾偏好读取失败，请先修复文件并重新读取');
    }
    _playSkipPreferences = preferences;
    _playSkipPreferencesController.add(preferences);
    await _persistPlaySkipPreferences();
  }

  /// 重新读取片头片尾偏好（读取失败修复后的恢复入口）。
  Future<void> reloadPlaySkipPreferences() async {
    if (_failedSaves.contains(SettingsSaveTarget.playSkip)) {
      throw StateError('请先重试保存片头片尾偏好，避免丢失本次修改');
    }
    try {
      _playSkipPreferences =
          await _storage.readPlaySkipPreferences() ?? const PlaySkipPreferences();
      _playSkipReadFailed = false;
    } catch (_) {
      _playSkipReadFailed = true;
    }
    _playSkipPreferencesController.add(_playSkipPreferences);
  }

  Future<void> _persistPlaySkipPreferences() {
    final snapshot = _playSkipPreferences;
    final next = _enqueueSave(SettingsSaveTarget.playSkip, _playSkipSaveChain,
        () => _storage.savePlaySkipPreferences(snapshot));
    _playSkipSaveChain = next;
    return next;
  }

  // ---------------- 外观偏好（SET-08：壁纸） ----------------

  /// 更新外观偏好（整体快照替换，随后串行落盘）。
  ///
  /// 保存失败会抛给调用方（设置页「外观」分区负责提示 / 横幅重试），内存值保持最新。
  Future<void> updateAppearancePreferences(
      AppearancePreferences preferences) async {
    if (_disposed) throw StateError('设置仓库已关闭');
    if (_appearanceReadFailed) {
      throw StateError('外观偏好读取失败，请先修复文件并重新读取');
    }
    final themeChanged = preferences.themeSelection != _appearancePreferences.themeSelection ||
        preferences.customTheme != _appearancePreferences.customTheme;
    _appearancePreferences = preferences.withThemeFrom(_activeThemePreferences);
    _appearancePreferencesController.add(_appearancePreferences);
    if (themeChanged) {
      await saveThemeStyle(preferences.themeSelection, preferences.customTheme);
    } else {
      await _persistAppearancePreferences();
    }
  }

  /// 重新读取外观偏好（读取失败修复后的恢复入口）。
  Future<void> reloadAppearancePreferences() async {
    if (_failedSaves.contains(SettingsSaveTarget.appearance)) {
      throw StateError('请先重试保存外观偏好，避免丢失本次修改');
    }
    try {
      _appearancePreferences = await _storage.readAppearancePreferences() ??
          AppearancePreferences.none;
      _appearanceReadFailed = false;
      _savedAppearanceProfile = _appearancePreferences.profile;
      _pendingThemePreferences = null;
      _publishActiveTheme(_appearancePreferences);
    } catch (_) {
      _appearanceReadFailed = true;
      _savedAppearanceProfile = null;
    }
    _appearancePreferencesController.add(_appearancePreferences);
  }

  /// Theme drafts stay outside optimistic appearance state until disk accepts
  /// them. Merge at execution and commit time so in-flight wallpaper/account
  /// edits survive both successful saves and retries.
  Future<void> saveThemeStyle(AppThemeSelection selection, CustomThemeStyle? style) {
    if (_disposed || _appearanceReadFailed) {
      return Future.error(StateError('外观偏好不可写，请修复文件后重新读取'));
    }
    if (selection == AppThemeSelection.custom && style == null) {
      return Future.error(const FormatException('customTheme：缺少自定义样式'));
    }
    final request = _appearancePreferences.withThemeStyle(selection, style);
    _pendingThemePreferences = request;
    final next = _enqueueSave(SettingsSaveTarget.appearance, _appearanceSaveChain, () async {
      final snapshot = _appearancePreferences.withThemeFrom(request);
      await _storage.saveAppearancePreferences(snapshot);
      _savedAppearanceProfile = snapshot.profile;
      _appearancePreferences = _appearancePreferences.withThemeFrom(snapshot);
      _publishActiveTheme(snapshot);
      if (identical(_pendingThemePreferences, request)) _pendingThemePreferences = null;
      if (!_disposed) _appearancePreferencesController.add(_appearancePreferences);
    });
    _appearanceSaveChain = next;
    return next;
  }

  Future<void> _persistAppearancePreferences() {
    final snapshot = _appearancePreferences;
    final next = _enqueueSave(SettingsSaveTarget.appearance, _appearanceSaveChain, () async {
      final rebased = snapshot.withThemeFrom(_activeThemePreferences);
      await _storage.saveAppearancePreferences(rebased);
      _savedAppearanceProfile = rebased.profile;
    });
    _appearanceSaveChain = next;
    return next;
  }

  // ---------------- 网络偏好（§14 安全 DNS） ----------------

  /// 串行保存整份偏好；成功写盘后才切换活动路由并通知其他窗口。
  ///
  /// 调用方（设置页）负责先校验自定义地址；生效由 main.dart 订阅 [networkPreferencesStream] 完成。
  Future<void> updateNetworkPreferences(NetworkPreferences preferences) async {
    if (_networkReadFailed) {
      throw StateError('网络偏好读取失败，请先修复文件并重新读取');
    }
    if (_disposed) throw StateError('设置仓库已关闭');
    if (_pendingNetworkPreferences == null &&
        !_failedSaves.contains(SettingsSaveTarget.network) &&
        preferences == _networkPreferences) {
      return;
    }
    _pendingNetworkPreferences = preferences;
    await _persistNetworkPreferences();
  }

  /// 重新读取网络偏好（读取失败修复后的恢复入口）。
  Future<void> reloadNetworkPreferences() async {
    await _networkSaveChain.catchError((_) {});
    if (_failedSaves.contains(SettingsSaveTarget.network)) {
      throw StateError('请先重试保存网络偏好，避免丢失本次修改');
    }
    try {
      _networkPreferences =
          await _storage.readNetworkPreferences() ?? const NetworkPreferences();
      _networkReadFailed = false;
    } catch (_) {
      _networkReadFailed = true;
    }
    _networkPreferencesController.add(_networkPreferences);
  }

  Future<void> _persistNetworkPreferences() {
    final snapshot = editableNetworkPreferences;
    final next = _enqueueSave(SettingsSaveTarget.network, _networkSaveChain, () async {
      await _storage.saveNetworkPreferences(snapshot);
      _networkPreferences = snapshot;
      if (identical(_pendingNetworkPreferences, snapshot)) {
        _pendingNetworkPreferences = null;
      }
      _networkPreferencesController.add(snapshot);
    });
    _networkSaveChain = next;
    return next;
  }

  // ---------------- Desktop controls ----------------

  Future<void> updateDesktopControlsPreferences(DesktopControlsPreferences preferences) async {
    if (_disposed) throw StateError('Settings repository is disposed');
    if (_desktopControlsReadFailed) {
      throw StateError('Repair and reload desktop controls preferences before saving');
    }
    if (preferences == _desktopControlsPreferences) return;
    _desktopControlsPreferences = preferences;
    _desktopControlsPreferencesController.add(preferences);
    await _persistDesktopControlsPreferences();
  }

  Future<void> reloadDesktopControlsPreferences() async {
    if (_disposed) throw StateError('Settings repository is disposed');
    while (true) {
      final pending = _desktopControlsSaveChain;
      await pending.catchError((_) {});
      if (_disposed) throw StateError('Settings repository is disposed');
      if (!identical(pending, _desktopControlsSaveChain)) continue;
      if (_failedSaves.contains(SettingsSaveTarget.desktopControls)) {
        throw StateError('Retry saving desktop controls preferences before reloading');
      }
      DesktopControlsPreferences loaded;
      try {
        loaded = await _storage.readDesktopControlsPreferences() ??
            DesktopControlsPreferences.defaults;
      } catch (_) {
        if (_disposed) throw StateError('Settings repository is disposed');
        if (!identical(pending, _desktopControlsSaveChain)) continue;
        _desktopControlsReadFailed = true;
        _desktopControlsPreferencesController.add(_desktopControlsPreferences);
        return;
      }
      if (_disposed) throw StateError('Settings repository is disposed');
      // An edit during the read wins; wait for its write before reading again.
      if (!identical(pending, _desktopControlsSaveChain)) continue;
      _desktopControlsPreferences = loaded;
      _desktopControlsReadFailed = false;
      _desktopControlsPreferencesController.add(loaded);
      return;
    }
  }

  Future<void> _persistDesktopControlsPreferences() {
    if (_disposed) return Future.error(StateError('Settings repository is disposed'));
    final snapshot = _desktopControlsPreferences;
    final next = _enqueueSave(SettingsSaveTarget.desktopControls,
        _desktopControlsSaveChain, () => _storage.saveDesktopControlsPreferences(snapshot));
    _desktopControlsSaveChain = next;
    return next;
  }

  /// 订阅配置仓库的成功加载事件并记入历史；返回的订阅由调用方负责取消
  StreamSubscription<ConfigLoadEvent> bindConfigRepository(ConfigRepository repository) {
    repository.importPreferences = () => _configImportPreferences;
    repository.saveAggregatePreference = setAggregateImport;
    return repository.configLoadedStream.listen((event) {
      unawaited(recordConfigLoad(event).catchError((_) {}));
    });
  }

  /// 等待当前排队的设置写入落定（SET-10 备份前一致性快照）。
  Future<void> flushPendingWrites() async {
    await Future.wait([
      _playerSaveChain.catchError((_) {}),
      _sourcesSaveChain.catchError((_) {}),
      _startupPreferencesSaveChain.catchError((_) {}),
      _searchPreferencesSaveChain.catchError((_) {}),
      _historyPreferencesSaveChain.catchError((_) {}),
      _selfCheckPreferencesSaveChain.catchError((_) {}),
      _playSkipSaveChain.catchError((_) {}),
      _appearanceSaveChain.catchError((_) {}),
      _networkSaveChain.catchError((_) {}),
      _desktopControlsSaveChain.catchError((_) {}),
      _configImportSaveChain.catchError((_) {}),
    ]);
  }

  Future<void> dispose() async {
    _disposed = true;
    await Future.wait([
      _playerSaveChain.catchError((_) {}),
      _sourcesSaveChain.catchError((_) {}),
      _startupPreferencesSaveChain.catchError((_) {}),
      _searchPreferencesSaveChain.catchError((_) {}),
      _historyPreferencesSaveChain.catchError((_) {}),
      _selfCheckPreferencesSaveChain.catchError((_) {}),
      _playSkipSaveChain.catchError((_) {}),
      _appearanceSaveChain.catchError((_) {}),
      _networkSaveChain.catchError((_) {}),
      _desktopControlsSaveChain.catchError((_) {}),
      _configImportSaveChain.catchError((_) {}),
    ]);
    await _playSkipPreferencesController.close();
    await _appearancePreferencesController.close();
    await _activeThemeController.close();
    await _networkPreferencesController.close();
    await _desktopControlsPreferencesController.close();
    unawaited(_configImportController.close());
    await _saveStateController.close();
    await _playerSettingsController.close();
    await _configSourcesController.close();
    // 关闭启动 / 搜索偏好广播为尽力而为，不等待完成：其完成时机依赖事件循环，
    // 不承载额外的资源释放语义，等待会拖住仓库释放。
    unawaited(_startupPreferencesController.close());
    unawaited(_searchPreferencesController.close());
    unawaited(_historyPreferencesController.close());
    unawaited(_selfCheckPreferencesController.close());
  }
}
