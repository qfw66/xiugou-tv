import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../widgets/focus_ring.dart';
import 'settings_glass.dart';

class SourceCollectionCard extends StatelessWidget {
  const SourceCollectionCard({
    super.key,
    required this.title,
    required this.toolbar,
    required this.body,
    this.actions = const [],
  });

  final String title;
  final Widget toolbar, body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    if (!context.isGlass) return _content(context);
    final inset = SettingsPane.narrow(context) ? 10.0 : 14.0;
    return DecoratedBox(
      decoration: GlassTokens.decoration(context),
      child: Padding(
        padding: EdgeInsets.fromLTRB(inset, 12, inset, 6),
        child: _content(context),
      ),
    );
  }

  Widget _content(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      toolbar,
      SizedBox(height: context.isGlass ? 9 : 16),
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 8,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: AppType.title,
                  fontWeight: FontWeight.w600,
                  color: context.palette.t1,
                  fontFeatures: AppType.numbers,
                ),
              ),
            ),
            ...actions,
          ],
        ),
      ),
      SizedBox(height: context.isGlass ? 9 : 16),
      body,
    ],
  );
}

class SourceHistoryTable extends StatefulWidget {
  const SourceHistoryTable({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.scrollKey = const ValueKey('config-source-table-scroll'),
    this.config = true,
    this.category,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final Key scrollKey;
  final bool config;
  final String? category;

  @override
  State<SourceHistoryTable> createState() => _SourceHistoryTableState();
}

class _SourceHistoryTableState extends State<SourceHistoryTable> {
  static const _pageSize = 8;
  int _page = 0;

  int get _lastPage =>
      widget.itemCount == 0 ? 0 : (widget.itemCount - 1) ~/ _pageSize;

  @override
  void didUpdateWidget(covariant SourceHistoryTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    _page = widget.category == oldWidget.category
        ? _page.clamp(0, _lastPage)
        : 0;
  }

  Widget _pageControls(BuildContext context, int start, int end) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
    child: Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            '${start + 1}–$end / ${widget.itemCount}',
            semanticsLabel: '第 ${start + 1} 至 $end 条，共 ${widget.itemCount} 条',
            style: TextStyle(
              fontSize: AppType.caption,
              fontFeatures: AppType.numbers,
              color: context.palette.t2,
            ),
          ),
        ),
        SourceIconButton(
          tooltip: '上一页',
          onPressed: _page == 0 ? null : () => setState(() => _page--),
          icon: Icons.chevron_left_rounded,
        ),
        SourceIconButton(
          tooltip: '下一页',
          onPressed: _page == _lastPage ? null : () => setState(() => _page++),
          icon: Icons.chevron_right_rounded,
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final glass = context.isGlass;
    final start = _page * _pageSize;
    final end = (start + _pageSize).clamp(0, widget.itemCount);
    final label = widget.config ? '配置源' : '直播源';
    Widget heading(String text, {bool end = false}) => Semantics(
      header: true,
      child: Text(
        text,
        textAlign: end ? TextAlign.end : TextAlign.start,
        style: TextStyle(
          fontSize: AppType.caption,
          fontWeight: FontWeight.w600,
          color: p.t3,
        ),
      ),
    );
    Widget rule() => Divider(height: 1, thickness: 1, color: p.line);
    return Semantics(
      label: '$label历史',
      container: true,
      child: Material(
        color: glass ? Colors.transparent : p.s1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          side: glass ? BorderSide.none : BorderSide(color: p.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: glass ? EdgeInsets.zero : const EdgeInsets.all(1),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_lastPage > 0) ...[
                _pageControls(context, start, end),
                rule(),
              ],
              if (!glass || !SettingsPane.narrow(context))
              Container(
                decoration: glass
                    ? BoxDecoration(
                        color: GlassTokens.wash(context),
                        borderRadius: BorderRadius.circular(9),
                      )
                    : null,
                padding: glass
                    ? const EdgeInsets.symmetric(horizontal: 6, vertical: 5)
                    : const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 20),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final name = heading('$label / 备注');
                      if (!SourceTableColumns.fits(
                        context,
                        constraints.maxWidth,
                        config: widget.config,
                      )) {
                        return Align(
                          alignment: Alignment.centerLeft,
                          child: name,
                        );
                      }
                      return SourceTableColumns(
                        config: widget.config,
                        leading: const SizedBox.shrink(),
                        name: name,
                        category: heading('分类'),
                        type: widget.config ? heading('类型') : null,
                        status: widget.config ? heading('连通性') : null,
                        actions: heading('操作', end: true),
                      );
                    },
                  ),
                ),
              ),
              if (!glass) rule(),
              Column(
                key: widget.scrollKey,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = start; i < end; i++) ...[
                    if (i != start) rule(),
                    widget.itemBuilder(context, i),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keep the header and rows on the same tracks in both histories.
class SourceTableColumns extends StatelessWidget {
  const SourceTableColumns({
    super.key,
    required this.config,
    required this.leading,
    required this.name,
    required this.category,
    required this.actions,
    this.type,
    this.status,
  });

  final bool config;
  final Widget leading, name, category, actions;
  final Widget? type, status;

  static double scale(BuildContext context) =>
      (MediaQuery.textScalerOf(context).scale(AppType.label) / AppType.label)
          .clamp(1.0, 3.0);

  static bool fits(BuildContext context, double width, {required bool config}) {
    if (context.isGlass && SettingsPane.narrow(context)) return false;
    final extra = scale(context) - 1;
    return width >= (config ? 564 + extra * 255 : 400 + extra * 128);
  }

  @override
  Widget build(BuildContext context) {
    final glass = context.isGlass;
    final gap = SizedBox(width: glass ? (SettingsPane.widthOf(context) <= 905 ? 4 : 8) : 12);
    final factor = scale(context);
    return Row(
      children: [
        SizedBox(width: 64, child: leading),
        gap,
        Expanded(child: name),
        gap,
        if (config && !glass) ...[SizedBox(width: 72 * factor, child: type), gap],
        SizedBox(width: (config ? 64 : 72) * factor, child: category),
        gap,
        if (config && glass) ...[SizedBox(width: 60 * factor, child: type), gap],
        if (config) ...[SizedBox(width: 84 * factor, child: status), gap],
        SizedBox(
          width: (config ? 140 : 148) + (factor - 1) * 48,
          child: actions,
        ),
      ],
    );
  }
}

class SourceTableBadge extends StatelessWidget {
  const SourceTableBadge(
    this.label, {
    super.key,
    this.current = false,
    this.outlined = false,
    this.color,
    this.icon,
  });

  final String label;
  final bool current, outlined;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final foreground = color ?? (current ? p.ink : p.t2);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: current
            ? p.wash
            : outlined
            ? Colors.transparent
            : (context.isGlass ? GlassTokens.wash(context) : p.s2),
        border: context.isGlass ? Border.all(color: p.line) : (outlined ? Border.all(color: p.lineStrong) : null),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon case final glyph?) ...[
            Icon(glyph, size: 12, color: foreground),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppType.caption,
                color: foreground,
                fontFeatures: AppType.numbers,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SourceHistoryEmpty extends StatelessWidget {
  const SourceHistoryEmpty({
    super.key,
    required this.title,
    required this.description,
  });

  final String title, description;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return CustomPaint(
      painter: context.isGlass ? null : _SourceEmptyBorder(p.lineStrong),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          children: [
            SizedBox.square(
              dimension: 72,
              child: Center(
                child: CustomPaint(
                  size: const Size.square(64),
                  painter: _SourceEmptyMark(p.t3),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppType.heading,
                fontWeight: FontWeight.w600,
                color: p.t1,
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Text(
                description,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: AppType.label, color: p.t2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SourceEmptyMark extends CustomPainter {
  const _SourceEmptyMark(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide / 24;
    canvas.save();
    canvas.translate(
      (size.width - unit * 24) / 2,
      (size.height - unit * 24) / 2,
    );
    canvas.scale(unit);
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final outline = Path()
      ..moveTo(7.5, 6.5)
      ..lineTo(16.5, 6.5)
      ..arcToPoint(const Offset(17.5, 7.5), radius: const Radius.circular(1))
      ..lineTo(17.5, 13)
      ..arcToPoint(const Offset(6.5, 13), radius: const Radius.circular(5.5))
      ..lineTo(6.5, 7.5)
      ..arcToPoint(const Offset(7.5, 6.5), radius: const Radius.circular(1))
      ..close()
      ..moveTo(6.5, 7.6)
      ..lineTo(3.4, 6)
      ..lineTo(4.4, 13)
      ..lineTo(6.5, 11.2)
      ..moveTo(17.5, 7.6)
      ..lineTo(20.6, 6)
      ..lineTo(19.6, 13)
      ..lineTo(17.5, 11.2)
      ..moveTo(12, 15.3)
      ..lineTo(12, 16.7);
    canvas.drawPath(outline, pen);
    pen.style = PaintingStyle.fill;
    canvas.drawCircle(const Offset(9.9, 11.3), .8, pen);
    canvas.drawCircle(const Offset(14.1, 11.3), .8, pen);
    canvas.drawPath(
      Path()
        ..moveTo(11, 14)
        ..lineTo(13, 14)
        ..lineTo(12, 15.3)
        ..close(),
      pen,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SourceEmptyMark oldDelegate) =>
      color != oldDelegate.color;
}

class _SourceEmptyBorder extends CustomPainter {
  const _SourceEmptyBorder(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(.5),
          const Radius.circular(AppRadii.md),
        ),
      );
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke;
    final edge = outline.computeMetrics().first;
    for (var i = 0.0; i < edge.length; i += 8) {
      canvas.drawPath(edge.extractPath(i, i + 4), pen);
    }
  }

  @override
  bool shouldRepaint(covariant _SourceEmptyBorder oldDelegate) =>
      color != oldDelegate.color;
}

class SourceIconButton extends StatelessWidget {
  const SourceIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.danger = false,
    this.focusNode,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool danger;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => FocusOutline(
    radius: AppRadii.pill,
    child: IconButton(
      focusNode: focusNode,
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon),
      style: sourceIconStyle(context, danger: danger),
    ),
  );
}

ButtonStyle sourceIconStyle(BuildContext context, {bool danger = false}) {
  final p = context.palette;
  return ButtonStyle(
    animationDuration: Duration.zero,
    minimumSize: const WidgetStatePropertyAll(Size.square(32)),
    fixedSize: const WidgetStatePropertyAll(Size.square(32)),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: const WidgetStatePropertyAll(EdgeInsets.zero),
    iconSize: const WidgetStatePropertyAll(16),
    shape: const WidgetStatePropertyAll(StadiumBorder()),
    foregroundColor: WidgetStateProperty.fromMap({
      WidgetState.disabled: p.t3.withValues(alpha: .55),
      WidgetState.any: danger ? p.danger : p.t2,
    }),
    backgroundColor: WidgetStateProperty.fromMap({
      WidgetState.pressed: p.wash,
      WidgetState.hovered: p.s3,
      WidgetState.any: Colors.transparent,
    }),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
  );
}

ButtonStyle sourceTextActionStyle(
  BuildContext context, {
  bool secondary = false,
}) {
  final p = context.palette;
  return ButtonStyle(
    animationDuration: Duration.zero,
    minimumSize: const WidgetStatePropertyAll(Size(0, 32)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    ),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: const WidgetStatePropertyAll(StadiumBorder()),
    textStyle: WidgetStatePropertyAll(
      context.isGlass
          ? Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w500)
          : const TextStyle(fontSize: AppType.caption, fontWeight: FontWeight.w500),
    ),
    foregroundColor: WidgetStateProperty.fromMap({
      WidgetState.disabled: p.t3.withValues(alpha: .65),
      WidgetState.any: secondary ? p.t1 : p.ink,
    }),
    side: secondary || context.isGlass
        ? WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: states.contains(WidgetState.disabled)
                  ? p.line
                  : p.lineStrong,
            ),
          )
        : null,
    backgroundColor: WidgetStateProperty.fromMap({
      WidgetState.pressed: p.wash,
      WidgetState.hovered: secondary ? p.s3 : p.wash,
      WidgetState.any: context.isGlass ? GlassTokens.wash(context) : (secondary ? p.s2 : Colors.transparent),
    }),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
  );
}

PopupMenuItem<T> sourceMenuItem<T>(
  BuildContext context,
  T value,
  String label, {
  Key? key,
  IconData? icon,
  bool enabled = true,
  bool danger = false,
}) => PopupMenuItem<T>(
  key: key,
  value: value,
  enabled: enabled,
  height: 36,
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: AppSpacing.xs),
  child: Row(
    children: [
      if (icon case final glyph?) ...[
        Icon(
          glyph,
          size: 16,
          color: danger ? context.palette.danger : context.palette.t2,
        ),
        const SizedBox(width: 8),
      ],
      Flexible(
        child: Text(
          label,
          style: TextStyle(
            fontSize: AppType.label,
            color: !enabled
                ? context.palette.t3
                : danger
                ? context.palette.danger
                : context.palette.t1,
          ),
        ),
      ),
    ],
  ),
);
