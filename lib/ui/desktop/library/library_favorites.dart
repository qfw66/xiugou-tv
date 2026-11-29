part of 'curtain_library_page.dart';

enum _FavoriteKind { vod, live }

class _LibraryFavorites extends StatefulWidget {
  const _LibraryFavorites({
    required this.vod,
    required this.live,
    required this.onOpen,
    required this.onPlay,
    required this.onRemoveVod,
    required this.onRemoveLive,
  });
  final List<VodItem> vod;
  final List<Live> live;
  final ValueChanged<VodItem> onOpen;
  final ValueChanged<Live> onPlay;
  final ValueChanged<VodItem>? onRemoveVod;
  final ValueChanged<Live>? onRemoveLive;

  @override
  State<_LibraryFavorites> createState() => _LibraryFavoritesState();
}

class _LibraryFavoritesState extends State<_LibraryFavorites> {
  final _rail = ScrollController(keepScrollOffset: false);
  _FavoriteKind _kind = _FavoriteKind.vod;
  bool _atStart = true, _atEnd = false;

  @override
  void initState() {
    super.initState();
    _rail.addListener(_syncEdges);
  }

  @override
  void dispose() {
    _rail.dispose();
    super.dispose();
  }

  void _syncEdges() {
    if (!_rail.hasClients || !_rail.position.hasContentDimensions) return;
    final start = _rail.position.extentBefore < 1;
    final end = _rail.position.extentAfter < 1;
    if (_atStart != start || _atEnd != end) {
      setState(() {
        _atStart = start;
        _atEnd = end;
      });
    }
  }

  void _switch(_FavoriteKind kind) {
    if (_kind == kind) return;
    setState(() {
      _kind = kind;
      _atStart = true;
      _atEnd = false;
    });
  }

  void _page(int direction) {
    if (!_rail.hasClients) return;
    final position = _rail.position;
    final target =
        (position.pixels + position.viewportDimension * .8 * direction).clamp(
          0.0,
          position.maxScrollExtent,
        );
    if (AppMotion.reduced(context)) {
      _rail.jumpTo(target);
    } else {
      unawaited(
        _rail.animateTo(
          target,
          duration: AppMotion.rowScroll,
          curve: AppMotion.ease,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final vod = _kind == _FavoriteKind.vod;
      final count = vod ? widget.vod.length : widget.live.length;
      const gap = AppSpacing.lg;
      final columns = ((box.maxWidth + gap) / (144 + gap)).floor().clamp(1, 7);
      final posterWidth = (box.maxWidth - (columns - 1) * gap) / columns;
      final hasMore = widget.vod.length > columns;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Divider(
            key: const ValueKey('curtain-library-favorite-divider'),
            color: context.palette.line,
            thickness: 1,
            height: 1,
          ),
          const SizedBox(height: AppSpacing.xl),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.md,
                  runSpacing: AppSpacing.sm,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        '我的收藏',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    _LibraryChoices(
                      options: [
                        (
                          label: '点播',
                          count: widget.vod.length,
                          selected: vod,
                          onTap: () => _switch(_FavoriteKind.vod),
                        ),
                        (
                          label: '直播',
                          count: widget.live.length,
                          selected: !vod,
                          onTap: () => _switch(_FavoriteKind.live),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (vod && count > 0) ...[
                _IconAction(
                  label: '上一页收藏',
                  icon: Icons.chevron_left_rounded,
                  onTap: !hasMore || _atStart ? null : () => _page(-1),
                ),
                const SizedBox(width: AppSpacing.xs),
                _IconAction(
                  label: '下一页收藏',
                  icon: Icons.chevron_right_rounded,
                  onTap: !hasMore || _atEnd ? null : () => _page(1),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          if (count == 0)
            CurtainStatusPanel(
              title: vod ? '暂无点播收藏' : '暂无直播收藏',
              message: vod ? '收藏的影片会保存在这里。' : '收藏的直播频道会保存在这里。',
              icon: vod ? Icons.bookmark_border_rounded : Icons.live_tv_rounded,
              actionLabel: vod && widget.live.isNotEmpty
                  ? '查看直播收藏'
                  : !vod && widget.vod.isNotEmpty
                  ? '查看点播收藏'
                  : null,
              onAction: () =>
                  _switch(vod ? _FavoriteKind.live : _FavoriteKind.vod),
            )
          else if (vod)
            SizedBox(
              height: posterWidth * 1.5 + _captionHeight(context) + 10,
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  _syncEdges();
                  return false;
                },
                child: HorizontalScrollArea(
                  controller: _rail,
                  child: ListView.separated(
                    key: const ValueKey('curtain-library-vod-rail'),
                    controller: _rail,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(bottom: 10),
                    itemCount: count,
                    separatorBuilder: (_, _) => const SizedBox(width: gap),
                    itemBuilder: (context, index) {
                      final item = widget.vod[index];
                      final score = _nonBlank(item.score);
                      return SizedBox(
                        width: posterWidth,
                        child: _MediaCard(
                          key: ValueKey(item.favoriteIdentity),
                          title: item.name,
                          pic: item.pic,
                          subtitle: [
                            ?_nonBlank(item.year),
                            ?(_nonBlank(item.remarks) ??
                                _nonBlank(item.typeName)),
                            ?(_nonBlank(item.siteName) ??
                                _nonBlank(item.siteKey)),
                          ].join(' · '),
                          score: score == '0' || score == '0.0' ? null : score,
                          aspect: 2 / 3,
                          actionLabel: '查看详情：${item.name}',
                          actionIcon: Icons.play_arrow_rounded,
                          onOpen: () => widget.onOpen(item),
                          removeLabel: '取消收藏：${item.name}',
                          removeIcon: Icons.bookmark_remove_outlined,
                          onRemove: widget.onRemoveVod == null
                              ? null
                              : () => widget.onRemoveVod!(item),
                        ),
                      );
                    },
                  ),
                ),
              ),
            )
          else
            _liveGrid(context, box.maxWidth),
        ],
      );
    },
  );

  Widget _liveGrid(BuildContext context, double width) {
    const gap = AppSpacing.md;
    final columns = ((width + gap) / (270 + gap)).floor().clamp(1, 3);
    final rowWidth = (width - (columns - 1) * gap) / columns;
    final rowHeight = 26 + _captionHeight(context) - AppSpacing.sm;
    return Wrap(
      key: const ValueKey('curtain-library-live-grid'),
      spacing: gap,
      runSpacing: gap,
      children: [
        for (final channel in widget.live)
          SizedBox(
            key: ValueKey(channel.key),
            width: rowWidth,
            height: rowHeight,
            child: _LiveTile(
              channel: channel,
              onPlay: () => widget.onPlay(channel),
              onRemove: widget.onRemoveLive == null
                  ? null
                  : () => widget.onRemoveLive!(channel),
            ),
          ),
      ],
    );
  }
}

class _LiveTile extends StatelessWidget {
  const _LiveTile({
    required this.channel,
    required this.onPlay,
    required this.onRemove,
  });
  final Live channel;
  final VoidCallback onPlay;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final group = _nonBlank(channel.group);
    final radius = BorderRadius.circular(AppRadii.md);
    return Material(
      color: p.s1,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: p.line),
      ),
      child: Padding(
        padding: const EdgeInsets.only(right: AppSpacing.md),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                label: '播放频道：${channel.name}',
                hint: group,
                excludeSemantics: true,
                onTap: onPlay,
                child: FocusOutline(
                  radius: AppRadii.md,
                  child: InkWell(
                    onTap: onPlay,
                    borderRadius: radius,
                    hoverDuration: AppMotion.hover,
                    hoverColor: p.s2,
                    child: Padding(
                      padding: const EdgeInsets.only(
                        left: AppSpacing.lg,
                        right: AppSpacing.xs,
                      ),
                      child: Row(
                        children: [
                          if (_nonBlank(channel.logoUrl) != null) ...[
                            LiveChannelLogo(channel: channel, size: 30),
                            const SizedBox(width: AppSpacing.md),
                          ],
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  channel.name,
                                  style: text.labelLarge!.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (group != null)
                                  Text(
                                    group,
                                    style: text.bodySmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: p.live,
                              borderRadius: BorderRadius.circular(AppRadii.xs),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm,
                                vertical: 1,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox.square(
                                    dimension: 6,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: p.onDanger,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.xs),
                                  Text(
                                    'LIVE',
                                    style: text.bodySmall!.copyWith(
                                      color: p.onDanger,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _IconAction(
              label: '取消收藏：${channel.name}',
              icon: Icons.star_rounded,
              onTap: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}
