import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../api/netdisk_public_share.dart';
import '../api/playback_resolution.dart';
import '../danmaku/danmaku_api.dart';
import '../net/http_client_factory.dart';
import '../player/models/player_state.dart';
import 'push_share_catalog.dart';

/// A successful detail/player RPC may still be a share page. Read only the
/// response prefix, with the same headers and network route as playback.
Future<void> checkPushMedia(MediaPlaySpec spec, PlaybackResolveRequest? resolution) async {
  final uri = Uri.tryParse(spec.url);
  if (publicNetdiskShareAddress(spec.url) != null ||
      RegExp(r'\.x?html?$', caseSensitive: false).hasMatch(uri?.path ?? '')) {
    throw PushShareFailure.html;
  }
  if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) return;
  final limit = resolution?.remaining ?? const Duration(seconds: 12);
  final client = HttpClientFactory.createHttpClient(
    connectionTimeout: limit,
    proxy: DanmakuApi.systemProxy,
    bypassLoopback: true,
  );
  final cancel = resolution?.cancelToken.onCancel(() => client.close(force: true));
  try {
    await (() async {
      final request = await client.getUrl(uri);
      spec.headers?.forEach(request.headers.set);
      request.maxRedirects = 5;
      final response = await request.close();
      if (response.statusCode == 401) throw PushShareFailure.login;
      if (response.statusCode == 410 || response.statusCode == 404) throw PushShareFailure.expired;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw PushShareFailure('站源媒体请求返回 HTTP ${response.statusCode}，请更换线路或检查该站权限');
      }
      if (const {
        'text/html',
        'application/xhtml+xml',
      }.contains(response.headers.contentType?.mimeType)) {
        throw PushShareFailure.html;
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk.take(math.min(512 - bytes.length, chunk.length)));
        final prefix = utf8
            .decode(bytes, allowMalformed: true)
            .replaceFirst('\uFEFF', '')
            .trimLeft();
        if (RegExp(
          r'^(?:<!doctype\s+html|<html\b|<head\b|<body\b)',
          caseSensitive: false,
        ).hasMatch(prefix)) {
          throw PushShareFailure.html;
        }
        if (bytes.length >= 512 ||
            (prefix.isNotEmpty && !prefix.startsWith('<') && bytes.length >= 4)) {
          break;
        }
      }
      if (bytes.isEmpty) throw const PushShareFailure('站源返回了空媒体，请更换线路');
    })().timeout(limit);
  } finally {
    cancel?.call();
    client.close(force: true);
  }
}
