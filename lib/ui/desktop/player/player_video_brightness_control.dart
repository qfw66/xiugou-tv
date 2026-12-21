import 'package:flutter/material.dart';

import '../../../core/player/models/player_settings.dart';
import '../../../core/player/mpv_player_engine.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';

String videoBrightnessLabel(int value) => value > 0 ? '+$value' : '$value';

class PlayerVideoBrightnessControl extends StatefulWidget {
  const PlayerVideoBrightnessControl({super.key, required this.engine});

  final MpvPlayerEngine engine;

  @override
  State<PlayerVideoBrightnessControl> createState() =>
      _PlayerVideoBrightnessControlState();
}

class _PlayerVideoBrightnessControlState
    extends State<PlayerVideoBrightnessControl> {
  late final _initial = Future<int?>.sync(widget.engine.readVideoBrightness);
  int? _applied;
  int? _pending;
  int _request = 0;
  bool _failed = false;

  Future<void> _apply(int value) async {
    final request = ++_request;
    setState(() {
      _pending = value;
      _failed = false;
    });
    final applied = await widget.engine.setVideoBrightness(value);
    if (!mounted) return;
    if (applied != null) _applied = applied;
    if (request != _request) return;
    setState(() {
      _pending = null;
      _failed = applied == null;
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<int?>(
    future: _initial,
    builder: (context, snapshot) {
      final value = _pending ?? _applied ?? snapshot.data;
      if (value == null) return const SizedBox.shrink();
      final palette = context.palette;
      final label = videoBrightnessLabel(value);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '视频亮度',
                    style: TextStyle(
                      color: palette.playerText,
                      fontSize: AppType.label,
                    ),
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(
                    color: palette.playerText,
                    fontFeatures: AppType.numbers,
                  ),
                ),
                IconButton(
                  tooltip: '重置视频亮度',
                  color: palette.playerText,
                  onPressed: () =>
                      _apply(widget.engine.playbackSettings.brightness),
                  icon: const Icon(Icons.restart_alt_rounded),
                ),
              ],
            ),
            Semantics(
              label: '视频亮度',
              child: Slider(
                key: const ValueKey('player-video-brightness'),
                value: value.toDouble(),
                min: PlayerSettings.minPicture.toDouble(),
                max: PlayerSettings.maxPicture.toDouble(),
                divisions:
                    PlayerSettings.maxPicture - PlayerSettings.minPicture,
                activeColor: palette.accentInk,
                inactiveColor: palette.playerText.withValues(alpha: 0.45),
                label: label,
                semanticFormatterCallback: (value) =>
                    videoBrightnessLabel(value.round()),
                onChanged: (value) => _apply(value.round()),
              ),
            ),
            if (_failed)
              Semantics(
                liveRegion: true,
                child: Text(
                  '未能调整视频亮度',
                  style: TextStyle(
                    color: palette.danger,
                    fontSize: AppType.caption,
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
