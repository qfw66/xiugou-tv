import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_input_density.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import 'focus_ring.dart';

class NetflixTitleSearchBar extends StatelessWidget {
  const NetflixTitleSearchBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onSearch,
    required this.onClear,
    this.isBusy = false,
    this.isAggregate = true,
    this.adaptive = false,
    this.overArtwork = false,
    this.suggestionShortcuts = const {},
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onSearch;
  final VoidCallback onClear;
  final bool isBusy, isAggregate, adaptive, overArtwork;
  final Map<ShortcutActivator, VoidCallback> suggestionShortcuts;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([controller, focusNode]),
    builder: (context, _) {
      final p = context.palette;
      final focused = focusNode.hasFocus;
      final mac = Theme.of(context).platform == TargetPlatform.macOS;
      final radius = mac ? AppRadii.sm : AppRadii.pill;
      final compact = adaptive && MediaQuery.sizeOf(context).width <= 1040;
      final hint = isAggregate ? '搜索全网影片…' : '搜索当前站源…';
      final style = TextStyle(
        color: p.t1,
        fontSize: AppType.label,
        height: 1.2,
        leadingDistribution: TextLeadingDistribution.even,
      );
      final collapsed = compact && !focused && controller.text.isEmpty;
      return AnimatedContainer(
        duration: Duration.zero,
        width: collapsed
            ? 36
            : compact
            ? 160
            : 260,
        height: 32,
        decoration: BoxDecoration(
          color: collapsed
              ? Colors.transparent
              : overArtwork
              ? AppOverlay.fill
              : p.s2,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: focused
                ? p.focus
                : collapsed
                ? Colors.transparent
                : overArtwork
                ? AppOverlay.line
                : p.ctl,
          ),
          boxShadow: focused
              ? [
                  BoxShadow(
                    color: p.focus.withValues(alpha: .28),
                    spreadRadius: 3,
                  ),
                ]
              : null,
        ),
        child: Row(
          children: [
            if (collapsed)
              Expanded(
                child: Tooltip(
                  message: hint,
                  excludeFromSemantics: true,
                  child: MergeSemantics(
                    child: Semantics(
                      label: hint,
                      child: FocusOutline(
                        radius: radius,
                        child: IconButton(
                          iconSize: 18,
                          padding: EdgeInsets.zero,
                          onPressed: focusNode.requestFocus,
                          icon: const Icon(Icons.search_rounded),
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(
                  left: AppSpacing.md,
                  right: AppSpacing.xs,
                ),
                child: Icon(Icons.search_rounded, size: 16, color: p.t3),
              ),
            // Keep the field attached for menu and keyboard focus requests.
            Flexible(
              flex: collapsed ? 0 : 1,
              child: Offstage(
                offstage: collapsed,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.escape):
                          focusNode.unfocus,
                      ...suggestionShortcuts,
                    },
                    child: AppInputDensity(
                      child: TextField(
                        controller: controller,
                        focusNode: focusNode,
                        style: style,
                        strutStyle: const StrutStyle(
                          fontSize: AppType.label,
                          height: 1.2,
                          forceStrutHeight: true,
                          leadingDistribution: TextLeadingDistribution.even,
                        ),
                        textAlignVertical: TextAlignVertical.center,
                        maxLines: 1,
                        decoration: InputDecoration(
                          isDense: true,
                          filled: false,
                          hintText: hint,
                          hintStyle: style.copyWith(color: p.t3),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                        onSubmitted: onSearch,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (!collapsed && controller.text.isNotEmpty) ...[
              _SearchAction(
                label: '清空搜索',
                icon: Icons.close_rounded,
                onTap: onClear,
              ),
              if (isBusy)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                  child: SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: p.ink,
                      semanticsLabel: '正在搜索',
                    ),
                  ),
                )
              else
                _SearchAction(
                  label: '执行搜索',
                  icon: Icons.arrow_forward_rounded,
                  onTap: () => onSearch(controller.text),
                ),
            ] else if (!collapsed && !compact && !mac)
              ExcludeSemantics(
                child: Container(
                  height: 20,
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.s3,
                    borderRadius: BorderRadius.circular(AppRadii.xs),
                    border: Border.all(color: p.lineStrong),
                  ),
                  child: Text(
                    'Ctrl K',
                    style: TextStyle(
                      fontSize: AppType.caption,
                      height: 1,
                      fontWeight: FontWeight.w600,
                      color: p.t2,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _SearchAction extends StatelessWidget {
  const _SearchAction({
    required this.label,
    required this.icon,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 26,
    child: FocusOutline(
      radius: AppRadii.pill,
      child: IconButton(
        tooltip: label,
        onPressed: onTap,
        padding: EdgeInsets.zero,
        icon: Icon(icon, size: 15),
      ),
    ),
  );
}
