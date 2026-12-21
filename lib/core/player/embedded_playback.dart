import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import '../api/search_cancel_token.dart';
import '../companion/companion_process_manager.dart';
import '../danmaku/danmaku_api.dart';
import '../net/http_client_factory.dart';
import 'models/player_state.dart';
import 'playback_http_headers.dart';

part 'native_http_relay.dart';
part 'native_hls_relay.dart';

/// Keep upstream credentials out of decoder options, logs and child processes.
class ProtectedVideoRelay {
  ProtectedVideoRelay._(this._relay, this._transfer);
  final _NativeMediaRelay _relay;
  final _ProtectedTransfer _transfer;
  ProtectedMediaFailure? get failure => _transfer.failure;
  Uri get uri => _relay.uri;
  Future<void> close() => _relay.close();

  static Future<ProtectedVideoRelay> open(
    Uri origin,
    Map<String, String> headers, {
    required String container,
    required bool hls,
    SearchCancelToken? cancel,
  }) async {
    final clean = _relayHeaders(headers);
    if (clean == null ||
        !_isHttpOrigin(origin.toString(), origin) ||
        _isLoopback(origin) && _isLocalAppPath(origin)) {
      throw const ProtectedMediaFailure('无效的媒体源');
    }
    final extension = _videoExtension.firstMatch('video.$container')?.group(1);
    final transfer = _ProtectedTransfer();
    final source = _RelaySource(
      origin,
      extension,
      clean,
      _LocalMediaRoute.fixed,
      transfer: transfer,
    );
    try {
      if (!hls) {
        // PlaybackInfo describes the source file. A remux or an error page
        // can have the same URL suffix, so verify before committing the session.
        final probe = source.createClient();
        final detach = cancel?.onCancel(() => probe.close(force: true));
        final _DetectedMedia media;
        try {
          media = await _probeMedia(source, probe).timeout(
            _protectedStartTimeout,
            onTimeout: () => throw transfer.timeout(),
          );
        } finally {
          detach?.call();
          probe.close(force: true);
        }
        if (media.extension != 'm3u8') {
          return ProtectedVideoRelay._(
            await _NativeHttpRelay.start(source, media),
            transfer,
          );
        }
      }
      final relay = await _NativeHlsRelay.bind(source);
      final detach = cancel?.onCancel(() => unawaited(relay.close()));
      try {
        await relay.prepare();
        return ProtectedVideoRelay._(relay, transfer);
      } catch (_) {
        await relay.close();
        rethrow;
      } finally {
        detach?.call();
      }
    } catch (error) {
      throw ProtectedMediaFailure._from(error);
    }
  }
}

abstract interface class _NativeMediaRelay {
  Uri get uri;
  bool get failed;
  Future<void> close();
}

typedef _NativeInput = ({String? source, String? reason, _RelaySource? relay});

const _mfHlsRequestUnsupported = 'Media Foundation 暂不支持此 HLS 请求方式，请使用 mpv';

bool _mfDirectHls(MediaPlaySpec spec, Uri origin) =>
    origin.isScheme('https') &&
    origin.path.toLowerCase().endsWith('.m3u8') &&
    !origin.hasQuery &&
    !_isLoopback(origin) &&
    spec.headers?.isNotEmpty != true &&
    !HttpClientFactory.hasExplicitOutboundProxy &&
    HttpClientFactory.resolver == null;

enum NativePlaybackBackend {
  mf('Media Foundation');

  const NativePlaybackBackend(this.label);
  final String label;
}

class EmbeddedPlaybackChannel {
  const EmbeddedPlaybackChannel({
    this.channel = const MethodChannel('xiugou/native_playback'),
    this.companionPort,
  });
  final MethodChannel channel;

  /// Defaults to the app-owned Companion manager, not a port from the media URL.
  final int? Function()? companionPort;

  Future<Set<NativePlaybackBackend>> available() async {
    try {
      final result = await channel.invokeMapMethod<String, Object?>(
        'availability',
      );
      return {
        for (final b in NativePlaybackBackend.values)
          if (result?[b.name] == true) b,
      };
    } on MissingPluginException {
      return {};
    } on PlatformException {
      return {};
    }
  }

  ({String? source, String? reason}) input(
    MediaPlaySpec spec, {
    required bool browserHeaders,
    NativePlaybackBackend? backend,
  }) {
    final result = _input(spec, browserHeaders: browserHeaders);
    final origin = result.relay?.origin;
    if (result.source != null &&
        backend == NativePlaybackBackend.mf &&
        origin != null &&
        origin.path.toLowerCase().endsWith('.m3u8') &&
        !_mfDirectHls(spec, origin)) {
      return (source: null, reason: _mfHlsRequestUnsupported);
    }
    return (source: result.source, reason: result.reason);
  }

  _NativeInput _input(MediaPlaySpec spec, {required bool browserHeaders}) {
    if (spec.isLive) return (source: null, reason: '直播继续使用 mpv', relay: null);
    if (spec.subtitles.isNotEmpty) {
      return (source: null, reason: '此节目有外挂字幕，继续使用 mpv', relay: null);
    }
    final raw = spec.url.trim();
    const invalid = (
      source: null,
      reason: '仅支持本机视频文件或已解析的 HTTP(S) 点播媒体',
      relay: null,
    );
    if (raw.isEmpty || _controlChars.hasMatch(raw)) return invalid;
    const invalidHeaders = (
      source: null,
      reason: '此地址的请求头不适合原生播放，继续使用 mpv',
      relay: null,
    );
    String source;
    final drivePath = RegExp(r'^[A-Za-z]:[\\/]');
    final uri = Uri.tryParse(raw);
    String path;
    Uri? origin;
    var localRoute = _LocalMediaRoute.fixed;
    if (drivePath.hasMatch(raw)) {
      source = path = raw;
    } else if (uri != null &&
        uri.isScheme('file') &&
        uri.host.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment) {
      try {
        source = path = uri.toFilePath(windows: true);
      } on UnsupportedError {
        return invalid;
      } on ArgumentError {
        return invalid;
      }
      if (!drivePath.hasMatch(path)) return invalid;
    } else if (_isHttpOrigin(raw, uri)) {
      origin = uri!;
      if (_isLoopback(origin)) {
        localRoute = _localMediaRoute(
          origin,
          companionPort == null
              ? CompanionProcessManager().readyPort.value
              : companionPort!(),
        );
        if (localRoute == _LocalMediaRoute.blocked) return invalid;
      }
      source = origin.toString();
      path = origin.path;
    } else {
      return invalid;
    }
    final extension = _videoExtension.firstMatch(path)?.group(1)?.toLowerCase();
    if (_controlChars.hasMatch(source)) return invalid;
    if (origin == null) {
      if (extension == null) return invalid;
      return spec.headers?.isNotEmpty == true
          ? invalidHeaders
          : (source: source, reason: null, relay: null);
    }
    final headers = withBrowserHeaderFallbacks(
      spec.headers,
      raw,
      enabled: browserHeaders,
    );
    if (localRoute == _LocalMediaRoute.fixed &&
        extension != null &&
        !origin.hasQuery &&
        (!HttpClientFactory.hasExplicitOutboundProxy || _isLoopback(origin)) &&
        (headers == null || headers.isEmpty)) {
      return (source: source, reason: null, relay: null);
    }
    final cleanHeaders = _relayHeaders(headers);
    if (cleanHeaders == null) return invalidHeaders;
    if (localRoute != _LocalMediaRoute.fixed &&
        cleanHeaders.entries.any((e) => _isLocalControl(e.key, e.value))) {
      return invalidHeaders;
    }
    if (!_preservesHttpTarget(raw, origin)) {
      return (source: null, reason: '媒体地址无法原样转发，继续使用 mpv', relay: null);
    }
    return (
      source: source,
      reason: null,
      relay: _RelaySource(
        origin,
        localRoute == _LocalMediaRoute.fixed ? extension : null,
        cleanHeaders,
        localRoute,
      ),
    );
  }

  Future<EmbeddedPlaybackSession> open(
    NativePlaybackBackend backend,
    MediaPlaySpec spec, {
    required bool browserHeaders,
    required Duration position,
    required double volume,
    required bool paused,
    Future<void>? cancelled,
  }) async {
    final request = _input(spec, browserHeaders: browserHeaders);
    final source = request.source;
    if (source == null) throw StateError(request.reason!);
    _NativeMediaRelay? relay;
    try {
      if (request.relay case final target?) {
        var retired = false;
        HttpClient? probing;
        unawaited(
          cancelled?.then((_) async {
            retired = true;
            probing?.close(force: true);
            await relay?.close();
          }),
        );
        _DetectedMedia? media;
        final explicitHls = target.origin.path.toLowerCase().endsWith('.m3u8');
        if (target.extension == null && !explicitHls) {
          final client = probing = target.createClient();
          try {
            media = await _probeMedia(target, client);
          } finally {
            probing = null;
            client.close(force: true);
          }
          if (retired) throw StateError('原生播放切换已取消');
        }
        if (explicitHls || media?.extension == 'm3u8') {
          final hls = await _NativeHlsRelay.bind(target);
          relay = hls;
          if (retired) throw StateError('原生播放切换已取消');
          await hls.prepare();
          if (backend == NativePlaybackBackend.mf) {
            if (!_mfDirectHls(spec, target.origin)) {
              throw UnsupportedError(_mfHlsRequestUnsupported);
            }
            await hls.close();
            relay = null;
          }
        } else {
          relay = await _NativeHttpRelay.start(target, media);
        }
        if (retired) throw StateError('原生播放切换已取消');
      }
      final result = await channel.invokeMapMethod<String, Object?>('open', {
        'backend': backend.name,
        'source': relay?.uri.toString() ?? source,
        'positionMs': position.isNegative ? 0 : position.inMilliseconds,
        'volume': _unitVolume(volume),
        'paused': paused,
      });
      final id = result?['id'];
      final texture = result?['textureId'];
      if (id is! int || id < 0) throw const FormatException('无效的播放会话');
      if (texture is! int || texture < 0) {
        await relay?.close();
        await channel.invokeMapMethod<String, Object?>('close', {'id': id});
        throw const FormatException('未能创建视频纹理');
      }
      return EmbeddedPlaybackSession._(channel, backend, id, texture, relay);
    } catch (_) {
      await relay?.close();
      rethrow;
    }
  }
}

double _unitVolume(double value) =>
    value.isFinite ? value.clamp(0, 100) / 100 : 0.0;

enum EmbeddedPhase { loading, playing, paused, ended, failed }

class EmbeddedPlaybackState {
  const EmbeddedPlaybackState({
    required this.phase,
    required this.position,
    required this.duration,
    required this.width,
    required this.height,
  });
  final EmbeddedPhase phase;
  final Duration position, duration;
  final int width, height;

  factory EmbeddedPlaybackState._fromWire(Map<String, Object?>? raw) {
    int nonnegative(String field) {
      final v = raw?[field];
      if (v is int && v >= 0) return v;
      throw const FormatException('无效的播放状态');
    }

    final phase = EmbeddedPhase.values
        .where((e) => e.name == raw?['phase'])
        .firstOrNull;
    if (phase == null) throw const FormatException('未知播放状态');
    return EmbeddedPlaybackState(
      phase: phase,
      position: Duration(milliseconds: nonnegative('positionMs')),
      duration: Duration(milliseconds: nonnegative('durationMs')),
      width: nonnegative('width'),
      height: nonnegative('height'),
    );
  }
}

class EmbeddedPlaybackSession {
  EmbeddedPlaybackSession._(
    this._channel,
    this.backend,
    this.id,
    this.textureId,
    this._relay,
  );
  final MethodChannel _channel;
  final _NativeMediaRelay? _relay;
  final NativePlaybackBackend backend;
  final int id, textureId;
  Future<Duration?>? _closing;

  Future<EmbeddedPlaybackState> read() async {
    if (_relay?.failed == true) throw StateError('原生播放无法读取媒体');
    return EmbeddedPlaybackState._fromWire(
      await _channel.invokeMapMethod<String, Object?>('state', {'id': id}),
    );
  }

  Future<void> setPaused(bool paused) =>
      _channel.invokeMethod<void>('pause', {'id': id, 'paused': paused});
  Future<void> seek(Duration position) => _channel.invokeMethod<void>('seek', {
    'id': id,
    'positionMs': position.isNegative ? 0 : position.inMilliseconds,
  });
  Future<void> setVolume(double value) => _channel.invokeMethod<void>(
    'volume',
    {'id': id, 'volume': _unitVolume(value)},
  );

  Future<Duration?> close() => _closing ??= _close();
  Future<Duration?> _close() async {
    final closing = _channel.invokeMapMethod<String, Object?>('close', {
      'id': id,
    });
    final stoppingRelay = _relay?.close();
    final Map<String, Object?>? result;
    try {
      result = await closing;
    } finally {
      await stoppingRelay;
    }
    final time = result?['positionMs'];
    if (time == null) return null;
    if (time is! int || time < 0) throw const FormatException('无效的返回进度');
    return Duration(milliseconds: time);
  }
}
