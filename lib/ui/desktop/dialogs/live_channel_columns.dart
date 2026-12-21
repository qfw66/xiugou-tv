import 'package:flutter/material.dart';

import '../../../core/config/models/vod_config.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../widgets/focus_ring.dart';
import '../widgets/live_indicator.dart';
import 'live_channel_logo.dart';

/// 左栏的一个分组：[value] 为 null 表示「全部」，其余由弹窗定义（含收藏哨兵值）。
class LiveGroupItem {
  final String? value;
  final String label;
  final int count;

  /// 测试与键盘定位用的分组键（与标签布局胶囊同名：`live-group-…`）。
  final String keyName;

  const LiveGroupItem({
    required this.value,
    required this.label,
    required this.count,
    required this.keyName,
  });
}

/// 左分组、右频道；可作为直播工作区的前两栏，也保留旧弹窗的起播行为。
class LiveChannelColumns extends StatelessWidget {
  final List<LiveGroupItem> groups;
  final String? selectedGroup;
  final ValueChanged<String?> onSelectGroup;

  /// 当前分组 + 搜索过滤后的频道；为空时右栏显示 [emptyState]。
  final List<Live> channels;
  final Widget emptyState;
  final int Function(Live channel)? numberOf;
  final ValueChanged<Live> onPlay;
  final bool Function(Live channel) isFavorited;

  /// 为 null 时行内不展示收藏星标。
  final ValueChanged<Live>? onToggleFavorite;

  /// 返回 null 表示该频道没有节目单入口。
  final VoidCallback? Function(Live channel) epgAction;

  final bool workspace;
  final String? selectedChannelKey;
  final String? previewChannelKey;
  final String? currentProgram;
  final ValueChanged<Live>? onSelectChannel;

  const LiveChannelColumns({
    super.key,
    required this.groups,
    required this.selectedGroup,
    required this.onSelectGroup,
    required this.channels,
    required this.emptyState,
    required this.onPlay,
    required this.isFavorited,
    required this.epgAction,
    this.onToggleFavorite,
    this.workspace = false,
    this.selectedChannelKey,
    this.previewChannelKey,
    this.currentProgram,
    this.onSelectChannel,
    this.numberOf,
  });

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final groupWidth = workspace
            ? (width * .28).clamp(76.0, 160.0)
            : (width * .24).clamp(120.0, 220.0);
        final showNumber = numberOf != null ||
            width - groupWidth > (workspace ? 272 : 320);
        final groupList = ListView.builder(
          primary: false,
          itemCount: groups.length,
          itemBuilder: (_, index) {
            final group = groups[index];
            return _GroupRow(
              key: ValueKey('live-group-${group.keyName}'),
              group: group,
              selected: group.value == selectedGroup,
              onTap: () => onSelectGroup(group.value),
              workspace: workspace,
            );
          },
        );
        final channelList = channels.isEmpty
            ? emptyState
            : ListView.builder(
                primary: false,
                key: ValueKey('live-channel-rows:${selectedGroup ?? ''}'),
                itemCount: channels.length,
                itemExtent: workspace ? null : 58,
                itemBuilder: (_, index) {
                  final channel = channels[index];
                  return _ChannelRow(
                    key: ValueKey(channel.key),
                    channel: channel,
                    number: showNumber
                        ? (numberOf?.call(channel) ?? index + 1).toString().padLeft(3, '0')
                        : null,
                    showLogo: !workspace || width - groupWidth > 220,
                    showGroup: selectedGroup != channel.groupName,
                    favorited: isFavorited(channel),
                    onPlay: () => onPlay(channel),
                    onToggleFavorite: onToggleFavorite == null
                        ? null
                        : () => onToggleFavorite!(channel),
                    onEpg: epgAction(channel),
                    workspace: workspace,
                    selected: channel.key == selectedChannelKey,
                    previewing: channel.key == previewChannelKey,
                    currentProgram: channel.key == selectedChannelKey
                        ? currentProgram
                        : null,
                    onSelect: onSelectChannel == null
                        ? null
                        : () => onSelectChannel!(channel),
                  );
                },
              );

        Widget section(String title, Widget child, {required String keyName}) {
          if (!workspace) return child;
          return Column(
            key: ValueKey(keyName),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.t2,
                      fontSize: AppType.label,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              Expanded(child: child),
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: groupWidth,
              child: section('分组', groupList, keyName: 'live-workspace-groups'),
            ),
            Container(
              width: 1,
              margin: EdgeInsets.symmetric(
                horizontal: workspace ? AppSpacing.sm : 10,
              ),
              color: palette.line,
            ),
            Expanded(
              child: channelList,
            ),
          ],
        );
      },
    );
  }
}

class _GroupRow extends StatefulWidget {
  final LiveGroupItem group;
  final bool selected;
  final VoidCallback onTap;
  final bool workspace;

  const _GroupRow({
    super.key,
    required this.group,
    required this.selected,
    required this.onTap,
    required this.workspace,
  });

  @override
  State<_GroupRow> createState() => _GroupRowState();
}

class _GroupRowState extends State<_GroupRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final selected = widget.selected;
    final background = selected
        ? (widget.workspace
              ? palette.wash
              : palette.accent.withValues(alpha: 0.22))
        : _hovered
        ? palette.hover
        : Colors.transparent;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        selected: selected,
        child: FocusRing(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(AppRadii.sm),
          child: MouseRegion(
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: AnimatedContainer(
                duration: _hovered ? AppMotion.enter : AppMotion.exit,
                curve: AppMotion.ease,
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.group.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected
                              ? palette.textTitle
                              : palette.textBody,
                          fontSize: AppType.label,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${widget.group.count}',
                      style: TextStyle(
                        color: palette.textSub,
                        fontSize: AppType.caption,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChannelRow extends StatefulWidget {
  final Live channel;

  /// 三位编号（TVBox 习惯）；窄窗口为 null 不显示。
  final String? number;

  /// 「全部」/「收藏」里显示频道所属分组，具体分组里不重复显示。
  final bool showGroup;
  final bool favorited;
  final VoidCallback onPlay;
  final VoidCallback? onSelect;
  final bool workspace;
  final bool selected;
  final bool previewing;
  final bool showLogo;
  final String? currentProgram;
  final VoidCallback? onToggleFavorite;
  final VoidCallback? onEpg;

  const _ChannelRow({
    super.key,
    required this.channel,
    required this.number,
    required this.showGroup,
    required this.favorited,
    required this.onPlay,
    required this.workspace,
    required this.selected,
    required this.previewing,
    required this.showLogo,
    this.currentProgram,
    this.onSelect,
    this.onToggleFavorite,
    this.onEpg,
  });

  @override
  State<_ChannelRow> createState() => _ChannelRowState();
}

class _ChannelRowState extends State<_ChannelRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final channel = widget.channel;
    final number = widget.number;
    final action = widget.onSelect ?? widget.onPlay;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        selected: widget.workspace ? widget.selected : null,
        child: FocusRing(
          onTap: action,
          semanticLabel: widget.workspace ? null : channel.name,
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: MouseRegion(
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            cursor: SystemMouseCursors.click,
            child: AnimatedContainer(
              constraints: widget.workspace
                  ? const BoxConstraints(minHeight: 52)
                  : null,
              duration: widget.workspace
                  ? AppMotion.hover
                  : (_hovered ? AppMotion.enter : AppMotion.exit),
              curve: AppMotion.ease,
              decoration: BoxDecoration(
                color: widget.selected
                    ? palette.wash
                    : (_hovered ? palette.hover : palette.card),
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: widget.selected || _hovered
                      ? palette.ink
                      : palette.line,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Material(
                color: Colors.transparent,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.workspace ? AppSpacing.sm : 10,
                  ),
                  child: Row(
                    children: [
                      // The row's double-tap recognizer must not delay or consume
                      // taps on the independent favorite and details buttons.
                      Expanded(
                        child: InkWell(
                          onTap: action,
                          onDoubleTap: widget.onSelect == null
                              ? null
                              : widget.onPlay,
                          canRequestFocus: !widget.workspace,
                          hoverColor: Colors.transparent,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 50),
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                vertical: widget.workspace ? AppSpacing.xs : 0,
                              ),
                              child: Row(
                                children: [
                                  if (number != null) ...[
                                    Container(
                                      width: 38,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 2,
                                      ),
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: palette.raised,
                                        borderRadius: BorderRadius.circular(
                                          AppRadii.sm,
                                        ),
                                      ),
                                      child: Text(
                                        number,
                                        style: TextStyle(
                                          color: palette.textSub,
                                          fontSize: AppType.caption,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                  ],
                                  if (widget.showLogo) ...[
                                    SizedBox(
                                      width: 32,
                                      height: 32,
                                      child: LiveChannelLogo(
                                        channel: channel,
                                        size: 32,
                                        fallbackSize: 20,
                                      ),
                                    ),
                                    const SizedBox(width: AppSpacing.sm),
                                  ],
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          channel.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: palette.textTitle,
                                            fontSize: AppType.label,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if (widget.currentProgram != null)
                                          Text(
                                            '正在播出 · ${widget.currentProgram}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: palette.danger,
                                              fontSize: AppType.caption,
                                            ),
                                          )
                                        else if (widget.showGroup)
                                          Text(
                                            channel.groupName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: palette.textSub,
                                              fontSize: AppType.caption,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (widget.previewing && number != null)
                                    const Padding(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: AppSpacing.xs,
                                      ),
                                      child: LiveIndicator(label: 'LIVE'),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (widget.onToggleFavorite != null)
                        FocusOutline(
                          radius: AppRadii.pill,
                          child: IconButton(
                            tooltip: widget.favorited ? '取消收藏' : '收藏频道',
                            key: ValueKey('live-fav-${channel.key}'),
                            onPressed: widget.onToggleFavorite,
                            icon: Icon(
                              widget.favorited
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              size: 20,
                            ),
                            color: widget.favorited
                                ? palette.warning
                                : palette.textSub,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                      if (widget.onEpg != null && widget.workspace)
                        FocusOutline(
                          radius: AppRadii.pill,
                          child: IconButton(
                            tooltip: '查看 ${channel.name} 的预览与节目单',
                            key: ValueKey(
                              'live-channel-details-${channel.key}',
                            ),
                            onPressed: widget.onEpg,
                            icon: Icon(
                              Icons.event_note_rounded,
                              color: palette.t2,
                              size: 18,
                            ),
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                          ),
                        )
                      else if (widget.onEpg != null)
                        TextButton.icon(
                          onPressed: widget.onEpg,
                          icon: const Icon(Icons.event_note_rounded, size: 16),
                          label: const Text(
                            '节目单',
                            style: TextStyle(fontSize: AppType.body),
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: palette.textBody,
                            minimumSize: const Size(0, 32),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 6,
                            ),
                          ),
                        ),
                      if (!widget.workspace) ...[
                        const SizedBox(width: 4),
                        Icon(
                          Icons.play_circle_outline_rounded,
                          size: 20,
                          color: palette.accentInk,
                        ),
                      ],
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

/// Selection, playback and favorites remain independent actions in each row.
class LivePrototypeChannelList extends StatelessWidget {
  const LivePrototypeChannelList({
    super.key,
    required this.channels,
    required this.selectedGroup,
    required this.selectedChannelKey,
    required this.emptyState,
    required this.numberOf,
    required this.currentProgramOf,
    required this.isFavorited,
    required this.onToggleFavorite,
    required this.onPlay,
    required this.onSelect,
    required this.onDetails,
  });

  final List<Live> channels;
  final String? selectedGroup;
  final String? selectedChannelKey;
  final Widget emptyState;
  final int Function(Live) numberOf;
  final String? Function(Live) currentProgramOf;
  final bool Function(Live) isFavorited;
  final ValueChanged<Live>? onToggleFavorite;
  final ValueChanged<Live> onPlay;
  final ValueChanged<Live> onSelect;
  final ValueChanged<Live>? onDetails;

  @override
  Widget build(BuildContext context) {
    if (channels.isEmpty) return emptyState;
    return ListView.builder(
      key: ValueKey('live-channel-rows:${selectedGroup ?? ''}'),
      primary: false,
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
      itemExtent: 56,
      itemCount: channels.length,
      itemBuilder: (_, index) {
        final channel = channels[index];
        return _PrototypeChannelRow(
          key: ValueKey(channel.key),
          channel: channel,
          number: numberOf(channel).toString().padLeft(3, '0'),
          program: currentProgramOf(channel),
          selected: selectedChannelKey == channel.key,
          favorited: isFavorited(channel),
          onSelect: () => onSelect(channel),
          onPlay: () => onPlay(channel),
          onToggleFavorite: onToggleFavorite == null ? null : () => onToggleFavorite!(channel),
          onDetails: onDetails == null ? null : () => onDetails!(channel),
        );
      },
    );
  }
}

class _PrototypeChannelRow extends StatefulWidget {
  const _PrototypeChannelRow({
    super.key,
    required this.channel,
    required this.number,
    required this.program,
    required this.selected,
    required this.favorited,
    required this.onSelect,
    required this.onPlay,
    required this.onToggleFavorite,
    required this.onDetails,
  });

  final Live channel;
  final String number;
  final String? program;
  final bool selected, favorited;
  final VoidCallback onSelect, onPlay;
  final VoidCallback? onToggleFavorite, onDetails;

  @override
  State<_PrototypeChannelRow> createState() => _PrototypeChannelRowState();
}

class _PrototypeChannelRowState extends State<_PrototypeChannelRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final selected = widget.selected;
    final channel = widget.channel;
    const radius = BorderRadius.all(Radius.circular(AppRadii.sm));

    Widget action(Key key, String tooltip, IconData icon, VoidCallback? onPressed, {Color? color}) =>
        FocusOutline(
          radius: AppRadii.sm,
          child: IconButton(
            key: key,
            tooltip: tooltip,
            icon: Icon(icon, size: 17),
            onPressed: onPressed,
            style: IconButton.styleFrom(
              foregroundColor: color ?? p.t2,
              hoverColor: p.s3,
              fixedSize: const Size.square(32),
              minimumSize: const Size.square(32),
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        );

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        key: ValueKey('live-row-wash-${channel.key}'),
        borderRadius: radius,
        color: selected ? p.wash : _hovered ? p.s3 : Colors.transparent,
        animationDuration: AppMotion.hover,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                selected: selected,
                child: FocusRing(
                  onTap: widget.onSelect,
                  borderRadius: radius,
                  child: InkWell(
                    canRequestFocus: false,
                    onTap: widget.onSelect,
                    onDoubleTap: widget.onPlay,
                    borderRadius: radius,
                    hoverColor: Colors.transparent,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 0, 6),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 28,
                            child: Text(
                              widget.number,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.visible,
                              style: TextStyle(
                                color: selected ? p.ink : p.t3,
                                fontSize: AppType.caption,
                                fontFamily: AppType.monoFamily,
                                fontFamilyFallback: AppType.monoFallback,
                                fontFeatures: AppType.numbers,
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  channel.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: selected ? p.ink : p.t1,
                                    fontSize: AppType.label,
                                    height: 1.35,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (widget.program != null)
                                  Flexible(
                                    child: Text(
                                      widget.program!,
                                      key: ValueKey('live-row-current-${channel.key}'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: p.t3, fontSize: AppType.caption, height: 1.35),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (selected) ...[
                            const SizedBox(width: AppSpacing.md),
                            Row(
                              key: const ValueKey('live-workspace-selected-bars'),
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                for (final (i, height) in [4.0, 10.0, 6.0].indexed) ...[
                                  if (i > 0) const SizedBox(width: 2),
                                  Container(
                                    width: 2,
                                    height: height,
                                    decoration: BoxDecoration(
                                      color: p.ink,
                                      borderRadius: const BorderRadius.all(
                                        Radius.circular(AppRadii.pill),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                          const SizedBox(width: AppSpacing.md),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (widget.onToggleFavorite != null)
              action(
                ValueKey('live-fav-${channel.key}'),
                widget.favorited ? '取消收藏' : '收藏频道',
                widget.favorited ? Icons.star_rounded : Icons.star_border_rounded,
                widget.onToggleFavorite,
                color: widget.favorited ? p.ink : p.t2,
              ),
            if (widget.onDetails != null)
              action(
                ValueKey('live-channel-details-${channel.key}'),
                '查看 ${channel.name} 的预览与节目单',
                Icons.event_note_rounded,
                widget.onDetails,
              ),
            const SizedBox(width: AppSpacing.xs),
          ],
        ),
      ),
    );
  }
}
