import 'dart:async';

import 'package:flutter/foundation.dart';

import 'danmaku_api.dart';
import 'danmaku_cache.dart';
import 'danmaku_matcher.dart';
import 'danmaku_models.dart';
import 'danmaku_protocol.dart';
import 'danmaku_source.dart';

enum DanmakuLoadPhase { idle, searching, loading, ready, none, failed }

/// 弹幕加载状态（给播放器按钮 / 提示用）。
@immutable
class DanmakuState {
  const DanmakuState({
    this.phase = DanmakuLoadPhase.idle,
    this.track,
    this.candidate,
    this.candidateSource,
    this.message,
    this.requestKey,
  });

  final DanmakuLoadPhase phase;
  final DanmakuTrack? track;
  final DanmakuCandidate? candidate;
  final DanmakuSource? candidateSource;

  /// 失败 / 无弹幕时的说明
  final String? message;
  /// 当前请求标识（见 [DanmakuController.keyOf]）：用于丢弃过期结果与去重
  final String? requestKey;

  bool get busy => phase == DanmakuLoadPhase.searching || phase == DanmakuLoadPhase.loading;

  /// 简短状态文案（按钮 tooltip / OSD）。不含弹幕条数（§43：播放页不显示总数）。
  String get label => switch (phase) {
        DanmakuLoadPhase.idle => '弹幕',
        DanmakuLoadPhase.searching => '正在匹配弹幕…',
        DanmakuLoadPhase.loading => '正在加载弹幕…',
        DanmakuLoadPhase.ready => '弹幕已加载',
        DanmakuLoadPhase.none => message ?? '未找到弹幕',
        DanmakuLoadPhase.failed => message ?? '弹幕加载失败',
      };
}

typedef _CandidateBinding = ({DanmakuSource source, DanmakuCandidate candidate});

/// 按播放会话加载弹幕：起播 / 换集时 [load]，退出时 [clear]。
/// 同片同集换线不重拉；匹配、缓存和取消均按真实接口隔离。
class DanmakuController extends ValueNotifier<DanmakuState> {
  /// [source] 是用户偏好；[automaticSources] 缺省时使用当前构建配置的接口 + 自定义接口。
  /// [customApiUrl] / [customProtocol] 是用户在设置里填的自定义接口地址与协议方言。
  /// 已提供的 [api] 只用于固定接口；自动模式按实际接口分别创建客户端。
  DanmakuController({
    DanmakuApi? api,
    DanmakuCache? cache,
    DanmakuSource source = DanmakuSource.primary,
    String customApiUrl = '',
    DanmakuProtocol customProtocol = DanmakuProtocol.auto,
    Iterable<DanmakuSource>? automaticSources,
    DanmakuApi Function(DanmakuSource)? apiFactory,
  })  : _cache = cache,
        _source = source,
        _customApiUrl = normalizeDanmakuBase(customApiUrl),
        _customProtocol = customProtocol,
        _automaticSourceOverride = automaticSources == null
            ? null
            : {
                for (final item in automaticSources)
                  if (item != DanmakuSource.automatic) item,
              }.toList(growable: false),
        super(const DanmakuState()) {
    _apiFactory = apiFactory ??
        ((source) => DanmakuApi(
              source: source,
              base: danmakuApiBaseFor(source, customBase: _customApiUrl),
              customProtocol: _customProtocol,
            ));
    if (api != null) {
      if (source == DanmakuSource.automatic) {
        api.close();
      } else {
        _apis[source] = api;
      }
    }
  }

  final DanmakuCache? _cache;

  /// 宿主显式指定的自动路由（测试 / 调用方）；为 null 时按当前可用接口实时计算，
  /// 这样用户改了自定义地址不用重建控制器。
  final List<DanmakuSource>? _automaticSourceOverride;
  List<DanmakuSource> get _automaticSources =>
      _automaticSourceOverride ??
      configuredDanmakuSources(customBase: _customApiUrl);

  late final DanmakuApi Function(DanmakuSource) _apiFactory;
  final _apis = <DanmakuSource, DanmakuApi>{};
  DanmakuSource _source;
  String _customApiUrl;
  DanmakuProtocol _customProtocol;
  int _contextRevision = 0;
  DanmakuCancelToken? _searchToken;
  DanmakuCancelToken? _previewToken;
  DanmakuState? _preview;
  int get contextRevision => _contextRevision;
  final _candidateOrigins = Expando<({DanmakuSource source, int revision})>();
  static const int _maxSearchCacheEntries = 32;
  final _searchCache = <
      String,
      ({DanmakuSource source, List<DanmakuCandidate> candidates})>{};
  ({String key, String keyword, bool onlyCurrentEpisode})? _lastDialogSearch;
  DanmakuCancelToken? _token;
  bool _disposed = false;

  /// 用户偏好，不随每集实际返回结果的接口变化。
  DanmakuSource get source => _source;

  /// 当前生效的自定义接口地址（已规范化；空串 = 未填）。
  String get customApiUrl => _customApiUrl;

  /// 当前生效的自定义接口协议方言。
  DanmakuProtocol get customProtocol => _customProtocol;

  List<DanmakuSource> get _routes =>
      _source == DanmakuSource.automatic ? _automaticSources : [_source];

  Future<T> _tryInOrder<T>(
    DanmakuCancelToken token,
    Future<T> Function(DanmakuSource) attempt, {
    required bool Function(T) isEmpty,
  }) async {
    final routes = _routes;
    if (routes.isEmpty) throw const DanmakuException('未配置弹幕服务');
    final errors = <String>[];
    T? emptyResult;
    for (final route in routes) {
      _checkCancelled(token);
      try {
        final result = await attempt(route);
        _checkCancelled(token);
        if (!isEmpty(result) || routes.length == 1) return result;
        // 各服务的片库不同：自动模式不能让前一个接口的空结果挡住后续可用弹幕。
        emptyResult ??= result;
      } on DanmakuException catch (error) {
        _checkCancelled(token);
        if (routes.length == 1 || error.message == '已取消') rethrow;
        errors.add('${route.label}：${error.message}');
      }
    }
    if (emptyResult != null) return emptyResult;
    throw DanmakuException(errors.join('；'));
  }

  static void _checkCancelled(DanmakuCancelToken token) {
    if (token.isCancelled) throw const DanmakuException('已取消');
  }

  DanmakuApi _apiFor(DanmakuSource source) =>
      _apis.putIfAbsent(source, () => _apiFactory(source));

  /// 最近一次 [load] 的上下文（片名 / 集名 / 集号）：播放页「搜索弹幕」拿它当默认关键词与集号。
  DanmakuQuery? _query;
  String _key = '';
  String _scope = '';

  /// 同一请求键沿用手选，候选始终绑定到产出它的服务。
  String? _manualKey;
  _CandidateBinding? _manualBinding;

  /// 当前播放会话的片名 / 集号 / 集名；[clear] 后为 null。
  DanmakuQuery? get currentQuery => _query;

  /// 用户手动选中的候选；没手动选过、或换集 / 换片 / [clear] 之后为 null。
  DanmakuCandidate? get manualCandidate =>
      _manualKey != null && _manualKey == value.requestKey ? _manualBinding?.candidate : null;

  /// 请求标识：偏好 + 播放会话范围（站点 + 影片 id）+ 规范化片名 + 季 + 集号。
  static String keyOf(DanmakuQuery query,
          {String scope = '', DanmakuSource source = DanmakuSource.primary}) =>
      '${source == DanmakuSource.primary ? '' : '${source.id}|'}$scope#${query.identity}';

  /// 磁盘缓存键：真实接口 + 候选名（含片名 / 年份 / 平台 / 集数）+ 取数地址。
  ///
  /// 服务端的分集 id（`comment/10283`）来自其内存缓存，实例重启后会重新分配给别的片 / 别的集；
  /// 只按地址缓存会把旧文件当成新候选的弹幕（串片 / 串集），所以必须连同候选名一起作键。
  static String cacheKeyOf(DanmakuCandidate candidate,
          {DanmakuSource source = DanmakuSource.primary}) =>
      '${source.id}|${candidate.name}|${candidate.jsonUrl}';

  /// 加载当前集弹幕。
  ///
  /// [episodeIndex] / [episodeCount] 来自选集列表（单集 = 电影，多集认不出集号则不匹配）；
  /// [yearHint] 为站源年份（只参与排序）；[scope] 区分播放会话（建议「站点 key|影片 id」）。
  Future<void> load({
    required String name,
    required String episode,
    int? episodeIndex,
    int? episodeCount,
    String? yearHint,
    String scope = '',
  }) async {
    if (_disposed) return;
    if (name.trim().isEmpty) {
      clear();
      return;
    }
    final query = DanmakuQuery(
      name: name,
      episode: episode,
      episodeIndex: episodeIndex,
      episodeCount: episodeCount,
      yearHint: yearHint,
    );
    final source = _source;
    final key = keyOf(query, scope: scope, source: source);
    // 「搜索弹幕」弹窗要用最新的片名 / 集号：即便下面去重提前返回也要更新。
    if (_key != key) {
      _contextRevision++;
      _cancelSearch();
      _cancelPreview();
      _manualKey = null;
      _manualBinding = null;
    }
    _query = query;
    _key = key;
    _scope = scope;
    if (value.requestKey == key &&
        (value.busy ||
            value.phase == DanmakuLoadPhase.ready ||
            value.phase == DanmakuLoadPhase.none)) {
      return;
    }

    _token?.cancel();
    final token = _token = DanmakuCancelToken();
    bool stale() => token.isCancelled || !identical(_token, token);

    final manual = _manualKey == key ? _manualBinding : null;
    if (manual != null) {
      await _fetchManual(key, manual, token);
      return;
    }

    if (query.episodeUnresolved) {
      _set(DanmakuState(
        phase: DanmakuLoadPhase.none,
        requestKey: key,
        message: '未找到匹配弹幕（无法识别集数）',
      ));
      return;
    }

    try {
      final result = await _tryInOrder(
        token,
        (route) => _loadFromSource(route, query, key, token),
        isEmpty: (state) => state.phase == DanmakuLoadPhase.none,
      );
      if (!stale()) _set(result);
    } catch (error) {
      if (!stale()) _set(_errorState(key, error));
    }
  }

  Future<DanmakuState> _loadFromSource(
    DanmakuSource source,
    DanmakuQuery query,
    String key,
    DanmakuCancelToken token,
  ) async {
    _set(DanmakuState(phase: DanmakuLoadPhase.searching, requestKey: key));
    _checkCancelled(token);
    final candidates = await _apiFor(source).search(
      query.searchName,
      query.searchEpisode,
      cancel: token,
    );
    _checkCancelled(token);
    // 模糊搜索首位可能是另一部片或另一集，必须校验片名 / 季 / 集号。
    final matched = DanmakuMatcher.select(query, candidates);
    if (matched.isEmpty) {
      return DanmakuState(
        phase: DanmakuLoadPhase.none,
        requestKey: key,
        message: candidates.isEmpty ? '未找到弹幕' : '未找到匹配弹幕',
      );
    }
    final candidate = matched.first;
    _set(DanmakuState(
      phase: DanmakuLoadPhase.loading,
      requestKey: key,
      candidate: candidate,
      candidateSource: source,
    ));
    return _readCandidate(key, (source: source, candidate: candidate), token);
  }

  /// 手动切换偏好：取消旧请求、清掉手选，按新偏好重新加载当前集。
  Future<void> selectSource(DanmakuSource source) async {
    if (_disposed || source == _source) return;
    _token?.cancel();
    _token = null;
    _cancelSearch();
    _cancelPreview();
    _closeApis();
    _source = source;
    final revision = ++_contextRevision;
    _manualKey = null;
    _manualBinding = null;
    // 弹窗可在通知中发起新接口的搜索；本集重载不应再取消这次新搜索。
    final query = _query;
    final key = query == null ? null : keyOf(query, scope: _scope, source: source);
    _key = key ?? '';
    _set(DanmakuState(requestKey: key));
    if (query == null || revision != _contextRevision || !identical(query, _query)) return;
    await load(
      name: query.name,
      episode: query.episode,
      episodeIndex: query.episodeIndex,
      episodeCount: query.episodeCount,
      yearHint: query.yearHint,
      scope: _scope,
    );
  }

  /// 用户在设置里改了自定义接口地址 / 协议：作废在用的客户端，必要时重新加载当前集。
  ///
  /// 地址与协议都参与客户端实例创建，所以不能只改字段；同时同一集的请求键不变，
  /// 不重置上下文的话 [load] 会直接去重返回、拿到旧接口的结果。
  Future<void> updateCustomInterface(
    String url, {
    DanmakuProtocol? protocol,
  }) async {
    final nextUrl = normalizeDanmakuBase(url);
    final nextProtocol = protocol ?? _customProtocol;
    if (_disposed || (nextUrl == _customApiUrl && nextProtocol == _customProtocol)) {
      return;
    }
    _customApiUrl = nextUrl;
    _customProtocol = nextProtocol;
    // 固定内置来源的在途加载/搜索仍使用其客户端，只作废自定义客户端。
    _apis.remove(DanmakuSource.custom)?.close();
    if (_source != DanmakuSource.custom && _source != DanmakuSource.automatic) {
      return;
    }
    _closeApis();
    final query = _query;
    _cancelPreview();
    _cancelSearch();
    if (query == null) {
      _contextRevision++;
      _set(const DanmakuState());
      return;
    }
    _token?.cancel();
    _token = null;
    _manualKey = null;
    _manualBinding = null;
    _key = '';
    // 清掉旧的状态：不清的话 [load] 会因「同一请求键 + 已完成」直接去重返回，
    // 屏幕上的还是旧地址拉下来的弹幕。
    _set(const DanmakuState());
    await load(
      name: query.name,
      episode: query.episode,
      episodeIndex: query.episodeIndex,
      episodeCount: query.episodeCount,
      yearHint: query.yearHint,
      scope: _scope,
    );
  }

  void _cancelSearch() {
    final token = _searchToken;
    _searchToken = null;
    token?.cancel();
  }

  String _searchCacheKey(String trimmedKeyword) =>
      '${_source.id}|$_customApiUrl|${_customProtocol.id}|${trimmedKeyword.toLowerCase()}';

  List<DanmakuCandidate> _bindCandidatesForCurrentContext(
    List<DanmakuCandidate> items,
    DanmakuSource source,
    int revision,
  ) {
    return items.map((item) {
      final candidate = DanmakuCandidate(name: item.name, url: item.url);
      _candidateOrigins[candidate] = (source: source, revision: revision);
      return candidate;
    }).toList(growable: false);
  }

  /// 同步读取搜索缓存（若命中则直接刷新 LRU 并绑定到当前上下文修订号，避免重开弹窗重复请求）。
  List<DanmakuCandidate>? cachedSearchCandidates(String keyword) {
    final trimmed = keyword.trim();
    if (_disposed || trimmed.isEmpty) return null;
    final cacheKey = _searchCacheKey(trimmed);
    final hit = _searchCache.remove(cacheKey);
    if (hit == null) return null;
    _searchCache[cacheKey] = hit;
    return _bindCandidatesForCurrentContext(
      hit.candidates,
      hit.source,
      _contextRevision,
    );
  }

  ({String keyword, bool onlyCurrentEpisode})? savedSearchDialogState() {
    final saved = _lastDialogSearch;
    if (saved == null || _key.isEmpty || saved.key != _key) return null;
    return (
      keyword: saved.keyword,
      onlyCurrentEpisode: saved.onlyCurrentEpisode,
    );
  }

  void saveSearchDialogState({
    required String keyword,
    required bool onlyCurrentEpisode,
  }) {
    if (_disposed || _key.isEmpty) return;
    _lastDialogSearch = (
      key: _key,
      keyword: keyword,
      onlyCurrentEpisode: onlyCurrentEpisode,
    );
  }

  void invalidateSearchCache(String keyword) {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return;
    _searchCache.remove(_searchCacheKey(trimmed));
  }
  /// 播放页「搜索弹幕」：用同样的顺序按关键词搜索，不改变当前播放的弹幕。
  Future<List<DanmakuCandidate>> searchCandidates(
    String keyword, {
    DanmakuCancelToken? cancel,
  }) async {
    if (_disposed || (cancel?.isCancelled ?? false)) {
      throw const DanmakuException('已取消');
    }
    _cancelSearch();
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return const [];
    final cached = cachedSearchCandidates(trimmed);
    if (cached != null) return cached;
    final revision = _contextRevision;
    final cacheKey = _searchCacheKey(trimmed);
    final token = _searchToken = DanmakuCancelToken();
    final unsubscribe = cancel?.onCancel(token.cancel);
    try {
      final result = await _tryInOrder(
        token,
        (route) async {
          final candidates =
              await _apiFor(route).searchKeyword(trimmed, cancel: token);
          return (source: route, candidates: candidates);
        },
        isEmpty: (result) => result.candidates.isEmpty,
      );
      _checkCancelled(token);
      final bound = _bindCandidatesForCurrentContext(
        result.candidates,
        result.source,
        revision,
      );
      _searchCache.remove(cacheKey);
      _searchCache[cacheKey] = (source: result.source, candidates: bound);
      while (_searchCache.length > _maxSearchCacheEntries) {
        _searchCache.remove(_searchCache.keys.first);
      }
      return bound;
    } finally {
      unsubscribe?.call();
      if (identical(_searchToken, token)) _searchToken = null;
    }
  }

  void _cancelPreview() {
    _previewToken?.cancel();
    _previewToken = null;
    _preview = null;
  }

  /// The dialog owns [cancel] until it closes. Playback never listens to it.
  Future<DanmakuState> preview(DanmakuCandidate candidate,
      {required DanmakuCancelToken cancel}) async {
    _cancelPreview();
    final origin = _candidateOrigins[candidate];
    final key = _key;
    if (_disposed || key.isEmpty || origin?.revision != _contextRevision) {
      return _errorState(key, const DanmakuException('播放集或接口已变化，请重新搜索'));
    }
    _previewToken = cancel;
    cancel.onCancel(() {
      if (identical(_previewToken, cancel)) {
        _previewToken = null;
        _preview = null;
      }
    });
    try {
      _checkCancelled(cancel);
      final result = await _readCandidate(key,
          (source: origin!.source, candidate: candidate), cancel);
      _checkCancelled(cancel);
      _preview = result;
      return result;
    } catch (error) {
      return _errorState(key, error);
    }
  }

  /// Only the last successful, still-open preview may transfer its parsed track.
  bool usePreview(DanmakuState result) {
    final candidate = result.candidate;
    if (_disposed || _previewToken?.isCancelled != false ||
        !identical(_preview, result) || result.phase != DanmakuLoadPhase.ready ||
        _key != result.requestKey || candidate == null ||
        _candidateOrigins[candidate]?.revision != _contextRevision) return false;
    _token?.cancel();
    _token = null;
    _manualKey = _key;
    _manualBinding = (source: result.candidateSource!, candidate: candidate);
    _cancelPreview();
    _set(result);
    return true;
  }

  bool isCurrentCandidate(DanmakuCandidate candidate) {
    final current = value.candidate;
    if (identical(current, candidate)) return true;
    final origin = _candidateOrigins[candidate];
    return current?.name == candidate.name &&
        current?.url == candidate.url &&
        origin?.revision == _contextRevision &&
        origin?.source == value.candidateSource;
  }

  /// 手动绑定候选并立即拉取弹幕（播放页「搜索弹幕」里选中一条）。
  Future<DanmakuState> bind(DanmakuCandidate candidate) async {
    if (_disposed || _key.isEmpty) return value;
    final key = _key;
    final origin = _candidateOrigins[candidate];
    final fallback = identical(candidate, value.candidate)
        ? value.candidateSource
        : _source == DanmakuSource.automatic ? null : _source;
    final source = origin?.source ?? fallback;
    if (source == null || (origin != null && origin.revision != _contextRevision)) {
      return _errorState(key, const DanmakuException('播放集或接口已变化，请重新搜索'));
    }
    final binding = (source: source, candidate: candidate);
    _cancelPreview();
    _manualKey = key;
    _manualBinding = binding;
    _token?.cancel();
    final token = _token = DanmakuCancelToken();
    return _fetchManual(key, binding, token);
  }

  Future<DanmakuState> _fetchManual(
    String key,
    _CandidateBinding binding,
    DanmakuCancelToken token,
  ) async {
    _set(DanmakuState(
      phase: DanmakuLoadPhase.loading,
      requestKey: key,
      candidate: binding.candidate,
      candidateSource: binding.source,
    ));
    DanmakuState result;
    try {
      result = await _readCandidate(key, binding, token);
    } catch (error) {
      result = _errorState(key, error);
    }
    if (token.isCancelled || !identical(_token, token)) {
      return _errorState(key, const DanmakuException('已取消'));
    }
    _set(result);
    return result;
  }

  /// 自动和手选复用取数和解析；这里只返回结果，不改变当前播放状态。
  Future<DanmakuState> _readCandidate(
    String key,
    _CandidateBinding binding,
    DanmakuCancelToken token,
  ) async {
    _checkCancelled(token);
    final (:source, :candidate) = binding;
    final String cacheKey;
    try {
      final identity = cacheKeyOf(candidate, source: source);
      cacheKey = source == DanmakuSource.custom
          ? '$_customApiUrl|${_customProtocol.id}|$identity'
          : identity;
    } on FormatException {
      throw const DanmakuException('弹幕取数地址无效');
    }
    final cached = await _cache?.read(cacheKey);
    _checkCancelled(token);
    DanmakuTrack? track;
    if (cached != null) {
      try {
        track = await compute(DanmakuTrack.fromResponse, cached);
      } on FormatException {
        // 缓存坏了就在同一接口重取，不把本地问题当成接口故障。
      }
      _checkCancelled(token);
    }
    if (track == null) {
      final body = await _apiFor(source).fetchComments(candidate, cancel: token);
      _checkCancelled(token);
      final fresh = await compute(DanmakuTrack.fromResponse, body)
          .onError<FormatException>((_, _) =>
              throw const DanmakuException('弹幕取数响应格式错误'));
      _checkCancelled(token);
      if (!fresh.isEmpty) unawaited(_cache?.write(cacheKey, body));
      track = fresh;
    }
    return DanmakuState(
      phase: track.isEmpty ? DanmakuLoadPhase.none : DanmakuLoadPhase.ready,
      requestKey: key,
      candidate: candidate,
      candidateSource: source,
      track: track.isEmpty ? null : track,
      message: track.isEmpty ? '这一集暂无弹幕' : null,
    );
  }

  static DanmakuState _errorState(String key, Object error) {
    final message = error is DanmakuException ? error.message : '弹幕解析失败';
    return DanmakuState(
      phase: DanmakuLoadPhase.failed,
      requestKey: key,
      message: message,
    );
  }

  /// 停播、退出、进入直播或关闭弹幕时取消旧会话的加载和搜索。
  void clear() {
    _token?.cancel();
    _token = null;
    _cancelSearch();
    _cancelPreview();
    _contextRevision++;
    _query = null;
    _key = '';
    _scope = '';
    _manualKey = null;
    _manualBinding = null;
    _lastDialogSearch = null;
    _set(const DanmakuState());
  }

  void _set(DanmakuState state) {
    if (!_disposed) value = state;
  }

  void _closeApis() {
    for (final api in _apis.values.toSet()) {
      api.close();
    }
    _apis.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    _token?.cancel();
    _cancelSearch();
    _cancelPreview();
    _searchCache.clear();
    _lastDialogSearch = null;
    _closeApis();
    super.dispose();
  }
}
