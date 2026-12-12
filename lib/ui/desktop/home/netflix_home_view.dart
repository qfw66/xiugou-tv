import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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
import '../catalog/poster_image.dart';
import '../components/curtain_panels.dart';
import '../dialogs/history_sections.dart' show formatPlaybackTime;
import '../widgets/focus_ring.dart';
import '../widgets/playing_marker.dart';

part 'curtain_home_artwork.dart';
part 'curtain_home_hero.dart';
part 'curtain_home_rails.dart';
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
    required this.onItemTap,
    required this.onCategoryTap,
    this.imageProviderFor,
    this.stillUrlFor,
    this.stillScope,
    this.synopsisFor,
    this.isLoading = false,
    this.scrollController,
    this.onScrollNotification,
    this.history = const [],
    this.historyImageFor,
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
  final ValueChanged<VodItem> onItemTap;
  final ValueChanged<VodCategory> onCategoryTap;
  final ImageProvider? Function(VodItem item, PosterSpec spec)?
  imageProviderFor;
  final Future<String?> Function(VodItem item)? stillUrlFor, synopsisFor;

  /// 剧照查询与图片源的签名；换配置后不复用上一条目的缓存。
  final Object? stillScope;
  final bool isLoading;
  final ScrollController? scrollController;
  final NotificationListenerCallback<ScrollNotification>? onScrollNotification;
  final List<HistoryRecord> history;

  /// 读取该历史记录的本地退出快照；没有可用快照时显示历史页的影片海报。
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

  List<HistoryRecord> _continueWatching() {
    if (onResume == null || history.isEmpty) return const [];
    final latest = <(String?, String), HistoryRecord>{};
    for (final r in history) {
      final key = (r.siteKey, r.vodId.isEmpty ? r.id : r.vodId);
      if (latest[key] == null || r.timestamp > latest[key]!.timestamp) {
        latest[key] = r;
      }
    }
    // 已看完最新一集时，不把同片更早的半集捞回「继续观看」。
    return latest.values
        .where(
          (r) =>
              !r.isFinished &&
              r.positionMs >= 0 &&
              r.vodName.trim().isNotEmpty &&
              (r.playUrl.trim().isNotEmpty ||
                  r.episodeUrl.trim().isNotEmpty ||
                  ((r.siteKey ?? '').trim().isNotEmpty &&
                      r.vodId.trim().isNotEmpty)),
        )
        .toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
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
    final siteKey = record.siteKey;
    final saved = record.vodPic.trim();
    final feed = fromFeed?.pic.trim();
    final load = loadResumePoster;
    return _Artwork(
      key: ValueKey((siteKey, record.vodId)),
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
    if (AppAppearance.of(context).isClassic) {
      return _ClassicHomeView(home: this);
    }
    final focusItems = _focusItems();
    final resumes = _continueWatching();
    final rows = categories
        .where((c) => categoryItemsMap[c.id]?.isNotEmpty ?? false)
        .toList(growable: false);
    final covers = _resumeFeedCovers(resumes, focusItems, rows);
    return ColoredBox(
      color: context.palette.bg,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final railGutter = _railGutter(width);
          final extent = heroExtentOf(
            context,
            width: width,
            viewportHeight: constraints.hasBoundedHeight
                ? constraints.maxHeight
                : null,
          );
          final historyRail = _HomeRail(
            key: const ValueKey('home-continue'),
            title: '继续观看',
            gutter: railGutter,
            landscape: true,
            onViewAll: onViewHistory,
            count: resumes.length,
            cardBuilder: (context, i, decode) {
              final r = resumes[i];
              final fromFeed = covers[(r.siteKey ?? '', r.vodId)];
              final started = r.hasResumePosition;
              final meta = [
                if (r.episodeName.isNotEmpty) r.episodeName,
                if (!started)
                  '未开始'
                else if (r.durationMs > 0)
                  '剩 ${((r.durationMs - r.positionMs) / 60000).ceil()} 分钟'
                else
                  '已看 ${formatPlaybackTime(r.positionMs)}',
              ].join(' · ');
              return _HomeCard(
                key: ValueKey(r.id),
                title: r.vodName,
                titleLeading: PlayingMarker(configIdentity: r.configIdentity, siteKey: r.siteKey, vodId: r.vodId),
                subtitle: meta,
                artwork: _resumeArtwork(r, fromFeed, decode),
                action: '继续观看',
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
                  homeScope: key,
                  stillScope: stillScope,
                  items: focusItems,
                  extent: extent,
                  gutter: math.min(width * .065, railGutter),
                  footerInset: AppSpacing.xl,
                  siteName: siteName,
                  resumes: resumes
                      .where((r) => r.hasResumePosition)
                      .toList(growable: false),
                  onResume: onResume,
                  onItemTap: onItemTap,
                  stillUrlFor: stillUrlFor,
                  synopsisFor: synopsisFor,
                  imageProviderFor: imageProviderFor,
                  onArtworkFrame: onHeroArtworkFrame,
                  onTitleBarArtwork: onTitleBarArtwork,
                );
          final view = CustomScrollView(
            controller: scrollController,
            primary: false,
            slivers: [
              SliverToBoxAdapter(
                child: hero == null
                    ? const SizedBox(height: topBarExtent + AppSpacing.lg)
                    : Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: hero,
                      ),
              ),
              SliverToBoxAdapter(child: historyRail),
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
                  return Padding(
                    key: ValueKey(c.id),
                    padding: const EdgeInsets.only(top: 28),
                    child: _HomeRail(
                      key: ValueKey(c.id),
                      title: c.name,
                      gutter: railGutter,
                      count: items.length,
                      onViewAll: () => onCategoryTap(c),
                      cardBuilder: (context, i, decode) {
                        final item = items[i];
                        final (action, icon) = _itemAction(item, siteName);
                        return _HomeCard(
                          key: ValueKey((item.siteKey, item.id)),
                          title: item.name,
                          subtitle: _itemMeta(item),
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
              const SliverToBoxAdapter(child: SizedBox(height: 40)),
            ],
          );
          return ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: onScrollNotification == null
                ? view
                : NotificationListener<ScrollNotification>(
                    onNotification: onScrollNotification!,
                    child: view,
                  ),
          );
        },
      ),
    );
  }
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
