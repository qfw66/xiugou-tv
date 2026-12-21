import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../../core/api/models/vod_models.dart';
import '../../../core/config/models/builtin_sites.dart' show builtinDoubanSite;
import '../../../core/config/models/history_record.dart';
import '../../../core/net/http_client_factory.dart';
import '../../../core/net/tmdb_image_router.dart';
import '../../../core/settings/models/tmdb_preferences.dart';
import '../../theme/app_appearance.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../catalog/catalog_poster_tags.dart';
import '../catalog/poster_image.dart';
import '../components/curtain_panels.dart';
import '../dialogs/history_sections.dart' show formatPlaybackTime;
import '../library/emby_tag.dart';
import '../library/watch_artwork.dart';
import '../widgets/desktop_title_bar.dart' show desktopTitleBarHeightOf;
import '../widgets/focus_ring.dart';
import '../widgets/playing_marker.dart';

part 'curtain_home_artwork.dart';
part 'home_artwork_backdrop.dart';
part 'home_hero_image.dart';
part 'curtain_home_hero.dart';
part 'curtain_home_rails.dart';
part 'glass_home_hero.dart';
part 'glass_home_cards.dart';
part 'tmdb_home_backdrop.dart';
part 'classic_home_view.dart';

/// 焦点图可请求已知图床的大图或横版剧照。宽度为物理像素解码预算。
class PosterSpec {
  const PosterSpec({
    required this.targetWidth,
    this.highRes = false,
    this.urlOverride,
  });

  final int targetWidth;
  final bool highRes;
  final String? urlOverride;
}

/// 当前站源已经取得的推荐、分类与用户自己的续播记录。点片仍由调用方导航。
class NetflixHomeView extends StatelessWidget {
  const NetflixHomeView({
    super.key,
    required this.categoryItemsMap,
    required this.categories,
    this.billboardItems,
    this.categoryHasMore = const {},
    this.categoryLoadingMore = const {},
    this.onLoadMoreCategory,
    required this.onItemTap,
    required this.onCategoryTap,
    this.imageProviderFor,
    this.stillUrlFor,
    this.stillUrlsFor,
    this.stillScope,
    this.synopsisFor,
    this.isLoading = false,
    this.scrollController,
    this.onScrollNotification,
    this.history = const [],
    this.configIdentity,
    this.historyImageFor,
    this.watchArtwork,
    this.loadResumePoster,
    this.onResume,
    this.siteName,
    this.onBrowse,
    this.onViewHistory,
    this.error,
    this.onRetry,
    this.onHeroArtworkFrame,
    this.onTitleBarArtwork,
  });

  final Map<String, List<VodItem>> categoryItemsMap;
  final List<VodCategory> categories;

  /// null 表示没有独立推荐接口，可取首个非空分类；空榜不伪装成有榜单数据。
  final List<VodItem>? billboardItems;
  final Map<String, bool> categoryHasMore;
  final Set<String> categoryLoadingMore;
  final ValueChanged<VodCategory>? onLoadMoreCategory;
  final ValueChanged<VodItem> onItemTap;
  final ValueChanged<VodCategory> onCategoryTap;
  final ImageProvider? Function(VodItem item, PosterSpec spec)?
  imageProviderFor;
  final Future<String?> Function(VodItem item)? stillUrlFor, synopsisFor;
  final Future<List<String>> Function(VodItem item)? stillUrlsFor;

  /// 剧照查询与图片源的签名；换配置后不复用上一条目的缓存。
  final Object? stillScope;
  final bool isLoading;
  final ScrollController? scrollController;
  final NotificationListenerCallback<ScrollNotification>? onScrollNotification;
  final List<HistoryRecord> history;
  final String? configIdentity;

  /// 与「我的」共用快照与横图回退，Emby 不走站源详情。
  final WatchArtwork? watchArtwork;
  final ImageProvider? Function(HistoryRecord record)? historyImageFor;
  final Future<String?> Function(String siteKey, String vodId)?
  loadResumePoster;
  final ValueChanged<HistoryRecord>? onResume;
  final String? siteName;
  final VoidCallback? onBrowse, onRetry, onViewHistory;
  final void Function(ImageInfo? frame, Size viewport)? onHeroArtworkFrame;
  final void Function(ImageInfo?, Size, Alignment, List<Gradient>)?
  onTitleBarArtwork;
  final String? error;

  static const double topBarExtent = 52;

  /// 头图高度（逻辑像素）；给下一栏预留首屏空间，矮窗优先保留可操作区。
  static double heroExtentOf(
    BuildContext context, {
    double? width,
    double? viewportHeight,
  }) {
    final w = width ?? MediaQuery.sizeOf(context).width;
    final h = viewportHeight ?? MediaQuery.sizeOf(context).height;
    if (context.isGlass) {
      return switch (w) {
        <= 575 => 530,
        <= 720 => 520,
        <= 979 => 465,
        _ => math.min(w * .455, h * .66).clamp(475.0, 910.0),
      };
    }
    final scale = MediaQuery.textScalerOf(context);
    final titleExtra = math.max(
      0.0,
      scale.scale(AppType.display) - AppType.display,
    );
    final copyExtra = math.max(0.0, scale.scale(AppType.body) - AppType.body);
    final base = w < 320 ? 394.0 : (w < 720 ? 350.0 : 310.0);
    final minimum = base + titleExtra * 1.2 + copyExtra * 8;
    final peek = math.max(72.0, scale.scale(AppType.h2) * 1.33 + 40);
    final preferred = math.max(500.0, w * .48);
    return math.max(minimum, math.min(preferred, math.min(h * .84, h - peek)));
  }

  List<VodItem> _focusItems() {
    final ranked = billboardItems;
    final rows = categories
        .map((c) => categoryItemsMap[c.id])
        .whereType<List<VodItem>>();
    final source =
        ranked ??
        rows.where((items) => items.isNotEmpty).firstOrNull ??
        const <VodItem>[];
    final seen = <(String?, String)>{};
    return source
        .where(
          (item) =>
              !item.isFolder &&
              item.action == null &&
              seen.add((item.siteKey, item.id)),
        )
        .take(ranked == null ? 6 : 10)
        .toList();
  }

  bool _inCurrentConfig(HistoryRecord record) =>
      record.configIdentity == null || record.configIdentity == configIdentity;

  List<HistoryRecord> _continueWatching() {
    if (onResume == null || history.isEmpty) return const [];
    final latest = <(bool, String?, String?, String), HistoryRecord>{};
    for (final r in history) {
      // Emby 的下一集、续看和最近播放按记录 ID 区分，不能按 TVBox 影片折叠。
      final key = r.isEmby
          ? (true, null, null, r.id)
          : (false, r.configIdentity, r.siteKey, r.vodId.isEmpty ? r.id : r.vodId);
      if (latest[key] == null || r.timestamp > latest[key]!.timestamp) {
        latest[key] = r;
      }
    }
    // 已看完最新一集时，不把同片更早的半集捞回「继续观看」。
    return latest.values.where((r) {
      if (r.vodName.trim().isEmpty) return false;
      if (r.isEmby) return r.vodId.trim().isNotEmpty && !r.embyPlayed;
      return !r.isFinished &&
          r.positionMs >= 0 &&
          (r.playUrl.trim().isNotEmpty ||
              r.episodeUrl.trim().isNotEmpty ||
              ((r.siteKey ?? '').trim().isNotEmpty &&
                  r.vodId.trim().isNotEmpty));
    }).toList()..sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  Map<(String, String), VodItem> _resumeFeedCovers(
    List<HistoryRecord> resumes,
    List<VodItem> focusItems,
    List<VodCategory> rows,
  ) {
    final covers = <(String, String), VodItem>{};
    if (resumes.isEmpty) return covers;
    for (final item in (billboardItems ?? focusItems).followedBy(
      rows.expand((row) => categoryItemsMap[row.id]!),
    )) {
      final siteKey = item.siteKey;
      if (siteKey == null ||
          siteKey.isEmpty ||
          item.id.isEmpty ||
          item.isFolder ||
          item.action != null) {
        continue;
      }
      final identity = (siteKey, item.id);
      final current = covers[identity];
      if (current == null ||
          (current.pic.trim().isEmpty && item.pic.trim().isNotEmpty)) {
        covers[identity] = item;
      }
    }
    return covers;
  }

  ImageProvider? _rowCover(VodItem item, _HomeDecode decode) =>
      _homePoster(item, decode, imageProviderFor, highRes: decode.width > 540);

  Widget _resumeArtwork(
    HistoryRecord record,
    VodItem? fromFeed,
    _HomeDecode decode,
  ) {
    final fallback = _resumePoster(record, fromFeed, decode);
    return watchArtwork?.history(record, fallback) ?? fallback;
  }

  Widget _resumePoster(
    HistoryRecord record,
    VodItem? fromFeed,
    _HomeDecode decode,
  ) {
    if (record.isEmby) {
      return _Artwork(
        title: record.vodName,
        image: historyImageFor?.call(record),
      );
    }
    final siteKey = record.siteKey;
    final saved = record.vodPic.trim();
    final local = _inCurrentConfig(record);
    final feed = local ? fromFeed?.pic.trim() : null;
    final load = local ? loadResumePoster : null;
    return _Artwork(
      key: ValueKey((record.configIdentity, siteKey, record.vodId)),
      title: record.vodName,
      resumeCovers: (
        snapshot: historyImageFor?.call(record),
        saved: saved,
        feed: feed == saved ? null : feed,
        decode: decode,
        load:
            load == null ||
                siteKey == null ||
                siteKey.trim().isEmpty ||
                record.vodId.trim().isEmpty
            ? null
            : () => load(siteKey, record.vodId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final focusItems = _focusItems();
    final owner = watchArtwork?.activity.ownerKey;
    final scope = ValueKey((
      configIdentity, stillScope, owner, siteName,
      focusItems.firstOrNull?.siteKey ?? categories
          .map((c) => categoryItemsMap[c.id]?.firstOrNull?.siteKey)
          .whereType<String>().firstOrNull,
    ));
    final classic = AppAppearance.of(context).isClassic;
    return _HomeBackdrop(
      key: scope,
      home: this,
      child: classic ? _ClassicHomeView(home: this) : _curtain(context, focusItems, scope),
    );
  }

  Widget _curtain(BuildContext context, List<VodItem> focusItems, Key scope) {
    final resumes = _continueWatching();
    final resumeTags = _resumeTagsFor(resumes);
    final rows = categories
        .where((c) => categoryItemsMap[c.id]?.isNotEmpty ?? false)
        .toList(growable: false);
    final covers = _resumeFeedCovers(resumes, focusItems, rows);
    return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final glass = context.isGlass;
          final railGutter = glass
              ? GlassTokens.gutter(width)
              : _railGutter(width);
          final height = constraints.hasBoundedHeight
              ? constraints.maxHeight
              : MediaQuery.sizeOf(context).height;
          final extent = heroExtentOf(
            context,
            width: width,
            viewportHeight: height,
          );
          final historyRail = _HomeRail(
            key: const ValueKey('home-continue'),
            title: '继续观看',
            gutter: railGutter,
            glass: glass,
            landscape: true,
            onViewAll: onViewHistory,
            count: resumes.length,
            cardBuilder: (context, i, decode) {
              final r = resumes[i];
              final fromFeed = covers[(r.siteKey ?? '', r.vodId)];
              final started = r.hasResumePosition;
              final note = _resumeNote(r);
              final meta = _resumeSubtitle(r);
              return _HomeCard(
                key: ValueKey(r.id),
                title: r.vodName,
                tags: resumeTags(r),
                titleLeading: _resumeMarker(r),
                subtitle: meta,
                glassData: glass
                    ? _GlassCardData(width, _resumeCaption(r), note: note)
                    : null,
                artwork: _resumeArtwork(r, fromFeed, decode),
                action: r.isEmby ? '播放' : '继续观看',
                icon: Icons.play_arrow_rounded,
                progress: started && r.durationMs > 0 ? r.progress : null,
                onTap: () => onResume!(r),
              );
            },
          );
          final hero = focusItems.isEmpty
              ? null
              : _HeroBillboard(
                  key: ValueKey(siteName),
                  homeScope: ValueKey((key, scope)),
                  stillScope: stillScope,
                  items: focusItems,
                  extent: extent,
                  gutter: math.min(width * .065, railGutter),
                  footerInset: glass
                      ? _glassHeroInset(context, width, height)
                      : AppSpacing.xl,
                  siteName: siteName,
                  resumes: resumes
                      .where((r) => !r.isEmby && r.hasResumePosition && _inCurrentConfig(r))
                      .toList(growable: false),
                  onResume: onResume,
                  onItemTap: onItemTap,
                  stillUrlFor: stillUrlFor,
                  stillUrlsFor: stillUrlsFor,
                  synopsisFor: synopsisFor,
                  imageProviderFor: imageProviderFor,
                );
          final view = CustomScrollView(
            controller: scrollController,
            primary: false,
            slivers: [
              SliverToBoxAdapter(
                child: hero == null
                    ? SizedBox(
                        height:
                            (glass
                                ? desktopTitleBarHeightOf(context)
                                : topBarExtent) +
                            AppSpacing.lg,
                      )
                    : Padding(
                        padding: EdgeInsets.only(
                          bottom: glass ? 0 : AppSpacing.sm,
                        ),
                        child: hero,
                      ),
              ),
              SliverToBoxAdapter(
                child: glass && hero != null
                    ? Padding(
                        padding: EdgeInsets.only(top: width >= 1600 ? 24 : 12),
                        child: historyRail,
                      )
                    : historyRail,
              ),
              if (hero == null && rows.isEmpty)
                SliverToBoxAdapter(
                  child: CurtainStatusPanel(
                    title: error != null
                        ? '暂时无法加载'
                        : isLoading
                        ? '正在加载推荐…'
                        : '当前站源暂无推荐',
                    message: error,
                    loading: isLoading,
                    icon: error != null
                        ? Icons.error_outline_rounded
                        : Icons.movie_outlined,
                    actionLabel: error != null
                        ? '重试'
                        : isLoading
                        ? null
                        : '浏览片库',
                    onAction: error != null ? onRetry : onBrowse,
                  ),
                ),
              SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final c = rows[index];
                  final items = categoryItemsMap[c.id]!;
                  final tagsFor = posterTagsFor(items);
                  return Padding(
                    key: ValueKey(c.id),
                    // The preceding strip already reserves 10px for shadows.
                    padding: EdgeInsets.only(
                      top: glass
                          ? (width * .02).clamp(24.0, 42.0) -
                                (index > 0 || resumes.isNotEmpty ? 10 : 0)
                          : 28,
                    ),
                    child: _HomeRail(
                      key: ValueKey(c.id),
                      title: c.name,
                      gutter: railGutter,
                      glass: glass,
                      count: items.length,
                      hasMore: categoryHasMore[c.id] ?? false,
                      loadingMore: categoryLoadingMore.contains(c.id),
                      onLoadMore: onLoadMoreCategory == null
                          ? null
                          : () => onLoadMoreCategory!(c),
                      onViewAll: () => onCategoryTap(c),
                      cardBuilder: (context, i, decode) {
                        final item = items[i];
                        final (action, icon) = _itemAction(item, siteName);
                        return _HomeCard(
                          key: ValueKey((item.siteKey, item.id)),
                          title: item.name,
                          tags: tagsFor(item),
                          subtitle: _itemMeta(item),
                          glassData: glass
                              ? _GlassCardData.poster(width, item)
                              : null,
                          score: item.score,
                          action: action,
                          icon: icon,
                          artwork: _Artwork(
                            title: item.name,
                            image: _rowCover(item, decode),
                          ),
                          onTap: () => onItemTap(item),
                        );
                      },
                    ),
                  );
                },
              ),
              SliverToBoxAdapter(child: SizedBox(height: glass ? 52 : 40)),
            ],
          );
          return ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: view,
          );
        },
    );
  }
}

Widget? _resumeMarker(HistoryRecord record) => record.isEmby
    ? null
    : PlayingMarker(
        configIdentity: record.configIdentity,
        siteKey: record.siteKey,
        vodId: record.vodId,
      );

String _taggedSubtitle(EmbyPosterTags? tags, String subtitle) => [
  if (tags?.showSource == true) 'Emby',
  if (tags?.played == true) '已看',
  if (subtitle.isNotEmpty) subtitle,
].join(' · ');

EmbyPosterTags? Function(HistoryRecord) _resumeTagsFor(
  List<HistoryRecord> resumes,
) {
  final hasLocal = resumes.any((record) => !record.isEmby);
  return (record) {
    if (!record.isEmby || (!hasLocal && !record.embyPlayed)) return null;
    return EmbyPosterTags(showSource: hasLocal, played: record.embyPlayed);
  };
}

String _resumeCaption(HistoryRecord record) => [
  if (record.isEmby &&
      record.sourceName.trim().isNotEmpty &&
      record.sourceName.trim() != 'Emby')
    record.sourceName,
  if (record.episodeName.isNotEmpty) record.episodeName,
].join(' · ');

String? _resumeNote(HistoryRecord record) {
  if (!record.isEmby && record.isFinished) return '已看完';
  if (record.resumePosition == null) return record.isEmby ? null : '未开始';
  return record.durationMs > 0
      ? '剩 ${((record.durationMs - record.positionMs) / 60000).ceil()} 分钟'
      : '已看 ${formatPlaybackTime(record.positionMs)}';
}

String _resumeSubtitle(HistoryRecord record, {bool classic = false}) {
  if (classic && !record.isEmby) return record.episodeName;
  final caption = _resumeCaption(record);
  return [if (caption.isNotEmpty) caption, ?_resumeNote(record)].join(' · ');
}

double _wideFraction(double width) => ((width - 960) / 320).clamp(0.0, 1.0);
double _railGutter(double width) =>
    AppSpacing.xl + AppSpacing.xl * _wideFraction(width);

(String, IconData) _itemAction(VodItem item, String? siteName) {
  final key = item.siteKey ?? '';
  final name = siteName ?? item.siteName;
  if (key == builtinDoubanSite.key ||
      (key.isEmpty && name == builtinDoubanSite.name) ||
      item.id.startsWith('msearch:')) {
    return ('搜索片源', Icons.search_rounded);
  }
  if (item.action != null) return ('打开项目', Icons.open_in_new_rounded);
  if (item.isFolder) return ('打开目录', Icons.folder_open_rounded);
  // 缺少来源时不推断点片会播放或一定会进详情。
  if (key.isEmpty && (name ?? '').isEmpty) {
    return ('查找片源', Icons.search_rounded);
  }
  return ('查看影片', Icons.info_outline_rounded);
}

String _itemMeta(VodItem item) {
  final remarks = item.remarks?.trim() ?? '';
  final inRemarks = remarks.split(RegExp(r'\s*[/·|]\s*')).toSet();
  return {
    for (final v in [item.year, item.typeName, item.area])
      if (v != null && v.trim().isNotEmpty && !inRemarks.contains(v.trim()))
        v.trim(),
    if (remarks.isNotEmpty) remarks,
  }.join(' · ');
}
