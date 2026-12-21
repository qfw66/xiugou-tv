import 'package:flutter/material.dart';

import '../../../core/player/playback_cache.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import 'player_glass.dart';
import 'segment_panel.dart';

/// Passive two-pixel progress track with trusted ads above cache and playhead.
class PlayerMiniProgressTrack extends StatelessWidget {
  const PlayerMiniProgressTrack({
    super.key,
    required this.position,
    required this.duration,
    required this.cachedRanges,
    this.adRanges = const [],
    this.hoverFraction,
    this.completed = false,
    this.alpha = 1,
  });

  static const double trackHeight = 2;
  final double? hoverFraction;
  final Duration position;
  final Duration duration;
  final List<PlaybackCacheRange> cachedRanges;
  final List<AdTimelineRange> adRanges;
  final bool completed;
  final double alpha;

  @override
  Widget build(BuildContext context) {
    final durationUs = duration.inMicroseconds;
    if (durationUs <= 0) return const SizedBox.shrink();
    final played = position.inMicroseconds.clamp(0, durationUs) / durationUs;
    final ranges = visiblePlaybackCacheRanges(
      cachedRanges,
      duration: duration,
      completed: completed,
    );
    final label = adTimelineLabel(adRanges, hoverFraction);
    return IgnorePointer(
      child: SizedBox(
        height: trackHeight,
        child: LayoutBuilder(
          builder: (context, constraints) => Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              ColoredBox(
                key: const ValueKey('mini-progress-unbuffered'),
                color: AppPalette.dark.lineStrong.withValues(alpha: alpha),
              ),
              for (final range in ranges)
                Positioned(
                  left:
                      constraints.maxWidth *
                      range.start.inMicroseconds /
                      durationUs,
                  width:
                      constraints.maxWidth *
                      (range.end - range.start).inMicroseconds /
                      durationUs,
                  top: 0,
                  bottom: 0,
                  child: ColoredBox(
                    key: ValueKey((
                      'mini-progress-cached',
                      range.start,
                      range.end,
                    )),
                    color: AppPalette.dark.t3.withValues(alpha: alpha),
                  ),
                ),
              Positioned(
                left: 0,
                width: constraints.maxWidth * played,
                top: 0,
                bottom: 0,
                child: ColoredBox(
                  key: const ValueKey('mini-progress-played'),
                  color: (context.isGlass ? PlayerGlass.mint : AppPalette.dark.ink).withValues(alpha: alpha),
                ),
              ),
              for (final ad in adRanges)
                Positioned(
                  left: constraints.maxWidth * ad.start,
                  width: constraints.maxWidth * (ad.end - ad.start),
                  top: 0,
                  bottom: 0,
                  child: ColoredBox(
                    color: (context.isGlass ? const Color(0xFFFFC568) : SegmentColors.ad).withValues(alpha: alpha),
                  ),
                ),
              if (label != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: trackHeight + 4,
                  child: Align(
                    alignment: Alignment(2 * hoverFraction! - 1, 0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppOverlay.foreground,
                        borderRadius: BorderRadius.circular(AppRadii.xs),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Text(
                          label,
                          style: const TextStyle(
                            color: AppOverlay.ink,
                            fontSize: AppType.caption,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
