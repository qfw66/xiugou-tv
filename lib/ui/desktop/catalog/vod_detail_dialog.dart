import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/api/douban_repository.dart';
import '../../../core/api/models/episode_size.dart';
import '../../../core/api/models/vod_models.dart';
import '../../../core/api/netdisk_share_links.dart';
import '../../../core/api/search_cancel_token.dart';
import '../../../core/api/site_detail_web.dart';
import '../../../core/api/tmdb_repository.dart';
import '../../../core/danmaku/danmaku_matcher.dart'
    show EpisodeNumber, parseChineseNumber;
import '../../../core/history/history_match.dart' show normalizeHistoryTitle;
import '../../../core/settings/models/tmdb_preferences.dart';
import '../../../core/config/models/history_record.dart';
import '../../../core/config/models/vod_config.dart';
import '../../../core/player/cross_site_failover_planner.dart';
import '../../../core/player/cross_site_search_service.dart';
import '../../../core/player/line_switch_planner.dart';
import '../../theme/app_appearance.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../components/curtain_button.dart';
import '../components/curtain_selection.dart';
import '../library/emby_tag.dart';
import '../widgets/app_message.dart';
import '../widgets/desktop_window_frame.dart';
import '../widgets/desktop_title_bar.dart';
import '../widgets/focus_ring.dart';
import '../dialogs/app_dialog.dart';
import '../dialogs/history_sections.dart';
import '../widgets/horizontal_scroll_area.dart';
import '../widgets/tmdb_artwork_image.dart';
import '../widgets/tmdb_title_logo.dart';
import 'catalog_poster_tags.dart';
import 'poster_image.dart';
import '../widgets/artwork_title_bar_style.dart';
import 'douban_poster_image.dart';
import 'glass_media.dart';
import 'mdblist_rating_line.dart';

part 'classic_vod_detail.dart';
part 'cinematic_vod_detail.dart';
part 'cinematic_detail_rail.dart';
part 'cinematic_detail_comments.dart';
part 'cinematic_detail_metadata.dart';
part 'cinematic_detail_artwork.dart';
part 'curtain_detail_episodes.dart';
part 'curtain_detail_episode_metadata.dart';
part 'curtain_detail_episode_rail.dart';
part 'curtain_detail_navigation.dart';
part 'curtain_detail_cross_site.dart';
part 'cross_site_detail_section.dart';

/// 详情页选集的完整选择上下文（把同站全部线路带进播放会话）。
class EpisodeSelection {
  final VodEpisode episode;
  final String sourceName;
  final List<VodEpisode> episodes;
  final int index;
  final List<PlayFrom> sources;
  final int sourceIndex;

  /// 从历史记录定位到这一集时保留所选断点；普通选集仍按片名和集名查找进度。
  final HistoryRecord? resumeRecord;

  const EpisodeSelection({
    required this.episode,
    required this.sourceName,
    required this.episodes,
    required this.index,
    required this.sources,
    required this.sourceIndex,
    this.resumeRecord,
  });
}

/// 选集播放回调：携带当前播放源的剧集列表与索引，以及全部线路。
typedef PlayEpisodeCallback = void Function(EpisodeSelection selection);

typedef DetailSeasonLoader =
    Future<Map<int, TmdbEpisode>> Function(
      int tmdbId,
      int seasonNumber,
      CancelToken cancel,
    );
typedef DetailSeriesLoader =
    Future<TmdbSeriesIdentity?> Function(
      CancelToken cancel,
      ValueChanged<TmdbMovie> onMatched,
    );

typedef _DetailSitesBuilder = Widget Function(ValueChanged<int> onCountChanged);

/// 「当前集」快照（backlog §15）：由调用方从播放会话组装。
///
/// 组件不依赖 Riverpod；同站同片的判断在 `app.dart` 的
/// `currentEpisodeForDetail(...)` 里完成，不匹配时传 `null`（零高亮）。
///
/// 只看会话、不看播放规格：关闭播放器时 `activePlaySpec` 会先被清空，
/// 随后才恢复详情弹窗——用规格会把「返回选集」这条主路径判成没在播。
class CurrentEpisode {
  /// 播放源名（用于打开弹窗时自动落到该线路）。
  final String sourceName;

  /// 集在播放源列表里的下标。
  final int index;

  /// 集名：与 [index] 同时匹配才算同一集（防详情重拉后错标）。
  final String episodeName;

  const CurrentEpisode({
    required this.sourceName,
    required this.index,
    required this.episodeName,
  });

  bool matches({
    required String sourceName,
    required int index,
    required String episodeName,
  }) =>
      this.sourceName == sourceName &&
      this.index == index &&
      this.episodeName == episodeName;
}

final _localConfigCenterUrl = RegExp(
  r'http://127\.0\.0\.1:\d{2,5}/(?:proxy\?do=pan&action=config|config\b)',
);

/// 简介里的本机配置中心地址；没有返回 null。
///
/// 网盘配置站（如 newwex 的 Wexconfig）在简介里写「请打开网页版配置中心：局域网 IP:19988/config」，
/// 那个入口会跳到只绑本机的代理端口，桌面上打不开；companion 已把它换成本机代理地址（issue #6）。
String? localConfigCenterUrlOf(String? content) => content == null
    ? null
    : _localConfigCenterUrl.firstMatch(content)?.group(0);

/// 详情左栏「上次播放」文案：集名 · 线路 · 进度（播完显示「已看完」）。
String lastWatchedLabel(HistoryRecord record) {
  final progress = record.isFinished
      ? '已看完'
      : record.hasResumePosition
      ? formatPlaybackTime(record.positionMs)
      : '未开始';
  return '上次播放：${record.episodeName} · ${record.sourceName} · $progress';
}

/// 宿主为每部影片保留一个实例。只记录浏览位置，不保存播放断点或图片。
class VodDetailViewState {
  final _bucket = PageStorageBucket();
  String? _source;
  int? _page;
  bool _descending = false;
  _DetailSection _section = _DetailSection.episodes;
  double _scroll = 0;
  double? _episodeOffset;

  int? _selectedSource(List<PlayFrom> sources) => sources.indexed
      .where((e) => e.$2.name == _source && e.$2.episodes.isNotEmpty)
      .singleOrNull
      ?.$1;

  void _select(String source, {int? page, bool? descending}) {
    _source = source;
    _page = page;
    _descending = descending ?? _descending;
    _episodeOffset = null;
  }
}

/// 片库原生资料。图片由宿主提供，详情不解析鉴权地址。
class VodNativeDetail {
  const VodNativeDetail({
    this.genres = const [],
    this.similar = const [],
    this.actors = const [],
    this.episodeImages = const {},
    this.seasonNumbers = const {},
    this.isPlayed,
    this.similarPlayed,
    this.episodePlayed,
    this.episodeSizeBytes,
    this.onSimilar,
    this.state,
  });

  final List<String> genres;
  final List<({String title, String year, ImageProvider? image})> similar;
  final List<({String name, String role, ImageProvider? image})> actors;
  final Map<String, ImageProvider> episodeImages;
  final Map<String, int> seasonNumbers;
  final bool Function()? isPlayed;
  final bool Function(int index)? similarPlayed;
  final bool Function(String url)? episodePlayed;
  final int? Function(String url)? episodeSizeBytes;
  final ValueChanged<int>? onSimilar;
  final VodDetailViewState? state;

  /// 按可从整片资料补齐的字段判断。已有姓名时不单独为头像或角色发请求。
  bool needsMetadata(VodItem item, ImageProvider? backdrop) =>
      backdrop == null ||
      [
        item.year,
        item.area,
        item.typeName,
        item.score,
        item.content,
      ].any((s) => s == null || s.trim().isEmpty) ||
      genres.every((g) => g.trim().isEmpty) ||
      similar.isEmpty ||
      (_firstText([item.actor]) == null &&
          actors.every((a) => a.name.trim().isEmpty));
}

EmbyPosterTags? _playedTag(bool played) =>
    played ? const EmbyPosterTags(showSource: false, played: true) : null;

EmbyPosterTags? _detailPosterTag(VodItem item, VodNativeDetail? native) =>
    _playedTag(
      item.sourceType == VodSourceType.emby &&
          (native?.isPlayed?.call() ?? item.embyPlayed),
    );

/// 桌面点播详情：按本次运行的外观使用经典弹窗或流行版页面。
class VodDetailDialog extends StatefulWidget {
  final VodDetail detail;
  final PlayEpisodeCallback onPlayEpisode;
  final bool isFavorite;
  final List<Uri> siteDetailPages;
  final Future<String?> Function()? onToggleFavorite;

  /// 宿主可直接提供带鉴权的图片，详情不需要知道其地址或请求头。
  final ImageProvider? posterImage;
  final ImageProvider? backdropImage;
  final VodNativeDetail? nativeDetail;
  VodNativeDetail? get _native =>
      nativeDetail ??
      (detail.item.sourceType == VodSourceType.emby
          ? const VodNativeDetail()
          : null);

  /// 非空时跳过普通站源的分享链接和配置页解析。Emby 详情不重复展示来源。
  final String? sourceLabel;
  String? get _sourceLabel => _firstText([sourceLabel]);

  /// 宿主操作。多个按钮可用 Wrap 排列，由宿主处理点击和关闭详情。
  final Widget? extraActions;

  /// 当前播放集；为 `null` 时与改动前完全一致（普通浏览零高亮）。
  final CurrentEpisode? currentEpisode;

  /// 用系统浏览器打开地址；简介里有本机配置中心地址时据此显示「在本机打开配置页」。
  final Future<bool> Function(String url)? onOpenUrl;

  /// 本片在当前站最近一条播放历史；为 `null` 时不显示「上次播放」。
  final HistoryRecord? lastWatched;

  /// 加载可选 TMDB 补充资料；为 null 时仍展示同一详情页及独立的豆瓣资料。
  final Future<TmdbMovie?> Function(CancelToken)? loadCinematicMetadata;
  final TmdbMovie? cachedCinematicMetadata;

  /// Optional explicit reload that bypasses the host's TMDB metadata cache.
  final Future<TmdbMovie?> Function(CancelToken)? reloadCinematicMetadata;
  final DetailSeasonLoader? loadCinematicSeason;
  final DetailSeriesLoader? loadCinematicSeries;
  final ImageProvider Function(String)? cinematicEpisodeStill;
  final TmdbPreferences? cinematicPreferences;
  final TmdbRouteScope? tmdbScope;
  final Future<DoubanDetailMetadata?> Function(CancelToken)? loadDoubanMetadata;
  final MdblistRatingsLoader? loadMdblistRatings;

  /// R6 caller compatibility; hero artwork no longer uses an external fallback gallery.
  final Future<List<String>> Function(DoubanDetailMetadata, CancelToken)?
  loadDoubanBackdrops;
  final Future<List<DoubanComment>> Function(CancelToken)? loadHotComments;
  final ValueChanged<String>? onSearchRecommendation;

  /// Opens the host's catalog from the recommendation heading, when available.
  final VoidCallback? onBrowseCatalog;
  final EpisodeSelection? historySelection;

  /// 宿主筛过的同站同片历史，用于标记各集实际的观看状态。
  final List<HistoryRecord> episodeHistory;

  /// 同站同片播放会话最近失败的线路键，使用 [lineSwitchKey]。
  final Set<String> failedLines;

  /// 原线路或原集已不在详情里时，可以调用宿主已有的历史续播入口。
  final ValueChanged<HistoryRecord>? onResumeHistory;

  final Future<CrossSiteDetailSearchResult> Function(
    VodItem target,
    SearchCancelToken cancelToken,
  )?
  loadCrossSiteCandidates;
  final Future<VodDetail?> Function(
    VodItem target,
    CrossSiteDetailCandidate candidate,
    SearchCancelToken cancelToken,
  )?
  loadCrossSiteCandidate;

  /// Called after a confirmed candidate's detail has loaded and this view closes.
  final void Function(VodDetail detail, Site site)? onOpenCrossSiteDetail;

  const VodDetailDialog({
    super.key,
    required this.detail,
    required this.onPlayEpisode,
    this.posterImage,
    this.backdropImage,
    this.nativeDetail,
    this.sourceLabel,
    this.extraActions,
    this.siteDetailPages = const [],
    this.isFavorite = false,
    this.onToggleFavorite,
    this.currentEpisode,
    this.onOpenUrl,
    this.lastWatched,
    this.loadCinematicMetadata,
    this.cachedCinematicMetadata,
    this.reloadCinematicMetadata,
    this.loadCinematicSeason,
    this.loadCinematicSeries,
    this.cinematicEpisodeStill,
    this.cinematicPreferences,
    this.tmdbScope,
    this.loadDoubanMetadata,
    this.loadDoubanBackdrops,
    this.loadMdblistRatings,
    this.loadHotComments,
    this.onSearchRecommendation,
    this.onBrowseCatalog,
    this.historySelection,
    this.episodeHistory = const [],
    this.failedLines = const {},
    this.onResumeHistory,
    this.loadCrossSiteCandidates,
    this.loadCrossSiteCandidate,
    this.onOpenCrossSiteDetail,
  });

  @override
  State<VodDetailDialog> createState() => _VodDetailDialogState();
}

class _VodDetailDialogState extends State<VodDetailDialog> {
  late bool _favorited;
  bool _favoriteBusy = false;
  String? _error;

  List<NetdiskShareLink> _shareLinks = const [];
  bool _shareBusy = false;
  CancelToken? _webRequest;
  SiteDetailWebResult? _webResult;
  bool _awaitingSiteVerification = false;
  bool? _classic;
  bool _webReadStarted = false;

  void _resetShares({required bool readWeb}) {
    _awaitingSiteVerification = false;
    _webRequest?.cancel();
    _webRequest = null;
    _webResult = null;
    _webReadStarted = false;
    _shareBusy = false;
    if (widget._sourceLabel != null) {
      _shareLinks = const [];
      return;
    }
    _shareLinks = extractNetdiskShareLinks(widget.detail);
    if (readWeb) _startWebShares();
  }

  void _startWebShares() {
    if (_webRequest != null ||
        widget.siteDetailPages.isEmpty ||
        _shareLinks.isNotEmpty) {
      return;
    }
    _webReadStarted = true;
    final cancel = _webRequest = CancelToken();
    unawaited(_loadWebShares(cancel));
  }

  Future<void> _loadWebShares(CancelToken cancel) async {
    bool current() =>
        mounted && !cancel.isCancelled && identical(cancel, _webRequest);
    SiteDetailWebResult? result;
    try {
      result = await loadSiteDetailWeb(
        widget.siteDetailPages,
        widget.detail.item.name,
        cancelToken: cancel,
        mayPresentVerification: () =>
            current() &&
            (ModalRoute.of(context)?.isCurrent ?? true) &&
            TickerMode.valuesOf(context).enabled,
        onVerificationShown: () {
          if (current()) setState(() => _awaitingSiteVerification = true);
        },
      );
    } on Exception {
      // A failed read does not replace the original film or its navigation.
    } on StateError {
      // An invalid explicit network route must not fall back to another route.
    }
    if (!current()) return;
    setState(() {
      _webRequest = null;
      _awaitingSiteVerification = false;
      _webResult = result;
      if (result?.status == SiteDetailWebStatus.shares) {
        _shareLinks = result!.links;
      }
    });
  }

  Widget _webResources({bool classic = false}) {
    const key = ValueKey('detail-web-resources');
    if (classic && _shareLinks.isNotEmpty) {
      return KeyedSubtree(
        key: key,
        child: _buildShareLinkButton(classic: true),
      );
    }
    if (classic && !_webReadStarted) {
      return TextButton.icon(
        key: key,
        onPressed: () => setState(_startWebShares),
        icon: const Icon(Icons.link_rounded),
        label: const Text('读取原片资源'),
      );
    }
    if (_shareLinks.isNotEmpty) {
      return Builder(
        key: key,
        builder: (buttonContext) => CurtainButton(
          label: '复制网盘分享（${_shareLinks.length}）',
          icon: Icons.copy_rounded,
          size: CurtainButtonSize.large,
          variant: CurtainButtonVariant.secondary,
          onPressed: _shareBusy ? null : () => _share(buttonContext),
        ),
      );
    }
    final checking = _webRequest != null;
    final label = checking
        ? (_awaitingSiteVerification ? '等待站点验证' : '正在读取原片资源')
        : switch (_webResult?.status) {
            SiteDetailWebStatus.noShares => '暂无公开分享',
            SiteDetailWebStatus.cancelled => '已取消站点验证',
            SiteDetailWebStatus.verificationTimeout => '站点验证超时',
            SiteDetailWebStatus.runtimeMissing => '缺少 WebView2 运行时',
            SiteDetailWebStatus.browserUnavailable => '内置网页组件不可用',
            _ => '未能读取原片资源',
          };
    final foreground = classic
        ? context.palette.textBody
        : AppOverlay.foreground;
    return Wrap(
      key: key,
      spacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (checking)
          ExcludeSemantics(
            child: SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: foreground,
                value: AppMotion.reduced(context) ? .65 : null,
              ),
            ),
          ),
        Semantics(
          liveRegion: true,
          child: Text(label, style: TextStyle(color: foreground)),
        ),
        if (!checking && _webResult?.status != SiteDetailWebStatus.noShares)
          FocusOutline(
            radius: AppRadii.pill,
            child: IconButton(
              tooltip: '重新解析本片资源',
              style: classic ? null : _detailOverlayButtonStyle(context),
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => setState(() => _resetShares(readWeb: true)),
            ),
          ),
      ],
    );
  }

  Future<void> _openConfigCenter(String url) async {
    final opened = await widget.onOpenUrl!(url);
    if (opened || !mounted) return;
    await Clipboard.setData(ClipboardData(text: url));
    showAppMessage('无法打开浏览器，配置页地址已复制：$url', type: AppMessageType.warning);
  }

  Future<void> _share(BuildContext buttonContext) async {
    if (_shareBusy) return;
    if (_shareLinks.isEmpty) {
      showAppMessage('站源未提供公开网盘分享链接', type: AppMessageType.warning);
      return;
    }
    final detail = widget.detail;
    final route = ModalRoute.of(buttonContext);
    final hadLocalHistory = route?.willHandlePopInternally ?? false;
    bool stillOpen() =>
        mounted &&
        buttonContext.mounted &&
        identical(detail, widget.detail) &&
        (route?.isCurrent ?? true) &&
        (!hadLocalHistory || route!.willHandlePopInternally);
    if (!stillOpen()) return;
    setState(() => _shareBusy = true);

    try {
      var links = _shareLinks;

      if (links.length > 1) {
        final selected = await showAppDialog<int>(
          context: buttonContext,
          useRootNavigator: false,
          builder: (context) => CurtainDialog(
            title: '复制网盘分享链接',
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, link) in links.indexed)
                  FocusOutline(
                    child: ListTile(
                      title: Text(link.provider),
                      subtitle: Text(link.url),
                      trailing: const Icon(Icons.copy_rounded, size: 18),
                      onTap: () => Navigator.of(context).pop(index),
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(-1),
                child: Text('全部复制（${links.length} 条）'),
              ),
            ],
          ),
        );
        if (selected == null || !stillOpen()) return;
        if (selected >= 0) links = [links[selected]];
      }
      if (!stillOpen()) return;
      await Clipboard.setData(
        ClipboardData(text: links.map((link) => link.url).join('\n')),
      );
      if (stillOpen()) {
        showAppMessage(
          links.length == 1
              ? '已复制${links.single.provider}分享链接'
              : '已复制 ${links.length} 条分享链接',
          type: AppMessageType.success,
        );
      }
    } catch (_) {
      if (stillOpen()) {
        showAppMessage('未能复制网盘分享链接', type: AppMessageType.warning);
      }
    } finally {
      if (mounted && identical(detail, widget.detail)) {
        setState(() => _shareBusy = false);
      }
    }
  }

  Widget _buildShareLinkButton({bool classic = false}) => Builder(
    builder: (buttonContext) => FocusOutline(
      radius: AppRadii.pill,
      child: IconButton(
        key: const ValueKey('detail-copy-share-link'),
        tooltip: _shareLinks.isEmpty
            ? '站源未提供公开网盘分享链接，播放地址不能作为分享链接复制'
            : '复制网盘分享链接',
        icon: const Icon(Icons.link_rounded, size: 20),
        style: classic ? null : _detailOverlayButtonStyle(buttonContext),
        onPressed: _shareBusy ? null : () => _share(buttonContext),
      ),
    ),
  );

  Widget? _copyInfoAction(
    VodItem item,
    String? configUrl, {
    bool classic = false,
  }) {
    final title = _firstText([item.name]);
    if (title == null ||
        item.isFolder ||
        item.action != null ||
        configUrl != null) {
      return null;
    }
    // Copy catalog details separately from any public share URLs.
    final text = [
      title,
      [item.year, item.area, item.typeName]
          .whereType<String>()
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .join(' · '),
    ].where((row) => row.isNotEmpty).join('\n');
    return FocusOutline(
      radius: AppRadii.pill,
      child: IconButton(
        key: const ValueKey('curtain-detail-copy-info'),
        tooltip: '复制影片信息',
        icon: const Icon(Icons.ios_share_rounded, size: 20),
        style: classic ? null : _detailOverlayButtonStyle(context),
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: text));
          if (mounted) showAppMessage('已复制影片信息', type: AppMessageType.success);
        },
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _favorited = widget.isFavorite;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final classic = AppAppearance.of(context).isClassic;
    if (_classic == classic) return;
    _classic = classic;
    _resetShares(readWeb: !classic);
  }

  @override
  void didUpdateWidget(covariant VodDetailDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.detail, widget.detail) ||
        oldWidget._sourceLabel != widget._sourceLabel ||
        !listEquals(oldWidget.siteDetailPages, widget.siteDetailPages)) {
      _resetShares(readWeb: _classic != true);
    }
    if (_detailIdentity(oldWidget.detail.item) !=
        _detailIdentity(widget.detail.item)) {
      _favorited = widget.isFavorite;
      _favoriteBusy = false;
      _error = null;
    } else if (!_favoriteBusy && oldWidget.isFavorite != widget.isFavorite) {
      _favorited = widget.isFavorite;
    }
  }

  @override
  void dispose() {
    _webRequest?.cancel();
    super.dispose();
  }

  Future<void> _toggleFavorite() async {
    if (_favoriteBusy || widget.onToggleFavorite == null) return;
    final previous = _favorited;
    final identity = _detailIdentity(widget.detail.item);
    setState(() {
      _favoriteBusy = true;
      _favorited = !previous;
      _error = null;
    });
    String? message;
    try {
      message = await widget.onToggleFavorite!();
    } catch (_) {
      message = '收藏保存失败，请稍后重试';
    }
    if (!mounted || _detailIdentity(widget.detail.item) != identity) return;
    setState(() {
      _favoriteBusy = false;
      if (message != null) {
        _favorited = previous;
        _error = message;
      }
    });
  }

  _DetailSitesBuilder? _crossSiteSection(VodItem item, {bool classic = false}) {
    final search = widget.loadCrossSiteCandidates;
    final load = widget.loadCrossSiteCandidate;
    final open = widget.onOpenCrossSiteDetail;
    if (search == null ||
        load == null ||
        open == null ||
        item.isFolder ||
        (item.action?.trim().isNotEmpty ?? false) ||
        localConfigCenterUrlOf(item.content) != null) {
      return null;
    }
    if (classic) {
      return (onCountChanged) => _ClassicCrossSiteSection(
        key: ValueKey(_detailIdentity(item)),
        target: item,
        search: search,
        load: load,
        open: open,
        onCountChanged: onCountChanged,
      );
    }
    return (onCountChanged) => _CurtainCrossSiteSection(
      key: ValueKey(_detailIdentity(item)),
      target: item,
      search: search,
      load: load,
      open: open,
      onCountChanged: onCountChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget._native?.state;
    final detail = _buildDetail(context);
    return state == null
        ? detail
        : PageStorage(
            key: ObjectKey(state),
            bucket: state._bucket,
            child: detail,
          );
  }

  Widget _buildDetail(BuildContext context) {
    final item = widget.detail.item;
    final label = widget._sourceLabel;
    final configUrl = label == null
        ? localConfigCenterUrlOf(item.content)
        : null;
    // Supplying null metadata loaders alone still builds the cinematic page.
    if (_classic == true) {
      return _ClassicVodDetail(
        key: ValueKey(_detailIdentity(item)),
        options: widget,
        favorite: widget.onToggleFavorite == null
            ? null
            : FocusOutline(
                child: IconButton(
                  key: const ValueKey('detail-favorite'),
                  tooltip: _favorited ? '取消收藏' : '收藏影片',
                  icon: Icon(
                    _favorited
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    color: _favorited
                        ? context.palette.warning
                        : context.palette.textSub,
                  ),
                  onPressed: _favoriteBusy ? null : _toggleFavorite,
                ),
              ),
        actions: [
          if (label == null) ?_copyInfoAction(item, configUrl, classic: true),
          if (label == null && !item.isFolder && item.action == null) ...[
            if (widget.siteDetailPages.isNotEmpty)
              _webResources(classic: true)
            else if (_shareLinks.isNotEmpty)
              _buildShareLinkButton(classic: true),
          ],
          if (configUrl != null && widget.onOpenUrl != null)
            OutlinedButton.icon(
              key: const ValueKey('vod-open-config-center'),
              onPressed: () => _openConfigCenter(configUrl),
              icon: const Icon(Icons.open_in_browser_rounded),
              label: const Text('在本机打开配置页'),
            ),
        ],
        crossSite: _crossSiteSection(item, classic: true),
        error: _error,
      );
    }
    final crossSite = _crossSiteSection(item);
    return _CinematicVodPage(
      key: ValueKey(_detailIdentity(item)),
      detail: widget.detail,
      posterImage: widget.posterImage,
      backdropImage: widget.backdropImage,
      nativeDetail: widget._native,
      sourceLabel: label,
      extraActions: widget.extraActions,
      load: widget._native?.needsMetadata(item, widget.backdropImage) == false
          ? null
          : widget.loadCinematicMetadata,
      cachedMetadata: widget.cachedCinematicMetadata,
      reload: widget.reloadCinematicMetadata,
      loadSeason: widget.loadCinematicSeason,
      loadSeries: widget.loadCinematicSeries,
      episodeStill: widget.cinematicEpisodeStill,
      cinematicPreferences: widget.cinematicPreferences,
      tmdbScope: widget.tmdbScope,
      loadDoubanMetadata: widget._native == null
          ? widget.loadDoubanMetadata
          : null,
      loadMdblistRatings: widget.loadMdblistRatings,
      loadHotComments: widget.loadHotComments,
      current: widget.currentEpisode,
      lastWatched: widget.lastWatched,
      history: widget.historySelection,
      episodeHistory: widget.episodeHistory,
      failedLines: widget.failedLines,
      onResumeHistory: widget.onResumeHistory,
      onPlay: widget.onPlayEpisode,
      onSearchRecommendation: widget.onSearchRecommendation,
      onBrowseCatalog: widget.onBrowseCatalog,
      crossSite: crossSite,
      favorite: widget.onToggleFavorite == null
          ? null
          : FocusOutline(
              radius: AppRadii.pill,
              child: IconButton(
                key: const ValueKey('detail-favorite'),
                tooltip: _favorited ? '取消收藏' : '收藏影片',
                style: _detailOverlayButtonStyle(context, selected: _favorited),
                icon: Icon(
                  _favorited
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                ),
                onPressed: _favoriteBusy ? null : _toggleFavorite,
              ),
            ),
      share:
          label != null ||
              item.isFolder ||
              item.action != null ||
              (configUrl != null && _shareLinks.isEmpty)
          ? null
          : Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ?_copyInfoAction(item, configUrl),
                if (widget.siteDetailPages.isEmpty)
                  _buildShareLinkButton()
                else
                  _webResources(),
              ],
            ),
      openConfig: configUrl == null || widget.onOpenUrl == null
          ? null
          : () => _openConfigCenter(configUrl),
      error: _error,
    );
  }
}

Widget _sourceBadge(String label, AppPalette palette) => DecoratedBox(
  decoration: ShapeDecoration(
    color: palette.accent,
    shape: const StadiumBorder(),
  ),
  child: Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    child: Text(
      label,
      key: const ValueKey('detail-source-label'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: palette.onAccent,
        fontSize: AppType.caption,
        fontWeight: FontWeight.w600,
        shadows: const [],
      ),
    ),
  ),
);

Object _detailIdentity(VodItem item) =>
    (item.siteKey, item.id, item.name, item.year, item.typeName, item.doubanId);

double _detailChromeHeight(BuildContext context) =>
    context.isGlass ? desktopTitleBarHeightOf(context) : kDesktopTitleBarHeight;

double _detailActionHeight(BuildContext context) {
  if (!context.isGlass) return 44;
  final width = MediaQuery.sizeOf(context).width;
  return width <= 575
      ? 40
      : width <= 1180
      ? 44
      : width < 1600
      ? 52
      : 62;
}

ButtonStyle detailOverlayButtonStyle(
  BuildContext context, {
  bool selected = false,
}) => _detailOverlayButtonStyle(context, selected: selected);

ButtonStyle _detailOverlayButtonStyle(
  BuildContext context, {
  bool selected = false,
}) {
  final glass = context.isGlass;
  final size = WidgetStatePropertyAll(
    Size.square(_detailActionHeight(context)),
  );
  return ButtonStyle(
    animationDuration: Duration.zero,
    minimumSize: size,
    maximumSize: size,
    backgroundBuilder: glass
        ? (context, states, child) => LiquidGlass(
            artwork: true,
            interactive: true,
            selected: states.contains(WidgetState.hovered),
            child: child ?? const SizedBox.shrink(),
          )
        : null,
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: const WidgetStatePropertyAll(EdgeInsets.zero),
    shape: const WidgetStatePropertyAll(StadiumBorder()),
    iconSize: WidgetStatePropertyAll(glass ? 20 : 18),
    foregroundColor: WidgetStateProperty.fromMap({
      WidgetState.disabled: AppPalette.dark.t3,
      WidgetState.any: selected
          ? (glass ? const Color(0xffff93ab) : AppPalette.dark.ink)
          : AppOverlay.foreground,
    }),
    backgroundColor: glass
        ? const WidgetStatePropertyAll(Colors.transparent)
        : const WidgetStateProperty.fromMap({
            WidgetState.hovered: AppOverlay.fillHover,
            WidgetState.pressed: AppOverlay.fillHover,
            WidgetState.any: AppOverlay.fill,
          }),
    side: WidgetStatePropertyAll(
      glass ? BorderSide.none : const BorderSide(color: AppOverlay.line),
    ),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
  );
}
