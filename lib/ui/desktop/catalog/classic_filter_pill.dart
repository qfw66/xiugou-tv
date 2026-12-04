import 'package:flutter/material.dart';

import '../../theme/app_appearance.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../widgets/focus_ring.dart';

/// The filled v1.2.0 category and search-site capsule.
class ClassicFilterPill extends StatefulWidget {
  const ClassicFilterPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  State<ClassicFilterPill> createState() => _ClassicFilterPillState();
}

class _ClassicFilterPillState extends State<ClassicFilterPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final selected = widget.selected;
    final onAccent = Theme.of(context).colorScheme.onPrimary;
    final text = selected
        ? onAccent
        : _hovered
        ? p.textTitle
        : p.textBody;
    const radius = BorderRadius.all(Radius.circular(AppRadii.pill));
    return FocusRing(
      onTap: widget.onTap,
      semanticLabel: widget.label,
      borderRadius: radius,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          excludeFromSemantics: true,
          child: AnimatedContainer(
            duration: AppMotion.durationOf(
              context,
              _hovered ? AppMotion.enter : ClassicTokens.motionExit,
            ),
            curve: ClassicTokens.ease,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: BoxDecoration(
              color: selected
                  ? p.accent
                  : _hovered
                  ? p.accentWash
                  : p.card,
              borderRadius: radius,
              border: Border.all(
                color: selected
                    ? p.accentInk.withValues(alpha: .60)
                    : _hovered
                    ? p.accentInk.withValues(alpha: .35)
                    : context.glassBorder,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: p.accentInk.withValues(alpha: .20),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: text,
                      fontSize: ClassicTokens.body,
                      fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                    ),
                  ),
                ),
                if (widget.count case final count?) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? onAccent.withValues(alpha: .18)
                          : p.border,
                      borderRadius: radius,
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        color: selected ? onAccent : p.textDim,
                        fontSize: ClassicTokens.body,
                        fontWeight: FontWeight.bold,
                        fontFeatures: AppType.numbers,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
