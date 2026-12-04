import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../net/http_client_factory.dart';

/// Exposes the fixed nanoTV loopback host and its media routes on a LAN port.
/// Binary bodies are streamed; only bounded playlists and redirects are rebased.
class LiveServiceLanProxy {
  final HttpServer _server;
  final HttpClient _client;
  final Uri _upstream;
  final Set<String> _hosts;
  int _active = 0;
  LiveServiceLanProxy._(
    this._server,
    this._client,
    this._upstream,
    this._hosts,
  );

  static Future<LiveServiceLanProxy> bind(int port, int upstreamPort) async {
    final hosts = <String>{'127.0.0.1', 'localhost'};
    for (final network in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )) {
      hosts.addAll(network.addresses.map((v) => v.address));
    }
    final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    final proxy = LiveServiceLanProxy._(
      server,
      HttpClientFactory.createHttpClient(
        directOnly: true,
        connectionTimeout: const Duration(seconds: 5),
      ),
      Uri.parse('http://127.0.0.1:$upstreamPort'),
      hosts,
    );
    server.listen((request) => unawaited(proxy._handle(request)));
    return proxy;
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    var counted = false;
    try {
      final host = Uri.tryParse(
        'http://${request.headers.value('host') ?? ''}',
      );
      if (host == null ||
          !_hosts.contains(host.host) ||
          host.port != _server.port ||
          host.userInfo.isNotEmpty ||
          host.path.isNotEmpty ||
          host.hasQuery ||
          host.hasFragment) {
        response.statusCode = HttpStatus.badRequest;
        return;
      }
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        return;
      }
      if (_active >= 32) {
        response.statusCode = HttpStatus.serviceUnavailable;
        return;
      }
      _active++;
      counted = true;
      final target = _upstream.replace(
        path: request.uri.path,
        query: request.uri.hasQuery ? request.uri.query : null,
      );
      final outbound = await _client.openUrl(request.method, target);
      outbound.followRedirects = false;
      for (final name in [
        'range',
        'if-range',
        'if-none-match',
        'if-modified-since',
        'accept',
      ]) {
        final value = request.headers.value(name);
        if (value != null) outbound.headers.set(name, value);
      }
      final incoming = await outbound.close().timeout(
        const Duration(seconds: 15),
      );
      response.statusCode = incoming.statusCode;
      const omitted = {
        'connection',
        'transfer-encoding',
        'content-length',
        'content-encoding',
      };
      incoming.headers.forEach((name, values) {
        if (!omitted.contains(name)) {
          response.headers.set(
            name,
            values
                .map((v) => v.replaceAll(_upstream.origin, host.origin))
                .toList(),
          );
        }
      });
      final type = incoming.headers.contentType?.mimeType ?? '';
      final playlist =
          type.contains('mpegurl') ||
          type == 'text/plain' ||
          request.uri.path.endsWith('.m3u') ||
          request.uri.path.endsWith('.m3u8');
      if (request.method == 'HEAD') {
        if (incoming.contentLength >= 0) {
          response.contentLength = incoming.contentLength;
        }
        await incoming.drain<void>();
      } else if (playlist) {
        final bytes = BytesBuilder(copy: false);
        await for (final block in incoming.timeout(
          const Duration(seconds: 15),
        )) {
          if (bytes.length + block.length > 5 * 1024 * 1024) {
            throw const FormatException('清单过大');
          }
          bytes.add(block);
        }
        response.add(
          utf8.encode(
            utf8
                .decode(bytes.takeBytes())
                .replaceAll(_upstream.origin, host.origin),
          ),
        );
      } else {
        if (incoming.contentLength >= 0) {
          response.contentLength = incoming.contentLength;
        }
        await response.addStream(incoming.timeout(const Duration(seconds: 20)));
      }
    } catch (_) {
      // No upstream URL, arguments, environment or process output enters logs.
      try {
        response.statusCode = HttpStatus.badGateway;
      } catch (_) {}
    } finally {
      if (counted) _active--;
      try {
        await response.close();
      } catch (_) {}
    }
  }

  Future<void> close() async {
    _client.close(force: true);
    await _server.close(force: true);
  }
}
