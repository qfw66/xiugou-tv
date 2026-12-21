import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';

class EmbyPosterTags extends StatelessWidget {
  const EmbyPosterTags({
    super.key,
    required this.showSource,
    required this.played,
  });
  final bool showSource, played;

  @override
  Widget build(BuildContext context) {
    if (!showSource && !played) return const SizedBox.shrink();
    return IgnorePointer(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showSource) const EmbyTag(),
          if (showSource && played) const SizedBox(height: 3),
          if (played) const _PosterLabel('已看', checked: true),
        ],
      ),
    );
  }
}

class EmbyTag extends StatelessWidget {
  const EmbyTag({super.key});
  @override
  Widget build(BuildContext context) => const _PosterLabel('Emby');
}

class EmbyFavoriteBadge extends StatelessWidget {
  const EmbyFavoriteBadge({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Semantics(
      label: '已收藏',
      child: const DecoratedBox(
        key: ValueKey('emby-favorite-badge'),
        decoration: BoxDecoration(
          color: AppOverlay.chip,
          shape: BoxShape.circle,
        ),
        child: Padding(
          padding: EdgeInsets.all(4),
          child: Icon(
            Icons.favorite_rounded,
            size: 12,
            color: Color(0xFFFB7185),
          ),
        ),
      ),
    ),
  );
}

class _PosterLabel extends StatelessWidget {
  const _PosterLabel(this.label, {this.checked = false});
  final String label;
  final bool checked;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: checked ? const Color(0xF0146152) : AppOverlay.chip,
      borderRadius: const BorderRadius.all(Radius.circular(AppRadii.xs)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          if (checked)
            const Icon(
              Icons.check_rounded,
              size: 11,
              color: AppOverlay.foreground,
            ),
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            style: const TextStyle(
              fontSize: AppType.caption,
              height: 1.25,
              color: AppOverlay.foreground,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    ),
  );
}
