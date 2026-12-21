part of 'curtain_library_page.dart';

class _ClassicLibraryDialog extends StatefulWidget {
  const _ClassicLibraryDialog({
    required this.owner,
    required this.favorites,
    required this.sections,
    required this.recordCount,
  });

  final CurtainLibraryPageState owner;
  final bool favorites;
  final List<HistorySection> sections;
  final int recordCount;

  @override
  State<_ClassicLibraryDialog> createState() => _ClassicLibraryDialogState();
}

class _ClassicLibraryDialogState extends State<_ClassicLibraryDialog> {
  bool _live = false;
  bool _savingPrivacy = false;
  CurtainLibraryPageState get _owner => widget.owner;
  CurtainLibraryPage get _data => _owner.widget;

  void _close([VoidCallback? action]) {
    final route = ModalRoute.of(context);
    if (route is! PopupRoute || !route.isCurrent) return;
    route.navigator!.pop();
    action?.call();
  }

  Future<void> _togglePrivacy(bool incognito) async {
    final settings = _data.settings;
    setState(() => _savingPrivacy = true);
    try {
      await settings.updateHistoryPreferences(
        settings.historyPreferences.copyWith(incognito: incognito),
      );
    } catch (e) {
      if (mounted) _owner._report(_failure(e, '无痕偏好保存失败。'));
    } finally {
      if (mounted) setState(() => _savingPrivacy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final favorites = widget.favorites;
    final p = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    const radius = BorderRadius.all(Radius.circular(ClassicTokens.largeRadius));
    final badge = favorites ? Icons.star_rounded : Icons.history_rounded;
    final title = favorites ? '我的收藏' : '播放历史';
    final subtitle = !favorites
        ? '共 ${widget.recordCount} 条观看记录'
        : _live
        ? '共收藏 ${_data.liveFavorites.length} 个直播频道'
        : '共收藏 ${_data.favorites.length} 部影片';
    final surface = SizedBox(
      key: ValueKey(
        favorites ? 'classic-favorites-dialog' : 'classic-history-dialog',
      ),
      width: favorites ? 880 : 780,
      height: favorites ? 620 : 580,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: favorites
                ? const EdgeInsets.fromLTRB(24, 20, 20, 16)
                : const EdgeInsets.fromLTRB(22, 22, 22, 16),
            child: Row(
              children: [
                Container(
                  width: favorites ? 38 : 36,
                  height: favorites ? 38 : 36,
                  decoration: BoxDecoration(
                    color: p.accentWash,
                    borderRadius: BorderRadius.circular(
                      ClassicTokens.smallRadius,
                    ),
                    border: Border.all(
                      color: p.accentInk.withValues(alpha: .3),
                      width: .8,
                    ),
                  ),
                  child: Icon(badge, color: p.accentInk, size: 20),
                ),
                SizedBox(width: favorites ? 14 : 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: ClassicTokens.heading,
                            color: p.textTitle,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      if (favorites) const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: favorites
                              ? ClassicTokens.label
                              : ClassicTokens.body,
                          color: p.textSub,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_data.embyEntry case final entry?) entry,
                if (!favorites) ...[
                  StreamBuilder<HistoryPreferences>(
                    stream: _data.settings.historyPreferencesStream,
                    builder: (_, _) {
                      final incognito =
                          _data.settings.historyPreferences.incognito;
                      return FocusOutline(
                        child: IconButton(
                          tooltip: incognito ? '无痕模式中，点击关闭' : '开启无痕模式',
                          key: incognito
                              ? const ValueKey('history-incognito-badge')
                              : null,
                          color: incognito ? p.selectionInk : p.textSub,
                          onPressed:
                              _savingPrivacy || _data.settings.historyReadFailed
                              ? null
                              : () => _togglePrivacy(!incognito),
                          icon: Icon(
                            incognito
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            size: 17,
                          ),
                        ),
                      );
                    },
                  ),
                  if (_owner._hasLocalHistory)
                    FocusOutline(
                      child: IconButton(
                        tooltip: '清空本机历史',
                        onPressed: _owner._writing ? null : _owner._clear,
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          color: p.danger,
                          size: 18,
                        ),
                      ),
                    ),
                ],
                FocusOutline(
                  child: IconButton(
                    tooltip: '关闭',
                    onPressed: _close,
                    color: p.textSub,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ),
              ],
            ),
          ),
          if (favorites) ...[
            Divider(
              height: 1,
              thickness: 1,
              color: dark ? const Color(0x0FFFFFFF) : p.border,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
              child: Wrap(
                spacing: 8,
                children: [
                  _tab('vod', '点播 ${_data.favorites.length}', !_live),
                  _tab('live', '直播 ${_data.liveFavorites.length}', _live),
                ],
              ),
            ),
          ],
          if (_owner._error case final message?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: _Banner(
                message: message,
                icon: Icons.error_outline_rounded,
                color: p.danger,
                actionLabel: _owner._retry == null ? '关闭提示' : '重试',
                onAction: _owner._retry ?? _owner._dismissError,
              ),
            ),
          Expanded(child: favorites ? _favoriteBody() : _historyBody()),
        ],
      ),
    );
    if (favorites) {
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                color: dark
                    ? const Color(0xE6101014)
                    : p.panel.withValues(alpha: .90),
                border: Border.all(
                  color: dark ? const Color(0x1FFFFFFF) : p.borderStrong,
                ),
              ),
              child: surface,
            ),
          ),
        ),
      );
    }
    return Dialog(
      backgroundColor: p.panel,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: context.glassBorder),
      ),
      child: surface,
    );
  }

  Widget _tab(String id, String label, bool selected) {
    final p = context.palette;
    return ChoiceChip(
      key: ValueKey('favorites-tab-$id'),
      label: Text(label),
      labelStyle: TextStyle(fontSize: ClassicTokens.body, color: p.textBody),
      backgroundColor: p.raised,
      selectedColor: p.accent.withValues(alpha: .22),
      selected: selected,
      onSelected: (_) => setState(() => _live = id == 'live'),
    );
  }

  Widget _historyBody() {
    final p = context.palette;
    if (widget.recordCount == 0) {
      return const AppEmptyState(
        icon: Icons.history_rounded,
        title: '暂无播放历史',
        message: '已保存的观看记录和续播进度会出现在这里',
      );
    }
    return CustomScrollView(
      primary: false,
      slivers: [
        for (final section in widget.sections)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
            sliver: SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      spacing: 8,
                      children: [
                        Text(
                          section.title,
                          style: TextStyle(
                            color: p.textTitle,
                            fontSize: ClassicTokens.label,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${section.records.length}',
                          style: TextStyle(
                            color: p.textSub,
                            fontSize: ClassicTokens.body,
                            fontFeatures: AppType.numbers,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverList.separated(
                  itemCount: section.records.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, index) {
                    final entry = section.records[index];
                    return _historyRow(entry);
                  },
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _historyRow(HistoryRecord entry) {
    final p = context.palette;
    final poster = Builder(builder: (_) => _poster(_libraryPoster(
      _data.historyImageFor?.call(entry), entry.isEmby, entry.vodPic, 240,
    )));
    final search = _data.needsHistorySearch?.call(entry) ?? false;
    final subtitle = [
      if (search) '在当前源查找',
      if (entry.isEmby) ?_embyHistorySource(entry),
      ?_nonBlank(entry.episodeName),
      if (!entry.isEmby) ?_nonBlank(entry.siteName),
      if (entry.isFinished && !entry.isEmby)
        '已看完'
      else if (entry.resumePosition != null)
        formatPlaybackTime(entry.positionMs),
    ].join(' · ');
    void resume() => _close(() => _data.onResume(entry));
    return _libraryRow(
      key: ObjectKey(entry),
      title: entry.vodName,
      titleLeading: entry.isEmby
          ? null
          : PlayingMarker(
              configIdentity: entry.configIdentity,
              siteKey: entry.siteKey,
              vodId: entry.vodId,
            ),
      subtitle: subtitle,
      name: entry.isEmby
          ? '查看 Emby 详情：${entry.vodName}'
          : search
          ? '在当前源查找：${entry.vodName}'
          : '续播：${entry.vodName}',
      actionIcon: search ? Icons.search_rounded : Icons.play_arrow_rounded,
      artwork: SizedBox(
        width: 64 * 16 / 9,
        height: 64,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(ClassicTokens.smallRadius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _data.artwork?.history(entry, poster) ?? poster,
              if (entry.isEmby)
                Positioned(
                  left: 2,
                  top: 2,
                  right: 2,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topLeft,
                    child: EmbyPosterTags(
                      showSource: _owner._hasLocalHistory,
                      played: entry.embyPlayed,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      onTap: resume,
      progress: entry.durationMs > 0 ? entry.progress : null,
      onRemove: _owner._removeHistoryFor(entry),
      showRemove: !entry.isEmby || _data.onRemoveEmbyHistory != null,
      embyHistory: entry.isEmby,
      p: p,
    );
  }

  Widget _favoriteBody() {
    final p = context.palette;
    if (_live) {
      if (_data.liveFavorites.isEmpty) {
        return const AppEmptyState(
          icon: Icons.live_tv_rounded,
          title: '暂无直播收藏',
        );
      }
      return ListView.separated(
        key: const ValueKey('classic-live-favorites-list'),
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        itemCount: _data.liveFavorites.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (_, index) {
          final channel = _data.liveFavorites[index];
          return _libraryRow(
            key: ValueKey(channel.key),
            title: channel.name,
            name: '播放：${channel.name}',
            subtitle: channel.group ?? '',
            artwork: SizedBox.square(
              dimension: 42,
              child: LiveChannelLogo(channel: channel),
            ),
            onTap: () => _close(() => _data.onPlayLive(channel)),
            onRemove: _owner._writing
                ? null
                : () => _owner._removeLive(channel),
            p: p,
          );
        },
      );
    }
    if (_data.favorites.isEmpty) {
      return const AppEmptyState(
        icon: Icons.star_border_rounded,
        title: '暂无影片收藏',
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => GridView.builder(
        key: const ValueKey('classic-vod-favorites-grid'),
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: (constraints.maxWidth / 175).floor().clamp(2, 4),
          childAspectRatio: .68,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
        ),
        itemCount: _data.favorites.length,
        itemBuilder: (_, index) {
          final item = _data.favorites[index];
          final emby = item.sourceType == VodSourceType.emby;
          final remove = _owner._removeVodFor(item);
          void open() => _close(() => _data.onOpenFavorite(item));
          const radius = BorderRadius.all(
            Radius.circular(ClassicTokens.largeRadius),
          );
          return Stack(
            key: _favoriteKey(item),
            fit: StackFit.expand,
            children: [
              FocusRing(
                onTap: open,
                semanticLabel: emby ? 'Emby：${item.name}' : item.name,
                borderRadius: radius,
                child: GestureDetector(
                  onTap: open,
                  child: ClipRRect(
                    borderRadius: radius,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _poster(
                          _libraryPoster(
                            _data.favoriteImageFor?.call(item),
                            emby,
                            item.pic,
                            360,
                          ),
                        ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: [0, .5, 1],
                              colors: [
                                Colors.transparent,
                                Colors.transparent,
                                Color(0xEB000000),
                              ],
                            ),
                          ),
                        ),
                        if (emby)
                          Positioned(
                            left: AppSpacing.sm,
                            top: AppSpacing.sm,
                            child: EmbyPosterTags(
                              showSource: _data.favorites.any(
                                (v) => v.sourceType == VodSourceType.site,
                              ),
                              played: item.embyPlayed,
                            ),
                          ),
                        Positioned(
                          left: 10,
                          right: 10,
                          bottom: 10,
                          child: Text(
                            item.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: ClassicTokens.label,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (!emby || remove != null)
                Positioned(
                  right: 4,
                  top: 4,
                  child: _removeButton(
                    item.name,
                    remove,
                    artwork: true,
                    emby: emby,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _libraryRow({
    required Key key,
    required String title,
    required String subtitle,
    required String name,
    required Widget artwork,
    required VoidCallback onTap,
    required VoidCallback? onRemove,
    required AppPalette p,
    double? progress,
    Widget? titleLeading,
    IconData actionIcon = Icons.play_arrow_rounded,
    bool showRemove = true,
    bool embyHistory = false,
  }) {
    const radius = BorderRadius.all(
      Radius.circular(ClassicTokens.mediumRadius),
    );
    return DecoratedBox(
      key: key,
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: radius,
        border: Border.all(color: context.glassBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: FocusRing(
              onTap: onTap,
              semanticLabel: name,
              borderRadius: radius,
              child: InkWell(
                canRequestFocus: false,
                onTap: onTap,
                borderRadius: radius,
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    spacing: 14,
                    children: [
                      artwork,
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (titleLeading case final leading?) leading,
                                Expanded(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: p.textTitle,
                                      fontSize: ClassicTokens.title,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (subtitle.isNotEmpty)
                              Text(
                                subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: p.textSub,
                                  fontSize: ClassicTokens.body,
                                ),
                              ),
                            if (progress != null) ...[
                              const SizedBox(height: 8),
                              LinearProgressIndicator(
                                value: progress,
                                minHeight: 3,
                                borderRadius: BorderRadius.circular(
                                  AppRadii.pill,
                                ),
                                backgroundColor: p.raised,
                                color: p.accentInk,
                              ),
                            ],
                          ],
                        ),
                      ),
                      Icon(
                        actionIcon,
                        color: p.accentInk,
                        size: 19,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (showRemove) ...[
            _removeButton(title, onRemove, history: embyHistory),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }

  Widget _removeButton(
    String title,
    VoidCallback? remove, {
    bool artwork = false,
    bool emby = false,
    bool history = false,
  }) => FocusOutline(
    radius: AppRadii.pill,
    child: IconButton(
      tooltip: history
          ? '删除记录：$title'
          : emby
          ? '取消 Emby 收藏：$title'
          : '移除：$title',
      icon: const Icon(Icons.close_rounded, size: 15),
      visualDensity: VisualDensity.compact,
      style: artwork
          ? IconButton.styleFrom(
              backgroundColor: const Color(0xBD101014),
              foregroundColor: Colors.white,
            )
          : null,
      onPressed: remove,
    ),
  );

  Widget _poster(ImageProvider? image) {
    final p = context.palette;
    final fallback = ColoredBox(
      color: p.raised,
      child: Center(
        child: Icon(Icons.movie_creation_outlined, color: p.textDim),
      ),
    );
    return image == null
        ? fallback
        : Image(
            image: image,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => fallback,
          );
  }
}
