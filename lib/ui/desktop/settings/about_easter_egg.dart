import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import '../../theme/app_tokens.dart';

/// One playback attempt, owned by the button that created it.
abstract interface class AboutEasterEggAudio {
  /// Completes on end of playback, or throws if playback fails.
  Future<void> playOnce();

  /// Stops pending or active playback and releases its resources.
  Future<void> dispose();
}

/// Image-only button; its placement and available size are set by the host.
class AboutEasterEgg extends StatefulWidget {
  const AboutEasterEgg({super.key, this.createAudio, this.random});

  final AboutEasterEggAudio Function()? createAudio;
  final Random? random;

  @override
  State<AboutEasterEgg> createState() => _AboutEasterEggState();
}

enum _Frame { idle, ready, revealed }

class _AboutEasterEggState extends State<AboutEasterEgg> {
  static const _minTaps = 5;
  static const _maxTaps = 10;
  static const _idleDelay = Duration(seconds: 3);

  late final _random = Random();
  int _tapCount = 0;
  int _tapThreshold = 0;
  Timer? _idleTimer;
  _Frame _frame = _Frame.idle;
  AboutEasterEggAudio? _audio;

  void _activate() {
    _idleTimer?.cancel();
    _idleTimer = Timer(_idleDelay, _resetRound);
    if (_frame == _Frame.revealed) return;

    if (_tapCount == 0) {
      _tapThreshold =
          _minTaps +
          (widget.random ?? _random).nextInt(_maxTaps - _minTaps + 1);
    }
    if (++_tapCount == _tapThreshold) {
      setState(() => _frame = _Frame.revealed);
      unawaited(_play());
    } else if (_tapCount == 1) {
      setState(() => _frame = _Frame.ready);
    }
  }

  void _resetRound() {
    _idleTimer = null;
    _tapCount = 0;
    setState(() => _frame = _Frame.idle);
    _releaseAudio();
  }

  Future<void> _play() async {
    AboutEasterEggAudio? audio;
    try {
      audio = _audio =
          widget.createAudio?.call() ?? _MediaKitAboutEasterEggAudio();
      await audio.playOnce();
    } catch (error) {
      if (identical(_audio, audio)) {
        debugPrint('About easter egg playback failed: $error');
      }
    } finally {
      if (mounted && identical(_audio, audio)) {
        _releaseAudio();
      }
    }
  }

  void _releaseAudio() {
    final audio = _audio;
    _audio = null;
    if (audio != null) unawaited(_disposeAudio(audio));
  }

  Future<void> _disposeAudio(AboutEasterEggAudio audio) async {
    try {
      await audio.dispose();
    } catch (error) {
      debugPrint('About easter egg audio cleanup failed: $error');
    }
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _releaseAudio();
    super.dispose();
  }

  static const _borderRadius = BorderRadius.all(Radius.circular(AppRadii.sm));

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final side = constraints.biggest.shortestSide;
      return Center(
        child: SizedBox.square(
          dimension: side.isFinite ? side : 96,
          child: TextButton(
            onPressed: _activate,
            style: ButtonStyle(
              backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
              splashFactory: NoSplash.splashFactory,
              padding: const WidgetStatePropertyAll(EdgeInsets.zero),
              minimumSize: const WidgetStatePropertyAll(Size.zero),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              mouseCursor: WidgetStateMouseCursor.clickable,
              shape: const WidgetStatePropertyAll(
                RoundedRectangleBorder(borderRadius: _borderRadius),
              ),
              foregroundBuilder: (context, states, child) => DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: _borderRadius,
                  border: states.contains(WidgetState.focused)
                      ? Border.all(
                          color: Theme.of(context).colorScheme.onSurface,
                          width: 2,
                        )
                      : null,
                ),
                child: Transform.scale(
                  scale:
                      states.contains(WidgetState.pressed) &&
                          !AppMotion.reduced(context)
                      ? 0.94
                      : 1,
                  transformHitTests: false,
                  child: child,
                ),
              ),
            ),
            child: Semantics(
              label: '修狗彩蛋',
              child: Image.asset(
                'assets/about_easter_egg/dg${_frame.index}.png',
                width: double.infinity,
                height: double.infinity,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                excludeFromSemantics: true,
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _MediaKitAboutEasterEggAudio implements AboutEasterEggAudio {
  _MediaKitAboutEasterEggAudio() {
    MediaKit.ensureInitialized();
    _player = Player(
      configuration: const PlayerConfiguration(
        title: 'Xiugou TV About Audio',
        protocolWhitelist: ['file'],
      ),
    );
  }

  late final Player _player;
  final _end = Completer<void>();
  bool _disposed = false;

  @override
  Future<void> playOnce() async {
    final completion = _player.stream.completed.listen((completed) {
      if (completed && !_end.isCompleted) _end.complete();
    });
    final errors = _player.stream.error.listen((message) {
      if (!_end.isCompleted) _end.completeError(StateError(message));
    });
    try {
      await Future.wait<void>([_end.future, _start()], eagerError: true);
    } finally {
      await completion.cancel();
      await errors.cancel();
    }
  }

  Future<void> _start() async {
    // Opening paused lets disposal prevent a pending open from starting sound.
    await _player.open(
      Media('asset:///assets/about_easter_egg/dgjjj.mp3'),
      play: false,
    );
    if (!_disposed && !_end.isCompleted) await _player.play();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (!_end.isCompleted) _end.complete();
    // media_kit stops playback as part of native Player.dispose().
    await _player.dispose();
  }
}
