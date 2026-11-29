part of 'desktop_config_source_menu.dart';

class _SourceCapsule extends StatelessWidget {
  const _SourceCapsule({
    required this.host,
    required this.configName,
    required this.expanded,
    required this.onOpen,
  });

  final DesktopConfigSourceMenu host;
  final String configName;
  final bool expanded;
  final ValueChanged<BuildContext> onOpen;

  @override
  Widget build(BuildContext context) {
    final site = host._siteLabel;
    final narrowWindow = MediaQuery.sizeOf(context).width <= 960;
    final description = [
      '主配置：$configName',
      if (site != null) '点播站源：$site',
      if (host.busy) '正在切换' else if (host.playbackActive) '播放中不可切换',
    ].join('，');
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow =
            narrowWindow ||
            constraints.maxWidth <= DesktopConfigSourceMenu.narrowCapsuleWidth;
        final preferredWidth = !host._unified
            ? DesktopConfigSourceMenu.labelWidth
            : narrow
            ? DesktopConfigSourceMenu.narrowCapsuleWidth
            : DesktopConfigSourceMenu.capsuleWidth;
        final width = math.min(constraints.maxWidth, preferredWidth);
        final content = _contents(
          AppPalette.of(context),
          site: site,
          narrow: narrow,
          iconOnly: width <= DesktopConfigSourceMenu.compactWidth,
        );
        return Align(
          alignment: Alignment.centerLeft,
          widthFactor: 1,
          heightFactor: 1,
          child: SizedBox(
            width: width,
            height: DesktopConfigSourceMenu.capsuleHeight,
            child: Builder(
              builder: (trigger) => _button(trigger, description, content),
            ),
          ),
        );
      },
    );
  }

  Widget _button(BuildContext context, String description, Widget content) {
    final palette = AppPalette.of(context);
    final open = host.busy ? null : () => onOpen(context);
    const radius = BorderRadius.all(Radius.circular(AppRadii.pill));
    final surface = Material(
      color: expanded
          ? palette.wash
          : host.overArtwork
          ? AppOverlay.fill
          : Colors.transparent,
      animationDuration: Duration.zero,
      shape: StadiumBorder(
        side: BorderSide(
          color: expanded
              ? palette.ink
              : host.overArtwork
              ? AppOverlay.line
              : palette.lineStrong,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        canRequestFocus: false,
        onTap: open,
        hoverDuration: Duration.zero,
        hoverColor: host.overArtwork ? AppOverlay.fillHover : palette.hover,
        customBorder: const StadiumBorder(),
        child: content,
      ),
    );
    return Semantics(
      button: true,
      enabled: !host.busy,
      expanded: expanded,
      label: host._unified ? description : null,
      child: Tooltip(
        message: description,
        excludeFromSemantics: host._unified,
        child: FocusRing(
          onTap: open,
          borderRadius: radius,
          child: SizedBox.expand(child: surface),
        ),
      ),
    );
  }

  Widget _contents(
    AppPalette palette, {
    required String? site,
    required bool narrow,
    required bool iconOnly,
  }) {
    Widget label(String name, Color color) => Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: AppType.label,
        fontWeight: FontWeight.w500,
        color: color,
      ),
    );
    final text = site != null && !narrow
        ? Row(
            children: [
              Flexible(child: label(configName, palette.t1)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: label('·', palette.t3),
              ),
              Flexible(child: label(site, palette.t2)),
            ],
          )
        : label(site ?? configName, palette.t2);
    return ExcludeSemantics(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: iconOnly ? 0 : 10),
        child: Row(
          mainAxisAlignment: iconOnly
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          children: [
            if (site != null)
              SiteSourceIcon(iconUrl: host.siteIcon, headers: host.siteHeaders)
            else
              Icon(Icons.layers_outlined, size: 16, color: palette.t2),
            if (!iconOnly) ...[
              const SizedBox(width: 6),
              Expanded(child: text),
              const SizedBox(width: 2),
              Icon(Icons.expand_more_rounded, size: 14, color: palette.t3),
            ],
          ],
        ),
      ),
    );
  }
}
