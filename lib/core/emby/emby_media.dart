import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../player/source_subtitle.dart';
import 'emby_api.dart';
import 'emby_repository.dart';

Uri? _resource(EmbyAccount account, String raw) {
  final base = Uri.parse(account.address);
  final ref = Uri.tryParse(raw);
  if (raw.isEmpty ||
      ref == null ||
      ref.userInfo.isNotEmpty ||
      ref.hasFragment ||
      ref.pathSegments.any(
        (p) => p == '..' || p.contains('/') || p.contains('\\'),
      )) {
    return null;
  }
  final uri = base.replace(path: '${base.path}/').resolveUri(ref);
  if (!uri.isScheme('http') && !uri.isScheme('https') ||
      uri.origin != base.origin) {
    return null;
  }
  var path = uri.path;
  if (!path.startsWith('${base.path}/')) {
    if (ref.hasAuthority) return null;
    path =
        '${base.path}/${path.replaceFirst(RegExp(r'^/?(?:emby/)?', caseSensitive: false), '')}';
  }
  final query = Map.of(uri.queryParametersAll)
    ..removeWhere(
      (key, _) => const {
        'api_key',
        'apikey',
        'token',
        'x-emby-token',
        'access_token',
        'authorization',
        'cookie',
      }.contains(key.toLowerCase()),
    );
  final safe = uri.replace(path: path, queryParameters: query);
  if (account.token.isNotEmpty &&
      Uri.decodeFull(safe.toString()).contains(account.token)) {
    return null;
  }
  return safe;
}

class EmbyMedia {
  EmbyMedia(this.method, this.url, this.source, this.sessionId, this.headers);
  final String method, sessionId;
  final Uri url;
  final EmbySource source;
  final Map<String, String> headers;
  bool get transcode => method == 'Transcode';
  bool get hls => url.path.toLowerCase().endsWith('.m3u8');
  static List<EmbyMedia> options(
    EmbyAccount account,
    EmbyVideo video,
    Json info, {
    String? selected,
  }) {
    final session = textOf(info['PlaySessionId']);
    if (session.isEmpty) throw const EmbyException('服务器未返回播放会话，请重试。');
    final direct = <EmbyMedia>[], streams = <EmbyMedia>[], hls = <EmbyMedia>[];
    for (final data in rowsOf(info['MediaSources'])) {
      final source = EmbySource(data);
      if (source.id.isEmpty ||
          selected != null && selected.isNotEmpty && selected != source.id) {
        continue;
      }
      final extra = <String, String>{
        for (final h in objectOf(data['RequiredHttpHeaders']).entries)
          if (const {
                'user-agent',
                'referer',
                'origin',
              }.contains(h.key.toLowerCase()) &&
              h.value is String)
            h.key.toLowerCase(): h.value as String,
      };
      final supported = const {
        'mp4',
        'm4v',
        'mov',
        'mkv',
        'avi',
        'webm',
        'wmv',
      }.contains(source.container);
      final path = _resource(account, textOf(data['Path']));
      final allowedDirect = data['SupportsDirectPlay'] == true && supported;
      if (allowedDirect &&
          path != null &&
          Uri.tryParse(textOf(data['Path']))?.hasAuthority == true &&
          path.path.startsWith('${Uri.parse(account.address).path}/Videos/')) {
        direct.add(EmbyMedia('DirectPlay', path, source, session, extra));
      }
      final endpoint = _resource(account, textOf(data['DirectStreamUrl']));
      if ((data['SupportsDirectStream'] == true ||
              allowedDirect ||
              endpoint != null) &&
          supported) {
        final url =
            endpoint ??
            Uri.parse(
              '${account.address}/Videos/${Uri.encodeComponent(video.id)}/stream.${source.container}',
            );
        streams.add(
          EmbyMedia(
            'DirectStream',
            url.replace(
              queryParameters: {
                ...url.queryParameters,
                if (endpoint == null) 'Static': 'true',
                'MediaSourceId': source.id,
                'PlaySessionId': session,
                'DeviceId': account.deviceId,
              },
            ),
            source,
            session,
            extra,
          ),
        );
      }
      final transcoding = _resource(account, textOf(data['TranscodingUrl']));
      if (transcoding != null && data['SupportsTranscoding'] != false) {
        final query = Map.of(transcoding.queryParameters)
          ..removeWhere(
            (k, _) => {
              'playsessionid',
              'deviceid',
              'mediasourceid',
            }.contains(k.toLowerCase()),
          );
        hls.add(
          EmbyMedia(
            'Transcode',
            transcoding.replace(
              queryParameters: {
                ...query,
                'PlaySessionId': session,
                'DeviceId': account.deviceId,
                'MediaSourceId': source.id,
              },
            ),
            source,
            session,
            extra,
          ),
        );
      }
    }
    return [...direct, ...streams, ...hls];
  }
}

/// Only the authenticated process can fetch Emby subtitles. The child sees a
/// one-session loopback capability for each text track, like the video relay.
class EmbySubtitles {
  HttpServer? _server;
  final _indices = <int>[];
  List<int> get indices => _indices;
  Future<List<SourceSubtitle>> open(
    EmbyMedia media,
    EmbyVideo video,
    EmbyAccount account,
    Map<String, String> headers,
    String id,
  ) async {
    final paths = <String, SourceSubtitle>{};
    for (final s in media.source.streams) {
      if (s['Type'] != 'Subtitle' ||
          s['Index'] == null ||
          s['IsTextSubtitleStream'] == false ||
          (!media.transcode &&
              s['IsExternal'] != true &&
              s['DeliveryMethod'] != 'External')) {
        continue;
      }
      if (!const {
            'srt',
            'vtt',
            'webvtt',
            'subrip',
            'ass',
            'ssa',
            'mov_text',
            'text',
          }.contains(textOf(s['Codec']).toLowerCase()) &&
          s['IsTextSubtitleStream'] != true) {
        continue;
      }
      final index = numberOf(s['Index']);
      final path =
          '/Videos/${Uri.encodeComponent(video.id)}/${Uri.encodeComponent(media.source.id)}/Subtitles/$index/Stream.srt';
      final uri =
          _resource(account, textOf(s['DeliveryUrl'])) ??
          _resource(account, path);
      if (uri == null) continue;
      final track = SourceSubtitle.parse([
        {'url': uri.toString(), 'name': EmbySource.trackName(s)},
      ]).firstOrNull;
      if (track == null) continue;
      paths['/$id/$index.srt'] = track;
      _indices.add(index);
    }
    if (paths.isEmpty) return const [];
    final server = _server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final host = '127.0.0.1:${server.port}';
    server.listen((req) async {
      final response = req.response;
      response.done.ignore();
      try {
        final track = paths[req.uri.path];
        if (track == null ||
            req.method != 'GET' ||
            req.headers.host != '127.0.0.1' ||
            req.uri.hasQuery) {
          response.statusCode = 404;
          return;
        }
        final text = await track.readText(
          mediaUrl: account.address,
          headers: headers,
        );
        response.headers.contentType = ContentType.text;
        response.headers.set('Cache-Control', 'no-store');
        response.add(utf8.encode(text));
      } catch (_) {
        response.statusCode = 502;
      } finally {
        response.close().ignore();
      }
    });
    return SourceSubtitle.parse([
      for (final entry in paths.entries)
        {'name': entry.value.name, 'url': 'http://$host${entry.key}'},
    ]);
  }

  Future<void> close() async {
    await _server?.close(force: true);
  }
}
