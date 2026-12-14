import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/player/companion_proxy_recovery.dart'
    show isLoopbackPlaybackUrl;
import '../../../core/player/models/player_settings.dart';
import '../../../core/player/models/player_state.dart';
import '../../../core/player/mpv_player_engine.dart';

/// Lives inside the playing window. Its timers and subscriptions only rebuild
/// this layer, including when the controls are hidden or playback is paused.
class PlayerCornerOsd extends StatefulWidget {
  const PlayerCornerOsd({
    super.key,
    required this.settings,
    required this.engine,
    required this.spec,
    required this.title,
    required this.embedded,
    required this.formatDuration,
  });

  final CornerOsdSettings settings;
  final MpvPlayerEngine engine;
  final MediaPlaySpec? spec;
  final String? title;
  final bool embedded;
  final String Function(Duration) formatDuration;

  @override
  State<PlayerCornerOsd> createState() => _PlayerCornerOsdState();
}

class _PlayerCornerOsdState extends State<PlayerCornerOsd> {
  final _subscriptions = <StreamSubscription<Object?>>[];
  Timer? _clock;
  OsdMediaMetrics? _metrics;

  bool _visible(OsdField field) =>
      widget.settings.cornerOf(field) != OsdCorner.hidden;
  bool get _local => isOsdLocalFile(widget.spec?.url ?? '');

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(PlayerCornerOsd old) {
    super.didUpdateWidget(old);
    final selectionChanged = OsdField.values.any(
      (field) =>
          (old.settings.cornerOf(field) != OsdCorner.hidden) != _visible(field),
    );
    if (selectionChanged ||
        old.settings.enabled != widget.settings.enabled ||
        old.engine != widget.engine ||
        old.spec != widget.spec ||
        old.embedded != widget.embedded) {
      _unsubscribe();
      _subscribe();
    }
  }

  void _subscribe() {
    if (!widget.settings.enabled) return;
    void redraw(Object? _) => setState(() {});
    if (_visible(OsdField.clock)) {
      _clock = Timer.periodic(const Duration(seconds: 1), redraw);
    }
    final engine = widget.engine;
    if (_visible(OsdField.resolution)) {
      _subscriptions.add(engine.dimensionsStream.listen(redraw));
    }
    if (_visible(OsdField.rate)) {
      _subscriptions.add(engine.rateStream.listen(redraw));
    }
    if (_visible(OsdField.progress) && widget.spec?.isLive == false) {
      _subscriptions.add(
        engine.positionStream.map((p) => p.inSeconds).distinct().listen(redraw),
      );
      _subscriptions.add(engine.durationStream.listen(redraw));
    }
    final selection = (
      speed: _visible(OsdField.readSpeed) && !_local,
      codec: _visible(OsdField.codec),
      fps: _visible(OsdField.fps),
    );
    if (!widget.embedded &&
        widget.spec != null &&
        (selection.speed || selection.codec || selection.fps)) {
      _subscriptions.add(
        engine.watchOsdMetrics(selection).listen((sample) {
          setState(() => _metrics = sample);
        }),
      );
    }
  }

  void _unsubscribe() {
    _clock?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _metrics = null;
  }

  @override
  void dispose() {
    _unsubscribe();
    super.dispose();
  }

  String _text(OsdField field) {
    final engine = widget.engine;
    const unknown = '—';
    switch (field) {
      case OsdField.title:
        final title = (widget.title ?? widget.spec?.title)?.trim();
        return title == null || title.isEmpty ? '片名 $unknown' : title;
      case OsdField.clock:
        final now = DateTime.now();
        return [
          now.hour,
          now.minute,
          now.second,
        ].map((n) => n.toString().padLeft(2, '0')).join(':');
      case OsdField.readSpeed:
        if (_local) return '读取 · 本地文件';
        final speed = _metrics?.bytesPerSecond;
        final scope = _metrics?.viaProxy == true
            ? '代理→播放器'
            : isLoopbackPlaybackUrl(widget.spec?.url)
            ? '本机服务→播放器'
            : '播放器读取';
        if (speed == null) return '$scope $unknown';
        if (speed == 0) return '$scope 0 KB/s';
        if (speed < 102.4) return '$scope <0.1 KB/s';
        if (speed < 1024 * 1024) {
          return '$scope ${(speed / 1024).toStringAsFixed(1)} KB/s';
        }
        return '$scope ${(speed / (1024 * 1024)).toStringAsFixed(1)} MB/s';
      case OsdField.resolution:
        final size = engine.dimensions;
        return size.width > 0 && size.height > 0
            ? '${size.width} × ${size.height}'
            : '分辨率 $unknown';
      case OsdField.progress:
        if (widget.spec?.isLive == true) return '直播';
        if (widget.spec == null) return '进度 $unknown';
        final duration = engine.duration;
        return '${widget.formatDuration(engine.position)} / ${duration > Duration.zero ? widget.formatDuration(duration) : unknown}';
      case OsdField.rate:
        final rate = engine.rate;
        return rate > 0 && rate.isFinite ? '$rate×' : '倍速 $unknown';
      case OsdField.codec:
        return '编码 ${_metrics?.codec ?? unknown}';
      case OsdField.fps:
        final fps = _metrics?.fps;
        return fps == null ? '帧率 $unknown' : '${fps.toStringAsFixed(2)} fps';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.settings.enabled) return const SizedBox.shrink();
    final groups = <OsdCorner, List<OsdField>>{};
    for (final field in OsdField.values.where(_visible)) {
      (groups[widget.settings.cornerOf(field)] ??= []).add(field);
    }
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) {
          final scaled = MediaQuery.textScalerOf(context).scale(
            widget.settings.fontSize.toDouble(),
          );
          return Stack(
            children: [
              for (final MapEntry(:key, :value) in groups.entries)
                _buildCorner(key, value, box, scaled, groups.keys),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCorner(
    OsdCorner corner,
    List<OsdField> fields,
    BoxConstraints box,
    double scaledFont,
    Iterable<OsdCorner> occupied,
  ) {
    final (alignment, opposite) = switch (corner) {
      OsdCorner.topLeft => (Alignment.topLeft, OsdCorner.bottomLeft),
      OsdCorner.topRight => (Alignment.topRight, OsdCorner.bottomRight),
      OsdCorner.bottomLeft => (Alignment.bottomLeft, OsdCorner.topLeft),
      OsdCorner.bottomRight => (Alignment.bottomRight, OsdCorner.topRight),
      OsdCorner.hidden => throw StateError('Hidden field in visible corner'),
    };
    final height = occupied.contains(opposite)
        ? box.maxHeight / 2
        : box.maxHeight;
    final maxFontSize = (height - 6) / (fields.length * 1.2);
    if (maxFontSize <= 0 || box.maxWidth < 16) return const SizedBox.shrink();
    return Align(
      alignment: alignment,
      child: Container(
        key: ValueKey('osd-corner-${corner.name}'),
        constraints: BoxConstraints(maxWidth: box.maxWidth * .47),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: alignment.x < 0
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.end,
          children: [
            for (final field in fields)
              Text(
                _text(field),
                key: ValueKey('osd-field-${field.name}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  color: Colors.white,
                  shadows: const [
                    Shadow(color: Colors.black, blurRadius: 2),
                    Shadow(color: Colors.black87, offset: Offset(0, 1), blurRadius: 3),
                  ],
                  fontSize: scaledFont.clamp(0, maxFontSize),
                  height: 1.15,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
