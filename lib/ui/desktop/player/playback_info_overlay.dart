import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' show NativePlayer;

import '../../../core/player/decode_diagnostics_reader.dart';
import '../../../core/player/embedded_playback.dart';
import '../../../core/player/models/player_state.dart';
import '../../../core/player/mpv_player_engine.dart';
import '../../../core/player/playback_diagnostics.dart';
import '../../theme/app_palette.dart';
import '../widgets/app_message.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import 'player_glass.dart';

typedef _PlaybackInfoSnapshot = ({
  MediaPlaySpec? spec,
  EmbeddedPlaybackSession? native,
  PlaybackStatus status,
  (int, int)? size,
  double? rate,
  bool readDecode,
});

class PlaybackInfoOverlay extends StatefulWidget {
  const PlaybackInfoOverlay({
    required super.key,
    required this.engine,
    required this.embeddedPlayback,
    this.inline = false,
    this.facts = const [],
  });

  final MpvPlayerEngine engine;
  final ValueListenable<EmbeddedPlaybackSession?>? embeddedPlayback;
  final bool inline;
  final List<(String, String)> facts;

  @override
  State<PlaybackInfoOverlay> createState() => _PlaybackInfoOverlayState();
}

class _PlaybackInfoOverlayState extends State<PlaybackInfoOverlay> {
  late final List<StreamSubscription<Object?>> _subscriptions;
  late _PlaybackInfoSnapshot _snapshot;
  late final DecodeDiagnosticsReader _decodeReader;
  double? _videoBitrate;
  Duration? _buffer;
  int _sample = 0;

  @override
  void initState() {
    super.initState();
    final engine = widget.engine;
    _snapshot = _readSnapshot();
    _decodeReader = DecodeDiagnosticsReader(engine, enabled: _snapshot.readDecode)
      ..addListener(_onDecodeChanged);
    _subscriptions = [
      engine.statusStream.listen(
        (status) => _refresh(resample: status == PlaybackStatus.buffering),
      ),
      engine.dimensionsStream.listen((_) => _refresh()),
      engine.rateStream.listen((_) => _refresh()),
    ];
    if (widget.inline) {
      _buffer = _readBuffer();
      try {
        _subscriptions.add(
          engine.bufferStream.listen((value) {
            if (mounted) setState(() => _buffer = value);
          }),
        );
      } catch (_) {
        // Some playback backends do not report a buffered position.
      }
      _subscriptions.add(
        engine.positionStream
            .distinct((a, b) => a.inSeconds == b.inSeconds)
            .listen((_) {
              if (mounted && _buffer != null) setState(() {});
            }),
      );
    }
    widget.embeddedPlayback?.addListener(_onNativeSessionChanged);
    unawaited(_readDecode());
  }

  Duration? _readBuffer() {
    try {
      return widget.engine.buffer;
    } catch (_) {
      return null;
    }
  }

  void _onNativeSessionChanged() {
    // 会话撤下时，内核在同一轮调用里才重置状态快照。
    scheduleMicrotask(() {
      if (mounted) _refresh();
    });
  }

  _PlaybackInfoSnapshot _readSnapshot() {
    final engine = widget.engine;
    final status = engine.status;
    final spec = engine.currentSpec;
    final native = widget.embeddedPlayback?.value;
    final ready =
        spec != null &&
        (status == PlaybackStatus.playing || status == PlaybackStatus.paused ||
            status == PlaybackStatus.buffering);
    final hasVideo = ready && (native != null || !engine.isVideoDisabled);
    final dimensions = hasVideo ? engine.dimensions : const VideoDimensions();
    final rate = ready && native == null && status != PlaybackStatus.buffering
        ? engine.rate : null;
    return (
      spec: spec,
      native: native,
      status: status,
      size: _size(dimensions.width, dimensions.height),
      rate: rate != null && rate.isFinite && rate > 0 ? rate : null,
      readDecode: hasVideo && native == null,
    );
  }

  void _onDecodeChanged() {
    if (mounted) setState(() {});
  }

  void _refresh({bool resample = false}) {
    final next = _readSnapshot();
    _decodeReader.enabled = next.readDecode;
    final changed =
        resample ||
        !identical(next.spec, _snapshot.spec) ||
        !identical(next.native, _snapshot.native) ||
        next.readDecode != _snapshot.readDecode ||
        next.size != _snapshot.size;
    if (!changed && next == _snapshot) return;
    setState(() {
      _snapshot = next;
      if (changed) {
        _videoBitrate = null;
        _buffer = widget.inline ? _readBuffer() : null;
      }
    });
    if (changed) unawaited(_readDecode());
  }

  Future<void> _readDecode() async {
    final sample = ++_sample;
    if (!_snapshot.readDecode) return;
    final spec = _snapshot.spec;
    double? bitrate;
    final engine = widget.engine;
    if (widget.inline && mounted && sample == _sample) {
      try {
        final platform = engine.nativePlayer.platform;
        if (platform is NativePlayer) {
          bitrate = double.tryParse(
            await platform.getProperty('video-bitrate'),
          );
        }
      } catch (_) {
        // Not all streams or playback backends expose a video bitrate.
      }
    }
    if (!mounted || sample != _sample) return;
    final current = _readSnapshot();
    if (!identical(current.spec, spec) ||
        !current.readDecode ||
        current.size != _snapshot.size) {
      return;
    }
    setState(() {
      _videoBitrate = bitrate;
    });
  }

  @override
  void dispose() {
    widget.embeddedPlayback?.removeListener(_onNativeSessionChanged);
    _decodeReader.removeListener(_onDecodeChanged);
    _decodeReader.dispose();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  static (int, int)? _size(int width, int height) =>
      width > 0 && height > 0 ? (width, height) : null;

  Future<void> _copy(List<(String, String)> facts) async {
    final engine = widget.engine;
    final spec = engine.currentSpec;
    final diag = buildPlaybackDiagnosticText(
      rawError: engine.currentError,
      spec: spec,
      engineLogs: engine.recentPlayerLogs,
    );
    final summary = facts.map((row) => '${row.$1}：${row.$2}').join('\n');
    final masked = maskDiagnosticText(
      summary,
      rawUrl: spec?.url,
      maskedUrl: spec == null ? null : maskSensitiveUrl(spec.url),
      rawHeaders: spec?.headers,
    );
    await Clipboard.setData(ClipboardData(text: '$masked\n\n$diag'));
    if (mounted) showAppMessage('诊断信息已复制', type: AppMessageType.success);
  }

  Widget _buildDetails(
    BuildContext context,
    List<(String, String)> facts, {
    required bool decodeFallback,
  }) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: Column(
        key: const ValueKey('player-playback-info'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (label, value) in facts)
            Padding(
              padding: EdgeInsets.symmetric(vertical: context.isGlass ? 4 : 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 64,
                    child: Text(label, style: TextStyle(color: palette.t2)),
                  ),
                  Expanded(
                    child: Text(
                      value,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: label == '解码' && decodeFallback
                            ? palette.danger
                            : null,
                        fontFeatures: AppType.numbers,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.copy_rounded, size: 16),
              onPressed: () => _copy(facts),
              label: const Text('复制诊断信息'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final diagnostics = _decodeReader.value;
    final size = diagnostics == null
        ? _snapshot.size
        : _size(diagnostics.width, diagnostics.height) ?? _snapshot.size;
    final codec = diagnostics?.codec.trim().split(RegExp(r'\s+')).first ?? '';
    final decoder = diagnostics?.current.trim() ?? '';
    final rate = _snapshot.rate;
    final decode =
        decoder.isEmpty || (decoder == 'no' && size == null && codec.isEmpty)
        ? null
        : decoder == 'no'
        ? '软解'
        : '硬解 · $decoder';
    final refreshing = _decodeReader.refreshing && diagnostics != null
        ? ' · 刷新中' : '';
    final speed = rate == null
        ? null
        : '${rate == rate.roundToDouble() ? rate.toInt() : rate}×';
    if (widget.inline) {
      final bitrate = _videoBitrate;
      final buffer = _snapshot.native == null ? _buffer : null;
      final ahead = buffer == null ? null : buffer - widget.engine.position;
      final fallback = diagnostics?.fellBackToSoftware == true;
      return _buildDetails(context, [
        ...widget.facts,
        ('分辨率', size == null ? '—' : '${size.$1} × ${size.$2}'),
        if (codec.isNotEmpty) ('编码', codec),
        if (fallback)
          ('解码', '硬解不可用 · ${diagnostics!.summary}$refreshing')
        else if (decode != null)
          ('解码', '$decode$refreshing')
        else if (_decodeReader.active)
          ('解码', _snapshot.status == PlaybackStatus.buffering ? '缓冲中…' : '初始化中…'),
        (
          '码率',
          bitrate != null && bitrate.isFinite && bitrate > 0
              ? '${(bitrate / 1000).round()} kb/s'
              : '—',
        ),
        (
          '缓冲',
          _snapshot.status == PlaybackStatus.buffering
              ? '缓冲中…'
              : ahead == null || ahead < Duration.zero
              ? '—'
              : '已缓冲 ${ahead.inSeconds} 秒',
        ),
        if (speed != null) ('倍速', speed),
      ], decodeFallback: fallback);
    }
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 360;
              final fields = <(String, String)>[
                if (size != null)
                  (
                    '分辨率',
                    compact
                        ? '${size.$1}×${size.$2}'
                        : '${size.$1} × ${size.$2}',
                  ),
                if (codec.isNotEmpty) ('编码', codec),
                if (compact && speed != null) ('倍速', speed),
                if (decode != null) ('解码', '$decode$refreshing'),
                if (!compact && speed != null) ('倍速', speed),
                if (size == null &&
                    codec.isEmpty &&
                    decode == null &&
                    speed == null)
                  (
                    '',
                    _snapshot.status == PlaybackStatus.buffering
                        ? '等待播放信息…'
                        : '暂无播放信息',
                  ),
              ];
              return DecoratedBox(
                key: const ValueKey('player-playback-info'),
                decoration: context.isGlass
                    ? PlayerGlass.lens(radius: 18, shadow: false)
                    : BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(AppRadii.xs),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: compact ? 4 : 6,
                  ),
                  child: Wrap(
                    spacing: compact ? 4 : 12,
                    runSpacing: compact ? 2 : 4,
                    clipBehavior: Clip.hardEdge,
                    children: [
                      for (final (label, value) in fields)
                        Text(
                          compact || label.isEmpty ? value : '$label $value',
                          semanticsLabel: compact && label.isNotEmpty
                              ? '$label $value'
                              : null,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: AppType.caption,
                            height: compact ? 1.1 : null,
                            letterSpacing: 0,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A compact header uses the same session and fallback policy as the overlay.
class PlaybackDecodeLabel extends StatefulWidget {
  const PlaybackDecodeLabel({super.key, required this.engine, required this.builder});

  final MpvPlayerEngine? engine;
  final Widget Function(String? label) builder;

  @override
  State<PlaybackDecodeLabel> createState() => _PlaybackDecodeLabelState();
}

class _PlaybackDecodeLabelState extends State<PlaybackDecodeLabel> {
  DecodeDiagnosticsReader? _reader;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    final engine = widget.engine;
    if (engine != null) {
      _reader = DecodeDiagnosticsReader(engine)..addListener(_changed);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(PlaybackDecodeLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.engine, widget.engine)) return;
    _reader?.dispose();
    _reader = null;
    _attach();
  }

  @override
  Widget build(BuildContext context) {
    final reader = _reader;
    final value = reader?.value;
    String? label;
    if (value != null) {
      label = value.isHardware ? '硬解 · ${value.current}' : '软解';
      if (reader!.refreshing) label = '$label · 刷新中';
    } else if (reader?.active == true) {
      label = widget.engine!.status == PlaybackStatus.buffering ? '缓冲中…' : '初始化中…';
    }
    return widget.builder(label);
  }

  @override
  void dispose() {
    _reader?.dispose();
    super.dispose();
  }
}
