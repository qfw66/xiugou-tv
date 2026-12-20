import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import '../net/http_client_factory.dart';
import 'dash_segment_manifest.dart';

/// An immutable per-open manifest, owned by the player using it.
class DashManifestInput {
  DashManifestInput._(this.uri, this._server);
  final Uri uri;
  final HttpServer _server;

  Future<void> openWithCleanup(Future<void> Function() open) async {
    try {
      await open();
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<void> close() async {
    await _server.close(force: true);
  }

  static bool candidate(String url) {
    final u = Uri.tryParse(url);
    return u != null &&
        const ['http', 'https'].contains(u.scheme) &&
        (u.path.toLowerCase().endsWith('.mpd') ||
            u.queryParameters['type'] == 'mpd');
  }

  static Future<DashManifestInput?> prepare(
    String url,
    Map<String, String> headers,
  ) async {
    if (!candidate(url)) return null;
    final origin = Uri.parse(url);
    final client = HttpClientFactory.createHttpClient(
      connectionTimeout: const Duration(seconds: 8),
    );
    Future<(Uint8List, Uri)> fetch(
      Uri uri,
      int limit, [
      int? start,
      int? end,
    ]) async {
      var current = uri;
      for (var redirects = 0; redirects < 6; redirects++) {
        final request = await client
            .getUrl(current)
            .timeout(const Duration(seconds: 8));
        request.followRedirects = false;
        final sameOrigin =
            origin.scheme == current.scheme &&
            origin.host == current.host &&
            origin.port == current.port;
        for (final h in headers.entries) {
          final key = h.key.toLowerCase();
          if (const [
            'host',
            'range',
            'content-length',
            'connection',
          ].contains(key))
            continue;
          if (sameOrigin ||
              const [
                'referer',
                'user-agent',
                'accept',
                'accept-language',
              ].contains(key))
            request.headers.set(h.key, h.value);
        }
        if (start != null)
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
        final response = await request.close().timeout(
          const Duration(seconds: 8),
        );
        if (response.isRedirect) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null)
            throw const FormatException('DASH redirect has no location');
          final next = current.resolve(location);
          if (!const ['http', 'https'].contains(next.scheme) ||
              next.userInfo.isNotEmpty)
            throw const FormatException('Unsupported DASH redirect');
          current = next;
          await response.drain<void>().timeout(const Duration(seconds: 8));
          continue;
        }
        if (start == null
            ? response.statusCode != 200
            : response.statusCode != 206)
          throw const FormatException('DASH request failed');
        if (start != null) {
          final match = RegExp(r'^bytes (\d+)-(\d+)/(?:\d+|\*)$').firstMatch(
            response.headers.value(HttpHeaders.contentRangeHeader) ?? '',
          );
          if (match == null ||
              int.parse(match[1]!) != start ||
              int.parse(match[2]!) != end)
            throw const FormatException('DASH range mismatch');
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.timeout(
          const Duration(seconds: 8),
        )) {
          if (bytes.length + chunk.length > limit)
            throw const FormatException('DASH response exceeds limit');
          bytes.add(chunk);
        }
        return (bytes.takeBytes(), current);
      }
      throw const FormatException('Too many DASH redirects');
    }

    Future<DashManifestInput?> prepareInput() async {
      final (bytes, effectiveOrigin) = await fetch(origin, 2 * 1024 * 1024);
      final xml = utf8.decode(bytes);
      final converted = await convertDashSegmentBase(
        xml,
        effectiveOrigin,
        (u, a, b) async => (await fetch(u, b - a + 1, a, b)).$1,
      );
      if (converted == null) return null;
      final payload = utf8.encode(converted);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final token = base64Url.encode(
        List.generate(24, (_) => Random.secure().nextInt(256)),
      );
      final path = '/$token/manifest.mpd';
      server.listen((request) async {
        try {
          if (request.uri.path != path ||
              !const ['GET', 'HEAD'].contains(request.method)) {
            request.response.statusCode = 404;
          } else {
            request.response.headers.contentType = ContentType(
              'application',
              'dash+xml',
            );
            request.response.contentLength = payload.length;
            if (request.method == 'GET') request.response.add(payload);
          }
          await request.response.close();
        } catch (_) {
          try {
            await request.response.close();
          } catch (_) {}
        }
      });
      return DashManifestInput._(
        Uri.parse('http://127.0.0.1:${server.port}$path'),
        server,
      );
    }

    try {
      return await prepareInput().timeout(const Duration(seconds: 20));
    } on Exception {
      // Preserve native handling for unsupported manifests and unavailable indexes.
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
