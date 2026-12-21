import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import '../../theme/app_tokens.dart';
import 'focus_ring.dart';

/// 胶囊式单选按钮：分类条、搜索站点栏、分类筛选行共用同一套主题、悬停与焦点环。
///
/// [count] 非空时在文字后附数量角标（搜索站点栏用）。
class FilterPill extends StatefulWidget {
  final String label;
  final int? count;
  final IconData? icon, trailingIcon;
  final bool isSelected;
  final VoidCallback onTap;
  final bool subtle, noResults, compact;

  const FilterPill({
    super.key,
    required this.label,
    this.count,
    this.icon,
    this.trailingIcon,
    this.compact = false,
    required this.isSelected,
    required this.onTap,
    this.subtle = false,
    this.noResults = false,
  });

  @override
  State<FilterPill> createState() => _FilterPillState();
}

class _FilterPillState extends State<FilterPill> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isSelected = widget.isSelected;
    final palette = context.palette;

    return Semantics(
      selected: isSelected,
      child: FocusRing(
        onTap: widget.onTap,
        semanticLabel: widget.label,
        borderRadius: const BorderRadius.all(Radius.circular(AppRadii.pill)),
      child: MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          child: CustomPaint(
            foregroundPainter: widget.noResults && !isSelected
                ? _DashedPill(palette.ctl)
                : null,
            child: AnimatedContainer(
              duration: AppMotion.hover,
              curve: AppMotion.ease,
              constraints: const BoxConstraints(minHeight: 32),
              padding: EdgeInsets.symmetric(
                horizontal: widget.subtle || widget.compact ? 12 : 14,
              ),
              decoration: context.isGlass && !widget.noResults &&
                      (!widget.subtle || isSelected || _isHovered)
                  ? GlassTokens.decoration(
                      context,
                      radius: AppRadii.pill,
                      selected: isSelected,
                      tint: _isHovered ? palette.hover : palette.s1,
                    )
                  : BoxDecoration(
                color: isSelected
                    ? palette.wash
                    : _isHovered
                    ? palette.s3
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadii.pill),
                border: Border.all(
                  color: isSelected
                      ? palette.selectionOutline
                      : widget.subtle || widget.noResults
                      ? Colors.transparent
                      : _isHovered
                      ? palette.ctl
                      : palette.lineStrong,
                  width: 1.0,
                ),
              ),
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.icon != null) ...[
                    Icon(
                      widget.icon,
                      size: 15,
                      color: isSelected ? palette.ink : palette.t2,
                    ),
                    const SizedBox(width: 6),
                  ],
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppType.label,
                        fontWeight: FontWeight.w500,
                        color: isSelected
                            ? palette.ink
                            : _isHovered
                            ? palette.textTitle
                            : widget.noResults
                            ? palette.t3
                            : palette.t2,
                      ),
                    ),
                  ),
                  if (widget.count != null) ...[
                    const SizedBox(width: 6),
                    Text(
                      '${widget.count}',
                      style: TextStyle(
                        fontSize: AppType.caption,
                        fontWeight: FontWeight.w500,
                        fontFeatures: AppType.numbers,
                        color: isSelected ? palette.ink : palette.t3,
                      ),
                    ),
                  ],
                  if (widget.trailingIcon != null) ...[
                    const SizedBox(width: 6),
                    Icon(widget.trailingIcon, size: 15, color: palette.t2),
                  ],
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

class _DashedPill extends CustomPainter {
  const _DashedPill(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(.5);
    if (rect.isEmpty) return;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
      );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final metric in path.computeMetrics()) {
      for (var offset = 0.0; offset < metric.length; offset += 7) {
        canvas.drawPath(
          metric.extractPath(
            offset,
            (offset + 4).clamp(0, metric.length).toDouble(),
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_DashedPill oldDelegate) => color != oldDelegate.color;
}
