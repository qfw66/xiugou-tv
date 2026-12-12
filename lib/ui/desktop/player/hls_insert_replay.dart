import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as media;
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/player/hls_playback_file.dart';
import '../../../core/player/live_stream_tuning.dart';
import '../../../core/player/mpv_player_engine.dart';
import '../../../core/player/timeline_thumbnail.dart';
import '../dialogs/app_dialog.dart';

/// Review an omitted block without publishing its local clock to the episode.
Future<bool> replayHlsInsert(BuildContext context, MpvPlayerEngine engine, String playlist) async {
  final source = engine.timelineThumbnailSource.value;
  if (source == null) return false;
  final identity = engine.decodeSessionIdentity;
  final resume = !engine.isPlaybackPaused;
  bool current() => engine.decodeSessionIdentity == identity &&
      identical(engine.timelineThumbnailSource.value, source);
  try {
    if (resume) await engine.pause();
    if (!context.mounted || !current()) return false;
    return await showAppDialog<bool>(
      context: context,
      builder: (_) => _InsertPlayer(engine, source, playlist),
    ) ?? false;
  } finally {
    if (resume && current() && engine.isPlaybackPaused) await engine.resume();
  }
}

class _InsertPlayer extends StatefulWidget {
  const _InsertPlayer(this.engine, this.source, this.playlist);
  final MpvPlayerEngine engine;
  final TimelineThumbnailSource source;
  final String playlist;

  @override
  State<_InsertPlayer> createState() => _InsertPlayerState();
}

class _InsertPlayerState extends State<_InsertPlayer> {
  final _player = media.Player(configuration: const media.PlayerConfiguration(
    pitch: false, protocolWhitelist: mpvProtocolWhitelist,
  ));
  late final _controller = VideoController(_player);
  late final StreamSubscription<bool> _completion;
  late final StreamSubscription<String> _errors;
  HlsPlaybackFile? _file;
  bool _failed = false, _closing = false;

  @override
  void initState() {
    super.initState();
    widget.engine.timelineThumbnailSource.addListener(_checkSource);
    _completion = _player.stream.completed.listen((done) {
      if (done) _finish(true);
    });
    _errors = _player.stream.error.listen((_) => _fail());
    unawaited(_open());
  }

  void _checkSource() {
    if (!identical(widget.source, widget.engine.timelineThumbnailSource.value)) _finish(false);
  }

  void _finish(bool watched) {
    if (!mounted || _closing || ModalRoute.of(context)?.isCurrent != true) return;
    _closing = true;
    Navigator.of(context).pop(watched && !_failed);
  }

  void _fail() {
    if (mounted && !_closing) setState(() => _failed = true);
  }

  Future<void> _open() async {
    try {
      final source = widget.source;
      final file = await HlsPlaybackFile.create(widget.playlist);
      if (!mounted || _closing) {
        await file.close();
        return;
      }
      _file = file;
      final native = _player.platform as media.NativePlayer;
      await native.setProperty('cache-on-disk', 'no');
      await native.setProperty('http-proxy', source.httpProxy);
      if (await native.getProperty('http-proxy') != source.httpProxy) {
        throw StateError('Playback proxy changed');
      }
      if (!mounted || _closing) return;
      await _player.setVolume(widget.engine.volume);
      if (!mounted || _closing) return;
      await _player.open(media.Media(file.path, httpHeaders: source.httpHeaders));
    } catch (_) {
      _fail();
    }
  }

  @override
  void dispose() {
    _closing = true;
    widget.engine.timelineThumbnailSource.removeListener(_checkSource);
    unawaited(_completion.cancel());
    unawaited(_errors.cancel());
    unawaited(_player.dispose().whenComplete(() async => _file?.close()));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: const Text('回看刚跳过的广告'), trailing: IconButton(
          tooltip: '返回正片', icon: const Icon(Icons.close), onPressed: () => _finish(false),
        )),
        Flexible(child: AspectRatio(aspectRatio: 16 / 9, child: _failed
            ? const Center(child: Text('暂时无法回看，请关闭后重试'))
            : Video(controller: _controller, controls: NoVideoControls))),
      ]),
    ),
  );
}
