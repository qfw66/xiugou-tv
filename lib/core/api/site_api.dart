import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';

import '../push/push_share_catalog.dart';
import '../push/push_share_media.dart';
import '../player/models/player_state.dart';
import 'parse_engine.dart';
import 'playback_parser_failure.dart';
import 'playback_resolution.dart';
import 'search_cancel_token.dart';
import '../companion/companion_process_manager.dart';
import '../companion/java_firewall_service.dart';
import '../diagnostics/error_log.dart';
import '../companion/companion_spider_api.dart';
import '../config/models/vod_config.dart';
import '../live/live_script_catalog.dart';
import 'cms_json_api.dart';
import 'models/vod_models.dart';
import 'play_failure_text.dart';
import 'site_detail_web.dart';

/// 首次启动「站点资源准备」的可见状态：准备中显示进度，失败可重试，成功后隐藏。
class PrewarmStatus {
  const PrewarmStatus._(this.running, this.failed, this.message);

  final bool running;
  final bool failed;
  final String message;

  static const PrewarmStatus idle = PrewarmStatus._(false, false, '');

  const PrewarmStatus.running(this.message)
      : running = true,
        failed = false;

  const PrewarmStatus.failed(this.message)
      : running = false,
        failed = true;
}

/// 统一站源请求调度与分发 API (SiteApi)
/// 自动识别站源类型 (CMS JSON/XML vs Java Spider 伴随桥接)
/// 支持伴随进程按需懒加载 (Lazy Auto-Start) 与平滑降级
class SiteApi {
  final CmsJsonApi cmsApi;
  final CompanionSpiderApi companionSpiderApi;
  final CompanionProcessManager companionManager;

  /// A playback host may proxy the service owned by another process.
  int? get playbackCompanionPort => companionManager.readyPort.value;

  /// 「站点自检」总开关读取器（由设置层注入）。
  ///
  /// 伴随服务是按需懒启动的：每次拉起后都必须把当前开关推给 Java 侧，
  /// 否则「设置里开着」与「进程内实际状态」会不一致（体检日志不出现、体检请求被拒）。
  final bool Function()? selfCheckEnabled;
  final List<String> Function()? adDomains;

  /// Inject the one application-owned recovery service. Ordinary API calls and
  /// background prewarm never invoke it; wrap only an explicit UI request with
  /// [runForegroundJavaRequest] so consent can replay that exact action once.
  final JavaFirewallRecoveryCallback? javaFirewallRecovery;

  /// 首次启动预热状态的对外窗口（UI 顶部提示条监听它）。
  final ValueNotifier<PrewarmStatus> prewarm = ValueNotifier(PrewarmStatus.idle);

  SiteApi({
    CmsJsonApi? cmsApi,
    CompanionSpiderApi? companionSpiderApi,
    CompanionProcessManager? companionManager,
    this.selfCheckEnabled,
    this.adDomains,
    this.javaFirewallRecovery,
  })  : cmsApi = cmsApi ?? CmsJsonApi(),
        companionManager = companionManager ?? CompanionProcessManager(),
        companionSpiderApi = companionSpiderApi ?? CompanionSpiderApi(processManager: companionManager);

  /// The UI opts in at its actual load/retry/play entry point. Keep cancellation
  /// and source generation checks alive while a prompt or UAC is pending.
  /// Missing JREs, bad JARs, source errors and unclassified timeouts retain their
  /// original error. A declined repair never prevents a later explicit request.
  Future<T> runForegroundJavaRequest<T>(
    Site site,
    Future<T> Function() request, {
    required String operation,
    bool Function()? isCancelled,
  }) async {
    final recovery = javaFirewallRecovery;
    if (!site.usesCompanion || recovery == null) return request();
    final generation = _scriptGeneration;
    final beforeRevision = companionManager.javaLaunchRevision;
    final beforeTarget = companionManager.firewallTarget;
    final wasRunning = companionManager.isRunning;
    try {
      return await request();
    } catch (error) {
      final target = companionManager.firewallTarget;
      if (target == null || companionManager.isClosed ||
          (isCancelled?.call() ?? false) || generation != _scriptGeneration ||
          (wasRunning && beforeTarget != null && !beforeTarget.sameExecution(target)) ||
          (!wasRunning && companionManager.javaLaunchRevision > beforeRevision + 1)) {
        rethrow;
      }
      var kind = _javaNetworkFailure(error);
      if (kind == null && !companionManager.isRunning &&
          companionManager.javaLaunchRevision > beforeRevision &&
          companionManager.lastStartHadConnectionFailure &&
          (error is UnsupportedError || error is SpiderCallException || error is FormatException)) {
        kind = JavaFirewallFailureKind.connection;
      }
      if (kind == null) rethrow;
      bool retry;
      try {
        retry = await recovery(JavaFirewallFailure(
          target: target,
          kind: kind,
          explicitUserAction: true,
          operation: operation,
          isCancelled: () => (isCancelled?.call() ?? false) ||
              generation != _scriptGeneration || companionManager.isClosed,
        ));
      } catch (_) {
        retry = false;
      }
      if (!retry || (isCancelled?.call() ?? false) ||
          generation != _scriptGeneration || companionManager.isClosed ||
          !target.sameExecution(companionManager.firewallTarget)) rethrow;
    }
    // One replay after verified repair. Its failure propagates without another
    // prompt inside this request; the next user action may ask again.
    return request();
  }

  static JavaFirewallFailureKind? _javaNetworkFailure(Object error) {
    if (error is! SpiderCallException) return null;
    if (error.stage == 'transport' && error.httpStatus == null) {
      return JavaFirewallFailureKind.connection;
    }
    // Loading can fail inside Java while local RPC stays healthy. Require a
    // concrete socket/connect diagnostic, not just stage=download/init/timeout.
    if (const {'download', 'init', 'call', 'timeout'}.contains(error.stage) &&
        RegExp(r'java\.net\.(ConnectException|NoRouteToHostException)|'
            r'ConnectTimeoutException|connect timed out|'
            r'java\.net\.SocketException:.*(Permission denied|access permissions)',
            caseSensitive: false).hasMatch(error.detail ?? '')) {
      return JavaFirewallFailureKind.networkLoad;
    }
    return null;
  }

  /// 预热诊断跟随当前站源服务目录，
  /// 便于在虚拟机/用户机上直接把文件回传（不依赖界面能否打开）。
  void _writePrewarmLog(String line) {
    try {
      final dir = companionManager.stateDirectory;
      if (dir == null) return;
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final f = File('${dir.path}/prewarm.log');
      final stamp = DateTime.now().toIso8601String();
      f.writeAsStringSync('[$stamp] $line${String.fromCharCode(10)}',
          mode: FileMode.append, flush: true);
    } catch (_) {
      // 诊断失败不影响主流程
    }
  }

  /// 配置加载后预热：按 jar 去重，各取一个代表站点在后台加载一次。
  ///
  /// 冷缓存下首次加载一个 spider jar 要「下载壳 → 解密载荷 → dex2jar」，实测十几秒；
  /// 如果等用户第一次点详情/播放才做，必然踩超时或报错——表现出来就是
  /// 「必须先做一次全局搜索，站点才被激活」。这里在配置加载完就把它做掉。
  int _prewarmRun = 0;
  /// 同一配置只自动预热一次，手动重试用 force 绕过。
  bool _prewarmAttempted = false;

  final _spiderLoads = <(int, String, String, String?, String?), Future<SpiderLoadResult>>{};

  Future<SpiderLoadResult> _loadPreparedSpider(
    Site site,
    int generation, {
    bool force = false,
  }) {
    final key = (generation, site.key, site.api, site.jar, site.ext);
    final previous = _spiderLoads[key];
    if (!force && previous != null) return previous;
    late final Future<SpiderLoadResult> load;
    load = companionSpiderApi.loadSpiderResult(site).whenComplete(() {
      if (identical(_spiderLoads[key], load)) _spiderLoads.remove(key);
    });
    return _spiderLoads[key] = load;
  }

  /// 续播和后台预热共享同一站点的在途初始化，配置变化后的结果不能用于旧记录。
  Future<void> prepareHistorySite(Site site) async {
    if (!site.isJarSource) return;
    final generation = _scriptGeneration;
    final ready = await _ensureCompanionReady(site);
    if (generation != _scriptGeneration) {
      throw const SpiderCallException('站源配置已切换，请重新选择续播记录');
    }
    if (!ready) {
      throw SpiderCallException(
        companionUnavailableText(site.name, companionManager.status),
      );
    }
    final result = await _loadPreparedSpider(site, generation);
    if (generation != _scriptGeneration) {
      throw const SpiderCallException('站源配置已切换，请重新选择续播记录');
    }
    if (!result.loaded) {
      throw SpiderCallException('续播站点加载失败，请稍后重试',
          stage: result.stage, httpStatus: result.httpStatus);
    }
  }

  Future<void> prewarmCompanionJars(List<Site> sites,
      {int limit = 1, bool force = false}) async {
    // 已有一次预热在跑就不重复（启动触发 + 配置加载触发可能同时到）。
    if (prewarm.value.running) return;
    // 切站、切分类和刷新不重复预热，重置 Spider 后再为新配置准备一次。
    // 若每次都重跑，网络差时会变成无休止的重试，反把首屏（豆瓣等）拖垮。
    if (_prewarmAttempted && !force) return;
    final run = ++_prewarmRun;
    final seen = <String>{};
    final targets = <Site>[];
    for (final site in sites) {
      if (targets.length >= limit) break;
      if (!site.usesCompanion) continue;
      final jar = site.jar ?? '';
      if (jar.isEmpty || !seen.add(jar)) continue;
      targets.add(site);
    }
    if (targets.isEmpty) {
      // 站点还没加载好时不要静默跳过：留一条诊断，便于排查“预热没跑”。
      ErrorLog.instance.record('预热', '没有可预热的站点（sites=${sites.length}）');
      return;
    }

    _prewarmAttempted = true;
    prewarm.value = const PrewarmStatus.running('正在准备站点资源（首次启动约 10–20 秒）');
    // 预热是尽力而为：45 秒还没结束就把提示收起来，不能让横幅一直挂着。
    Future<void>.delayed(const Duration(seconds: 45), () {
      if (run == _prewarmRun && prewarm.value.running) {
        prewarm.value = PrewarmStatus.idle;
      }
    });

    final generation = _scriptGeneration;
    var startFailed = false;
    var anyOk = false;
    for (final site in targets) {
      for (var attempt = 0; attempt < 2 && !anyOk; attempt++) {
        if (run != _prewarmRun) return;
        final ready = await _ensureCompanionReady(site);
        if (run != _prewarmRun) return;
        if (!ready) {
          startFailed = true;
          final why = '伴随服务未能启动（site=${site.key}）'
              '｜原因=${companionManager.lastError.isEmpty ? '(空)' : companionManager.lastError}'
              '｜java=${companionManager.resolvedJavaPath ?? '(未解析到)'}';
          ErrorLog.instance.record('预热', why);
          _writePrewarmLog(why);
        } else {
          startFailed = false;
          // 使用对齐的初始化预算：服务端 90 秒，客户端 105 秒，超时仍按未完成处理。
          final result = await _loadPreparedSpider(
            site,
            generation,
            force: force && attempt == 0,
          );
          if (run != _prewarmRun) return;
          anyOk = result.loaded;
          if (!anyOk) {
            final api = RegExp(r'^csp_[a-zA-Z0-9_]{1,64}$').hasMatch(site.api)
                ? site.api : 'type${site.type}';
            ErrorLog.instance.record('预热', '加载未完成（api=$api, '
                'stage=${result.stage}, http=${result.httpStatus ?? '-'}）');
          }
        }
        if (!anyOk && attempt == 0) {
          await Future<void>.delayed(const Duration(seconds: 3));
        }
      }
    }
    if (run != _prewarmRun) return;
    // 只有当前仍未就绪的启动失败才提示；插件加载失败仍交给按需加载。
    prewarm.value = (startFailed && !anyOk && !companionManager.isRunning)
        ? const PrewarmStatus.failed('站点服务启动失败，可稍后重试')
        : PrewarmStatus.idle;
  }

  void _clearPrewarmFailure() {
    // 服务就绪只撤销启动失败，不结束仍在进行的插件预热。
    if (prewarm.value.failed) prewarm.value = PrewarmStatus.idle;
  }

  Future<bool>? _startingCompanion;
  Object? _selfCheckAttempt;
  bool _retrySelfCheck = false;

  // 启动后的设置同步不阻塞首页。失败时只补发一次，旧进程的迟到结果无效。
  Future<void> _syncStartupSelfCheck({bool retry = false}) async {
    final attempt = _selfCheckAttempt = Object();
    _retrySelfCheck = false;
    var confirmed = false;
    try {
      confirmed = await companionSpiderApi.configureSelfCheck(
        selfCheckEnabled?.call() ?? false,
      );
    } catch (_) {
      // 设置同步失败不影响站点加载。
    }
    if (identical(_selfCheckAttempt, attempt)) {
      _retrySelfCheck = !confirmed && !retry;
    }
  }

  Future<bool> _ensureCompanionReady(Site site) async {
    if (!site.usesCompanion) return false;
    // reset 会取消 Java 中所有在途请求，新配置的预热和首页都要等旧资源释放。
    await _waitForSpiderReset();
    if (companionManager.isRunning) {
      _clearPrewarmFailure();
      if (_retrySelfCheck) unawaited(_syncStartupSelfCheck(retry: true));
      return true;
    }
    return _startingCompanion ??= _startCompanion().whenComplete(() {
      _startingCompanion = null;
    });
  }

  Future<bool> _startCompanion() async {
    try {
      final started = await companionManager.start();
      if (started && companionManager.isRunning) {
        _clearPrewarmFailure();
        unawaited(_syncStartupSelfCheck());
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<void>? _resettingSpiders;
  int _scriptGeneration = 0;

  Future<void> _waitForSpiderReset() async {
    Future<void>? reset;
    do {
      reset = _resettingSpiders;
      await reset;
    } while (!identical(reset, _resettingSpiders));
  }

  Future<void> resetCompanionSpiders() {
    _scriptGeneration++;
    _prewarmRun++;
    _prewarmAttempted = false;
    prewarm.value = PrewarmStatus.idle;
    final previous = _resettingSpiders;
    return _resettingSpiders = () async {
      await previous;
      await companionSpiderApi.resetSpiders();
    }();
  }

  // 入口和扩展参与隔离；同一个显式 key 的不同脚本不能共享 Local 或代理。
  Future<String> fetchLiveSource(Live source) async {
    if (!source.isScripted) {
      throw ArgumentError('直播源没有脚本 API');
    }
    final site = Site(
      key: LiveScriptCatalog.sourceKey(source),
      name: source.name,
      type: 3,
      api: source.api!.trim(),
      ext: LiveScriptCatalog.encodeExt(source.ext),
      header: source.headers,
    );
    await _waitForSpiderReset();
    final generation = _scriptGeneration;
    if (!await _ensureCompanionReady(site)) {
      throw StateError(companionUnavailableText(source.name, companionManager.status));
    }
    if (generation != _scriptGeneration) {
      throw StateError('直播源已更新，请重新加载');
    }
    final result = await companionSpiderApi.fetchLiveContent(
      site,
      url: source.url,
      timeout: Duration(seconds: (source.timeout ?? 60).clamp(1, 90)),
    );
    if (generation != _scriptGeneration) {
      throw StateError('直播源已更新，请重新加载');
    }
    return result;
  }

  /// 获取首页与分类
  Future<VodPageResult> fetchHome(Site site, {bool filter = true}) async {
    if (site.usesCompanion) {
      final ready = await _ensureCompanionReady(site);
      if (ready) {
        return companionSpiderApi.fetchHome(site, filter: filter);
      }
    }
    return _cmsFallback(site, () => site.type == 4
        ? cmsApi.fetchType4Home(site, filter: filter)
        : cmsApi.fetchHome(site.api, site: site));
  }

  /// 爬虫类站源在伴随服务没就绪时会退到 CMS 通道（个别站的 ext 里带 HTTP 端点，CMS 能直连）。
  /// CMS 也没法直连时抛 UnsupportedError（旧文案「属于 Android Dex 爬虫插件，桌面端暂不支持」已不成立），
  /// 这里换成按伴随服务状态给出的真实原因（缺 Java 运行环境 / 服务没启动成功），首页红字显示的就是它。
  Future<T> _cmsFallback<T>(Site site, Future<T> Function() call) async {
    try {
      return await call();
    } on UnsupportedError {
      if (!site.usesCompanion) rethrow;
      throw UnsupportedError(companionUnavailableText(site.name, companionManager.status));
    }
  }

  /// 获取分类视频
  ///
  /// [extend] 为筛选条件（为空不下发）；[cancelToken] 取消后在途请求被真正中止，
  /// 返回空结果——调用方须自行判断结果是否仍有效，不能把它当作「真的没数据」。
  Future<VodPageResult> fetchCategory(Site site,
      {required String categoryId,
      int page = 1,
      bool filter = true,
      Map<String, String> extend = const {},
      SearchCancelToken? cancelToken}) async {
    if (cancelToken?.isCancelled ?? false) return const VodPageResult.empty();
    if (site.usesCompanion) {
      final ready = await _ensureCompanionReady(site);
      if (cancelToken?.isCancelled ?? false) return const VodPageResult.empty();
      if (ready) {
        return companionSpiderApi.fetchCategory(site,
            categoryId: categoryId,
            page: page,
            filter: filter,
            extend: extend,
            cancelToken: cancelToken);
      }
    }
    return _cmsFallback(
        site,
        () => cmsApi.fetchCategory(site.api, categoryId,
            page: page, site: site, extend: extend, cancelToken: cancelToken));
  }

  /// 获取视频详情
  Future<VodDetail?> fetchDetail(Site site, {required String vodId}) async {
    final share = historyPushShare(vodId);
    if (share != null) {
      if (!supportsPushShare(site, share)) throw const PushShareFailure('原推送站已不可用，请重新选择推送站');
      final id = shareDetailId(vodId);
      return PushShareCatalog.fromDetail(site, share, await fetchDetail(site, vodId: id), detailId: id).detail;
    }
    if (site.usesCompanion) {
      final ready = await _ensureCompanionReady(site);
      if (ready) {
        return companionSpiderApi.fetchDetail(site, vodId: vodId);
      }
    }
    return _cmsFallback(site, () => cmsApi.fetchDetail(site.api, vodId, site: site));
  }

  /// 只有原卡片能为非 JSON 的详情正文提供独立的片名和原站路径。
  Future<VodDetail?> fetchCardDetail(Site site, VodItem card) async {
    try {
      return await fetchDetail(site, vodId: card.id);
    } on SpiderDetailHtml catch (error) {
      if (card.isFolder ||
          card.action != null ||
          (card.siteKey?.isNotEmpty == true && card.siteKey != site.key)) {
        rethrow;
      }
      for (final page in siteDetailPageCandidates(site, card.id)) {
        final result = parseSiteDetailHtml(
          error.document,
          page,
          card.name,
          requirePageIdentity: true,
        );
        final sources = parseSiteDetailPlaybackHtml(
          error.document,
          page,
          card.name,
          requirePageIdentity: true,
        );
        if (sources.isNotEmpty || result.status == SiteDetailWebStatus.shares) {
          // 只将声明的播放列表交给 playerContent，网盘分享仍单独保留。
          return VodDetail(
            item: (error.item ?? card).copyWith(
              id: card.id,
              name: card.name,
              siteKey: site.key,
              siteName: site.name,
            ),
            sources: sources,
            siteShareTexts:
                List.unmodifiable(result.links.map((link) => link.url)),
          );
        }
      }
      rethrow;
    }
  }

  /// 站源搜索
  Future<VodPageResult> search(Site site,
      {required String keyword,
      int page = 1,
      bool quick = false,
      SearchCancelToken? cancelToken}) async {
    if (cancelToken?.isCancelled ?? false) {
      return const VodPageResult.empty();
    }
    if (site.usesCompanion) {
      final ready = await _ensureCompanionReady(site);
      if (cancelToken?.isCancelled ?? false) {
        return const VodPageResult.empty();
      }
      if (ready) {
        return companionSpiderApi.search(
          site, keyword: keyword, page: page, quick: quick, cancelToken: cancelToken,
        );
      }
    }
    return _cmsFallback(site, () => site.type == 4
        ? cmsApi.searchType4(site, keyword, page: page, quick: quick,
            cancelToken: cancelToken)
        : cmsApi.search(site.api, keyword, page: page, site: site,
            cancelToken: cancelToken));
  }

  /// parse=1 时判断地址本身是否已是媒体直链：
  /// http(s) 地址的**路径**以媒体扩展名结尾才算直链；查询串、域名里出现扩展名不算
  /// （解析页常见 `?url=xxx.m3u8`）。`.ts` 分片不算可独立播放的媒体。
  static bool isDirectMediaPath(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return false;
    }
    final path = uri.path.toLowerCase();
    const extensions = [
      '.m3u8', '.mp4', '.flv', '.mkv', '.webm', '.mov', '.mpd',
      '.mp3', '.m4a', '.aac', '.flac',
    ];
    return extensions.any(path.endsWith);
  }

  /// 统一点播解析入口；记忆的档名不存在时默认第一档，其余档位保持未解析。
  Future<MediaPlaySpec> resolvePlayback(Site? site, {
    required String id,
    required String flag,
    required ParseEngine parseEngine,
    List<Parse> parses = const [],
    String? preferredQualityName,
    PlaybackResolveRequest? request,
  }) async {
    parses = site?.sourceContext?.parses ?? parses;
    final adDomains = site?.sourceContext?.ads ?? this.adDomains?.call() ?? const <String>[];
    request?.check();
    if (site == null || (site.type != 4 && !site.usesCompanion)) {
      final prefix = site?.playUrl?.trim() ?? '';
      if (prefix.startsWith('json:')) {
        final resolved = await parseEngine.parseSiteJson(prefix, id,
            requestHeaders: site?.header, cancelToken: request?.dioCancelToken);
        return MediaPlaySpec(
          url: resolved.url,
          adDomains: adDomains,
          headers: _mergePlaybackHeaders([site?.header, resolved.headers]),
        );
      }
      final resolved = await parseEngine.parse(id,
          flag: flag, parses: parses, cancelToken: request?.dioCancelToken);
      return MediaPlaySpec(url: resolved.url, headers: resolved.headers ?? site?.header, adDomains: adDomains);
    }
    final SpiderPlayResult result;
    if (site.type == 4) {
      result = await cmsApi.fetchPlayResult(site,
          flag: flag, id: id, cancelToken: request?.dioCancelToken);
    } else {
      final file = isShareSpider(site) ? pushFile(id) : null;
      if (request?.background == true) await _waitForSpiderReset();
      final ready = request?.background == true
          ? companionManager.isRunning
          : await _ensureCompanionReady(site);
      request?.check();
      if (!ready) throw const FormatException('Companion 服务不可用');
      try {
        result = await companionSpiderApi.fetchPlayResult(site,
            flag: flag, id: file?.handle ?? id, request: request);
      } catch (error) {
        final failure = file == null ? null : PushShareFailure.fromMessage('$error');
        if (failure != null) throw failure;
        rethrow;
      }
    }
    request?.check();
    final hasQualities = result.qualities.length > 1;
    final sourceQualities = hasQualities
        ? result.qualities
        : [PlaybackQuality(name: '默认', url: result.url, needsParse: result.needsParse)];
    final qualities = [
      for (final quality in sourceQualities)
        _spiderQuality(quality, site.header, result.headers),
    ];
    final preferredIndex = preferredQualityName == null
        ? -1
        : qualities.indexWhere((quality) => quality.name == preferredQualityName);
    final defaultIndex = result.qualityIndex >= 0 && result.qualityIndex < qualities.length
        ? result.qualityIndex : 0;
    final index = preferredIndex < 0 ? defaultIndex : preferredIndex;
    final selected = await _resolveSpiderQuality(
      qualities[index],
      flag: flag,
      parseEngine: parseEngine,
      parses: parses,
      siteKey: site.key,
      request: request,
    );
    qualities[index] = selected;
    final spec = MediaPlaySpec(
      url: selected.url,
      adDomains: adDomains,
      headers: selected.headers.isEmpty ? null : selected.headers,
      qualities: hasQualities ? List<PlaybackQuality>.unmodifiable(qualities) : const [],
      qualityIndex: index,
      liveDanmakuSources: result.liveDanmakuSources,
      subtitles: result.subtitles,
      mode: result.liveDanmakuSources.isEmpty ? PlaybackMode.vod : PlaybackMode.live,
      modeSource: result.liveDanmakuSources.isEmpty
          ? PlaybackModeSource.defaultMode : PlaybackModeSource.defaultLive,
      startPosition: result.liveDanmakuSources.isEmpty ? null : Duration.zero,
    );
    if (isShareSpider(site) && pushFile(id) != null) {
      await checkPushMedia(spec, request);
      request?.check();
    }
    return spec;
  }

  /// 仅解析所选档，不重新请求 playerContent；失败时原 [spec] 保持不变。
  /// 返回值保留会话元数据，并缓存成功档位的解析地址与请求头。
  Future<MediaPlaySpec> resolveQuality(MediaPlaySpec spec, {
    required int index,
    required String flag,
    required ParseEngine parseEngine,
    List<Parse> parses = const [],
    PlaybackResolveRequest? request,
  }) async {
    RangeError.checkValidIndex(index, spec.qualities, 'index');
    final selected = await _resolveSpiderQuality(
      spec.qualities[index],
      flag: flag,
      parseEngine: parseEngine,
      parses: parses,
      request: request,
    );
    final qualities = List<PlaybackQuality>.of(spec.qualities);
    qualities[index] = selected;
    return spec.copyWith(
      url: selected.url,
      headers: selected.headers,
      qualities: List<PlaybackQuality>.unmodifiable(qualities),
      qualityIndex: index,
    );
  }

  Future<PlaybackQuality> _resolveSpiderQuality(PlaybackQuality quality, {
    required String flag,
    required ParseEngine parseEngine,
    required List<Parse> parses,
    String? siteKey,
    PlaybackResolveRequest? request,
  }) async {
    request?.check();
    final resolved = quality.needsParse && !isDirectMediaPath(quality.url)
        ? await parseEngine.parse(quality.url,
            flag: flag, parses: parses, requireResolved: true,
            requestHeaders: quality.headers, cancelToken: request?.dioCancelToken)
        : MediaPlaySpec(url: quality.url);
    request?.check();
    PlaybackParserFailure.checkAddress(resolved.url);
    final uri = Uri.tryParse(resolved.url);
    if (uri?.scheme == 'proxy') {
      throw const PlaybackProxyUnavailable();
    }
    if (uri == null || !['http', 'https', 'rtmp', 'rtsp', 'file'].contains(uri.scheme) ||
        (uri.scheme != 'file' && uri.host.isEmpty)) {
      debugPrint('--> [播放地址无效] site=${siteKey ?? '(清晰度切换)'} flag=$flag needsParse=${quality.needsParse} '
          'scheme=${uri?.scheme} hasHost=${uri?.hasAuthority ?? false} len=${resolved.url.length}');
      throw const FormatException('Spider 未返回有效媒体地址');
    }
    return PlaybackQuality(
      name: quality.name,
      url: resolved.url,
      headers: _mergePlaybackHeaders([quality.headers, resolved.headers]),
    );
  }

  static PlaybackQuality _spiderQuality(PlaybackQuality quality,
      Map<String, String>? siteHeaders, Map<String, String> sourceHeaders) {
    final direct = SpiderPlayResult.recoverJoinedUrl(quality.url);
    final headers = _mergePlaybackHeaders([siteHeaders, sourceHeaders, quality.headers]);
    // 恢复出的直链可能指向第三方 CDN，不向它转发原站的登录信息。
    const mediaHeaders = {'user-agent', 'accept', 'accept-language'};
    return PlaybackQuality(
      name: quality.name,
      url: direct ?? quality.url,
      headers: direct == null ? headers : Map.unmodifiable({
        for (final entry in headers.entries)
          if (mediaHeaders.contains(entry.key.toLowerCase())) entry.key: entry.value,
      }),
      needsParse: quality.needsParse,
    );
  }

  static Map<String, String> _mergePlaybackHeaders(
      Iterable<Map<String, String>?> layers) {
    final headers = <String, String>{};
    for (final layer in layers) {
      if (layer == null) continue;
      for (final entry in layer.entries) {
        headers.removeWhere((key, _) => key.toLowerCase() == entry.key.toLowerCase());
        headers[entry.key] = entry.value;
      }
    }
    return Map<String, String>.unmodifiable(headers);
  }

  /// 触发站源动作（见 [CompanionSpiderApi.performAction]）；非 Spider 站源没有动作，返回空串。
  Future<String> performAction(Site site, String action) async {
    if (!site.usesCompanion) return '';
    if (!await _ensureCompanionReady(site)) {
      throw const FormatException('Companion 服务不可用');
    }
    return companionSpiderApi.performAction(site, action);
  }

  /// 仅获取地址的兼容入口，不用于应用选集播放。
  Future<String> fetchPlayUrl(Site site, {required String flag, required String id}) async {
    if (site.type == 4) {
      return (await cmsApi.fetchPlayResult(site, flag: flag, id: id)).playbackUrl;
    }
    if (!site.usesCompanion) return id;
    if (!await _ensureCompanionReady(site)) {
      throw const FormatException('Companion 服务不可用');
    }
    return companionSpiderApi.fetchPlayUrl(site, flag: flag, id: id);
  }
}
