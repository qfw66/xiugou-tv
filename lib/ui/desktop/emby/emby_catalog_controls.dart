import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../../core/config/models/history_record.dart';
import '../../../core/emby/emby_catalog.dart';
import '../../../core/emby/emby_repository.dart';
import '../../theme/app_appearance.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../catalog/vod_detail_dialog.dart';
import '../widgets/app_message.dart';
import '../widgets/focus_ring.dart';
import '../widgets/horizontal_scroll_area.dart';
ImageProvider? embyArtwork(
  EmbyRepository repo,
  EmbyVideo? video, {
  bool backdrop = false,
  bool allowUntaggedBackdrop = false,
  bool allowUntaggedPoster = false,
}) {
  if (video == null ||
      (backdrop
          ? !video.hasBackdrop && !allowUntaggedBackdrop
          : !video.hasImage && !allowUntaggedPoster)) {
    return null;
  }
  final key = repo.current?.key;
  return key == null ? null : _Artwork(repo, video, key, backdrop);
}

class _Artwork extends ImageProvider<_Artwork> {
  const _Artwork(this.repo, this.video, this.owner, this.backdrop);
  final EmbyRepository repo;
  final EmbyVideo video;
  final String owner;
  final bool backdrop;
  (String, String, bool, String) get identity => (
    owner,
    video.id,
    backdrop,
    backdrop ? video.backdropTag : video.imageTag,
  );
  @override
  bool operator ==(Object other) =>
      other is _Artwork && identity == other.identity;
  @override
  int get hashCode => identity.hashCode;
  @override
  Future<_Artwork> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);
  @override
  ImageStreamCompleter loadImage(_Artwork key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: key._load(decode), scale: 1);
  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    if (repo.current?.key != owner) throw StateError('媒体库账号已切换');
    final bytes = await repo.image(video, backdrop: backdrop);
    if (repo.current?.key != owner) throw StateError('媒体库账号已切换');
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }
}

/// Dual-mode TVBox / Emby switcher + standalone Emby server capsule.
Widget embySourceMenu({
  required EmbyRepository repo,
  required EmbyCatalog? catalog,
  required VoidCallback onManage,
  required VoidCallback onOpen,
  required VoidCallback? onSites,
  required VoidCallback onBack,
  required VoidCallback onRefresh,
}) {
  final inEmby = catalog != null;
  final account = repo.current;
  final connected = account?.loggedIn == true;
  final serverLabel = connected ? account!.name : '未连接';
  return Builder(
    builder: (context) {
      final p = context.palette;
      final glass = context.isGlass;
      Widget modeButton({
        required Key key,
        required String label,
        required IconData icon,
        required bool selected,
        required VoidCallback? onTap,
        required String tooltip,
      }) {
        final enabled = onTap != null;
        final fg = selected
            ? p.ink
            : enabled
            ? p.t2
            : p.t3.withValues(alpha: 0.45);
        return Tooltip(
          message: tooltip,
          excludeFromSemantics: true,
          child: FocusRing(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            onTap: selected ? null : onTap,
            child: Material(
              key: key,
              color: selected
                  ? (glass ? GlassTokens.wash(context) : p.wash)
                  : Colors.transparent,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: selected ? null : onTap,
                hoverColor: p.hover,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 15, color: fg),
                      const SizedBox(width: 5),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: AppType.label,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: fg,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }

      final modeSwitch = DecoratedBox(
        key: const ValueKey('catalog-mode-switch'),
        decoration: glass
            ? GlassTokens.decoration(context, radius: AppRadii.pill)
            : ShapeDecoration(
                color: p.s1,
                shape: StadiumBorder(side: BorderSide(color: p.lineStrong)),
              ),
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              modeButton(
                key: const ValueKey('catalog-tvbox'),
                label: 'TVBox',
                icon: Icons.dns_outlined,
                selected: !inEmby,
                onTap: inEmby ? onSites : null,
                tooltip: inEmby
                    ? (onSites != null ? '切回 TVBox 点播站源' : '当前未配置 TVBox 站源')
                    : '当前处于 TVBox 点播片库',
              ),
              modeButton(
                key: const ValueKey('catalog-emby'),
                label: 'Emby',
                icon: Icons.video_library_outlined,
                selected: inEmby,
                onTap: inEmby ? null : onOpen,
                tooltip: inEmby
                    ? '当前处于 Emby 媒体库'
                    : (connected
                          ? '切换到 Emby 媒体库（${account!.name}）'
                          : '连接 Emby 媒体服务器'),
              ),
            ],
          ),
        ),
      );

      if (!inEmby) return modeSwitch;

      final serverCapsule = _EmbyServerDropdown(
        repo: repo,
        account: account,
        connected: connected,
        serverLabel: serverLabel,
        onSites: onSites,
        onManage: onManage,
      );
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          modeSwitch,
          Flexible(child: serverCapsule),
          if (AppAppearance.of(context).isClassic)
            IconButton(
              tooltip: '刷新片库',
              onPressed: onRefresh,
              icon: const Icon(Icons.refresh_rounded, size: 18),
            ),
        ],
      );
    },
  );
}

/// Compact breadcrumb + count bar shown above the Emby poster grid.
class EmbyBreadcrumbBar extends StatelessWidget {
  const EmbyBreadcrumbBar({
    super.key,
    required this.catalog,
    required this.onBack,
    required this.onRoot,
    required this.onCrumb,
    required this.onResetFilters,
  });

  final EmbyCatalog catalog;
  final VoidCallback onBack;
  final VoidCallback onRoot;
  final ValueChanged<int> onCrumb;
  final VoidCallback onResetFilters;

  @override
  Widget build(BuildContext context) {
    final showTrail = catalog.inSubfolder || catalog.query != null;
    final total = catalog.totalCount;
    final hasFilters = catalog.hasActiveFilters;
    if (!showTrail && total == null && !hasFilters) {
      return const SizedBox.shrink();
    }
    final p = context.palette;
    final subtle = TextStyle(fontSize: AppType.caption, color: p.t3);
    final active = TextStyle(
      fontSize: AppType.caption,
      fontWeight: FontWeight.w600,
      color: p.t1,
    );
    Widget link(String text, VoidCallback onTap) => FocusRing(
      borderRadius: BorderRadius.circular(AppRadii.xs),
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.xs),
        hoverColor: p.hover,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: AppType.caption,
              fontWeight: FontWeight.w500,
              color: p.t2,
            ),
          ),
        ),
      ),
    );

    return Padding(
      key: const ValueKey('emby-breadcrumb-bar'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          if (showTrail) ...[
            Tooltip(
              message: '返回上一级',
              excludeFromSemantics: true,
              child: IconButton(
                onPressed: onBack,
                icon: Icon(Icons.arrow_back_rounded, size: 16, color: p.t2),
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                padding: EdgeInsets.zero,
              ),
            ),
            const SizedBox(width: 2),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (catalog.query != null)
                      Text('搜索「${catalog.query}」', style: active)
                    else ...[
                      link(catalog.rootLabel, onRoot),
                      for (final (i, crumb) in catalog.breadcrumbs.indexed) ...[
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 14,
                          color: p.t3,
                        ),
                        if (i == catalog.breadcrumbs.length - 1)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 3,
                            ),
                            child: Text(crumb.title, style: active),
                          )
                        else
                          link(crumb.title, () => onCrumb(i)),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ] else
            const Spacer(),
          if (total != null)
            Text(
              '共 $total 项',
              key: const ValueKey('emby-total-count'),
              style: subtle,
            ),
          if (hasFilters) ...[
            if (total != null) const SizedBox(width: 10),
            FocusRing(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              onTap: onResetFilters,
              child: InkWell(
                key: const ValueKey('emby-reset-filters'),
                onTap: onResetFilters,
                borderRadius: BorderRadius.circular(AppRadii.pill),
                hoverColor: p.hover,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 3,
                    children: [
                      Icon(Icons.close_rounded, size: 13, color: p.ink),
                      Text(
                        '重置筛选',
                        style: TextStyle(
                          fontSize: AppType.caption,
                          fontWeight: FontWeight.w500,
                          color: p.ink,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Collapsible single-row Continue Watching / Next Up rail for Emby browsing.
class EmbyContinueStrip extends StatefulWidget {
  const EmbyContinueStrip({
    super.key,
    required this.repo,
    required this.records,
    required this.videos,
    required this.collapsed,
    required this.onToggle,
    required this.onResume,
  });

  final EmbyRepository repo;
  final List<HistoryRecord> records;
  final Map<String, EmbyVideo> videos;
  final bool collapsed;
  final VoidCallback onToggle;
  final ValueChanged<HistoryRecord> onResume;

  @override
  State<EmbyContinueStrip> createState() => _EmbyContinueStripState();
}

class _EmbyContinueStripState extends State<EmbyContinueStrip> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.records.isEmpty) return const SizedBox.shrink();
    final p = context.palette;
    final glass = context.isGlass;
    final width = MediaQuery.sizeOf(context).width;
    final cardWidth = width < 760 ? 226.0 : 258.0;
    final radius = BorderRadius.circular(glass ? 16 : AppRadii.md);
    final lead = widget.records.first;
    final collapsedSummary = widget.records.length == 1
        ? lead.vodName
        : '${lead.vodName} 等 ${widget.records.length} 部';
    return Padding(
      key: const ValueKey('emby-continue-strip'),
      padding: EdgeInsets.only(bottom: glass ? 14 : 12),
      child: DecoratedBox(
        decoration: glass
            ? GlassTokens.decoration(context, radius: 16)
            : BoxDecoration(
                color: p.s1,
                borderRadius: radius,
                border: Border.all(color: p.line),
              ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 8, 10, widget.collapsed ? 8 : 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: p.ink,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Text(
                    '继续观看',
                    style: TextStyle(
                      fontSize: AppType.label,
                      fontWeight: FontWeight.w600,
                      color: p.t1,
                    ),
                  ),
                  const SizedBox(width: 6),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: glass ? GlassTokens.wash(context) : p.s2,
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 1,
                      ),
                      child: Text(
                        '${widget.records.length}',
                        style: TextStyle(
                          fontSize: AppType.caption,
                          fontWeight: FontWeight.w600,
                          color: p.t2,
                          fontFeatures: AppType.numbers,
                        ),
                      ),
                    ),
                  ),
                  if (widget.collapsed) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        collapsedSummary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: AppType.caption, color: p.t3),
                      ),
                    ),
                  ] else
                    const Spacer(),
                  FocusRing(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    onTap: widget.onToggle,
                    child: InkWell(
                      key: const ValueKey('emby-continue-toggle'),
                      onTap: widget.onToggle,
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      hoverColor: p.hover,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 2,
                          children: [
                            Text(
                              widget.collapsed ? '展开' : '收起',
                              style: TextStyle(
                                fontSize: AppType.caption,
                                color: p.t2,
                              ),
                            ),
                            Icon(
                              widget.collapsed
                                  ? Icons.expand_more_rounded
                                  : Icons.expand_less_rounded,
                              size: 15,
                              color: p.t2,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (!widget.collapsed) ...[
                const SizedBox(height: 8),
                SizedBox(
                  height: 66,
                  child: HorizontalScrollArea(
                    controller: _scroll,
                    child: ListView.separated(
                      controller: _scroll,
                      scrollDirection: Axis.horizontal,
                      itemCount: widget.records.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (context, index) {
                        final record = widget.records[index];
                        final video = widget.videos[record.vodId];
                        return _EmbyContinueCard(
                          key: ValueKey('emby-continue-card-${record.vodId}'),
                          width: cardWidth,
                          record: record,
                          image:
                              embyArtwork(
                                widget.repo,
                                video,
                                backdrop: true,
                                allowUntaggedBackdrop: true,
                              ) ??
                              embyArtwork(widget.repo, video),
                          onTap: () => widget.onResume(record),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _EmbyServerDropdown extends StatefulWidget {
  const _EmbyServerDropdown({
    required this.repo,
    required this.account,
    required this.connected,
    required this.serverLabel,
    required this.onSites,
    required this.onManage,
  });

  final EmbyRepository repo;
  final EmbyAccount? account;
  final bool connected;
  final String serverLabel;
  final VoidCallback? onSites;
  final VoidCallback onManage;

  @override
  State<_EmbyServerDropdown> createState() => _EmbyServerDropdownState();
}

class _EmbyServerDropdownState extends State<_EmbyServerDropdown> {
  final MenuController _controller = MenuController();
  bool _open = false;

  void _select(String value) {
    _controller.close();
    if (value == 'sites') {
      widget.onSites?.call();
    } else if (value == 'manage') {
      widget.onManage();
    } else if (widget.account?.key != value) {
      widget.repo.select(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final glass = context.isGlass;
    final brightness = Theme.of(context).brightness;
    final accounts = widget.repo.accounts.where((e) => e.loggedIn).toList();
    final itemShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.sm),
    );

    ButtonStyle itemStyle({bool selected = false}) => ButtonStyle(
      shape: WidgetStatePropertyAll(itemShape),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
      minimumSize: const WidgetStatePropertyAll(Size(216, 36)),
      backgroundColor: WidgetStateProperty.fromMap({
        WidgetState.hovered: p.hover,
        WidgetState.focused: p.hover,
        WidgetState.any: selected ? p.wash : Colors.transparent,
      }),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      foregroundColor: WidgetStatePropertyAll(selected ? p.ink : p.t1),
    );

    return MenuAnchor(
      controller: _controller,
      consumeOutsideTap: true,
      crossAxisUnconstrained: false,
      alignmentOffset: const Offset(0, 6),
      onOpen: () {
        if (mounted) setState(() => _open = true);
      },
      onClose: () {
        if (mounted) setState(() => _open = false);
      },
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(p.pop),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: WidgetStatePropertyAll(
          AppShadows.level2(brightness).first.color,
        ),
        elevation: const WidgetStatePropertyAll(10),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
        minimumSize: const WidgetStatePropertyAll(Size(236, 0)),
        maximumSize: const WidgetStatePropertyAll(Size(280, 360)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(glass ? 16 : AppRadii.md),
          ),
        ),
        side: WidgetStatePropertyAll(BorderSide(color: p.lineStrong)),
      ),
      menuChildren: [
        for (final entry in accounts)
          MenuItemButton(
            style: itemStyle(selected: entry.key == widget.account?.key),
            onPressed: () => _select(entry.key),
            child: SizedBox(
              width: 224,
              child: Row(
                children: [
                  Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: entry.key == widget.account?.key
                        ? const Color(0xFF22C55E)
                        : p.t3.withValues(alpha: 0.45),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppType.label,
                          fontWeight: entry.key == widget.account?.key
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: entry.key == widget.account?.key ? p.ink : p.t1,
                        ),
                      ),
                      if (entry.username.isNotEmpty)
                        Text(
                          entry.username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppType.caption,
                            color: p.t3,
                          ),
                        ),
                    ],
                  ),
                ),
                if (entry.key == widget.account?.key) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.check_rounded, size: 15, color: p.ink),
                ],
              ],
            ),
            ),
          ),
        if (accounts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Divider(height: 1, thickness: 1, color: p.line),
          ),
        MenuItemButton(
          style: itemStyle(),
          onPressed: () => _select('manage'),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.tune_rounded, size: 15, color: p.t2),
              const SizedBox(width: 8),
              const Text('管理 Emby 账号', style: TextStyle(fontSize: AppType.label)),
            ],
          ),
        ),
        if (widget.onSites != null)
          MenuItemButton(
            style: itemStyle(),
            onPressed: () => _select('sites'),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.dns_outlined, size: 15, color: p.t2),
                const SizedBox(width: 8),
                const Text('返回点播站源', style: TextStyle(fontSize: AppType.label)),
              ],
            ),
          ),
      ],
      builder: (context, controller, _) => Tooltip(
        message: '切换 Emby 服务器',
        excludeFromSemantics: true,
        child: FocusRing(
          borderRadius: BorderRadius.circular(AppRadii.pill),
          onTap: () => controller.isOpen ? controller.close() : controller.open(),
          child: Material(
            key: const ValueKey('catalog-source-menu'),
            color: Colors.transparent,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () =>
                  controller.isOpen ? controller.close() : controller.open(),
              hoverColor: p.hover,
              child: DecoratedBox(
                decoration: glass
                    ? GlassTokens.decoration(
                        context,
                        radius: AppRadii.pill,
                        selected: _open,
                      )
                    : ShapeDecoration(
                        color: _open ? p.wash : p.s1,
                        shape: StadiumBorder(
                          side: BorderSide(
                            color: _open ? p.ink : p.lineStrong,
                          ),
                        ),
                      ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.connected
                              ? const Color(0xFF22C55E)
                              : p.t3,
                        ),
                      ),
                      const SizedBox(width: 7),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 160),
                        child: Text(
                          widget.serverLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppType.label,
                            fontWeight: FontWeight.w500,
                            color: p.t1,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        _open
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        size: 16,
                        color: p.t2,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmbyContinueCard extends StatefulWidget {
  const _EmbyContinueCard({
    super.key,
    required this.width,
    required this.record,
    required this.image,
    required this.onTap,
  });

  final double width;
  final HistoryRecord record;
  final ImageProvider? image;
  final VoidCallback onTap;

  @override
  State<_EmbyContinueCard> createState() => _EmbyContinueCardState();
}

class _EmbyContinueCardState extends State<_EmbyContinueCard> {
  bool _hovered = false;

  String get _subtitle {
    final r = widget.record;
    final remaining = r.durationMs > 0 && r.positionMs > 0
        ? '剩 ${((r.durationMs - r.positionMs) / 60000).clamp(1, 9999).ceil()} 分钟'
        : (r.sourceName.contains('下一集') ? '下一集' : '');
    return [
      if (r.episodeName.isNotEmpty && r.episodeName != '正片') r.episodeName,
      if (remaining.isNotEmpty) remaining,
    ].join(' · ');
  }

  double get _progress {
    final r = widget.record;
    if (r.durationMs <= 0 || r.positionMs <= 0) return 0;
    return (r.positionMs / r.durationMs).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final glass = context.isGlass;
    final radius = BorderRadius.circular(glass ? 12 : AppRadii.sm);
    final thumbRadius = BorderRadius.circular(glass ? 8 : AppRadii.xs);
    final progress = _progress;
    final isNextUp = widget.record.sourceName.contains('下一集') && progress == 0;
    final subtitle = _subtitle;
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [p.s3, p.s1],
        ),
      ),
      child: Center(
        child: Icon(Icons.movie_outlined, size: 20, color: p.t3),
      ),
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: FocusRing(
        borderRadius: radius,
        semanticLabel: widget.record.vodName,
        onTap: widget.onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: widget.width,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: _hovered
                  ? p.hover
                  : (glass ? GlassTokens.wash(context) : p.s2),
              borderRadius: radius,
              border: Border.all(
                color: _hovered ? p.lineStrong : p.line,
              ),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 96,
                  height: 54,
                  child: ClipRRect(
                    borderRadius: thumbRadius,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (widget.image case final img?)
                          Image(
                            image: img,
                            fit: BoxFit.cover,
                            excludeFromSemantics: true,
                            errorBuilder: (_, _, _) => fallback,
                          )
                        else
                          fallback,
                        if (isNextUp)
                          Positioned(
                            left: 4,
                            top: 4,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: AppOverlay.chip,
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 1,
                                ),
                                child: Text(
                                  '下一集',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: AppOverlay.foreground,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (_hovered)
                          const ColoredBox(
                            color: Color(0x3D000000),
                            child: Center(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: AppOverlay.foreground,
                                ),
                                child: SizedBox.square(
                                  dimension: 26,
                                  child: Icon(
                                    Icons.play_arrow_rounded,
                                    size: 16,
                                    color: AppOverlay.ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (progress > 0)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: ColoredBox(
                              color: const Color(0x66000000),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: FractionallySizedBox(
                                  widthFactor: progress,
                                  child: Container(
                                    height: 2.5,
                                    color: p.ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                      Text(
                        widget.record.vodName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppType.label,
                          fontWeight: FontWeight.w600,
                          color: p.t1,
                        ),
                      ),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppType.caption,
                            color: p.t3,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Build the same detail widget used for sites. Progress is an in-memory view
/// of server UserData, never a second persisted TVBox history entry.
class EmbyDetailPresentation {
  const EmbyDetailPresentation({
    required this.records,
    required this.currentEpisode,
    required this.historySelection,
    required this.restart,
  });
  final List<HistoryRecord> records;
  final CurrentEpisode? currentEpisode;
  final EpisodeSelection? historySelection;
  final EmbyVideo? restart;
}

EmbyDetailPresentation embyDetailPresentation(
  EmbyCatalogDetail data, {
  String? selectedId,
}) {
  final item = data.video;
  final vod = data.vod;
  final records = <HistoryRecord>[];
  EpisodeSelection? history;
  CurrentEpisode? current;
  EmbyVideo? resume;
  final wanted = selectedId ?? item.id;
  for (final (group, line) in vod.sources.indexed) {
    for (final (index, episode) in line.episodes.indexed) {
      final video = data.episode(group, index);
      final selected = video.id == wanted;
      if (selected && video.type == 'Episode') {
        current = CurrentEpisode(
          sourceName: line.name,
          index: index,
          episodeName: episode.name,
        );
      }
      if (!video.played && video.position == Duration.zero) continue;
      final length = video.duration.inMilliseconds;
      final record = HistoryRecord(
        id: '${vod.item.siteKey}:${video.id}',
        vodId: vod.item.id,
        vodName: vod.item.name,
        vodPic: '',
        episodeName: episode.name,
        sourceName: line.name,
        siteKey: vod.item.siteKey,
        siteName: 'Emby',
        isEmby: true,
        embyPlayed: video.played,
        episodeUrl: episode.url,
        playUrl: '',
        timestamp: video.lastPlayed?.millisecondsSinceEpoch ?? 0,
        positionMs: video.historyPositionMs,
        durationMs: length,
      );
      records.add(record);
      if (record.resumePosition != null &&
          (selected ||
              selectedId == null &&
                  item.type != 'Episode' &&
                  (history == null ||
                      record.timestamp >
                          (history.resumeRecord?.timestamp ?? 0)))) {
        resume = video;
        history = EpisodeSelection(
          episode: episode,
          sourceName: line.name,
          episodes: line.episodes,
          index: index,
          sources: vod.sources,
          sourceIndex: group,
          resumeRecord: record,
        );
      }
    }
  }
  return EmbyDetailPresentation(
    records: List.unmodifiable(records),
    currentEpisode: current,
    historySelection: history,
    restart: resume,
  );
}

/// Only transport and account actions differ. The common detail page owns
/// metadata, artwork routing, episode layout and cancellation for both sources.
class EmbyDetailBinding {
  EmbyDetailBinding(
    this.data,
    this.repo,
    this.play, {
    this.selectedId,
    Map<String, String> selectedVersions = const {},
    VodDetailViewState? state,
    ValueChanged<int>? onSimilar,
  }) : owner = repo.current {
    sync();
    final video = data.video;
    final byUrl = {
      for (final v in data.episodes) 'emby:${Uri.encodeComponent(v.id)}': v,
    };
    native = VodNativeDetail(
      isPlayed: () => data.video.played,
      similarPlayed: (index) => data.similar[index].played,
      episodePlayed: (url) => byUrl[url]?.played == true,
      episodeSizeBytes: (url) {
        final episode = byUrl[url];
        return episode?.fileSizeBytes(selectedVersions[episode.id]);
      },
      state: state,
      genres: video.genres,
      actors: [
        for (final actor in video.actors)
          (
            name: actor.name,
            role: actor.role,
            image: actor.id.isEmpty || actor.tag.isEmpty
                ? null
                : embyArtwork(
                    repo,
                    EmbyVideo({'Id': actor.id, 'PrimaryImageTag': actor.tag}),
                  ),
          ),
      ],
      similar: [
        for (final v in data.similar)
          (title: v.displayTitle, year: v.year, image: embyArtwork(repo, v)),
      ],
      onSimilar: onSimilar,
      episodeImages: {
        for (final v in data.episodes)
          if (v.type == 'Episode' && v.hasImage)
            'emby:${Uri.encodeComponent(v.id)}': embyArtwork(repo, v)!,
      },
      seasonNumbers: {
        for (final (group, line) in data.vod.sources.indexed)
          if (line.episodes.isNotEmpty)
            if (int.tryParse(data.episode(group, 0).season) case final n?)
              line.name: n,
      },
    );
  }

  final String? selectedId;
  late final VodNativeDetail native;
  int _version = -1;
  void sync() {
    if (repo.current != owner || _version == repo.library.version) return;
    _version = repo.library.version;
    repo.library.apply(data.video);
    for (final v in data.episodes) {
      repo.library.apply(v);
    }
    for (final v in data.similar) {
      repo.library.apply(v);
    }
    presentation = embyDetailPresentation(data, selectedId: selectedId);
  }

  final EmbyCatalogDetail data;
  final EmbyRepository repo;
  final EmbyAccount? owner;
  late EmbyDetailPresentation presentation;
  final void Function(EmbyVideo, bool) play;
  bool get favorite => data.video.favorite;

  ImageProvider? get poster {
    final v = data.video;
    if (!v.hasImage && v.seriesId.isNotEmpty && v.seriesImageTag.isNotEmpty) {
      return embyArtwork(
        repo,
        EmbyVideo({'Id': v.seriesId, 'PrimaryImageTag': v.seriesImageTag}),
      );
    }
    return embyArtwork(repo, v);
  }

  ImageProvider? get backdrop {
    final v = data.video;
    if (!v.hasBackdrop &&
        v.parentBackdropId.isNotEmpty &&
        v.parentBackdropTag.isNotEmpty) {
      return embyArtwork(
        repo,
        EmbyVideo({
          'Id': v.parentBackdropId,
          'BackdropImageTags': [v.parentBackdropTag],
        }),
        backdrop: true,
      );
    }
    return embyArtwork(repo, v, backdrop: true);
  }

  void select(EpisodeSelection selection) {
    if (owner == repo.current) {
      play(data.episode(selection.sourceIndex, selection.index), false);
    }
  }

  void resume(HistoryRecord record) {
    final selected = presentation.historySelection;
    if (selected != null && selected.resumeRecord?.id == record.id) {
      select(selected);
    }
  }

  Future<String?> toggleFavorite() async {
    if (repo.current != owner) return '账号已切换，请重新打开详情。';
    try {
      await repo.setUserFlag(data.video, isFavorite: true, enabled: !favorite);
      return null;
    } catch (e) {
      return embyMessage(e);
    }
  }

  Widget get actions {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (presentation.restart case final restart?)
          Builder(
            builder: (context) {
              final classic = AppAppearance.of(context).isClassic;
              return FocusOutline(
                radius: classic ? AppRadii.sm : AppRadii.pill,
                child: IconButton(
                  key: const ValueKey('emby-detail-restart'),
                  tooltip: '从头播放',
                  style: classic ? null : detailOverlayButtonStyle(context),
                  icon: Icon(
                    Icons.replay_rounded,
                    color: classic ? context.palette.textSub : null,
                  ),
                  onPressed: () {
                    Navigator.of(context).pop();
                    play(restart, true);
                  },
                ),
              );
            },
          ),
        if (!data.video.offline)
          _PlayedAction(repo: repo, owner: owner, video: data.video),
      ],
    );
  }
}

class _PlayedAction extends StatefulWidget {
  const _PlayedAction({
    required this.repo,
    required this.owner,
    required this.video,
  });
  final EmbyRepository repo;
  final EmbyAccount? owner;
  final EmbyVideo video;
  @override
  State<_PlayedAction> createState() => _PlayedActionState();
}

class _PlayedActionState extends State<_PlayedAction> {
  bool get played => widget.video.played;
  bool busy = false;
  Future<void> _toggle() async {
    if (busy || widget.owner != widget.repo.current) return;
    setState(() => busy = true);
    try {
      await widget.repo.setUserFlag(
        widget.video,
        isFavorite: false,
        enabled: !played,
      );
    } catch (e) {
      if (mounted) showAppMessage(embyMessage(e), type: AppMessageType.error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final classic = AppAppearance.of(context).isClassic;
    final p = context.palette;
    return FocusOutline(
      radius: classic ? AppRadii.sm : AppRadii.pill,
      child: IconButton(
        key: const ValueKey('emby-detail-played'),
        tooltip: played ? '标为未看' : '标为已看',
        style: classic
            ? null
            : detailOverlayButtonStyle(context, selected: played),
        icon: Icon(
          played
              ? Icons.check_circle_rounded
              : Icons.check_circle_outline_rounded,
          color: classic ? (played ? p.accentInk : p.textSub) : null,
        ),
        onPressed: busy ? null : _toggle,
      ),
    );
  }
}
