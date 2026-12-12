import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app.dart'
    show configRepositoryProvider, detachedPlaybackSummaryProvider;
import '../../../core/player/models/player_state.dart' show PlaybackStatus;
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';

final _markerConfigChangesProvider = StreamProvider.autoDispose<String?>((ref) {
  final repository = ref.watch(configRepositoryProvider);
  return repository.configLoadedStream.map(
    (_) => repository.currentConfigIdentity,
  );
});

/// A title-leading marker for the matching detached playback session.
class PlayingMarker extends StatelessWidget {
  const PlayingMarker({super.key, this.configIdentity, required this.siteKey, required this.vodId});

  final String? configIdentity;

  final String? siteKey;
  final String vodId;

  @override
  Widget build(BuildContext context) {
    // Keep the reusable cards usable in standalone previews without app state.
    if (context
            .dependOnInheritedWidgetOfExactType<UncontrolledProviderScope>() ==
        null) {
      return const SizedBox.shrink();
    }
    return Consumer(
      builder: (context, ref, _) {
        if (!ref.watch(detachedPlaybackSummaryProvider.select((windows) => windows.active))) {
          return const SizedBox.shrink();
        }
        ref.watch(_markerConfigChangesProvider);
        final config = configIdentity ?? ref.watch(configRepositoryProvider).currentConfigIdentity;
        final status = ref.watch(detachedPlaybackSummaryProvider.select(
          (windows) => windows.matching(config, siteKey, vodId)?.status,
        ));
        final label = switch (status) {
          PlaybackStatus.playing => '正在播放',
          PlaybackStatus.paused => '已暂停',
          PlaybackStatus.buffering => '正在缓冲',
          _ => null,
        };
        if (label == null) return const SizedBox.shrink();

        final animate =
            status == PlaybackStatus.playing &&
            !AppMotion.reduced(context);
        final asset = animate
            ? 'assets/icons/playing.gif'
            : 'assets/icons/playing_static.png';
        return Semantics(
          label: label,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: AppSpacing.xs),
            child: Image.asset(
              asset,
              key: ValueKey(asset),
              width: 14,
              height: 14,
              color: context.palette.accentInk,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            ),
          ),
        );
      },
    );
  }
}
