import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

import '../../../core/api/models/vod_models.dart';
import '../../../core/config/config_repository.dart';
import '../../../core/config/models/history_record.dart';
import '../../../core/config/models/vod_config.dart';
import '../../../core/settings/models/history_preferences.dart';
import '../../../core/settings/settings_repository.dart';
import '../../../core/storage/data_restore_guard.dart';
import '../../theme/app_appearance.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../catalog/glass_media.dart';
import '../catalog/poster_image.dart';
import '../widgets/app_motion.dart';
import '../components/curtain_components.dart';
import '../dialogs/app_dialog.dart';
import '../dialogs/history_sections.dart';
import '../dialogs/live_channel_logo.dart';
import '../widgets/app_message.dart';
import '../widgets/focus_ring.dart';
import '../widgets/horizontal_scroll_area.dart';
import '../widgets/playing_marker.dart';
import 'emby_tag.dart';
import 'watch_artwork.dart';

part 'library_cards.dart';
part 'library_favorites.dart';
part 'library_header.dart';
part 'classic_library_dialog.dart';

enum _Section { history, favorites }

String? _embyHistorySource(HistoryRecord record) => record.sourceName
    .split(' · ')
    .where((s) => s.isNotEmpty && s != '已看' && s != 'Emby')
    .firstOrNull;

String? _nonBlank(String? value) {
  final text = value?.trim();
  return text == null || text.isEmpty ? null : text;
}

Key _favoriteKey(VodItem item) => item.sourceType == VodSourceType.emby
    ? ValueKey((item.sourceType, item.favoriteIdentity))
    : ValueKey(item.favoriteIdentity);

/// 「我的」主视图。列表由父级订阅；续播、打开详情和播放频道不改变本页导航。
class CurtainLibraryPage extends StatefulWidget {
  const CurtainLibraryPage({
    super.key,
    required this.repository,
    required this.settings,
    required this.history,
    required this.favorites,
    required this.liveFavorites,
    required this.onResume,
    this.needsHistorySearch,
    required this.onOpenFavorite,
    required this.onPlayLive,
    this.classicModalFavorites,
    this.embyEntry,
    this.artwork,
    this.historyImageFor,
    this.favoriteImageFor,
    this.onRemoveEmbyFavorite,
    this.onRemoveEmbyHistory,
  });

  final ConfigRepository repository;
  final SettingsRepository settings;
  final List<HistoryRecord> history;
  final List<VodItem> favorites;
  final List<Live> liveFavorites;
  final ValueChanged<HistoryRecord> onResume;
  final bool Function(HistoryRecord)? needsHistorySearch;
  final ValueChanged<VodItem> onOpenFavorite;
  final ValueChanged<Live> onPlayLive;
  final Widget? embyEntry;
  final WatchArtwork? artwork;
  final ImageProvider? Function(HistoryRecord)? historyImageFor;
  final ImageProvider? Function(VodItem)? favoriteImageFor;
  final Future<void> Function(VodItem)? onRemoveEmbyFavorite;
  final Future<void> Function(HistoryRecord)? onRemoveEmbyHistory;

  /// Non-null only when the classic sidebar opened a dialog route.
  final bool? classicModalFavorites;

  @override
  CurtainLibraryPageState createState() => CurtainLibraryPageState();
}

class CurtainLibraryPageState extends State<CurtainLibraryPage> {
  final _scroll = ScrollController();
  final _favoritesAnchor = GlobalKey();
  VoidCallback? _dismissNotice;
  final _pendingRemovals = <HistoryRecord, ConfigRepository>{};
  _Section _section = _Section.history;
  String? _error;
  VoidCallback? _retry;
  bool _writing = false;
  bool _confirming = false;

  bool get _hasLocalHistory =>
      widget.history.any((r) => !r.isEmby && !_pendingRemovals.containsKey(r));

  VoidCallback? _removeHistoryFor(HistoryRecord record) {
    if (_writing) return null;
    if (!record.isEmby) return () => _removeHistory(record);
    final remove = widget.onRemoveEmbyHistory;
    if (remove == null) return null;
    return () async {
      if (_confirming || _writing) return;
      _confirming = true;
      final confirmed = await confirmCurtainAction(
        context: context,
        title: '删除记录？',
        message: '从本机播放历史中移除「${record.vodName}」及其分集。保留 Emby 服务器上的进度、已看状态和收藏。',
        confirmLabel: '删除记录',
      );
      _confirming = false;
      if (!mounted || !confirmed) return;
      await _write(
        () => remove(record),
        '删除记录失败，请检查账号和本机存储后重试。',
        success: () => _notice('已删除「${record.vodName}」的本机播放记录'),
      );
    };
  }

  @override
  void dispose() {
    final dismiss = _dismissNotice;
    if (dismiss != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => dismiss());
    }
    for (final record in _pendingRemovals.keys.toList()) {
      unawaited(_finishRemoval(record, leaving: true));
    }
    _scroll.dispose();
    super.dispose();
  }

  double? get _favoritesOffset {
    final box = _favoritesAnchor.currentContext?.findRenderObject();
    if (box == null || !box.attached || !_scroll.hasClients) return null;
    return RenderAbstractViewport.of(box)
        .getOffsetToReveal(box, 0)
        .offset
        .clamp(0.0, _scroll.position.maxScrollExtent);
  }

  void revealSection({required bool favorites}) =>
      _goTo(favorites ? _Section.favorites : _Section.history);

  void _goTo(_Section section) {
    if (!_scroll.hasClients) return;
    final offset = section == _Section.history ? 0.0 : _favoritesOffset;
    if (offset == null) return;
    setState(() => _section = section);
    if (AppMotion.reduced(context)) {
      _scroll.jumpTo(offset);
    } else {
      unawaited(
        _scroll.animateTo(
          offset,
          duration: AppMotion.enter,
          curve: AppMotion.ease,
        ),
      );
    }
  }

  bool _scrollEnded(ScrollEndNotification notice) {
    if (notice.depth == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final anchor = _favoritesOffset;
        if (anchor == null) return;
        final next = _scroll.offset >= anchor - 1
            ? _Section.favorites
            : _Section.history;
        if (next != _section) setState(() => _section = next);
      });
    }
    return false;
  }

  void _report(String text, {VoidCallback? retry}) {
    setState(() {
      _error = text;
      _retry = retry;
    });
  }

  void _dismissError() => setState(() {
    _error = null;
    _retry = null;
  });

  void _notice(String text, {VoidCallback? undo, VoidCallback? onDismissed}) {
    _dismissNotice?.call();
    _dismissNotice = appMessageKey.currentState?.show(
      AppMessageData(
        message: text,
        type: AppMessageType.success,
        duration: undo == null ? null : const Duration(seconds: 6),
        action: undo == null
            ? null
            : AppMessageAction(label: '撤销', onPressed: undo),
        onDismissed: onDismissed,
      ),
    );
    if (_dismissNotice == null) onDismissed?.call();
  }

  // addHistory 会置顶、去重、裁剪，并在无痕下跳过。撤销期仅隐藏原记录，不写回旧快照。
  void _removeHistory(HistoryRecord record) {
    if (record.isEmby) return;
    final repo = widget.repository;
    if (_pendingRemovals.containsKey(record)) return;
    if (dataRestorePendingRestart) {
      _report(DataRestorePendingRestartException.messageText);
      return;
    }
    if (!identical(repo.findHistoryById(record.id), record)) {
      _report('这条历史已更新或与其他站点共用标识，为避免误删，本次未移除。');
      return;
    }
    setState(() {
      _error = null;
      _pendingRemovals[record] = repo;
    });
    _notice(
      '已移除「${record.vodName}」的历史',
      undo: () {
        if (mounted) setState(() => _pendingRemovals.remove(record));
      },
      onDismissed: () => unawaited(_finishRemoval(record)),
    );
  }

  Future<void> _finishRemoval(
    HistoryRecord record, {
    bool leaving = false,
  }) async {
    final repo = _pendingRemovals.remove(record);
    if (repo == null) return;
    String? failure;
    try {
      if (dataRestorePendingRestart) {
        throw const DataRestorePendingRestartException();
      }
      // removeHistory 只接受 ID。播放更新或同 ID 的跨站记录不可代替用户选中的快照。
      final current = repo.findHistoryById(record.id);
      if (identical(current, record)) {
        await repo.removeHistory(record.id);
      } else if (current != null) {
        failure = '历史已更新，本次未移除新记录。';
      }
    } catch (e) {
      failure = _failure(e, '历史移除未能保存，请检查存储后重试。');
    }
    if (leaving || !mounted || !identical(repo, widget.repository)) {
      if (failure != null) showAppMessage(failure, type: AppMessageType.error);
    } else if (failure != null) {
      _report(failure);
    } else {
      setState(() {});
    }
  }

  Future<void> _write(
    Future<void> Function() operation,
    String failure, {
    VoidCallback? success,
    VoidCallback? retry,
  }) async {
    if (_writing) return;
    final repo = widget.repository;
    _dismissNotice?.call();
    _dismissNotice = null;
    setState(() {
      _writing = true;
      _error = null;
      _retry = null;
    });
    try {
      if (dataRestorePendingRestart) {
        throw const DataRestorePendingRestartException();
      }
      await operation();
      if (mounted && identical(widget.repository, repo)) success?.call();
    } catch (e) {
      final message = _failure(e, failure);
      if (mounted && identical(widget.repository, repo)) {
        _report(
          message,
          retry: e is DataRestorePendingRestartException ? null : retry,
        );
      } else {
        showAppMessage(message, type: AppMessageType.error);
      }
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  Future<void> _clear() async {
    if (_writing || _confirming || !_hasLocalHistory) return;
    _confirming = true;
    final repo = widget.repository;
    final confirmed = await confirmCurtainAction(
      context: context,
      title: '清空本机播放历史？',
      message: '仅移除本机 TVBox 观看记录和续播进度。此操作不可撤销，Emby 历史和收藏不受影响。',
      confirmLabel: '确定清空',
    );
    _confirming = false;
    if (!confirmed || !mounted || !identical(repo, widget.repository)) {
      return;
    }
    await _write(
      () {
        _pendingRemovals.clear();
        return repo.clearHistory();
      },
      '清空本机历史未能保存，请检查存储后重试。',
      success: () => _notice('已清空本机播放历史'),
    );
  }

  void _removeFavorite(
    String name,
    Future<void> Function() remove,
    Future<void> Function() restore,
  ) {
    final repo = widget.repository;
    void undo() {
      if (!mounted || !identical(repo, widget.repository)) return;
      unawaited(_write(restore, '恢复收藏失败，请稍后重试。', retry: undo));
    }

    unawaited(
      _write(
        remove,
        '取消收藏失败，请稍后重试。',
        success: () => _notice('已取消收藏「$name」', undo: undo),
      ),
    );
  }

  VoidCallback? _removeVodFor(VodItem item) {
    if (_writing) return null;
    if (item.sourceType == VodSourceType.emby) {
      final remove = widget.onRemoveEmbyFavorite;
      if (remove == null) return null;
      // 远端取消收藏不提供本机撤销，也不触发待处理的本机删除。
      return () async {
        if (_writing) return;
        setState(() {
          _writing = true;
          _error = null;
          _retry = null;
        });
        try {
          await remove(item);
        } catch (_) {
          if (mounted) _report('取消 Emby 收藏失败，请稍后重试。');
        } finally {
          if (mounted) setState(() => _writing = false);
        }
      };
    }
    return () {
      final repo = widget.repository;
      if (!repo.isFavorite(item)) return;
      _removeFavorite(item.name, () => repo.removeFavorite(item), () async {
        if (!repo.isFavorite(item)) await repo.toggleFavorite(item);
      });
    };
  }

  void _removeLive(Live channel) {
    final repo = widget.repository;
    if (!repo.isLiveFavorite(channel.key)) return;
    _removeFavorite(
      channel.name,
      () => repo.removeLiveFavorite(channel.key),
      () async {
        final alreadySaved = repo.liveFavorites.any(
          (entry) =>
              channel.matchesKey(entry.key) || entry.matchesKey(channel.key),
        );
        if (!alreadySaved) await repo.toggleLiveFavorite(channel);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final records = _pendingRemovals.isEmpty
        ? widget.history
        : widget.history
              .where((r) => !_pendingRemovals.containsKey(r))
              .toList();
    bool undated(HistoryRecord r) => r.isEmby && r.timestamp == 0;
    final unknown = records.where(undated).toList();
    final sections = groupHistoryRecords(
      unknown.isEmpty ? records : records.where((r) => !undated(r)).toList(),
    );
    if (unknown.isNotEmpty) {
      sections.add(HistorySection(title: '时间未知', records: unknown));
    }
    if (widget.classicModalFavorites case final favorites?
        when AppAppearance.of(context).isClassic) {
      return _ClassicLibraryDialog(
        owner: this,
        favorites: favorites,
        sections: sections,
        recordCount: records.length,
      );
    }
    final favoriteCount = widget.favorites.length + widget.liveFavorites.length;
    return LayoutBuilder(
      builder: (context, page) {
        final glass = context.isGlass
            ? GlassMediaMetrics(context, page.maxWidth)
            : null;
        final inset = glass != null
            ? GlassTokens.gutter(page.maxWidth)
            : switch (page.maxWidth) {
                >= 880 => AppSpacing.page,
                >= 600 => AppSpacing.xl,
                _ => AppSpacing.lg,
              };
        final width = math.max(1.0, page.maxWidth - 2 * inset);
        final labelScale =
            MediaQuery.textScalerOf(context).scale(AppType.label) /
            AppType.label;
        final minTileWidth = AppSpacing.xxl + 128 * math.max(1.0, labelScale);
        final gap = glass?.gap ?? AppSpacing.lg;
        final columns =
            glass?.columns(width, wide: true) ??
            ((width + AppSpacing.lg) / (minTileWidth + AppSpacing.lg))
                .floor()
                .clamp(1, 5);
        final tileWidth = (width - (columns - 1) * gap) / columns;
        final controls = <Widget>[
          _LibraryHeader(
            key: ObjectKey(widget.settings),
            settings: widget.settings,
            section: _section,
            historyCount: records.length,
            favoriteCount: favoriteCount,
            onAnchor: _goTo,
            onClear: !_hasLocalHistory || _writing ? null : _clear,
          ),
          if (_error case final message?)
            _Banner(
              message: message,
              icon: Icons.error_outline_rounded,
              color: context.palette.danger,
              actionLabel: _retry == null ? '关闭提示' : '重试',
              onAction: _retry ?? _dismissError,
            ),
        ];
        final body = Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (glass == null)
                ...controls
              else
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: page.maxHeight * .55),
                  child: SingleChildScrollView(
                    primary: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: controls,
                    ),
                  ),
                ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, viewport) =>
                      NotificationListener<ScrollEndNotification>(
                        onNotification: _scrollEnded,
                        child: CustomScrollView(
                          key: const PageStorageKey('curtain-library-scroll'),
                          controller: _scroll,
                          slivers: [
                            if (widget.embyEntry case final entry?)
                              SliverToBoxAdapter(child: entry),
                            if (records.isEmpty)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 48,
                                  ),
                                  child: CurtainStatusPanel(
                                    title: '暂无播放历史',
                                    message: '已保存的观看记录和续播进度会出现在这里。',
                                    icon: Icons.history_rounded,
                                    actionLabel: favoriteCount == 0
                                        ? null
                                        : '查看我的收藏',
                                    onAction: favoriteCount == 0
                                        ? null
                                        : () => _goTo(_Section.favorites),
                                  ),
                                ),
                              ),
                            for (final group in sections) ...[
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    top: glass != null
                                        ? (group == sections.first ? 28 : 38)
                                        : 20,
                                    bottom: glass != null ? 18 : AppSpacing.md,
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.baseline,
                                    textBaseline: TextBaseline.alphabetic,
                                    children: [
                                      Semantics(
                                        header: true,
                                        child: Text(
                                          group.title,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                fontSize: glass == null
                                                    ? null
                                                    : glass.width <= 720
                                                    ? 20
                                                    : glass.width <= 979
                                                    ? 22
                                                    : glass.width < 1600
                                                    ? 26
                                                    : 30,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: AppSpacing.sm),
                                      Text(
                                        '${group.records.length} 条',
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              SliverGrid.builder(
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: columns,
                                      crossAxisSpacing: gap,
                                      mainAxisSpacing: glass?.rowGap ?? 20,
                                      mainAxisExtent:
                                          tileWidth * 9 / 16 +
                                          (glass?.captionHeight(byline: true) ??
                                              _captionHeight(
                                                context,
                                                byline: true,
                                              )),
                                    ),
                                itemCount: group.records.length,
                                itemBuilder: (context, index) {
                                  final record = group.records[index];
                                  return _historyCard(
                                    record,
                                    glass: glass,
                                    onResume: () => widget.onResume(record),
                                    search: widget.needsHistorySearch?.call(record) ?? false,
                                    image: widget.historyImageFor?.call(record),
                                    artwork: widget.artwork,
                                    onRemove: _removeHistoryFor(record),
                                    mixed: _hasLocalHistory,
                                  );
                                },
                              ),
                            ],
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 36),
                            ),
                            SliverToBoxAdapter(
                              child: ConstrainedBox(
                                key: _favoritesAnchor,
                                constraints: BoxConstraints(
                                  minHeight: viewport.maxHeight,
                                ),
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    bottom: glass != null ? 54 : 40,
                                  ),
                                  child: _LibraryFavorites(
                                    glass: glass,
                                    vod: widget.favorites,
                                    live: widget.liveFavorites,
                                    onOpen: widget.onOpenFavorite,
                                    onPlay: widget.onPlayLive,
                                    favoriteImageFor: widget.favoriteImageFor,
                                    removeVodFor: _removeVodFor,
                                    onRemoveLive: _writing ? null : _removeLive,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                ),
              ),
            ],
          ),
        );
        return body;
      },
    );
  }
}

String _failure(Object error, String fallback) =>
    error is DataRestorePendingRestartException ? error.message : fallback;
