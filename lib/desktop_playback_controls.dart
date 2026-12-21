part of 'app.dart';

final playbackActionGateProvider = Provider<PlaybackActionGate>(
  (ref) => PlaybackActionGate(),
);

/// Durable intent: asynchronous media listeners can inspect the origin even
/// after a background command finishes. A foreground command publishes anew.
final playbackInteractionOriginProvider =
    StateProvider<PlaybackInteractionOrigin>(
      (ref) => PlaybackInteractionOrigin.foreground,
    );

int beginPlaybackInteraction(WidgetRef ref, PlaybackInteractionOrigin origin) {
  ref.read(playbackInteractionOriginProvider.notifier).state = origin;
  final guard = ref.read(desktopControlsProvider).focusGuard;
  if (origin == PlaybackInteractionOrigin.background) {
    return guard.beginInteraction(origin);
  }
  return guard.revision;
}

bool _desktopPlaybackBusy(WidgetRef ref) =>
    ref.read(pendingPlayProvider) != null ||
    ref.read(playbackIntentProvider) != null ||
    ref.read(liveEntryLoadingProvider) ||
    ref.read(playerRefreshBusyProvider) ||
    ref.read(playerAutoSwitchBusyProvider) ||
    ref.read(playbackSourceChangeProvider) != null ||
    (ref.read(activePlaybackSessionProvider)?.switching ?? false);

Future<PlaybackToggleResult?> togglePlaybackFromUi(WidgetRef ref) async {
  if (_desktopPlaybackBusy(ref)) return null;
  return ref.read(playbackActionGateProvider).run(() async {
    beginPlaybackInteraction(ref, PlaybackInteractionOrigin.foreground);
    return togglePlayback(ref.read(playerEngineProvider));
  });
}

Future<void> _handleDesktopPlaybackAction(
  WidgetRef ref,
  DesktopControlAction action, {
  String? mediaCommand,
}) async {
  if (ref.context.mounted && action != DesktopControlAction.toggleWindow &&
      ref.read(detachedPlaybackClientProvider) == null &&
      ref.read(detachedPlaybackCoordinatorProvider).active) {
    await ref.read(detachedPlaybackCoordinatorProvider).control(action);
    return;
  }
  if (!ref.context.mounted ||
      action == DesktopControlAction.toggleWindow ||
      _desktopPlaybackBusy(ref)) {
    return;
  }
  final engine = ref.read(playerEngineProvider);
  final spec = ref.read(activePlaySpecProvider);
  final session = ref.read(activePlaybackSessionProvider);
  if (spec == null ||
      !identical(engine.currentSpec, spec) ||
      engine.isExternalPlaybackPaused ||
      engine.embeddedSession.value != null ||
      session == null) {
    return;
  }
  try {
    beginPlaybackInteraction(ref, PlaybackInteractionOrigin.background);
    if (action == DesktopControlAction.playPause) {
      await ref.read(playbackActionGateProvider).run(() async {
        if (mediaCommand == 'play') {
          if (engine.status == PlaybackStatus.paused) {
            await engine.resume();
          }
          return null;
        }
        if (mediaCommand == 'pause') {
          if (engine.status == PlaybackStatus.playing) {
            await engine.pause();
          }
          return null;
        }
        return togglePlayback(engine);
      });
      return;
    }
    if (spec.isLive || session.episodes.isEmpty) return;
    final target = switch (action) {
      DesktopControlAction.previousEpisode => session.index - 1,
      DesktopControlAction.nextEpisode => session.index + 1,
      _ => null,
    };
    if (target == null) return;
    final result = await _switchEpisode(
      ref,
      target,
      interactionOrigin: PlaybackInteractionOrigin.background,
    );
    if (!ref.context.mounted) return;
    if (result.error != null) {
      showAppMessage(result.error!, type: AppMessageType.error);
    } else if (result.resumeMatch != null) {
      // Context-free notice only; background dispatch never opens a modal.
      showAppMessage('已从上次播放位置继续', type: AppMessageType.info);
    }
  } catch (_) {
    if (ref.context.mounted) {
      showAppMessage('播放操作失败，请重试', type: AppMessageType.error);
    }
  }
}

final _desktopPlaybackHandlerOwners =
    Expando<_DesktopPlaybackControlsHostState>();

class _DesktopPlaybackControlsHost extends ConsumerStatefulWidget {
  const _DesktopPlaybackControlsHost({this.child = const SizedBox.shrink()});
  final Widget child;

  @override
  ConsumerState<_DesktopPlaybackControlsHost> createState() =>
      _DesktopPlaybackControlsHostState();
}

class _DesktopPlaybackControlsHostState
    extends ConsumerState<_DesktopPlaybackControlsHost> {
  DesktopControlsController? _controller;

  void _unbind() {
    final controller = _controller;
    if (controller != null &&
        identical(_desktopPlaybackHandlerOwners[controller], this)) {
      controller.setActionHandler(null);
      _desktopPlaybackHandlerOwners[controller] = null;
    }
    _controller = null;
  }

  void _bind(DesktopControlsController controller) {
    if (identical(_controller, controller)) return;
    _unbind();
    _controller = controller;
    _desktopPlaybackHandlerOwners[controller] = this;
    controller.setActionHandler(
      (action) async {
        if (!mounted ||
            !identical(_desktopPlaybackHandlerOwners[controller], this)) {
          return;
        }
        await _handleDesktopPlaybackAction(ref, action);
      },
      onMediaCommand: (action, mediaCommand) async {
        if (!mounted ||
            !identical(_desktopPlaybackHandlerOwners[controller], this)) {
          return;
        }
        await _handleDesktopPlaybackAction(
          ref,
          action,
          mediaCommand: mediaCommand,
        );
      },
    );
  }

  KeyEventResult _onEarlyKeyEvent(KeyEvent event) {
    final controller = _controller;
    if (event is KeyDownEvent &&
        !event.synthesized &&
        mounted &&
        controller != null &&
        identical(_desktopPlaybackHandlerOwners[controller], this)) {
      final guard = controller.focusGuard;
      guard.beginInteraction(PlaybackInteractionOrigin.foreground);
      ref.read(playbackInteractionOriginProvider.notifier).state =
          PlaybackInteractionOrigin.foreground;
    }
    return KeyEventResult.ignored;
  }

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_onEarlyKeyEvent);
  }

  @override
  Widget build(BuildContext context) {
    _bind(ref.watch(desktopControlsProvider));
    return widget.child;
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onEarlyKeyEvent);
    _unbind();
    super.dispose();
  }
}

/// Exercise the production preload coordinator with an isolated engine.
@visibleForTesting
void notifyEpisodePreloadProgressForTesting(WidgetRef ref, Duration position) {
  final spec = ref.read(activePlaySpecProvider);
  final session = ref.read(activePlaybackSessionProvider);
  if (spec == null || session == null) return;
  ref
      .read(_episodePreloadProvider)
      .onProgress(ref, ref.read(playerEngineProvider), spec, session, position);
}

/// Mount the production host without constructing the full home/player tree.
@visibleForTesting
Widget desktopPlaybackControlsHostForTesting({required Widget child}) =>
    _DesktopPlaybackControlsHost(child: child);
