import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import '../api/models/vod_models.dart';
import '../companion/companion_spider_api.dart';
import '../history/history_match.dart';
import '../danmaku/danmaku_api.dart';
import '../live/live_playlist_detection.dart';
import '../live/live_text_loader.dart';
import '../net/ascii_url.dart';
import '../net/http_client_factory.dart';
import '../net/relative_url.dart';
import '../net/site_icon_url.dart';
import '../push/push_share_catalog.dart';
import 'cat_local_package.dart';
import 'config_credentials.dart';
import 'config_decoder.dart';
import 'config_network_error.dart';
import 'local_python_config_importer.dart';
import 'models/desktop_window_config.dart';
import 'models/builtin_sites.dart';
import 'models/config_snapshot.dart';
import 'models/history_record.dart';
import 'models/home_site_preference.dart';
import 'models/vod_config.dart';
import 'pg_package_resources.dart';
import 'windows_config_storage.dart';
import '../storage/data_directory_manager.dart';
import '../storage/data_restore_guard.dart';
import 'aggregate_config_loader.dart';
import 'models/source_context.dart';
import '../settings/models/config_import_preferences.dart';

export 'models/config_snapshot.dart' show ConfigSourceKind;
export 'aggregate_config_loader.dart';

/// 多仓（Depot）条目：一个命名订阅地址
class DepotEntry {
  final String name;
  final String url;

  final bool unnamed;
  final String? icon;

  /// 同一文档直接声明的配置；选择时保留本层身份，不再请求自身。
  final String? content;
  const DepotEntry({
    required this.name,
    required this.url,
    this.unnamed = false,
    this.icon,
    this.content,
  });
}

/// 多仓选择回调：请用户从清单中选择条目，返回下标；返回 null 表示取消
typedef DepotSelector = Future<int?> Function(List<DepotEntry> entries);

/// [path] excludes the root source; [selectedIndex] only marks the saved path.
typedef DepotLevel = ({
  List<DepotEntry> entries,
  List<String> path,
  int? selectedIndex,
});

typedef DepotNavigator = Future<DepotChoice> Function(DepotLevel level);

sealed class DepotChoice {
  const DepotChoice();
  const factory DepotChoice.select(int index) = _DepotPick;
  const factory DepotChoice.back() = _DepotBack;
  const factory DepotChoice.cancel() = _DepotCancel;
}

final class _DepotPick extends DepotChoice {
  const _DepotPick(this.index);
  final int index;
}

final class _DepotBack extends DepotChoice {
  const _DepotBack();
}

final class _DepotCancel extends DepotChoice {
  const _DepotCancel();
}

class _DepotBrowse {
  _DepotBrowse(this.navigate, this.cancelToken, {required this.hasSavedSelection});

  final DepotNavigator navigate;
  final CancelToken? cancelToken;
  final bool hasSavedSelection;
  final documents = <String, Response<String>>{};
}

/// 用户取消多仓选择时抛出的信号
class DepotSelectionCancelled implements Exception {
  const DepotSelectionCancelled();

  @override
  String toString() => '已取消多仓选择';
}

/// 更晚的主动加载已经取代本次请求。
class ConfigLoadSuperseded implements Exception {
  const ConfigLoadSuperseded();

  @override
  String toString() => '配置加载已被更新的选择取代';
}

class _ResolvedConfig {
  final String rawContent;
  final List<String> depotPath;
  final String? sourceIcon;
  final String? contentBaseUrl;

  const _ResolvedConfig(
    this.rawContent,
    this.depotPath, {
    this.sourceIcon,
    this.contentBaseUrl,
  });
}

/// 一次成功加载配置的事件（供配置源历史记录使用）
class ConfigLoadEvent {
  final ConfigSourceKind kind;

  /// 远程地址（原始输入）或本地文件绝对路径
  final String location;
  final int siteCount;
  final int liveCount;
  final bool? isDepot;
  final String? icon;
  final String? note;

  const ConfigLoadEvent({
    required this.kind,
    required this.location,
    required this.siteCount,
    required this.liveCount,
    this.isDepot,
    this.icon,
    this.note,
  });
}

/// 配置源连通性测试结果类型
enum ConfigProbeKind { vodConfig, depot, cmsList, invalid, unreachable }

/// 配置源连通性测试结果（只读探测，不改变当前配置）
class ConfigProbeResult {
  final ConfigProbeKind kind;
  final Duration latency;

  /// 站点数 / 多仓条目数 / CMS 接口数
  final int count;
  final int liveCount;
  final String message;

  const ConfigProbeResult({
    required this.kind,
    required this.latency,
    this.count = 0,
    this.liveCount = 0,
    required this.message,
  });

  bool get ok =>
      kind != ConfigProbeKind.invalid && kind != ConfigProbeKind.unreachable;
}

/// 全局配置仓库：负责远程与本地配置加载、持久化及状态发布
class ConfigRepository {
  final WindowsConfigStorage _storage;
  final Future<String> Function(String url, String md5) _catSourceLoader;
  final Dio _dio;

  /// 配置源凭据（按主机）：订阅、子仓与同机接口共用，加载时自动注入。
  final ConfigCredentialStore _credentials;

  /// 直连遇到传输层故障（握手中断 / 连不上 / 超时）时改走的系统代理（`host:port`），
  /// 每次现读；null 或返回 null 表示不兜底。
  final String? Function()? _systemProxy;

  /// 按代理地址创建配置请求客户端。
  final Dio Function(String proxy) _proxyDioFactory;
  final Map<String, Dio> _proxyDios = <String, Dio>{};

  static BaseOptions _defaultOptions() => BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 20),
        headers: {
          'User-Agent': 'okhttp/5.5.0',
          'Accept': 'application/json, text/plain, */*',
        },
      );

  static Dio _defaultProxyDio(String proxy) =>
      HttpClientFactory.createDio(_defaultOptions(), proxy: () => proxy);

  /// 多仓最大追踪层数（防御循环引用导致的无限递归）
  static const int _maxDepotDepth = 8;

  /// 播放历史默认保留条数（与 HistoryPreferences.defaultLimit 同值；
  /// 应用启动时由设置同步为偏好值，见 SET-05）
  static const int defaultHistoryLimit = 150;

  /// 当前生效的点播配置（来自快照 / 缓存）
  VodConfig _currentVodConfig = VodConfig.empty();
  DesktopWindowConfig _currentWindowConfig = const DesktopWindowConfig();
  Site? _selectedSite;
  ConfigSourceKind? _currentSourceKind;
  String? _currentSourceLocation;
  ConfigSnapshot? _currentSnapshot;
  String? _sourceRecoveryError;
  String? _configIdentity;
  Map<String, HomeSitePreference> _homeSitePreferences = {};
  String? _homeSiteReadError;
  String? _homeSiteSaveError;
  int _homeSiteRevision = 0;
  int _homeSitePendingSaves = 0;
  Future<void> _homeSiteSaveChain = Future<void>.value();
  final StreamController<void> _homeSiteController =
      StreamController<void>.broadcast();
  int _loadGeneration = 0;
  bool _disposed = false;
  Future<void> _snapshotSaveChain = Future<void>.value();
  ConfigImportPreferences Function()? importPreferences;
  Future<void> Function(bool enabled)? saveAggregatePreference;
  void Function(AggregateImportSession session)? onAggregateImport;
  AggregateImportSession? _aggregateSession;
  AggregateImportReport? lastAggregateReport;
  bool get aggregateImportEnabled => importPreferences?.call().aggregate ?? false;
  bool get currentImportIsAggregate => _currentSnapshot?.aggregate ?? false;
  Future<void> setAggregateImportEnabled(bool enabled) async {
    final save = saveAggregatePreference;
    if (save == null) throw StateError('导入偏好尚未就绪');
    await save(enabled);
  }
  Future<void> _windowSaveChain = Future<void>.value();
  List<HistoryRecord> _historyRecords = [];
  int _historyLimit = defaultHistoryLimit;
  List<VodItem> _favorites = [];
  Future<void> _favoritesSaveChain = Future<void>.value();
  List<Live> _liveFavorites = [];

  final StreamController<VodConfig> _vodConfigController =
      StreamController<VodConfig>.broadcast();
  final StreamController<DesktopWindowConfig> _windowConfigController =
      StreamController<DesktopWindowConfig>.broadcast();
  final StreamController<Site?> _siteController =
      StreamController<Site?>.broadcast();
  final StreamController<List<HistoryRecord>> _historyController =
      StreamController<List<HistoryRecord>>.broadcast();
  final StreamController<List<VodItem>> _favoritesController =
      StreamController<List<VodItem>>.broadcast();
  final StreamController<List<Live>> _liveFavoritesController =
      StreamController<List<Live>>.broadcast();
  final StreamController<ConfigLoadEvent> _configLoadedController =
      StreamController<ConfigLoadEvent>.broadcast();

  /// 每次通过 URL / 本地文件成功加载配置后发布（粘贴内容不发布）
  Stream<ConfigLoadEvent> get configLoadedStream =>
      _configLoadedController.stream;

  /// 没有「首页默认站源」偏好时的兜底站源。
  ///
  /// 生产启动注入 `builtinDoubanSite`（§17/§18：默认打开即豆瓣热播）；测试与其它
  /// 场景不传，则沿用原来的「按可播性自动挑选」规则。
  final Site? fallbackHomeSite;

  /// [systemProxy] 省略时：生产（未注入 [dio]）读 Windows 系统代理，测试（注入 [dio]）不兜底。
  ConfigRepository({
    WindowsConfigStorage? storage,
    Dio? dio,
    ConfigCredentialStore? credentials,
    this.fallbackHomeSite,
    String? Function()? systemProxy,
    Dio Function(String proxy)? proxyDio,
    Future<String> Function(String url, String md5)? catSourceLoader,
  })  : _storage = storage ?? WindowsConfigStorage(),
        _credentials = credentials ?? ConfigCredentialStore(),
        _dio = dio ?? HttpClientFactory.createDio(_defaultOptions()),
        _systemProxy =
            systemProxy ?? (dio == null ? DanmakuApi.systemProxy : null),
        _proxyDioFactory = proxyDio ?? _defaultProxyDio,
        _catSourceLoader =
            catSourceLoader ?? CompanionSpiderApi().importCatSource;

  /// 先直连；仅在传输失败且存在系统代理时重试一次，保留原始失败原因。
  ///
  /// 凭据按请求主机自动注入：主订阅、多仓子仓与同机接口都经过这里，
  /// 上层不必逐层传账号。401/407 转成 [ConfigAuthRequired] 交给界面提示输入。
  Future<Response<String>> _fetchText(String url, Options options,
      {CancelToken? cancelToken, ProgressCallback? onReceiveProgress}) async {
    final authorized = _authenticated(url, options);
    final explicitProxy = HttpClientFactory.hasExplicitOutboundProxy;
    try {
      return await _dio.get<String>(url, options: authorized, cancelToken: cancelToken, onReceiveProgress: onReceiveProgress);
    } on DioException catch (error) {
      // An explicit route is authoritative; the legacy retry may use another proxy.
      if (explicitProxy || HttpClientFactory.hasExplicitOutboundProxy) {
        throw error.response?.statusCode == 407 ? error : _authError(url, error);
      }
      final proxy = !_disposed && _isTransportFailure(error)
          ? _systemProxy?.call()
          : null;
      if (proxy == null || proxy.isEmpty) throw _authError(url, error);
      final viaProxy =
          _proxyDios.putIfAbsent(proxy, () => _proxyDioFactory(proxy));
      try {
        return await viaProxy.get<String>(url, options: authorized, cancelToken: cancelToken, onReceiveProgress: onReceiveProgress);
      } on DioException {
        throw _authError(url, error);
      }
    }
  }

  Options _authenticated(String url, Options options) {
    final uri = Uri.tryParse(url);
    final credentials = uri == null ? null : _credentials.forUri(uri);
    if (credentials == null) return options;
    return options.copyWith(headers: <String, Object?>{
      ...?options.headers,
      'Authorization': credentials.authorization,
    });
  }

  /// 认证失败要从网络错误里分出来：界面据此弹账号密码框而不是报「HTTP 401」。
  Object _authError(String url, DioException error) {
    final status = error.response?.statusCode;
    if (status != 401 && status != 407) return error;
    final uri = Uri.tryParse(url);
    return ConfigAuthRequired(
      host: uri?.host ?? '',
      location: url,
      rejected: uri != null && _credentials.forUri(uri) != null,
    );
  }

  static bool _isTransportFailure(DioException error) {
    if (isConfigCertificateFailure(error)) return false;
    switch (error.type) {
      case DioExceptionType.badResponse:
      case DioExceptionType.cancel:
      case DioExceptionType.badCertificate:
        return false;
      case DioExceptionType.connectionError:
        return true;
      default:
        if (error.type.name.toLowerCase().contains('timeout')) return true;
        final cause = error.error;
        return cause is SocketException ||
            cause is HandshakeException ||
            cause is TlsException ||
            cause is HttpException;
    }
  }

  /// 当前生效的点播配置
  VodConfig get currentVodConfig => _currentVodConfig;

  bool get currentSourceIsDepot =>
      currentImportIsAggregate ||
      _currentWindowConfig.depotPath.isNotEmpty ||
      (_currentSnapshot != null &&
          _parseDepotEntries(_currentSnapshot!.rawContent) != null);

  String? get currentSourceIcon {
    final snapshot = _currentSnapshot;
    if (snapshot == null) return null;
    if (snapshot.sourceIcon != null) return snapshot.sourceIcon;
    if (snapshot.depotPath.isNotEmpty) return null;
    return _sourceIcon(snapshot.rawContent,
        baseUrl: _configBaseUri(_snapshotBaseUrl(snapshot))?.toString());
  }

  DesktopWindowConfig get currentWindowConfig => _currentWindowConfig;
  Site? get selectedSite => _selectedSite;

  String? get currentConfigIdentity => _configIdentity;
  Stream<void> get homeSitePreferencesStream => _homeSiteController.stream;
  String? get homeSiteReadError => _homeSiteReadError;
  String? get homeSiteSaveError => _homeSiteSaveError;
  bool get isSavingHomeSite => _homeSitePendingSaves > 0;

  HomeSitePreference? get homeSitePreference =>
      _homeSitePreferences[_configIdentity];

  /// 按站源 key 匹配默认站源（配置内 key 唯一时）。
  ///
  /// 不再要求 type/api/ext/jar 摘要一致：配置作者更新 jar 的 md5、ext 参数或接口
  /// 地址时 key 不变，按摘要匹配会把仍可用的默认站误判为失效、每次回落到兜底站
  /// （soul god 反馈）。站点真的失效由用户手动切换；key 消失或重复才算失效。
  Site? _matchingSite(HomeSitePreference preference) {
    final key = preference.siteKey;
    // 内置站也参与唯一性检查，不可选的同名配置仍构成冲突。
    Site? match = builtinDoubanSite.key == key ? builtinDoubanSite : null;
    for (final site in _currentVodConfig.sites) {
      if (site.key != key) continue;
      if (match != null) return null;
      match = site;
    }
    return match != null && HomeSitePreference.canSelect(match) ? match : null;
  }

  Site? get defaultHomeSite {
    final preference = homeSitePreference;
    return preference == null ? null : _matchingSite(preference);
  }

  List<Site> get availableHomeSites {
    final sites = _currentVodConfig.sites;
    final counts = <String, int>{};
    // 不可选的站源也会造成 key 冲突，与默认站点匹配规则一致。
    for (final site in sites) {
      counts[site.key] = (counts[site.key] ?? 0) + 1;
    }
    return List.unmodifiable(sites.where(
      (site) => counts[site.key] == 1 && HomeSitePreference.canSelect(site),
    ));
  }

  /// 首页站源下拉的候选项：内置虚拟站排首位（§17），其后是配置里的可用站源。
  ///
  /// [availableHomeSites] 保持「只含配置站源」的原语义——门禁用例与设置页的
  /// 失效提示都按它算，虚拟站单独拼在这里。
  List<Site> get homeSiteChoices =>
      List.unmodifiable(<Site>[builtinDoubanSite, ...availableHomeSites]);

  String? get homeSiteFallbackMessage =>
      homeSitePreference != null && defaultHomeSite == null
          ? '默认站源「${homeSitePreference!.name}」已失效或不受支持，当前使用临时站源或自动选择；原偏好已保留。'
          : null;

  Future<void> setDefaultHomeSite(Site? site,
      {required String configIdentity}) async {
    if (_disposed) throw StateError('配置仓库已关闭');
    if (configIdentity != _configIdentity) throw StateError('配置已切换，请重新选择首页站源');
    if (_homeSiteReadError != null) throw StateError('首页站源偏好读取失败，请先修复文件并重新读取');
    if (site != null) {
      final preference = HomeSitePreference.fromSite(site);
      if (_matchingSite(preference) == null) {
        throw StateError('该站源已失效、标识重复或不受支持');
      }
      _homeSitePreferences[configIdentity] = preference;
    } else {
      _homeSitePreferences.remove(configIdentity);
    }
    await _persistHomeSites();
  }

  Future<void> retryHomeSiteSave() {
    if (_disposed) throw StateError('配置仓库已关闭');
    if (_homeSiteReadError != null) throw StateError('首页站源偏好尚未成功读取');
    return _persistHomeSites();
  }

  Future<void> reloadHomeSitePreferences() async {
    if (_disposed) throw StateError('配置仓库已关闭');
    if (isSavingHomeSite || _homeSiteSaveError != null) {
      throw StateError('请先完成首页站源偏好保存，避免丢失会话修改');
    }
    try {
      _homeSitePreferences = Map.of(await _storage.readHomeSitePreferences());
      _homeSiteReadError = null;
    } catch (_) {
      _homeSiteReadError = '首页站源偏好读取失败，原文件已保留；当前使用自动选择。请修复文件后重新读取。';
    }
    _publishHomeSites();
  }

  void _publishHomeSites() {
    if (!_disposed && !_homeSiteController.isClosed) {
      _homeSiteController.add(null);
    }
  }

  Future<void> _persistHomeSites() {
    final revision = ++_homeSiteRevision;
    final snapshot =
        Map<String, HomeSitePreference>.unmodifiable(_homeSitePreferences);
    _homeSitePendingSaves++;
    _publishHomeSites();
    final saving = _homeSiteSaveChain.then((_) async {
      try {
        await _storage.saveHomeSitePreferences(snapshot);
        if (revision == _homeSiteRevision) _homeSiteSaveError = null;
      } catch (error) {
        if (revision == _homeSiteRevision) {
          _homeSiteSaveError = error is DataRestorePendingRestartException
              ? '数据已恢复，请重启应用后再设置首页站源（本次修改未保存）。'
              : '首页站源偏好尚未保存到磁盘，请检查空间或权限后重试；退出可能丢失本次修改。';
        }
        rethrow;
      } finally {
        _homeSitePendingSaves--;
        _publishHomeSites();
      }
    });
    _homeSiteSaveChain =
        saving.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return saving;
  }

  /// 当前生效配置的来源（远程订阅 / 本地文件）；粘贴内容或尚未加载时为 null
  ConfigSourceKind? get currentSourceKind => _currentSourceKind;
  String? get currentSourceLocation => _currentSourceLocation;
  String? get sourceRecoveryError => _sourceRecoveryError;

  List<HistoryRecord> get historyRecords => List.unmodifiable(_historyRecords);

  /// 当前播放历史保留上限（由设置同步；默认 [defaultHistoryLimit]）
  int get historyLimit => _historyLimit;
  List<VodItem> get favorites => List.unmodifiable(_favorites);

  /// 直播收藏（§33）。与点播收藏是两份独立数据：一个存 `VodItem`，一个存 `Live`。
  List<Live> get liveFavorites => List.unmodifiable(_liveFavorites);

  Stream<VodConfig> get vodConfigStream async* {
    yield _currentVodConfig;
    yield* _vodConfigController.stream;
  }

  Stream<DesktopWindowConfig> get windowConfigStream async* {
    yield _currentWindowConfig;
    yield* _windowConfigController.stream;
  }

  Stream<Site?> get siteStream async* {
    yield _selectedSite;
    yield* _siteController.stream;
  }

  Stream<List<HistoryRecord>> get historyStream async* {
    yield List.unmodifiable(_historyRecords);
    yield* _historyController.stream;
  }

  Stream<List<VodItem>> get favoritesStream async* {
    yield favorites;
    yield* _favoritesController.stream;
  }

  Stream<List<Live>> get liveFavoritesStream async* {
    yield _liveFavorites;
    yield* _liveFavoritesController.stream;
  }

  /// 恢复本地配置。宿主可延后订阅刷新，先应用已保存的网络设置。
  Future<void> initialize({bool refreshSubscription = true}) async {
    _credentials.replaceAll(await _storage.readConfigCredentials());
    await reloadHomeSitePreferences();
    _currentWindowConfig = await _storage.readWindowConfig();
    _windowConfigController.add(_currentWindowConfig);
    try {
      final snapshot = await _storage.readCurrentConfig();
      if (snapshot != null) {
        _applySnapshot(snapshot, await _parseSnapshot(snapshot));
      } else {
        final savedUrl = _currentWindowConfig.lastConfigUrl;
        if (savedUrl != null && savedUrl.trim().isNotEmpty) {
          _currentSourceKind = ConfigSourceKind.url;
          _currentSourceLocation = savedUrl;
        }
        final cachedVod = await _storage.readCachedVodConfig();
        if (cachedVod != null) _applyVodConfig(cachedVod);
      }
    } catch (_) {
      _sourceRecoveryError = '当前配置快照读取失败，原文件已保留。请重新导入配置；不会自动恢复旧订阅。';
      _currentWindowConfig = _currentWindowConfig
          .copyWith(clearLastConfigUrl: true, depotPath: const []);
      _windowConfigController.add(_currentWindowConfig);
    }

    final history = _storage.readHistory();
    // 提前监听后两项，防止它们在轮到 await 前失败，或前一项失败后无人接收。
    // ignore 不改变原 Future，按原序 await 仍会抛出对应的读取异常。
    final favorites = Future.sync(_storage.readFavorites)..ignore();
    final liveFavorites = Future.sync(_storage.readLiveFavorites)..ignore();
    _historyRecords = List<HistoryRecord>.from(await history);
    _publishHistory();

    _favorites = await favorites;
    _favoritesController.add(_favorites);

    _liveFavorites = await liveFavorites;
    _liveFavoritesController.add(_liveFavorites);
    if (refreshSubscription) unawaited(refreshSavedSubscription());
  }

  Future<void> refreshSavedSubscription() async {
    final lastUrl = _currentWindowConfig.lastConfigUrl;
    if (lastUrl == null || lastUrl.isEmpty) return;
    try {
      await _loadFromInput(
        lastUrl,
        aggregate: _currentSnapshot?.aggregate ?? false,
        skipIfUnchanged: true,
      );
    } catch (_) {
      // The cached configuration stays active if the refresh fails.
    }
  }

  /// 广播历史列表快照。
  ///
  /// 每次发布全新的不可变副本：订阅方（如 StateNotifier）依赖对象身份判断是否变更，
  /// 若复用同一可变列表，删除 / 进度更新后 UI 将不会刷新。
  void _publishHistory() {
    _historyController.add(List.unmodifiable(_historyRecords));
  }

  /// 历史按调用顺序保存，避免进度跟踪器与置顶 / 删除的快照乱序覆盖。
  Future<void> _historySaveChain = Future<void>.value();

  /// 尚未开始执行的那次保存：连续变更合并为一次全量写入。
  Future<void>? _pendingHistorySave;

  /// 合并写入：已有排队未开始的保存时直接复用它——它开始执行时才取快照，
  /// 必然包含本次变更，因此返回的 Future 完成即表示本次变更已落盘。
  Future<void> _persistHistory() {
    final pending = _pendingHistorySave;
    if (pending != null) return pending;
    final next = _historySaveChain.catchError((_) {}).then((_) {
      _pendingHistorySave = null;
      return _storage
          .saveHistory(List<HistoryRecord>.unmodifiable(_historyRecords));
    });
    _pendingHistorySave = next;
    _historySaveChain = next;
    return next;
  }

  /// 设置播放历史保留上限。
  ///
  /// [trim] 为 true（默认）时，若当前记录数超出上限，立即裁剪到上限（保留最新）并落盘；
  /// 应用启动同步传 false：仅记录上限，读取什么显示什么，不做无提示的数据删除——
  /// 超限（外部编辑等异常）会在下一次新增或用户调整上限时收敛（见 SET-05 方案 §2.2）。
  /// 调用方保证 [limit] 为正数（设置归一化保证不小于 10）。
  Future<void> setHistoryLimit(int limit, {bool trim = true}) async {
    assert(limit > 0, '历史保留上限必须为正数');
    _historyLimit = limit;
    if (trim && _historyRecords.length > limit) {
      _historyRecords = _historyRecords.sublist(0, limit);
      _publishHistory();
      await _persistHistory();
    }
  }

  /// 无痕浏览（§14）：开启时所有写历史入口（新增 / 进度 / 换线来源）静默跳过。
  ///
  /// 由设置的历史偏好同步（见 main.dart）；删除与清空不受影响。
  bool get historyIncognito => _historyIncognito;
  bool _historyIncognito = false;

  void setHistoryIncognito(bool enabled) => _historyIncognito = enabled;

  /// 添加或更新播放历史记录（置顶；同一影片只保留最近一条；超出上限剔除最旧）
  Future<void> addHistory(HistoryRecord record) async {
    if (_historyIncognito) return;
    // 去重按「站点 + 影片」：同一站点内保留最新一条（列表不堆集数），
    // 但不同站点的同名影片必须并存，否则跨站续播（SET-11）会失去进度来源。
    String siteOf(HistoryRecord r) {
      final key = (r.siteKey ?? '').trim();
      if (key.isNotEmpty) return key;
      return (r.siteName ?? '').trim();
    }

    final site = siteOf(record);
    // 旧记录可能没有站点字段：此时按「同站」处理，保持原有的去重置顶行为。
    bool sameSite(String other) =>
        other.isEmpty || site.isEmpty || other == site;
    // Unknown legacy ownership is kept separate from a known configuration.
    _historyRecords.removeWhere(
      (e) =>
          e.configIdentity == record.configIdentity &&
          sameSite(siteOf(e)) &&
          (e.vodId == record.vodId ||
              (record.configIdentity == null &&
                  e.vodName == record.vodName &&
                  e.episodeName == record.episodeName)),
    );
    _historyRecords.insert(0, record);
    if (_historyRecords.length > _historyLimit) {
      _historyRecords = _historyRecords.sublist(0, _historyLimit);
    }
    _publishHistory();
    await _persistHistory();
  }

  /// 按记录 ID 查找历史（不存在时返回 null）
  HistoryRecord? findHistoryById(String id) {
    for (final record in _historyRecords) {
      if (record.id == id) return record;
    }
    return null;
  }

  /// 查找「同一影片 + 同一集」的最近一条记录（SET-11 跨站续播）。
  ///
  /// 只读：不合并、不迁移、不修改任何记录；选择规则见 [findLatestHistoryResumeMatch]。
  HistoryResumeMatch? findLatestResumeCandidate({
    required String vodId,
    required String vodName,
    required String episodeName,
    String? siteKey,
    bool singleEpisode = false,
  }) {
    final owner = currentConfigIdentity;
    return findLatestHistoryResumeMatch(
      scopedId: HistoryRecord.scopedId(owner, siteKey, vodId, episodeName),
      records: _historyRecords
          .where((r) => r.configIdentity == null || r.configIdentity == owner)
          .toList(growable: false),
      vodId: vodId,
      vodName: vodName,
      episodeName: episodeName,
      singleEpisode: singleEpisode,
    );
  }

  /// 更新指定历史记录的播放进度（保持列表顺序不变，仅覆盖位置与时长）。
  ///
  /// 返回 false 表示记录不存在（例如已被用户删除），此时不做任何写入。
  Future<bool> updateHistoryProgress(
    String id, {
    required int positionMs,
    required int durationMs,
  }) async {
    final index = _historyRecords.indexWhere((e) => e.id == id);
    if (index < 0) return false;
    // 无痕：记录仍在（返回 true），只是不改进度
    if (_historyIncognito) return true;

    final current = _historyRecords[index];
    final safePosition = positionMs < 0 ? 0 : positionMs;
    // 时长偶发上报为 0（如切换流瞬间）时保留已知时长，避免进度条闪烁
    final safeDuration = durationMs > 0 ? durationMs : current.durationMs;
    if (current.positionMs == safePosition &&
        current.durationMs == safeDuration) {
      return true;
    }

    _historyRecords[index] = current.copyWith(
      positionMs: safePosition,
      durationMs: safeDuration,
    );
    _publishHistory();
    await _persistHistory();
    return true;
  }

  /// 仅更新历史记录的线路来源字段（SET-12 自动换线）。
  ///
  /// 不改 `positionMs / durationMs / timestamp`，保持观看进度与排序不变；
  /// 记录不存在或落盘失败时不抛给播放链路，避免换线成功却因写历史失败而报错。
  Future<void> updateHistorySource(
    String id, {
    required String sourceName,
    required String playUrl,
    required String episodeUrl,
    String? siteKey,
    String? siteName,
  }) async {
    if (_historyIncognito) return;
    final index = _historyRecords.indexWhere((e) => e.id == id);
    if (index < 0) return;
    final current = _historyRecords[index];
    final file = pushFile(episodeUrl);
    final next = current.copyWith(
      sourceName: sourceName,
      playUrl: file == null ? playUrl : '',
      episodeUrl: file?.id ?? episodeUrl,
      siteKey: siteKey ?? current.siteKey,
      siteName: siteName ?? current.siteName,
    );
    _historyRecords[index] = next;
    _publishHistory();
    try {
      await _persistHistory();
    } catch (_) {
      // 换线已生效；来源字段落盘失败不应中断播放，下一次写入会收敛。
    }
  }

  /// 删除指定单条历史记录
  Future<void> removeHistory(String id) async {
    // 跨站记录可能共享同一 id（vodId + 集名），只删第一条，避免误删其他站点。
    final index = _historyRecords.indexWhere((e) => e.id == id);
    if (index < 0) return;
    _historyRecords.removeAt(index);
    _publishHistory();
    await _persistHistory();
  }

  /// 清空全部历史记录
  Future<void> clearHistory() async {
    _historyRecords.clear();
    _publishHistory();
    await _persistHistory();
  }

  bool isFavorite(VodItem item) =>
      _favorites.any((entry) => entry.favoriteIdentity == item.favoriteIdentity);

  Future<bool> toggleFavorite(VodItem item) => _mutateFavorites(() async {
        final next = List<VodItem>.of(_favorites);
        final index = next.indexWhere(
            (entry) => entry.favoriteIdentity == item.favoriteIdentity);
        if (index < 0) {
          next.insert(0, item);
        } else {
          next.removeAt(index);
        }
        await _saveFavorites(next);
        return index < 0;
      });

  Future<void> removeFavorite(VodItem item) => _mutateFavorites(() async {
        final next = List<VodItem>.of(_favorites);
        final index = next.indexWhere(
            (entry) => entry.favoriteIdentity == item.favoriteIdentity);
        if (index < 0) return;
        next.removeAt(index);
        await _saveFavorites(next);
      });

  Future<T> _mutateFavorites<T>(Future<T> Function() update) {
    final result = _favoritesSaveChain.then((_) {
      if (_disposed) throw StateError('配置仓库已关闭');
      return update();
    });
    _favoritesSaveChain = result.then<void>((_) {},
        onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> _saveFavorites(List<VodItem> items) async {
    final next = List<VodItem>.unmodifiable(items);
    await _storage.saveFavorites(next);
    _favorites = next;
    if (!_disposed) _favoritesController.add(next);
  }

  /// 该频道是否已收藏（§33）。键用 [Live.key]（分组+名称+地址），
  /// 与频道列表、上次播放记录共用同一套身份口径。
  bool isLiveFavorite(String key) => _liveFavorites.any((e) => e.key == key);

  /// 切换直播频道收藏；落盘失败时撤回内存变更，避免 UI 显示「已保存」。
  Future<bool> toggleLiveFavorite(Live channel) async {
    final removed = _liveFavorites
        .asMap()
        .entries
        .where((entry) => channel.matchesKey(entry.value.key))
        .toList();
    final favorited = removed.isEmpty;
    if (favorited) {
      _liveFavorites.insert(0, channel);
    } else {
      _liveFavorites.removeWhere((entry) => channel.matchesKey(entry.key));
    }
    _liveFavoritesController.add(_liveFavorites);
    try {
      await _storage.saveLiveFavorites(_liveFavorites);
    } catch (_) {
      if (favorited) {
        _liveFavorites.removeWhere((entry) => identical(entry, channel));
      } else {
        for (final entry in removed) {
          final index = entry.key.clamp(0, _liveFavorites.length);
          _liveFavorites.insert(index, entry.value);
        }
      }
      _liveFavoritesController.add(_liveFavorites);
      rethrow;
    }
    return favorited;
  }

  /// 移除指定直播收藏；落盘失败时恢复原位置并抛错。
  Future<void> removeLiveFavorite(String key) async {
    final index = _liveFavorites.indexWhere((e) => e.key == key);
    if (index < 0) return;
    final removed = _liveFavorites.removeAt(index);
    _liveFavoritesController.add(_liveFavorites);
    try {
      await _storage.saveLiveFavorites(_liveFavorites);
    } catch (_) {
      _liveFavorites.insert(index, removed);
      _liveFavoritesController.add(_liveFavorites);
      rethrow;
    }
  }

  /// 从输入内容加载配置。输入可以是 URL，也可以是直接粘贴的 JSON/Base64。
  ///
  /// 当检测到「多仓（Depot）」清单（如 `{"urls":[...]}`）时：
  /// - 提供 [selectDepot] 则回调请用户选择（返回 null 视为取消并抛出 [DepotSelectionCancelled]）；
  /// - 未提供时仅对同一来源重放 [DesktopWindowConfig.depotPath]，否则选择第一项。
  Future<VodConfig> loadFromInput(String input, {DepotSelector? selectDepot, String? note}) =>
      _loadFromInput(input, selectDepot: selectDepot, note: note);

  /// Resolve one load with explicit choices; a rejected commit keeps the old snapshot.
  Future<VodConfig> loadSourceInteractively({
    required ConfigSourceKind kind,
    required String location,
    required DepotNavigator navigateDepot,
    bool Function()? tryBeginCommit,
    CancelToken? cancelToken,
  }) {
    final sourceLocation = kind == ConfigSourceKind.file
        ? File(location).absolute.path
        : location.trim();
    final browse = _DepotBrowse(navigateDepot, cancelToken,
        hasSavedSelection: _currentSourceKind == kind &&
            _currentSourceLocation == sourceLocation);
    bool beginCommit() =>
        cancelToken?.isCancelled != true && (tryBeginCommit?.call() ?? true);
    return kind == ConfigSourceKind.file
        ? _loadFromFile(location, browse: browse, tryBeginCommit: beginCommit)
        : _loadFromInput(location, browse: browse, tryBeginCommit: beginCommit);
  }

  Future<VodConfig> loadInputOrHandoff(String input, {DepotSelector? selectDepot, String? note}) =>
      _loadFromInput(input, selectDepot: selectDepot, handoffLivePlaylist: true, note: note);

  Future<VodConfig> _loadFromInput(String input,
      {DepotSelector? selectDepot,
      bool handoffLivePlaylist = false,
      bool? aggregate,
      _DepotBrowse? browse,
      bool Function()? tryBeginCommit,
      String? note,
      bool skipIfUnchanged = false}) async {
    final generation = _beginLoad();
    final value = input.trim();
    final exported = _exportedSnapshot(value);
    if (exported != null) {
      return _commitSnapshot(exported, generation,
          tryBeginCommit: tryBeginCommit,
          note: note,
          skipIfUnchanged: skipIfUnchanged);
    }
    if (aggregate ?? aggregateImportEnabled) {
      return _loadAggregate(value, generation,
          cancelToken: browse?.cancelToken,
          tryBeginCommit: tryBeginCommit,
          note: note,
          skipIfUnchanged: skipIfUnchanged);
    }
    final resolved = await _readInput(
      value,
      selectDepot: selectDepot,
      browse: browse,
      savedPath: _savedDepotPath(ConfigSourceKind.url, value),
      liveHandoffGeneration: handoffLivePlaylist ? generation : null,
    );
    final remoteSnapshot = _exportedSnapshot(resolved.rawContent);
    if (remoteSnapshot != null) {
      return _commitSnapshot(remoteSnapshot, generation,
          tryBeginCommit: tryBeginCommit,
          note: note,
          skipIfUnchanged: skipIfUnchanged);
    }
    final remembered = _isHttpUrl(value);
    return _commitSnapshot(
        ConfigSnapshot(
          rawContent: resolved.rawContent,
          sourceKind: remembered ? ConfigSourceKind.url : null,
          sourceLocation: remembered ? value : null,
          depotPath: resolved.depotPath,
          sourceIcon: resolved.sourceIcon,
          contentBaseUrl: resolved.contentBaseUrl,
        ),
        generation,
        tryBeginCommit: tryBeginCommit,
        note: note,
        skipIfUnchanged: skipIfUnchanged);
  }

  Future<_ResolvedConfig> _readInput(String value,
      {DepotSelector? selectDepot, List<String> savedPath = const [],
      int? liveHandoffGeneration, _DepotBrowse? browse}) async {
    if (value.isEmpty) {
      throw const FormatException('配置地址或配置内容不能为空');
    }
    if (_isHttpUrl(value)) {
      return _loadRemoteConfig(
        _normalizeConfigUrl(value),
        visitedUrls: <String>{},
        selectDepot: selectDepot,
        browse: browse,
        savedPath: savedPath,
        liveHandoffGeneration: liveHandoffGeneration,
      );
    }
    if (liveHandoffGeneration != null && detectLivePlaylist(value) != null) {
      _handoffLive(liveHandoffGeneration, LivePlaylistHandoff.input(value));
    }
    if (_looksLikeHtml(value) &&
        !RegExp(r'<pre[^>]*>[\s\S]*?<\/pre>', caseSensitive: false)
            .hasMatch(value)) {
      throw const FormatException(
          '输入的内容为 HTML 网页，而非有效的 TVBox 影视配置 JSON 或 Base64 编码');
    }
    return _resolveContent(value,
        visitedUrls: <String>{}, selectDepot: selectDepot, browse: browse);
  }

  /// 记住某个主机的账号密码：写入内存表并落盘。
  ///
  /// 只在加载真的拿到 401 之后由界面调用，随后重试同一个加载动作。凭据按主机
  /// 复用，同一台服务器上的多仓子仓不会重复询问。
  Future<void> rememberCredentials(ConfigCredentials credentials) async {
    if (!credentials.isUsable) return;
    _credentials.put(credentials);
    try {
      await _storage.saveConfigCredentials(_credentials.entries);
    } catch (_) {
      // 落盘失败只影响下次启动是否需要重新输入，不阻断本次加载。
    }
  }

  /// 已记住的凭据（界面用来预填账号）。
  ConfigCredentials? credentialsForHost(String host) =>
      _credentials.forHost(host);

  void _emitLoaded(ConfigSourceKind kind, String location, VodConfig config,
      {String? note}) {
    if (_configLoadedController.isClosed) return;
    final cleanedNote = note?.trim();
    _configLoadedController.add(ConfigLoadEvent(
      kind: kind,
      location: location,
      siteCount: config.sites.length,
      liveCount: config.lives.length,
      isDepot: currentSourceIsDepot,
      icon: currentSourceIcon,
      note: cleanedNote == null || cleanedNote.isEmpty ? null : cleanedNote,
    ));
  }

  /// 重新加载当前配置源：远程订阅（多仓按已保存的选择链重放）或本地文件；
  /// 当前配置来自粘贴内容或尚未加载时抛出 [StateError]
  Future<VodConfig> reloadCurrent() {
    final kind = _currentSourceKind;
    final location = _currentSourceLocation;
    if (kind == null || location == null || location.trim().isEmpty) {
      throw StateError('当前配置来自粘贴内容，无法重新加载');
    }
    return kind == ConfigSourceKind.file
        ? loadFromFile(location)
        : loadFromInput(location);
  }

  /// 导出当前配置到 [filePath]：优先写出缓存原文，缺失时写出规范化 JSON。
  Future<void> exportCurrentConfig(String filePath) async {
    if (LocalPythonConfigImporter.isScriptPath(filePath)) {
      throw const FormatException('不能将配置导出到 Python 脚本，请选择 .json 文件');
    }
    if (_currentSnapshot?.aggregate == true) {
      await File(filePath).writeAsString(jsonEncode(_currentSnapshot!.toJson()), flush: true);
      return;
    }
    final raw =
        _currentSnapshot?.rawContent ?? await _storage.readCachedVodConfigRaw();
    final content = raw ??
        const JsonEncoder.withIndent('  ').convert(_currentVodConfig.toJson());
    await File(filePath).writeAsString(content, flush: true);
  }

  /// 只读探测配置源（远程 URL 或本地文件）的可用性与格式，不改变当前配置
  Future<ConfigProbeResult> probeSource(String input) async {
    final value = input.trim();
    final stopwatch = Stopwatch()..start();
    String raw;
    var isCatSource = false;
    try {
      if (_isHttpUrl(value)) {
        final requestUrl = _normalizeConfigUrl(value);
        final response = await _fetchText(
          requestUrl,
          Options(
            responseType: ResponseType.plain,
            followRedirects: true,
            maxRedirects: 5,
            receiveTimeout: const Duration(seconds: 15),
          ),
        );
        raw = response.data ?? '';
        isCatSource = _catSourceEntry(requestUrl, _responseUri(response)) != null;
      } else {
        final file = File(value);
        if (value.isEmpty || !await file.exists()) {
          return ConfigProbeResult(
            kind: ConfigProbeKind.unreachable,
            latency: stopwatch.elapsed,
            message: '文件不存在',
          );
        }
        raw = await _readLocalConfig(file);
        isCatSource = _isLocalCatEntry(file);
      }
    } on ConfigAuthRequired catch (error) {
      return ConfigProbeResult(
        kind: ConfigProbeKind.unreachable,
        latency: stopwatch.elapsed,
        message: error.message,
      );
    } on FormatException catch (error) {
      return ConfigProbeResult(
        kind: ConfigProbeKind.invalid,
        latency: stopwatch.elapsed,
        message: error.message,
      );
    } on DioException catch (error) {
      return ConfigProbeResult(
        kind: ConfigProbeKind.unreachable,
        latency: stopwatch.elapsed,
        message: configNetworkErrorText(error),
      );
    } catch (_) {
      return ConfigProbeResult(
        kind: ConfigProbeKind.unreachable,
        latency: stopwatch.elapsed,
        message: '读取失败',
      );
    }
    final latency = stopwatch.elapsed;
    if (isCatSource) {
      final valid = _catDigest(raw) != null;
      return ConfigProbeResult(
        kind: valid ? ConfigProbeKind.vodConfig : ConfigProbeKind.invalid,
        latency: latency,
        message: valid ? '猫源校验入口（导入时加载站点）' : '猫源 MD5 校验文件无效',
      );
    }
    return classifyConfigContent(raw, latency: latency);
  }

  /// 按内容识别配置格式（多仓 / CMS 清单 / 标准配置 / 无效）
  ConfigProbeResult classifyConfigContent(String raw,
      {Duration latency = Duration.zero}) {
    try {
      final depot = _parseDepotEntries(raw);
      if (depot != null) {
        return ConfigProbeResult(
          kind: ConfigProbeKind.depot,
          latency: latency,
          count: depot.length,
          message: '多仓清单 · ${depot.length} 个仓库',
        );
      }
      final cms = _parseCmsInterfaceSites(raw);
      if (cms != null) {
        return ConfigProbeResult(
          kind: ConfigProbeKind.cmsList,
          latency: latency,
          count: cms.length,
          message: 'CMS 资源站清单 · ${cms.length} 个接口',
        );
      }
      if (_looksLikeHtml(raw) &&
          !RegExp(r'<pre[^>]*>', caseSensitive: false).hasMatch(raw)) {
        return ConfigProbeResult(
            kind: ConfigProbeKind.invalid,
            latency: latency,
            message: '返回的是网页而非配置');
      }
      final config = VodConfig.parseRawString(raw);
      if (config.sites.isEmpty && config.lives.isEmpty) {
        return ConfigProbeResult(
            kind: ConfigProbeKind.invalid,
            latency: latency,
            message: '未包含站点或直播');
      }
      return ConfigProbeResult(
        kind: ConfigProbeKind.vodConfig,
        latency: latency,
        count: config.sites.length,
        liveCount: config.lives.length,
        message: '${config.sites.length} 个站点 · ${config.lives.length} 个直播',
      );
    } catch (_) {
      return ConfigProbeResult(
          kind: ConfigProbeKind.invalid,
          latency: latency,
          message: '无法识别的配置格式');
    }
  }

  /// 从远程 URL 加载配置。
  Future<VodConfig> loadFromUrl(String url, {String? note}) =>
      loadFromInput(url, note: note);

  /// 从本地配置文件或已确认的 Python 脚本加载点播配置。
  Future<VodConfig> loadFromFile(String filePath,
          {DepotSelector? selectDepot, String? note}) =>
      _loadFromFile(filePath, selectDepot: selectDepot, note: note);

  Future<VodConfig> loadFileOrHandoff(String filePath,
          {DepotSelector? selectDepot, String? note}) =>
      _loadFromFile(filePath,
          selectDepot: selectDepot, handoffLivePlaylist: true, note: note);

  bool _isLocalCatEntry(File file) =>
      p.basename(file.path) == 'index.js.md5' &&
      _packageRootOf(file.absolute.path) == file.absolute.parent.path;

  Future<VodConfig> _loadFromFile(String filePath,
      {DepotSelector? selectDepot,
      bool handoffLivePlaylist = false,
      _DepotBrowse? browse,
      bool Function()? tryBeginCommit,
      String? note}) async {
    final generation = _beginLoad();
    final file = File(filePath).absolute;
    if (!LocalPythonConfigImporter.isScriptPath(file.path) &&
        !await file.exists()) {
      throw FileSystemException('指定的配置文件不存在', filePath);
    }
    var raw = await _readLocalConfig(file);
    if (_isLocalCatEntry(file)) {
      final digest = _catDigest(raw);
      if (digest == null) throw const FormatException('本地猫源 MD5 校验文件无效');
      raw = await _catSourceLoader(file.uri.toString(), digest);
      if (_parseConfig(raw).sites.isEmpty) {
        throw const FormatException('本地猫源未返回可用的视频站点');
      }
    }
    final exported = _exportedSnapshot(raw);
    if (exported != null) {
      return _commitSnapshot(exported, generation,
          tryBeginCommit: tryBeginCommit, note: note);
    }
    if (aggregateImportEnabled) {
      return _loadAggregate(file.path, generation, fileContent: raw,
          cancelToken: browse?.cancelToken, tryBeginCommit: tryBeginCommit, note: note);
    }
    final localPackageRoot = _packageRootOf(file.path);
    if (handoffLivePlaylist && detectLivePlaylist(raw, baseUri: file.uri) != null) {
      _handoffLive(generation, LivePlaylistHandoff.file(file.path));
    }
    final resolved = await _resolveContent(
      raw,
      baseUrl: localPackageRoot == null ? null : file.uri.toString(),
      localPackageRoot: localPackageRoot,
      iconBaseUrl: file.uri.toString(),
      visitedUrls: {file.uri.toString()},
      selectDepot: selectDepot,
      browse: browse,
      savedPath: _savedDepotPath(ConfigSourceKind.file, file.path),
    );
    return _commitSnapshot(
        ConfigSnapshot(
          rawContent: resolved.rawContent,
          sourceKind: ConfigSourceKind.file,
          sourceLocation: file.path,
          depotPath: resolved.depotPath,
          sourceIcon: resolved.sourceIcon,
          contentBaseUrl: resolved.contentBaseUrl,
        ),
        generation,
        tryBeginCommit: tryBeginCommit,
        note: note);
  }

  String? _packageRootOf(String filePath) {
    final store = p.normalize(p.join(DataDirectoryManager.currentPath, 'catvod'));
    final file = p.normalize(p.absolute(filePath));
    if (!p.isWithin(store, file)) return null;
    final parts = p.split(p.relative(file, from: store));
    if (parts.length < 2 || !RegExp(r'-[a-f0-9]{10}$').hasMatch(parts.first)) {
      return null;
    }
    return p.join(store, parts.first);
  }

  File? _localDepotFile(Uri? uri, String? root) {
    if (root == null || uri == null || !uri.isScheme('file') ||
        uri.host.isNotEmpty || uri.hasQuery || uri.hasFragment) return null;
    try {
      final path = p.normalize(uri.toFilePath());
      return p.isWithin(root, path) ? File(path) : null;
    } on FormatException {
      return null;
    } on UnsupportedError {
      return null;
    }
  }

  Future<String> _readLocalDepotFile(File file, String root) async {
    var current = root;
    if (await FileSystemEntity.type(current, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FormatException('本地包目录不可用，请重新导入');
    }
    final parts = p.split(p.relative(file.path, from: root));
    for (final (index, part) in parts.indexed) {
      current = p.join(current, part);
      final expected = index == parts.length - 1
          ? FileSystemEntityType.file : FileSystemEntityType.directory;
      if (await FileSystemEntity.type(current, followLinks: false) != expected) {
        throw const FormatException('本地包子配置缺失或不是普通文件');
      }
    }
    if (!p.isWithin(await Directory(root).resolveSymbolicLinks(),
        await file.resolveSymbolicLinks())) {
      throw const FormatException('本地包子配置超出包目录');
    }
    return file.readAsString();
  }

  Future<String> _readLocalConfig(File file) async {
    if (LocalPythonConfigImporter.isScriptPath(file.path)) {
      return LocalPythonConfigImporter.configContent(file.path);
    }
    final name = file.path.toLowerCase();
    if (name.endsWith('.zip')) {
      try {
        await CatLocalPackageImporter.checkCatNodeArchive(file);
      } on CatLocalPackageException catch (error) {
        throw FormatException(error.message);
      }
      throw const FormatException('ZIP 文件需通过本地包导入');
    }
    if (name.endsWith('.jar')) {
      throw const FormatException(
          '这是爬虫包，不包含完整站点配置。请选择配套的 config.json，并将 JAR 放在配置引用的位置。');
    }
    final raw = await file.readAsString();
    if (name.endsWith('.jar.md5') && _catDigest(raw) != null) {
      throw const FormatException(
          '这是 JAR 校验文件，不包含站点配置。请选择同目录的 config.json，并保留配套 JAR。');
    }
    return raw;
  }

  Future<_ResolvedConfig> _loadRemoteConfig(
    String requestUrl, {
    required Set<String> visitedUrls,
    DepotSelector? selectDepot,
    _DepotBrowse? browse,
    List<String> savedPath = const [],
    int depth = 0,
    int? liveHandoffGeneration,
    List<String> chain = const [],
  }) async {
    if (!visitedUrls.add(requestUrl)) {
      throw FormatException('配置仓库地址发生循环引用: $requestUrl');
    }

    var response = browse?.documents[requestUrl];
    if (response == null) {
      response = await _fetchText(
        requestUrl,
        Options(
          responseType: ResponseType.plain,
          followRedirects: true,
          maxRedirects: 5,
        ),
        cancelToken: browse?.cancelToken,
      );
      browse?.documents[requestUrl] = response;
    }

    final rawContent = response.data ?? '';
    final responseUri = _responseUri(response);
    final sourceUrl = _catSourceEntry(requestUrl, responseUri);
    if (sourceUrl != null) {
      final digest = _catDigest(rawContent);
      if (digest == null) throw const FormatException('站源 MD5 校验文件无效');
      // The manifest's script and config siblings live beside the final address.
      final converted = await _catSourceLoader(sourceUrl, digest);
      final config = _parseConfig(converted);
      if (config.sites.isEmpty) throw const FormatException('猫源未返回可用的视频站点');
      return _ResolvedConfig(converted, chain, contentBaseUrl: sourceUrl);
    }
    if (liveHandoffGeneration != null) {
      if (detectLivePlaylist(rawContent, baseUri: responseUri) != null) {
        _handoffLive(liveHandoffGeneration, LivePlaylistHandoff.input(requestUrl,
            remoteDocument: LiveTextDocument(rawContent, responseUri)));
      }
    }
    try {
      return await _resolveContent(
        rawContent,
        baseUrl: responseUri.toString(),
        visitedUrls: visitedUrls,
        selectDepot: selectDepot,
        browse: browse,
        savedPath: savedPath,
        depth: depth,
        chain: chain,
      );
    } on FormatException catch (error) {
      final contentType =
          response.headers['content-type']?.join(',').toLowerCase();
      if (_looksLikeHtml(rawContent) ||
          contentType?.contains('text/html') == true) {
        throw FormatException('${error.message}\n请求地址: $requestUrl');
      }
      rethrow;
    }
  }

  Never _handoffLive(int generation, LivePlaylistHandoff handoff) {
    if (_disposed || generation != _loadGeneration) {
      throw const ConfigLoadSuperseded();
    }
    throw handoff;
  }

  static Uri _responseUri(Response<String> response) {
    var uri = response.requestOptions.uri;
    for (final redirect in response.redirects) {
      uri = uri.resolveUri(redirect.location);
    }
    return uri;
  }

  static String? _catSourceEntry(String requestUrl, Uri responseUri) {
    final responseUrl = responseUri.toString();
    if (_isCatSourceUrl(responseUrl)) return responseUrl;
    return _isCatSourceUrl(requestUrl) ? requestUrl : null;
  }

  static bool _isCatSourceUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.path.toLowerCase().endsWith('.js.md5');
  }

  static String? _catDigest(String value) {
    final digest = value.trim().toLowerCase();
    return RegExp(r'^[a-f0-9]{32}$').hasMatch(digest) ? digest : null;
  }

  Future<_ResolvedConfig> _resolveContent(
    String rawContent, {
    String? baseUrl,
    String? iconBaseUrl,
    String? localPackageRoot,
    required Set<String> visitedUrls,
    DepotSelector? selectDepot,
    _DepotBrowse? browse,
    List<String> savedPath = const [],
    int depth = 0,
    List<String> chain = const [],
  }) async {
    final iconBase = iconBaseUrl ?? baseUrl;
    final icon = _sourceIcon(rawContent, baseUrl: iconBase);
    final entries = _parseDepotEntries(rawContent);
    if (entries != null) {
      final selected = await _resolveDepot(
        entries: entries,
        baseUrl: baseUrl,
        iconBaseUrl: iconBase,
        localPackageRoot: localPackageRoot,
        visitedUrls: visitedUrls,
        selectDepot: selectDepot,
        browse: browse,
        savedPath: savedPath,
        depth: depth,
        chain: chain,
      );
      // 来源图标属于当前订阅文档，不能借用最终叶子配置的图标。
      return _ResolvedConfig(
        selected.rawContent,
        selected.depotPath,
        sourceIcon: icon,
        contentBaseUrl: selected.contentBaseUrl,
      );
    }
    final cmsSites = _parseCmsInterfaceSites(rawContent);
    if (cmsSites != null) {
      return _ResolvedConfig(
          jsonEncode(VodConfig(sites: cmsSites).toJson()), chain);
    }
    final config = _parseConfig(rawContent, baseUrl: baseUrl);
    if (browse != null && config.sites.isEmpty && config.lives.isEmpty) {
      throw const FormatException('未包含站点或直播');
    }
    return _ResolvedConfig(rawContent, chain,
        sourceIcon: icon, contentBaseUrl: baseUrl);
  }

  String? _sourceIcon(String content, {String? baseUrl}) {
    final decoded = VodConfig.decodeRawString(content);
    if (decoded is! Map) return null;
    return resolveSiteIconUrl(decoded['icon'], baseUrl: baseUrl) ??
        resolveSiteIconUrl(decoded['logo'], baseUrl: baseUrl);
  }

  List<String> _savedDepotPath(ConfigSourceKind kind, String location) =>
      _currentSourceKind == kind && _currentSourceLocation == location
          ? List.of(_currentWindowConfig.depotPath)
          : const [];

  /// 解析配置原文为 [VodConfig]，并把站点相对地址按 [baseUrl] 还原。
  VodConfig _parseConfig(String rawContent, {String? baseUrl}) {
    final decoded = ConfigDecoder.decode(rawContent);
    if (decoded is! Map) {
      throw const FormatException('无法识别的配置格式，请提供 JSON 或 Base64 配置');
    }
    try {
      final config = VodConfig.fromJson(Map<String, dynamic>.from(decoded));
      return _absolutizeConfig(config, baseUrl);
    } catch (_) {
      throw const FormatException('配置字段格式无效');
    }
  }

  int _beginLoad() {
    _aggregateSession?.cancel();
    if (_disposed) throw StateError('配置仓库已关闭');
    return ++_loadGeneration;
  }

  Future<VodConfig> _commitSnapshot(ConfigSnapshot snapshot, int generation,
      {bool Function()? tryBeginCommit,
      String? note,
      bool skipIfUnchanged = false}) {
    final next = _snapshotSaveChain.then((_) async {
      if (_disposed || generation != _loadGeneration) {
        throw const ConfigLoadSuperseded();
      }
      final previous = _currentSnapshot;
      if (skipIfUnchanged && previous != null && previous.sameContentAs(snapshot)) {
        return _currentVodConfig;
      }
      final parsed = await _parseSnapshot(snapshot);
      if (_disposed || generation != _loadGeneration) {
        throw const ConfigLoadSuperseded();
      }
      if (tryBeginCommit?.call() == false) throw const DepotSelectionCancelled();
      await _storage.saveCurrentConfig(snapshot);
      if (_disposed || generation != _loadGeneration) {
        if (previous != null) {
          await _storage.saveCurrentConfig(previous);
        } else {
          await _storage.deleteCurrentConfig();
        }
        throw const ConfigLoadSuperseded();
      }
      _applySnapshot(snapshot, parsed);
      if (snapshot.sourceKind != null) {
        _emitLoaded(snapshot.sourceKind!, snapshot.sourceLocation!, parsed,
            note: note);
      }
      return parsed;
    });
    _snapshotSaveChain =
        next.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return next;
  }

  DesktopWindowConfig _withCurrentSource(DesktopWindowConfig window) {
    final snapshot = _currentSnapshot;
    if (snapshot == null) return window;
    return window.copyWith(
      lastConfigUrl: snapshot.sourceKind == ConfigSourceKind.url
          ? snapshot.sourceLocation
          : null,
      clearLastConfigUrl: snapshot.sourceKind != ConfigSourceKind.url,
      depotPath: snapshot.depotPath,
    );
  }

  Future<VodConfig> _parseSnapshot(ConfigSnapshot snapshot) async {
    if (snapshot.aggregate) return _parseAggregateSnapshot(snapshot);
    final config = _parseConfig(snapshot.rawContent);
    final baseUrl = _snapshotBaseUrl(snapshot);
    final baseUri = _configBaseUri(baseUrl);
    final localExt = snapshot.sourceKind == ConfigSourceKind.file &&
            baseUri?.isScheme('file') == true
        ? await PgPackageResources.localExtensions(File.fromUri(baseUri!), config.sites)
        : const <Site, String>{};
    return _absolutizeConfig(config, baseUrl, localExt: localExt);
  }

  void _applySnapshot(ConfigSnapshot snapshot, VodConfig config) {
    _currentSnapshot = snapshot;
    _sourceRecoveryError = null;
    _currentSourceKind = snapshot.sourceKind;
    _currentSourceLocation = snapshot.sourceLocation;
    _currentWindowConfig = _withCurrentSource(_currentWindowConfig);
    _windowConfigController.add(_currentWindowConfig);
    _applyVodConfig(config);
  }

  /// 检测内容是否为「多仓（Depot）」清单，返回条目列表；不是则返回 null。
  /// 兼容 urls 清单及 sites 内没有 api/type 的订阅引用，保留同文档的主配置。
  List<DepotEntry>? _parseDepotEntries(String rawContent) {
    final decoded = VodConfig.decodeRawString(rawContent);
    if (decoded is! Map) return null;

    final sites = decoded['sites'];
    final references = sites is List
        ? sites.whereType<Map>().where(Site.isConfigReference).toList()
        : const <Map>[];
    // 普通 sites 配置仍优先于 urls；只有明确的订阅引用才展开混合配置。
    if (references.isEmpty && sites is List && sites.isNotEmpty) return null;
    final urls = decoded['urls'];
    final rows = <dynamic>[
      if (urls is List) ...urls,
      ...references,
    ];
    if (rows.isEmpty) return null;

    final entries = <DepotEntry>[];
    for (final item in rows) {
      String name = '';
      String url = '';
      String? icon;
      if (item is Map) {
        name = item['name']?.toString().trim() ?? '';
        url = item['url']?.toString().trim() ?? '';
        icon = siteIconReference(item['icon']) ?? siteIconReference(item['logo']);
      } else {
        url = item?.toString().trim() ?? '';
      }
      if (url.isEmpty) continue;
      entries.add(DepotEntry(
        name: name.isEmpty ? url : name,
        url: url,
        unnamed: name.isEmpty,
        icon: icon,
      ));
    }
    final hasInlineSites = sites is List && sites.whereType<Map>().any((site) {
      final api = site['api'];
      return api is String && api.trim().isNotEmpty;
    });
    final lives = decoded['lives'];
    if (references.isNotEmpty &&
        (hasInlineSites || (lives is List && lives.isNotEmpty))) {
      entries.insert(
          0,
          DepotEntry(
            name: '主配置',
            url: '',
            content: rawContent,
            icon: siteIconReference(decoded['icon']) ??
                siteIconReference(decoded['logo']),
          ));
    }

    return entries.isEmpty ? null : entries;
  }

  /// 检测「CMS 资源站清单」格式：顶层 JSON 数组，元素含 `api`（http/https）
  /// 且至少含 `apiType` 或 `name` 字段（典型样例：`test/ziyuanzu-cms-interfaces.json`）。
  /// 返回可用的站点列表；不是该格式时返回 null。
  List<Site>? _parseCmsInterfaceSites(String rawContent) {
    dynamic decoded;
    try {
      decoded = VodConfig.decodeRawString(rawContent);
    } catch (_) {
      return null;
    }
    if (decoded is! List || decoded.isEmpty) return null;

    final sites = <Site>[];
    final usedKeys = <String>{};
    for (final item in decoded) {
      if (item is! Map) continue;
      final api = item['api']?.toString().trim() ?? '';
      if (!_isHttpUrl(api)) continue;
      // 至少具备 apiType 或 name 之一，避免误吞任意含 api 字段的数组
      if (!item.containsKey('apiType') && !item.containsKey('name')) continue;

      final name = item['name']?.toString().trim() ?? '';
      final typeStr = item['apiType']?.toString().trim().toLowerCase() ?? '';
      final type = typeStr == 'xml' ? 0 : 1;

      sites.add(Site(
        key: _uniqueSiteKey(_siteKeyFromApi(api), usedKeys),
        name: name.isNotEmpty ? name : (Uri.tryParse(api)?.host ?? api),
        type: type,
        api: api,
      ));
    }

    return sites.isEmpty ? null : sites;
  }

  /// 以接口域名生成站点 Key（去掉 www. 前缀），作为选中与缓存标识
  String _siteKeyFromApi(String api) {
    final host = Uri.tryParse(api)?.host ?? '';
    if (host.isEmpty) return api;
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  /// 保证 Key 唯一（同名域重复出现时追加序号后缀）
  String _uniqueSiteKey(String base, Set<String> used) {
    var key = base;
    var index = 2;
    while (!used.add(key)) {
      key = '$base-$index';
      index++;
    }
    return key;
  }

  /// 远程条目用 HTTP(S)；只有从已导入本地包进入时才能选择包内文件。
  List<DepotEntry> _absoluteEntries(List<DepotEntry> entries, String? baseUrl,
      {String? iconBaseUrl, String? localPackageRoot}) {
    final resolved = <DepotEntry>[];
    final seen = <String>{};
    for (final entry in entries) {
      if (entry.content != null) {
        resolved.add(DepotEntry(
          name: entry.name,
          url: entry.url,
          content: entry.content,
          icon: resolveSiteIconUrl(entry.icon, baseUrl: iconBaseUrl ?? baseUrl),
        ));
        continue;
      }
      var url = entry.url;
      if (!_isHttpUrl(url)) {
        if (baseUrl == null) continue;
        try {
          url = Uri.parse(baseUrl).resolve(url).toString();
        } catch (_) {
          continue;
        }
        if (!_isHttpUrl(url) &&
            _localDepotFile(Uri.tryParse(url), localPackageRoot) == null) continue;
      }
      if (seen.add(url)) {
        resolved.add(DepotEntry(name: entry.name, url: url, unnamed: entry.unnamed,
            icon: resolveSiteIconUrl(entry.icon, baseUrl: iconBaseUrl ?? baseUrl)));
      }
    }
    return resolved;
  }

  /// 处理一层多仓：选择条目 -> 继续追踪（下一层多仓或最终配置）
  Future<_ResolvedConfig> _resolveDepot({
    required List<DepotEntry> entries,
    required String? baseUrl,
    String? iconBaseUrl,
    String? localPackageRoot,
    required Set<String> visitedUrls,
    required DepotSelector? selectDepot,
    required _DepotBrowse? browse,
    required List<String> savedPath,
    required int depth,
    required List<String> chain,
  }) async {
    if (depth >= _maxDepotDepth) {
      throw const FormatException('多仓层级过深，疑似地址循环引用');
    }

    final resolved = _absoluteEntries(entries, baseUrl,
        iconBaseUrl: iconBaseUrl, localPackageRoot: localPackageRoot);
    if (resolved.isEmpty) {
      throw const FormatException('多仓清单中没有可用的订阅地址');
    }

    final level = browse == null ? null : (
      entries: List<DepotEntry>.unmodifiable(resolved),
      path: List<String>.unmodifiable(chain),
      selectedIndex: browse.hasSavedSelection
          ? _currentDepotIndex(resolved, chain, savedPath)
          : null,
    );
    while (true) {
      if (browse?.cancelToken?.isCancelled == true) {
        throw const DepotSelectionCancelled();
      }
      final int? chosenIndex;
      if (browse == null) {
        chosenIndex = await _chooseDepotIndex(resolved, selectDepot, depth, savedPath);
      } else {
        chosenIndex = switch (await browse.navigate(level!)) {
          _DepotPick(:final index) when index >= 0 && index < resolved.length => index,
          _DepotBack() when chain.isNotEmpty => throw const _DepotBack(),
          _ => null,
        };
      }
      if (chosenIndex == null) throw const DepotSelectionCancelled();

      final chosen = resolved[chosenIndex];
      final inline = chosen.content;
      if (inline != null) {
        final config = _parseConfig(inline, baseUrl: baseUrl);
        if (config.sites.isEmpty && config.lives.isEmpty) {
          throw const FormatException('未包含站点或直播');
        }
        return _ResolvedConfig(inline, chain, contentBaseUrl: baseUrl);
      }
      final requestUrl = _normalizeConfigUrl(chosen.url);
      try {
        final local = _localDepotFile(Uri.tryParse(requestUrl), localPackageRoot);
        if (local != null) {
          if (!visitedUrls.add(requestUrl)) {
            throw const FormatException('本地包子配置发生循环引用');
          }
          final raw = await _readLocalDepotFile(local, localPackageRoot!);
          return await _resolveContent(raw,
              baseUrl: local.uri.toString(), localPackageRoot: localPackageRoot,
              visitedUrls: visitedUrls, selectDepot: selectDepot, browse: browse,
              savedPath: savedPath, depth: depth + 1, chain: [...chain, chosen.url]);
        }
        return await _loadRemoteConfig(
          requestUrl,
          visitedUrls: visitedUrls,
          selectDepot: selectDepot,
          browse: browse,
          savedPath: savedPath,
          depth: depth + 1,
          chain: [...chain, chosen.url],
        );
      } on _DepotBack {
        // Only the branch being returned from leaves the cycle-detection path.
        visitedUrls.remove(requestUrl);
      }
    }
  }

  int? _currentDepotIndex(
      List<DepotEntry> entries, List<String> chain, List<String> savedPath) {
    if (chain.length > savedPath.length) return null;
    for (var i = 0; i < chain.length; i++) {
      if (chain[i] != savedPath[i]) return null;
    }
    if (chain.length == savedPath.length) {
      final index = entries.indexWhere((entry) => entry.content != null);
      return index < 0 ? null : index;
    }
    final index = entries.indexWhere((entry) => entry.url == savedPath[chain.length]);
    return index < 0 ? null : index;
  }


  /// 决定本层选择：交互模式弹出选择器；非交互模式重放已保存链或回落第一项
  Future<int?> _chooseDepotIndex(List<DepotEntry> entries,
      DepotSelector? selectDepot, int depth, List<String> savedPath) async {
    if (selectDepot != null) {
      if (entries.length == 1) return 0;
      final choice = await selectDepot(entries);
      if (choice == null || choice < 0 || choice >= entries.length) return null;
      return choice;
    }

    if (depth < savedPath.length) {
      final index = entries.indexWhere((e) => e.url == savedPath[depth]);
      if (index >= 0) return index;
    }

    return 0;
  }

  bool _isHttpUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme.toLowerCase() == 'http' ||
            uri.scheme.toLowerCase() == 'https') &&
        uri.host.isNotEmpty;
  }

  bool _looksLikeHtml(String content) {
    final prefix = content.trimLeft().toLowerCase();
    return prefix.startsWith('<!doctype html') ||
        prefix.startsWith('<html') ||
        prefix.startsWith('<head') ||
        prefix.contains('<html');
  }

  String _normalizeConfigUrl(String value) {
    // Some subscriptions prefix a full GitHub URL with an HTTP proxy path.
    final wrapped = RegExp(r'^(https?://[^/?#]+/)(https?://github\.com/[^#]+)$',
        caseSensitive: false).firstMatch(value);
    if (wrapped != null) {
      final inner = _normalizeConfigUrl(wrapped[2]!);
      if (Uri.tryParse(inner)?.host == 'raw.githubusercontent.com') {
        return _asciiUrl('${wrapped[1]}$inner');
      }
    }
    final uri = Uri.parse(value);
    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments;

    if (host == 'github.com' && segments.length >= 5 && segments[2] == 'blob') {
      return Uri(
        scheme: 'https',
        host: 'raw.githubusercontent.com',
        pathSegments: [segments[0], segments[1], ...segments.skip(3)],
        queryParameters:
            uri.queryParameters.isEmpty ? null : uri.queryParameters,
      ).toString();
    }

    if (host == 'github.com' && segments.length >= 5 && segments[2] == 'raw') {
      return Uri(
        scheme: 'https',
        host: 'raw.githubusercontent.com',
        pathSegments: [segments[0], segments[1], ...segments.skip(3)],
        queryParameters:
            uri.queryParameters.isEmpty ? null : uri.queryParameters,
      ).toString();
    }

    if (host == 'gitee.com' && segments.length >= 5 && segments[2] == 'blob') {
      return Uri(
        scheme: uri.scheme,
        host: uri.host,
        pathSegments: [segments[0], segments[1], 'raw', ...segments.skip(3)],
        queryParameters:
            uri.queryParameters.isEmpty ? null : uri.queryParameters,
      ).toString();
    }

    if (segments.length >= 6 && segments[2] == '-' && segments[3] == 'blob') {
      return Uri(
        scheme: uri.scheme,
        host: uri.host,
        pathSegments: [
          segments[0],
          segments[1],
          '-',
          'raw',
          ...segments.skip(4)
        ],
        queryParameters:
            uri.queryParameters.isEmpty ? null : uri.queryParameters,
      ).toString();
    }

    return _asciiUrl(value);
  }

  /// 把配置来源地址规范化为可请求的 ASCII 形式。
  ///
  /// 中文域名经 `Uri.host` 会变成百分号编码（`www.%E9%A5%AD...`），
  /// dio 与 HttpClient 都拒绝这种 host；手机端 okhttp 会自动转 punycode。
  String _asciiUrl(String value) => AsciiUrl.toAsciiHost(value);

  /// 把站点与全局 spider 的相对地址按配置来源还原为绝对地址。
  ///
  /// 手机端在 `Decoder.fix` 中对整份配置文本做等价替换；桌面端此前只还原
  /// 多仓条目，站点侧相对 api/ext/jar 无法下载。
  VodConfig _absolutizeConfig(VodConfig config, String? baseUrl,
      {Map<Site, String> localExt = const {}}) {
    final base = _configBaseUri(baseUrl);
    if (base == null) return config;
    return VodConfig(
      spider: _resolveDeclaredResource(base, config.spider, const {'.jar'}),
      wallpaper: config.wallpaper,
      warning: config.warning,
      sites: config.sites
          .map((site) => site.copyWith(
                api: _resolveDeclaredResource(
                      base,
                      site.api,
                      _usesScriptPath(site) ? _scriptResourceSuffixes : const {},
                    ) ?? site.api,
                ext: localExt[site] ?? _absolutizeSiteExt(site, base),
                playUrl: _parserAddress(base, site.playUrl),
                jar: _resolveDeclaredResource(base, site.jar, const {'.jar'}),
                icon: resolveSiteIconUrl(site.icon, baseUrl: base.toString()),
                logo: resolveSiteIconUrl(site.logo, baseUrl: base.toString()),
              ))
          .toList(),
      parses: [for (final parser in config.parses) Parse(name: parser.name,
        type: parser.type, url: _parserAddress(base, parser.url)!,
        ext: parser.ext, header: parser.header)],
      lives: config.lives,
      rules: config.rules,
      flags: config.flags,
      ads: config.ads,
    );
  }

  static String? _parserAddress(Uri base, String? value) {
    if (value == null || value.isEmpty) return value;
    if (value.startsWith('json:')) {
      return 'json:${_parserAddress(base, value.substring(5))}';
    }
    final uri = Uri.tryParse(value);
    if (uri == null || uri.hasScheme) return value;
    return base.resolve(value).toString();
  }

  ConfigSnapshot? _exportedSnapshot(String raw) {
    if (!raw.trimLeft().startsWith('{')) return null;
    final decoded = ConfigDecoder.decode(raw);
    if (decoded is Map && decoded['version'] == 2 && decoded['importMode'] == 'aggregate') {
      return ConfigSnapshot.fromJson(Map<String, dynamic>.from(decoded));
    }
    return null;
  }

  Future<VodConfig> _loadAggregate(String input, int generation, {
    String? fileContent, CancelToken? cancelToken, bool Function()? tryBeginCommit, String? note,
    bool skipIfUnchanged = false,
  }) async {
    var transferredBytes = fileContent == null ? 0 : utf8.encode(fileContent).length;
    var transferLimitExceeded = false;
    final session = AggregateImportSession(cancelToken ?? CancelToken());
    _aggregateSession = session;
    onAggregateImport?.call(session);
    final isFile = fileContent != null;
    final remote = !isFile && _isHttpUrl(input);
    final root = isFile ? _packageRootOf(input) : null;
    String canonical(String url) => _isHttpUrl(url)
        ? Uri.parse(_normalizeConfigUrl(url)).removeFragment().normalizePath().toString() : url;
    final location = isFile ? File(input).uri.toString() : remote
        ? canonical(input) : 'paste:${SourceContext.documentIdentity(input)}';
    final old = _currentSnapshot;
    try {
      final loader = AggregateConfigLoader(
        cancelToken: session.cancelToken, onProgress: session.update,
        normalize: canonical,
        parse: (raw) {
          final cms = _parseCmsInterfaceSites(raw);
          return cms == null ? _parseConfig(raw) : VodConfig(sites: cms);
        },
        fetch: (url, packageRoot) async {
          final local = _localDepotFile(Uri.tryParse(url), packageRoot);
          if (local != null) {
            if (await local.length() + transferredBytes > 32 * 1024 * 1024) {
              transferLimitExceeded = true;
              session.cancelToken.cancel('正文超过 32 MiB');
              throw const AggregateImportLimit('多仓导入正文超过 32 MiB，未应用');
            }
            final raw = await _readLocalDepotFile(local, packageRoot!);
            transferredBytes += utf8.encode(raw).length;
            return AggregateDocument(raw, baseUrl: local.uri.toString(), localPackageRoot: packageRoot);
          }
          if (!_isHttpUrl(url)) throw const FormatException('子仓地址无效或超出本地包边界');
          var received = 0;
          final response = await _fetchText(url, Options(responseType: ResponseType.plain,
            followRedirects: true, maxRedirects: 5), cancelToken: session.cancelToken,
            onReceiveProgress: (count, _) {
              transferredBytes += count >= received ? count - received : count;
              received = count;
              if (transferredBytes > 32 * 1024 * 1024) {
                transferLimitExceeded = true;
                session.cancelToken.cancel('正文超过 32 MiB');
              }
            });
          final base = _responseUri(response);
          var raw = response.data ?? '';
          final cat = _catSourceEntry(url, base);
          if (cat != null) {
            final digest = _catDigest(raw);
            if (digest == null) throw const FormatException('站源校验文件无效');
            raw = await _catSourceLoader(cat, digest);
          }
          final exported = _exportedSnapshot(raw);
          if (exported != null) throw const FormatException('聚合快照请作为本地文件或粘贴导入');
          return AggregateDocument(raw, baseUrl: base.toString());
        },
      );
      final result = await loader.load(location, document: remote ? null : AggregateDocument(
        fileContent ?? input, baseUrl: isFile ? File(input).uri.toString() : null,
        localPackageRoot: root));
      if (result.leaves.isEmpty) {
        lastAggregateReport = result;
        throw FormatException('全部分支未返回点播站点；当前配置未改变。'
          '${result.issues.map((e) => '${e.label}：${e.reason}').join('；')}'
          '${result.emptyBranches.isEmpty ? '' : '无点播站点：${result.emptyBranches.join('、')}'}');
      }
      final identities = result.leaves.map((e) => e.identity).toSet();
      final retained = old?.aggregate == true && old!.sourceLocation == input
          ? old.leaves.where((e) => !identities.contains(e.identity)).toList()
          : <ConfigLeaf>[];
      final report = AggregateImportReport(leaves: result.leaves, issues: result.issues,
        emptyBranches: result.emptyBranches, retainedBranches: retained.map((e) => e.label).toList(),
        documents: result.documents, bytes: result.bytes, sites: result.sites);
      lastAggregateReport = report;
      if (report.needsReview) {
        if (onAggregateImport == null || !await session.review(report)) throw const DepotSelectionCancelled();
      } else {
        session.report = report;
      }
      if (session.cancelToken.isCancelled) throw const DepotSelectionCancelled();
      return await _commitSnapshot(ConfigSnapshot(rawContent: isFile || remote ? '{}'
          : jsonEncode({'aggregateRoot': SourceContext.documentIdentity(input)}),
        sourceKind: isFile ? ConfigSourceKind.file : remote ? ConfigSourceKind.url : null,
        sourceLocation: isFile || remote ? input : null, aggregate: true,
        leaves: [...result.leaves, ...retained]), generation,
        note: note,
        skipIfUnchanged: skipIfUnchanged,
        tryBeginCommit: () {
          if (session.cancelToken.isCancelled || tryBeginCommit?.call() == false) return false;
          session.committing = true;
          session.update(session.documents, session.bytes, session.sites);
          return true;
        });
    } on DioException {
      if (transferLimitExceeded) throw const AggregateImportLimit('多仓导入正文超过 32 MiB，未应用');
      if (session.cancelToken.isCancelled) throw const DepotSelectionCancelled();
      rethrow;
    } finally {
      if (!session.committing) session.cancel();
      session.finish();
      if (identical(_aggregateSession, session)) _aggregateSession = null;
    }
  }

  Future<VodConfig> _parseAggregateSnapshot(ConfigSnapshot snapshot) async {
    final sites = <Site>[];
    var bytes = 0;
    final identities = <String>{};
    if (snapshot.leaves.length > 256) throw const FormatException('聚合快照超过文档上限');
    for (final leaf in snapshot.leaves) {
      bytes += utf8.encode(leaf.rawContent).length;
      if (bytes > 32 * 1024 * 1024 || !identities.add(leaf.identity)) throw const FormatException('聚合快照超限或文档重复');
      final cms = _parseCmsInterfaceSites(leaf.rawContent);
      var config = cms == null ? _parseConfig(leaf.rawContent) : VodConfig(sites: cms);
      final base = _configBaseUri(leaf.baseUrl);
      final packageRoot = leaf.localPackageRoot;
      if (packageRoot != null && (base == null || !base.isScheme('file') ||
          _packageRootOf(File.fromUri(base).path) != p.normalize(packageRoot) ||
          _localDepotFile(base, packageRoot) == null)) {
        throw const FormatException('聚合配置文档超出本地包边界');
      }
      final localExt = base?.isScheme('file') == true
          ? await PgPackageResources.localExtensions(File.fromUri(base!), config.sites)
          : const <Site, String>{};
      config = _absolutizeConfig(config, leaf.baseUrl, localExt: localExt);
      final decoded = ConfigDecoder.decode(leaf.rawContent);
      final header = decoded is Map ? decoded['header'] : null;
      final context = SourceContext(identity: leaf.identity, label: leaf.label,
        baseUrl: leaf.baseUrl, localPackageRoot: leaf.localPackageRoot,
        spider: config.spider, parses: config.parses, flags: config.flags,
        rules: config.rules, ads: config.ads,
        headers: header is Map ? header.map((k, v) => MapEntry(k.toString(), v.toString())) : const {});
      for (final site in config.sites) {
        sites.add(site.copyWith(key: context.siteIdentity(site.key),
          sourceKey: site.originalKey, sourceContext: context,
          name: '${site.name} · ${leaf.label} [${leaf.identity.substring(0, 6)}]',
          header: {...context.headers, ...?site.header}));
      }
      if (sites.length > 10000) throw const FormatException('聚合快照超过站点上限');
    }
    // Independent live repositories and the application's appearance are not imported.
    return VodConfig(sites: sites);
  }

  Future<VodConfig> restoreBeforeAggregate() async {
    final previous = await _storage.readBeforeAggregate();
    if (previous == null) throw StateError('没有可恢复的旧快照');
    return _commitSnapshot(previous, _beginLoad());
  }

  static const _scriptResourceSuffixes = {'.js', '.mjs', '.py'};

  static bool _usesScriptPath(Site site) =>
      site.isJavaScriptSource || site.isPythonSource;

  /// 包内单段文件名也是有效引用，但不要把引擎别名或任意 ext 正文解释为路径。
  static String? _resolveDeclaredResource(
    Uri base,
    String? value,
    Set<String> suffixes, {
    bool allowBareRelative = true,
  }) {
    if (value != null && suffixes.isNotEmpty && base.isScheme('file')) {
      final text = value.trim();
      final reference = Uri.tryParse(text.split(';').first);
      if (reference != null &&
          !reference.hasScheme &&
          !reference.hasAuthority &&
          !reference.path.startsWith('/') &&
          reference.pathSegments.length == 1) {
        final name = reference.pathSegments.single;
        if (!name.contains(RegExp(r'[/\\:]')) &&
            suffixes.contains(p.posix.extension(name).toLowerCase())) {
          return RelativeUrl.resolve(base, './$text');
        }
      }
    }
    return RelativeUrl.resolve(base, value,
        allowBareRelative: allowBareRelative);
  }

  /// 将标准站点扩展对象中的脚本路径按配置来源还原。
  ///
  /// CatVodSpider-GM 的 `ext` 是 JSON 对象，`userScript` 使用 `./userScripts/...`。
  /// 只还原明确表示脚本地址的键，避免把扩展里的正文、选择器或自由文本误当成 URL。
  String? _absolutizeSiteExt(Site site, Uri base) {
    final ext = site.ext;
    if (ext == null || ext.trim().isEmpty) return ext;
    dynamic decoded;
    try {
      decoded = jsonDecode(ext);
    } catch (_) {
      if (site.isJarSource && ext.contains(r'$$$')) {
        final pg = PgPackageResources.resolve(site, base);
        if (pg != null) return pg;
      }
      return _usesScriptPath(site)
          ? _resolveDeclaredResource(base, ext, _scriptResourceSuffixes,
              allowBareRelative: false)
          : RelativeUrl.resolve(base, ext);
    }
    final normalized = _absolutizeExtValue(decoded, base);
    return jsonEncode(normalized);
  }

  static const _relativeExtPathKeys = <String>{
    'userScript',
    'userScriptUrl',
    'script',
    'scriptUrl',
  };

  dynamic _absolutizeExtValue(dynamic value, Uri base, {String? key}) {
    if (value is String && key != null && _relativeExtPathKeys.contains(key)) {
      return RelativeUrl.resolve(base, value, allowBareRelative: true) ?? value;
    }
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          entry.key.toString(): _absolutizeExtValue(
            entry.value,
            base,
            key: entry.key.toString(),
          ),
      };
    }
    if (value is List) {
      return [for (final item in value) _absolutizeExtValue(item, base)];
    }
    return value;
  }

  /// 优先用内容的最终响应地址；旧快照按选中的子仓或原来源回退。
  String? _snapshotBaseUrl(ConfigSnapshot snapshot) {
    final contentBaseUrl = snapshot.contentBaseUrl;
    if (contentBaseUrl != null && _isHttpUrl(contentBaseUrl)) {
      return contentBaseUrl;
    }
    if (contentBaseUrl != null && snapshot.sourceKind == ConfigSourceKind.file &&
        snapshot.sourceLocation != null &&
        _localDepotFile(Uri.tryParse(contentBaseUrl),
            _packageRootOf(snapshot.sourceLocation!)) != null) {
      return contentBaseUrl;
    }
    final path = snapshot.depotPath;
    if (path.isNotEmpty && _isHttpUrl(path.last)) {
      return _normalizeConfigUrl(path.last);
    }
    return snapshot.sourceKind == null ? null : snapshot.sourceLocation;
  }

  /// 配置来源的基址：远程用请求地址，本地文件用文件 URI。
  Uri? _configBaseUri(String? location) {
    final value = location?.trim();
    if (value == null || value.isEmpty) return null;
    final fileUri = Uri.tryParse(value);
    if (fileUri?.isScheme('file') == true && fileUri!.host.isEmpty &&
        !fileUri.hasQuery && !fileUri.hasFragment) return fileUri;
    if (_isHttpUrl(value)) {
      final uri = Uri.tryParse(_asciiUrl(value));
      return uri == null || uri.host.isEmpty ? null : uri;
    }
    return Uri.tryParse(Uri.file(value).toString());
  }

  /// 切换当前使用的点播站点
  void selectSite(Site site) {
    _selectedSite = site;
    _siteController.add(_selectedSite);
  }

  /// 更新 Windows 窗口配置并自动持久化到本地
  Future<void> updateWindowConfig(DesktopWindowConfig newConfig) async {
    if (_disposed) throw StateError('配置仓库已关闭');
    _currentWindowConfig = _withCurrentSource(newConfig);
    _windowConfigController.add(_currentWindowConfig);
    final snapshot = _currentWindowConfig;
    final next =
        _windowSaveChain.then((_) => _storage.saveWindowConfig(snapshot));
    _windowSaveChain =
        next.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    await next;
  }

  /// 应用用户配置 [config]。
  /// 首页站源偏好按配置身份保存。
  void _applyVodConfig(VodConfig config) {
    final previousIdentity = _configIdentity;
    final previousSite = _selectedSite;
    _currentVodConfig = config;
    _configIdentity = HomeSitePreference.sourceIdentity(_currentSnapshot ??
        ConfigSnapshot(
          rawContent: jsonEncode(config.toJson()),
          sourceKind: _currentSourceKind,
          sourceLocation: _currentSourceLocation,
          depotPath: _currentWindowConfig.depotPath,
        ));
    final preserved =
        previousIdentity == _configIdentity && previousSite != null
            ? _matchingSite(HomeSitePreference.fromSite(previousSite))
            : null;
    final fallback = fallbackHomeSite;
    final preferred = preserved ??
        defaultHomeSite ??
        (fallback != null && HomeSitePreference.canSelect(fallback)
            ? fallback
            : null);
    if (preferred != null) {
      _selectedSite = preferred;
      _vodConfigController.add(_currentVodConfig);
      _siteController.add(_selectedSite);
      _publishHomeSites();
      return;
    }
    _vodConfigController.add(_currentVodConfig);

    // 智能选择首页站源，见 _pickDefaultSite 的优先级说明。
    if (config.sites.isNotEmpty) {
      _selectedSite = _pickDefaultSite(config.sites);
      _siteController.add(_selectedSite);
    } else {
      _selectedSite = null;
      _siteController.add(null);
    }
    _publishHomeSites();
  }

  /// 自动选择首页站源的优先级：
  /// 1. 标准 CMS（type 0/1）—— 直连最稳，不依赖 companion；
  /// 2. `csp_*` 加固载荷站点 —— companion 会先在载荷里做「去 Guard 后缀」的类发现
  ///    （DexSpiderLoader Level 0.5），命中真实爬虫后才有影片数据；
  /// 3. 带 HTTP 端点的站源（JS / 直连）；
  /// 4. 兜底第一个。
  ///
  /// 旧顺序把「api/ext 是 http」排在 `csp_*` 之前。而 drpy2 风格的 JS 源
  /// （api=引擎、ext=脚本）在桌面端没有运行时，首页会固定落在跑不了的站源上，
  /// 表现为分类和影片都为空。
  static Site _pickDefaultSite(List<Site> sites) {
    for (final site in sites) {
      if (site.type == 0 || site.type == 1) return site;
    }
    for (final site in sites) {
      if (site.api.trim().startsWith('csp_')) return site;
    }
    bool hasHttp(String? value) {
      final raw = value?.trim() ?? '';
      return raw.startsWith('http://') || raw.startsWith('https://');
    }

    for (final site in sites) {
      if (hasHttp(site.api) || hasHttp(site.ext)) return site;
    }
    return sites.first;
  }

  /// 等待当前排队的配置 / 历史 / 首页站源 / 窗口写入落定。
  ///
  /// 供数据备份（SET-10）在读取文件前做一致性快照；等待上限由调用方控制。
  Future<void> flushPendingWrites() async {
    await Future.wait([
      _snapshotSaveChain.catchError((_) {}),
      _windowSaveChain.catchError((_) {}),
      _homeSiteSaveChain.catchError((_) {}),
      _historySaveChain.catchError((_) {}),
    ]);
  }

  /// 释放资源
  Future<void> dispose() async {
    _aggregateSession?.cancel();
    _disposed = true;
    _loadGeneration++;
    for (final client in _proxyDios.values) {
      client.close(force: true);
    }
    _proxyDios.clear();
    await _snapshotSaveChain;
    await _windowSaveChain;
    await _homeSiteSaveChain;
    await _favoritesSaveChain;
    await _homeSiteController.close();
    await _vodConfigController.close();
    await _windowConfigController.close();
    await _siteController.close();
    await _historyController.close();
    await _favoritesController.close();
    await _configLoadedController.close();
  }
}
