part of 'desktop_video_player.dart';

/// 指针预览与跳过点标签共用滑条的轨道边界。
double _timelineDirection(double fraction, TextDirection direction) =>
    direction == TextDirection.rtl ? 1 - fraction : fraction;

class _TimelineHoverPreview extends StatefulWidget {
  const _TimelineHoverPreview({
    required this.duration,
    required this.formatLabel,
    required this.child,
    this.skipMarks = const [],
    this.adRanges = const [],
    this.visible = true,
    this.thumbnailSource,
    this.onContextMenu,
  });

  final Duration duration;
  final String Function(Duration) formatLabel;
  final Widget child;
  final List<SegmentMark> skipMarks;
  final List<AdTimelineRange> adRanges;
  final bool visible;
  final ValueListenable<TimelineThumbnailSource?>? thumbnailSource;
  final void Function(BuildContext, TapUpDetails, double)? onContextMenu;

  @override
  State<_TimelineHoverPreview> createState() => _TimelineHoverPreviewState();
}

class _TimelineHoverPreviewState extends State<_TimelineHoverPreview> {
  double? _pointerX;

  Rect _rail(RenderBox box) {
    final theme = SliderTheme.of(context);
    return theme.trackShape!.getPreferredRect(
      parentBox: box,
      sliderTheme: theme,
      isEnabled: widget.duration > Duration.zero,
    );
  }

  double _fractionAt(double x, Rect rail) => _timelineDirection(
    ((x - rail.left) / rail.width).clamp(0.0, 1.0),
    Directionality.of(context),
  );

  void _openContextMenu(TapUpDetails details) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final rail = _rail(box);
    if (rail.width > 0) {
      widget.onContextMenu?.call(context, details, _fractionAt(details.localPosition.dx, rail));
    }
  }

  void _move(PointerEvent event) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final rail = _rail(box);
    if (rail.width > 0) {
      setState(() => _pointerX = event.localPosition.dx.clamp(rail.left, rail.right));
    }
  }

  String _hoverLabel(double fraction) {
    final time = widget.formatLabel(Duration(
      microseconds: (widget.duration.inMicroseconds * fraction).round(),
    ));
    final ad = adTimelineLabel(widget.adRanges, fraction);
    return ad == null ? time : '$time · $ad';
  }

  Widget _labelAt(double x, double top, Widget child, {Key? key}) => Positioned(
    key: key,
    left: 0,
    right: 0,
    top: top,
    child: SizedBox(
      height: 0,
      child: CustomSingleChildLayout(
        delegate: _TimelineLabelLayout(x),
        child: IgnorePointer(child: ExcludeSemantics(child: child)),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = SliderTheme.of(context);
    final direction = Directionality.of(context);
    final thumbWidth = theme.thumbShape!.getPreferredSize(true, false).width;
    final overlayWidth = theme.overlayShape!.getPreferredSize(true, false).width;
    final inset = theme.padding != null
        ? 0.0
        : (thumbWidth > overlayWidth ? thumbWidth : overlayWidth) / 2;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapUp: widget.onContextMenu == null ? null : _openContextMenu,
      child: MouseRegion(
        onEnter: _move,
        onHover: _move,
        onExit: (_) => setState(() => _pointerX = null),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final rail = Rect.fromLTRB(inset, 0, constraints.maxWidth - inset, 0);
            final pointerX = _pointerX;
            final hovered = widget.visible && pointerX != null &&
                rail.width > 0 && widget.duration > Duration.zero;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                widget.child,
                for (final mark in widget.skipMarks)
                  _labelAt(
                    rail.left + rail.width * _timelineDirection(mark.start, direction),
                    4,
                    Text(
                      mark.id == 'local-intro' ? '片头' : '片尾',
                      key: ValueKey('player-timeline-label-${mark.id}'),
                      style: TextStyle(
                        color: context.isGlass ? PlayerGlass.muted : AppPalette.dark.t2,
                        fontSize: AppType.caption,
                        height: 1.5,
                      ),
                      maxLines: 1,
                    ),
                  ),
                if (hovered) ...[
                  Positioned(
                    left: pointerX - 1,
                    top: 0,
                    bottom: 0,
                    child: const IgnorePointer(
                      child: Center(
                        child: SizedBox(
                          key: ValueKey('player-timeline-hover-marker'),
                          width: 2,
                          height: 12,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: AppOverlay.foreground,
                              borderRadius: BorderRadius.all(Radius.circular(AppRadii.hairline / 2)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                _labelAt(
                  pointerX ?? rail.left,
                  -2,
                  key: const ValueKey('player-timeline-thumbnail-label'),
                  TimelineThumbnailPreview(
                    source: widget.thumbnailSource,
                    position: hovered
                        ? Duration(microseconds: (widget.duration.inMicroseconds *
                            _fractionAt(pointerX, rail)).round().clamp(
                              0, widget.duration.inMicroseconds - 1))
                        : null,
                    child: Container(
                      key: const ValueKey('player-timeline-hover-time'),
                      constraints: const BoxConstraints(minHeight: 28),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: context.isGlass
                          ? PlayerGlass.lens(radius: 17, tint: const Color(0xF012151C))
                          : BoxDecoration(
                        color: AppOverlay.foreground,
                        borderRadius: BorderRadius.circular(AppRadii.xs),
                        boxShadow: AppShadows.level2(Brightness.dark),
                      ),
                      child: Align(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: Text(
                          hovered ? _hoverLabel(_fractionAt(pointerX, rail)) : '',
                          style: TextStyle(
                            color: context.isGlass ? PlayerGlass.text : AppOverlay.ink,
                            fontSize: AppType.caption,
                            fontWeight: FontWeight.w600,
                            fontFeatures: AppType.numbers,
                          ),
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 按实际文字宽度定位，边缘标签保持在时间轴范围内。
class _TimelineLabelLayout extends SingleChildLayoutDelegate {
  const _TimelineLabelLayout(this.pointerX);

  final double pointerX;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: constraints.maxWidth);

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    (pointerX - childSize.width / 2).clamp(0.0, size.width - childSize.width),
    -childSize.height,
  );

  @override
  bool shouldRelayout(_TimelineLabelLayout oldDelegate) => pointerX != oldDelegate.pointerX;
}
