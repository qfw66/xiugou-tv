import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/player/timeline_thumbnail.dart';
import '../../../core/player/timeline_thumbnail_mpv.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';

ValueListenable<TimelineThumbnailSource?>? timelineThumbnailSourceFor(
  Object engine,
) {
  try {
    return engine is TimelineThumbnailSourceProvider
        ? engine.timelineThumbnailSource
        : null;
  } on UnimplementedError {
    return null;
  }
}

/// Adds an optional decoded preview above the existing target-time label.
/// Keep this widget mounted when [position] is null to retain the small cache;
/// its native decoder is still released whenever the pointer leaves the rail.
class TimelineThumbnailPreview extends StatefulWidget {
  const TimelineThumbnailPreview({
    super.key,
    required this.source,
    required this.position,
    required this.child,
    this.createSession = TimelineThumbnailMpvSession.new,
  });

  final ValueListenable<TimelineThumbnailSource?>? source;
  final Duration? position;
  final Widget child;
  final TimelineThumbnailSessionFactory createSession;

  @override
  State<TimelineThumbnailPreview> createState() =>
      _TimelineThumbnailPreviewState();
}

class _TimelineThumbnailPreviewState extends State<TimelineThumbnailPreview> {
  late TimelineThumbnailController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TimelineThumbnailController(
      createSession: widget.createSession,
    );
    widget.source?.addListener(_sourceChanged);
    _sourceChanged();
  }

  @override
  void didUpdateWidget(covariant TimelineThumbnailPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      oldWidget.source?.removeListener(_sourceChanged);
      widget.source?.addListener(_sourceChanged);
    }
    if (oldWidget.createSession != widget.createSession) {
      _controller.dispose();
      _controller = TimelineThumbnailController(
        createSession: widget.createSession,
      );
    }
    _sourceChanged();
  }

  void _sourceChanged() {
    _controller.setSource(widget.source?.value);
    final position = widget.position;
    if (position == null) {
      _controller.hide();
    } else {
      _controller.hover(position);
    }
  }

  @override
  void dispose() {
    widget.source?.removeListener(_sourceChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.position == null) return const SizedBox.shrink();
    return ValueListenableBuilder<TimelineThumbnailFrame?>(
      valueListenable: _controller,
      builder: (_, frame, child) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (frame != null)
            _TimelineThumbnailImage(
              key: ObjectKey(frame.bytes),
              bytes: frame.bytes,
            ),
          child!,
        ],
      ),
      child: widget.child,
    );
  }
}

class _TimelineThumbnailImage extends StatefulWidget {
  const _TimelineThumbnailImage({super.key, required this.bytes});

  final Uint8List bytes;

  @override
  State<_TimelineThumbnailImage> createState() =>
      _TimelineThumbnailImageState();
}

class _TimelineThumbnailImageState extends State<_TimelineThumbnailImage> {
  late final MemoryImage _image;

  @override
  void initState() {
    super.initState();
    _image = MemoryImage(widget.bytes);
  }

  @override
  void dispose() {
    _image.evict().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Image(
    image: _image,
    width: 192,
    height: 108,
    fit: BoxFit.contain,
    filterQuality: FilterQuality.low,
    gaplessPlayback: false,
    excludeFromSemantics: true,
    errorBuilder: (_, _, _) => const SizedBox.shrink(),
    frameBuilder: (_, image, number, _) => number == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: ClipRRect(
              key: const ValueKey('player-timeline-hover-thumbnail'),
              borderRadius: BorderRadius.circular(AppRadii.xs),
              child: ColoredBox(color: AppOverlay.scrim, child: image),
            ),
          ),
  );
}
