part of 'desktop_video_player.dart';

double _glassEdge(double width) => width <= 780
    ? 9
    : width <= 980 ? 12 : (width * .015).clamp(14.0, 28.0);

/// Decorate behind the two existing overlays. The rail, tooltip overlay and
/// transport keep their full hit boxes, even at the rounded corners.
class _PlayerTransport extends StatelessWidget {
  const _PlayerTransport({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!context.isGlass) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.xl, 0, AppSpacing.xl, AppSpacing.md),
        child: child,
      );
    }
    return LayoutBuilder(builder: (context, bounds) {
      final width = bounds.maxWidth;
      final edge = _glassEdge(width);
      final inset = width <= 780 ? 9.0 : width <= 980 ? 12.0 : 18.0;
      return Padding(
        padding: EdgeInsets.fromLTRB(edge, 0, edge, edge),
        child: DecoratedBox(
          decoration: PlayerGlass.lens(
            radius: width <= 780 ? 20 : width <= 980 ? 21 : 26,
            tint: const Color(0x9C0E1621),
            shadow: false,
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(inset, width <= 780 ? 3 : 6, inset,
                width <= 780 ? 8 : width <= 980 ? 10 : 12),
            child: child,
          ),
        ),
      );
    });
  }
}

class _GlassDanmakuIcon extends StatelessWidget {
  const _GlassDanmakuIcon({required this.enabled});
  final bool enabled;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Flexible(child: FittedBox(child: Text('弹', style: TextStyle(
          color: PlayerGlass.text, fontSize: 15, fontWeight: FontWeight.w600,
        )))),
        const SizedBox(width: 2),
        Container(
          width: 19,
          height: 12,
          padding: const EdgeInsets.all(2),
          alignment: enabled ? Alignment.centerRight : Alignment.centerLeft,
          decoration: BoxDecoration(
            color: enabled ? PlayerGlass.mint : PlayerGlass.track,
            borderRadius: BorderRadius.circular(9),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: enabled ? const Color(0xFF15323A) : Colors.white,
              shape: BoxShape.circle,
            ),
            child: const SizedBox.square(dimension: 8),
          ),
        ),
      ],
    ),
  );
}

ButtonStyle _playerIconStyle(
  Size size, {
  bool selected = false,
  bool square = false,
  bool glass = false,
  bool primary = false,
  Color? hoverFill,
}) =>
    IconButton.styleFrom(
      fixedSize: size,
      minimumSize: size,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.standard,
      animationDuration: AppMotion.hover,
      shape: square ? const RoundedRectangleBorder() : const StadiumBorder(),
      foregroundColor: glass
          ? (primary ? const Color(0xFF14222E) : selected ? PlayerGlass.selectedText : PlayerGlass.text)
          : selected ? AppPalette.dark.ink : AppOverlay.foreground,
      disabledForegroundColor: AppOverlay.foreground.withValues(alpha: .38),
      hoverColor: Colors.transparent,
    ).copyWith(
      backgroundBuilder: glass && (primary || selected)
          ? (context, states, child) => DecoratedBox(
              decoration: primary ? PlayerGlass.play : PlayerGlass.chip(selected: true),
              child: child,
            )
          : null,
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.hovered) &&
            !states.contains(WidgetState.disabled)) {
          if (glass) return hoverFill ?? PlayerGlass.hover;
          return hoverFill ??
              (selected ? AppOverlay.fillHover : AppOverlay.fill);
        }
        if (glass) return Colors.transparent;
        return selected ? AppPalette.dark.wash : Colors.transparent;
      }),
    );

class _PlayerTopBar extends StatelessWidget {
  const _PlayerTopBar({
    super.key,
    required this.title,
    required this.backTooltip,
    required this.facts,
    this.onBack,
    this.backKey,
    this.mode,
    this.liveSource,
    this.windowManager,
    this.onTogglePin,
  });

  static const double height = 52;
  final String title, backTooltip;
  final Widget facts;
  final VoidCallback? onBack, onTogglePin;
  final Key? backKey;
  final Widget? mode;
  final Widget? liveSource;
  final DesktopWindowManager? windowManager;

  @override
  Widget build(BuildContext context) {
    final window = windowManager;
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    final glass = context.isGlass;
    final width = MediaQuery.sizeOf(context).width;
    Widget lens(Widget child, {bool windows = false}) {
      if (!glass) return child;
      return Stack(
        children: [
          Positioned.fill(
            top: windows ? 9 : 0,
            bottom: windows ? 9 : 0,
            child: IgnorePointer(
              child: DecoratedBox(decoration: PlayerGlass.lens(tint: PlayerGlass.header)),
            ),
          ),
          child,
        ],
      );
    }
    return Padding(
      padding: glass ? EdgeInsets.symmetric(horizontal: _glassEdge(width)) : const EdgeInsets.only(left: 12),
      child: Row(
        spacing: glass && width <= 780 ? 5 : 8,
        children: [
          if (onBack != null)
            lens(FocusOutline(
              radius: AppRadii.pill,
              color: glass ? PlayerGlass.mint : AppPalette.dark.ink,
              child: IconButton(
                key: backKey,
                tooltip: backTooltip,
                onPressed: onBack,
                style: _playerIconStyle(const Size.square(36), glass: glass),
                icon: Icon(
                  mac ? Icons.chevron_left_rounded : Icons.arrow_back_rounded,
                  size: 18,
                ),
              ),
            )),
          Expanded(
            child: GestureDetector(
              key: const ValueKey('player-drag-region'),
              behavior: HitTestBehavior.opaque,
              onPanStart: window == null || mac
                  ? null
                  : (_) => window.startDragging(),
              child: Align(
                alignment: glass ? Alignment.centerLeft : Alignment.center,
                child: glass && width <= 980
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (title.isNotEmpty)
                            Flexible(child: _glassTitle(width <= 560 ? 13 : 15)),
                          Flexible(child: facts),
                        ],
                      )
                    : Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  spacing: 12,
                  children: [
                    if (title.isNotEmpty)
                      Flexible(
                        flex: 3,
                        child: glass ? _glassTitle(17) : Text(
                          title,
                          style: const TextStyle(
                            color: AppOverlay.foreground,
                            fontSize: AppType.title,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    Flexible(flex: 2, child: facts),
                  ],
                ),
              ),
            ),
          ),
          if (mode case final mode?) mode,
          if (liveSource case final source?) source,
          if (mac) const SizedBox(width: 4),
          if (window != null && !mac)
            lens(Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onTogglePin != null)
                  ValueListenableBuilder<bool>(
                    valueListenable: window.isAlwaysOnTopNotifier,
                    builder: (_, pinned, _) => _windowButton(
                      context,
                      'pin',
                      pinned ? '取消置顶' : '窗口置顶',
                      pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                      onTogglePin!,
                      key: const ValueKey('player-pin'),
                      selected: pinned,
                    ),
                  ),
                _windowButton(
                  context,
                  'minimize',
                  '最小化窗口',
                  Icons.remove_rounded,
                  window.minimize,
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: window.isMaximizedNotifier,
                  builder: (_, maximized, _) => _windowButton(
                    context,
                    'maximize',
                    maximized ? '还原窗口' : '最大化窗口',
                    maximized
                        ? Icons.filter_none_rounded
                        : Icons.crop_square_rounded,
                    window.toggleMaximize,
                  ),
                ),
                _windowButton(
                  context,
                  'close',
                  '关闭窗口',
                  Icons.close_rounded,
                  window.onWindowClose,
                ),
              ],
            ), windows: true),
        ],
      ),
    );
  }

  Widget _glassTitle(double size) => Text(
    title,
    style: TextStyle(
      color: PlayerGlass.text,
      fontSize: size,
      fontWeight: FontWeight.w600,
      letterSpacing: .3,
      shadows: const [Shadow(color: Color(0xAA000000), blurRadius: 5, offset: Offset(0, 1))],
    ),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );

  Widget _windowButton(
    BuildContext context,
    String name,
    String tooltip,
    IconData icon,
    VoidCallback action, {
    Key? key,
    bool selected = false,
  }) =>
      IconButton(
        key: key ?? ValueKey('player-window-$name'),
        tooltip: tooltip,
        style: _playerIconStyle(
          context.isGlass
              ? Size(switch (MediaQuery.sizeOf(context).width) {
                  <= 560 => 32,
                  <= 780 => 34,
                  _ => 40,
                }, height)
              : const Size(46, height),
          glass: context.isGlass,
          square: !context.isGlass,
          selected: selected,
          hoverFill: name == 'close'
              ? (context.isGlass ? const Color(0xFFE04454) : AppPalette.dark.live)
              : null,
        ),
        icon: Icon(icon, size: 16),
        onPressed: action,
      );
}

class _PlayerLiveSourceMenu extends StatefulWidget {
  const _PlayerLiveSourceMenu({
    required this.nav,
    required this.onMenuOpenChanged,
  });

  final LiveSourceNav nav;
  final ValueChanged<bool> onMenuOpenChanged;

  @override
  State<_PlayerLiveSourceMenu> createState() => _PlayerLiveSourceMenuState();
}

class _PlayerLiveSourceMenuState extends State<_PlayerLiveSourceMenu> {
  bool _switching = false;

  Future<void> _select(LiveSourceOption option) async {
    widget.onMenuOpenChanged(false);
    if (option.current || _switching) return;
    setState(() => _switching = true);
    try {
      await widget.nav.onSelect(option);
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nav = widget.nav;
    final label = _switching ? '切换中…' : nav.label;
    final glass = context.isGlass;
    final width = MediaQuery.sizeOf(context).width;
    final compact = glass && width <= 560;
    return Theme(
      data: _playerTheme(context),
      child: Material(
        type: MaterialType.transparency,
        child: FocusOutline(
          radius: AppRadii.pill,
          color: glass ? PlayerGlass.mint : AppPalette.dark.ink,
          child: PopupMenuButton<LiveSourceOption>(
            key: const ValueKey('player-top-live-source'),
            tooltip: '直播源：$label',
            borderRadius: BorderRadius.circular(AppRadii.pill),
            popUpAnimationStyle: AppMotion.reduced(context)
                ? AnimationStyle.noAnimation
                : null,
            enabled:
                !_switching && (nav.options.isNotEmpty || nav.onManage != null),
            onOpened: () => widget.onMenuOpenChanged(true),
            onCanceled: () => widget.onMenuOpenChanged(false),
            onSelected: (option) => unawaited(_select(option)),
            position: PopupMenuPosition.under,
            color: PlayerGlass.popupColor(context),
            surfaceTintColor: Colors.transparent,
            elevation: 8,
            menuPadding: PlayerGlass.popupPadding,
            shape: PlayerGlass.popupShape(context),
            constraints: const BoxConstraints(
              minWidth: 232,
              maxWidth: 300,
              maxHeight: 420,
            ),
            itemBuilder: (_) => [
              for (final option in nav.options)
                PlayerActionMenuItem<LiveSourceOption>(
                  enabled: !option.current,
                  value: option,
                  height: option.subtitle.isNotEmpty ? 46 : 36,
                  child: Row(
                    spacing: AppSpacing.sm,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              option.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: option.current
                                  ? TextStyle(
                                      color: glass
                                          ? PlayerGlass.mint
                                          : AppPalette.dark.ink,
                                      fontWeight: FontWeight.w600,
                                    )
                                  : null,
                            ),
                            if (option.subtitle.isNotEmpty)
                              Text(
                                option.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: AppType.caption,
                                  color: glass
                                      ? PlayerGlass.muted
                                      : AppPalette.dark.t2,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (option.current)
                        Icon(
                          Icons.check_rounded,
                          size: 16,
                          color: glass ? PlayerGlass.mint : AppPalette.dark.ink,
                        ),
                    ],
                  ),
                ),
              if (nav.onManage != null) ...[
                if (nav.options.isNotEmpty) const PopupMenuDivider(),
                PlayerActionMenuItem<LiveSourceOption>(
                  onTap: nav.onManage,
                  child: const Text('管理直播源…'),
                ),
              ],
            ],
            child: Ink(
              width: compact ? 56 : glass && width <= 980 ? 124 : 176,
              height: 34,
              decoration: glass ? PlayerGlass.lens(tint: PlayerGlass.header) : const ShapeDecoration(
                color: AppOverlay.chip,
                shape: StadiumBorder(),
              ),
              padding: EdgeInsets.symmetric(horizontal: compact ? 5 : AppSpacing.sm),
              child: ExcludeSemantics(
                child: IconTheme(
                  data: const IconThemeData(
                    size: 16,
                    color: AppOverlay.foreground,
                  ),
                  child: Row(
                    spacing: AppSpacing.xs,
                    children: [
                      const Icon(Icons.live_tv_rounded),
                      if (!compact)
                      Expanded(
                        child: Text(
                          '直播源 · $label',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppOverlay.foreground,
                            fontSize: AppType.label,
                          ),
                        ),
                      ),
                      const Icon(Icons.expand_more_rounded),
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

class _PlayerChromeShade extends StatelessWidget {
  const _PlayerChromeShade({required this.visible});

  final bool visible;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1.0 : 0.0),
      duration: AppMotion.durationOf(
        context,
        visible ? AppMotion.enter : AppMotion.exit,
      ),
      builder: (context, alpha, _) {
        if (alpha == 0) return const SizedBox.expand();
        if (context.isGlass) {
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, .24, .55, 1],
                colors: [
                  const Color(0xFF02060C).withValues(alpha: .78 * alpha),
                  const Color(0x0002060C),
                  const Color(0x0003080D),
                  const Color(0xFF03080D).withValues(alpha: .74 * alpha),
                ],
              ),
            ),
          );
        }
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0, .22, .66, .82, 1],
              colors: [
                AppOverlay.ink.withValues(alpha: .82 * alpha),
                AppOverlay.ink.withValues(alpha: 0),
                AppOverlay.ink.withValues(alpha: 0),
                AppOverlay.ink.withValues(alpha: .40 * alpha),
                AppOverlay.ink.withValues(alpha: .90 * alpha),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _PlayerMenuLabel extends StatelessWidget {
  const _PlayerMenuLabel(this.label, {this.busy = false});

  final String label;
  final bool busy;

  @override
  Widget build(BuildContext context) => Container(
    height: _controlHitSize,
    constraints: const BoxConstraints(minWidth: _controlHitSize, maxWidth: 120),
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Stack(
      alignment: Alignment.center,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: busy ? AppPalette.dark.t3 : AppOverlay.foreground,
            fontSize: AppType.label,
            fontFamily: context.isGlass ? AppType.family : AppType.monoFamily,
            fontWeight: context.isGlass ? FontWeight.w600 : null,
            fontFamilyFallback: AppType.monoFallback,
            fontFeatures: AppType.numbers,
          ),
        ),
        if (busy)
          const Positioned.fill(
            child: Center(
              child: SizedBox.square(
                dimension: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppOverlay.foreground,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
