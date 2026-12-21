import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_appearance.dart';
import '../../theme/app_input_density.dart';
import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import '../../theme/app_tokens.dart';
import 'focus_ring.dart';
import 'artwork_title_bar_style.dart';
import 'home_search_bar_host.dart' show TitleBarControlScope;

class NetflixTitleSearchBar extends StatelessWidget {
  const NetflixTitleSearchBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onSearch,
    required this.onClear,
    this.isBusy = false,
    this.isAggregate = true,
    this.hint,
    this.adaptive = false,
    this.enabled = true,
    this.overArtwork = false,
    this.artworkSample,
    this.suggestionShortcuts = const {},
  });
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onSearch;
  final VoidCallback onClear;
  final bool isBusy, isAggregate, adaptive, enabled, overArtwork;
  final String? hint;
  final Color? artworkSample;
  final Map<ShortcutActivator, VoidCallback> suggestionShortcuts;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => ListenableBuilder(
      listenable: Listenable.merge([controller, focusNode]),
      builder: (context, _) {
        final p = context.palette;
        final classic = AppAppearance.of(context).isClassic;
        final available = enabled && TitleBarControlScope.enabledOf(context);
        final focused = available && focusNode.hasFocus;
        final radius = Theme.of(context).platform == TargetPlatform.macOS
            ? AppRadii.sm
            : AppRadii.pill;
        final fill = overArtwork
            ? AppOverlay.fill
            : classic
            ? Theme.of(context).brightness == Brightness.dark
                  ? const Color(0x14FFFFFF)
                  : p.raised
            : p.s2;
        return ArtworkForeground(
          active: overArtwork,
          sample: artworkSample,
          builder: (context, ink) {
            final foreground = ink?.foreground ?? p.t1;
            final focusColor = ink?.isArtwork == true ? ink!.foreground : p.ink;
            final glass = context.isGlass;
            final w = MediaQuery.sizeOf(context).width;
            final style = TextStyle(
              color: available ? foreground : foreground.withValues(alpha: .38),
              shadows: ink?.shadows,
              fontSize: glass
                  ? GlassTokens.captionSearchFont(w)
                  : AppType.label,
              height: 1.2,
              leadingDistribution: TextLeadingDistribution.even,
            );
            final shortHint =
                glass &&
                constraints.maxWidth <
                    GlassTokens.searchWidthFor(
                      w,
                      MediaQuery.textScalerOf(context),
                      7,
                    );
            final field = AnimatedContainer(
              key: ValueKey(
                classic ? 'classic-title-search-field' : 'title-search-capsule',
              ),
              duration: Duration.zero,
              width: constraints.hasBoundedWidth ? constraints.maxWidth : 420,
              height: glass ? GlassTokens.capsuleHeight(w) : 32,
              decoration: BoxDecoration(
                color: glass ? Colors.transparent : fill,
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: focused
                      ? focusColor
                      : glass
                      ? Colors.transparent
                      : overArtwork
                      ? AppOverlay.line
                      : p.ctl,
                ),
                boxShadow: focused
                    ? [
                        BoxShadow(
                          color: focusColor.withValues(alpha: .28),
                          spreadRadius: 3,
                        ),
                      ]
                    : null,
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: glass && constraints.maxWidth >= 185 ? 36 : 32,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: available ? focusNode.requestFocus : null,
                      child: Icon(
                        Icons.search_rounded,
                        size: glass ? 18 : 16,
                        color: style.color,
                        shadows: ink?.shadows,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SizedBox(
                      height: glass ? 34 : 30,
                      child: CallbackShortcuts(
                        bindings: available
                            ? {
                                const SingleActivator(
                                  LogicalKeyboardKey.escape,
                                ): focusNode.unfocus,
                                ...suggestionShortcuts,
                              }
                            : const {},
                        child: AppInputDensity(
                          // Let InputDecorator measure its line before centering
                          // it in the fixed capsule; a tight field aligns its
                          // smaller decoration at the top on desktop Flutter.
                          child: Center(
                            child: TextField(
                              controller: controller,
                              focusNode: focusNode,
                              enabled: available,
                              style: style,
                              cursorColor: foreground,
                              strutStyle: const StrutStyle(
                                fontSize: AppType.label,
                                height: 1.2,
                                forceStrutHeight: true,
                                leadingDistribution:
                                    TextLeadingDistribution.even,
                              ),
                              textAlignVertical: TextAlignVertical.center,
                              maxLines: 1,
                              decoration: InputDecoration(
                                isDense: true,
                                filled: false,
                                hintText:
                                    hint ??
                                    (shortHint
                                        ? (isAggregate ? '全网搜索' : '站内搜索')
                                        : (isAggregate
                                              ? '搜索全网影片…'
                                              : '搜索当前站源…')),
                                hintStyle: style,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                disabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                contentPadding: EdgeInsets.zero,
                              ),
                              onSubmitted: available ? onSearch : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Reserve both actions so typing never moves or narrows the field.
                  if (glass &&
                      controller.text.isEmpty &&
                      !isBusy &&
                      available &&
                      !shortHint &&
                      Theme.of(context).platform == TargetPlatform.windows)
                    SizedBox(
                      width: 52,
                      child: GestureDetector(
                        onTap: focusNode.requestFocus,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: foreground.withValues(alpha: .10),
                              borderRadius: BorderRadius.circular(AppRadii.xs),
                              border: Border.all(
                                color: foreground.withValues(alpha: .28),
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Ctrl K',
                                style: style.copyWith(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  else ...[
                    SizedBox(
                      width: 26,
                      child: Visibility(
                        visible: controller.text.isNotEmpty,
                        maintainSize: true,
                        maintainAnimation: true,
                        maintainState: true,
                        child: _SearchAction(
                          label: '清空搜索',
                          icon: Icons.close_rounded,
                          onTap: available ? onClear : null,
                          ink: ink,
                          color: style.color!,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 26,
                      child: isBusy
                          ? Center(
                              child: SizedBox.square(
                                dimension: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: foreground,
                                  semanticsLabel: '正在搜索',
                                ),
                              ),
                            )
                          : _SearchAction(
                              label: '执行搜索',
                              icon: Icons.arrow_forward_rounded,
                              onTap:
                                  available && controller.text.trim().isNotEmpty
                                  ? () => onSearch(controller.text)
                                  : null,
                              ink: ink,
                              color: style.color!,
                            ),
                    ),
                  ],
                  const SizedBox(width: 4),
                ],
              ),
            );
            return glass
                ? LiquidGlass(
                    artwork: ink?.isArtwork ?? overArtwork,
                    child: field,
                  )
                : field;
          },
        );
      },
    ),
  );
}

class _SearchAction extends StatelessWidget {
  const _SearchAction({
    required this.label,
    required this.icon,
    required this.onTap,
    required this.ink,
    required this.color,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final ArtworkTitleBarStyle? ink;
  final Color color;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 26,
    child: FocusOutline(
      radius: AppRadii.pill,
      color: ink?.foreground,
      child: IconButton(
        tooltip: label,
        onPressed: onTap,
        padding: EdgeInsets.zero,
        icon: Icon(
          icon,
          size: 15,
          color: onTap == null ? color.withValues(alpha: .38) : color,
          shadows: ink?.shadows,
        ),
      ),
    ),
  );
}
