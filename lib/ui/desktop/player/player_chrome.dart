part of 'desktop_video_player.dart';

ButtonStyle _playerIconStyle(
  Size size, {
  bool selected = false,
  bool square = false,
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
      foregroundColor: selected ? AppPalette.dark.ink : AppOverlay.foreground,
      disabledForegroundColor: AppOverlay.foreground.withValues(alpha: .38),
      hoverColor: Colors.transparent,
    ).copyWith(
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.hovered) &&
            !states.contains(WidgetState.disabled)) {
          return hoverFill ??
              (selected ? AppOverlay.fillHover : AppOverlay.fill);
        }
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
  });

  static const double height = 52;
  final String title, backTooltip;
  final Widget facts;
  final VoidCallback? onBack;
  final Key? backKey;
  final Widget? mode;
  final Widget? liveSource;
  final DesktopWindowManager? windowManager;

  @override
  Widget build(BuildContext context) {
    final window = windowManager;
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Row(
        spacing: 8,
        children: [
          if (onBack != null)
            FocusOutline(
              radius: AppRadii.pill,
              color: AppPalette.dark.ink,
              child: IconButton(
                key: backKey,
                tooltip: backTooltip,
                onPressed: onBack,
                style: _playerIconStyle(const Size.square(36)),
                icon: Icon(
                  mac ? Icons.chevron_left_rounded : Icons.arrow_back_rounded,
                  size: 18,
                ),
              ),
            ),
          Expanded(
            child: GestureDetector(
              key: const ValueKey('player-drag-region'),
              behavior: HitTestBehavior.opaque,
              onPanStart: window == null || mac
                  ? null
                  : (_) => window.startDragging(),
              child: Center(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  spacing: 12,
                  children: [
                    if (title.isNotEmpty)
                      Flexible(
                        flex: 3,
                        child: Text(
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
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _windowButton(
                  'minimize',
                  '最小化窗口',
                  Icons.remove_rounded,
                  window.minimize,
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: window.isMaximizedNotifier,
                  builder: (_, maximized, _) => _windowButton(
                    'maximize',
                    maximized ? '还原窗口' : '最大化窗口',
                    maximized
                        ? Icons.filter_none_rounded
                        : Icons.crop_square_rounded,
                    window.toggleMaximize,
                  ),
                ),
                _windowButton(
                  'close',
                  '关闭窗口',
                  Icons.close_rounded,
                  window.onWindowClose,
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _windowButton(
    String name,
    String tooltip,
    IconData icon,
    VoidCallback action,
  ) => IconButton(
    key: ValueKey('player-window-$name'),
    tooltip: tooltip,
    style: _playerIconStyle(
      const Size(46, height),
      square: true,
      hoverFill: name == 'close' ? AppPalette.dark.live : null,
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
    return Theme(
      data: _playerDarkTheme,
      child: Material(
        type: MaterialType.transparency,
        child: FocusOutline(
          radius: AppRadii.pill,
          color: AppPalette.dark.ink,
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
            color: AppPalette.dark.s2,
            constraints: const BoxConstraints(
              minWidth: 232,
              maxWidth: 300,
              maxHeight: 420,
            ),
            itemBuilder: (_) => [
              for (final option in nav.options)
                PopupMenuItem<LiveSourceOption>(
                  enabled: !option.current,
                  value: option,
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
                            ),
                            if (option.subtitle.isNotEmpty)
                              Text(
                                option.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: AppType.caption,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (option.current)
                        const Icon(Icons.check_rounded, size: 18),
                    ],
                  ),
                ),
              if (nav.onManage != null) ...[
                if (nav.options.isNotEmpty) const PopupMenuDivider(),
                PopupMenuItem<LiveSourceOption>(
                  onTap: nav.onManage,
                  child: const Text('管理直播源…'),
                ),
              ],
            ],
            child: Ink(
              width: 176,
              height: 34,
              decoration: const ShapeDecoration(
                color: AppOverlay.chip,
                shape: StadiumBorder(),
              ),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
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
      builder: (_, alpha, _) {
        if (alpha == 0) return const SizedBox.expand();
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
            fontFamily: AppType.monoFamily,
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
