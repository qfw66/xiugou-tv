import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xiugou_tv/core/player/dash_manifest_input.dart';

Uint8List _sidx() {
  final data = ByteData(56);
  data.setUint32(0, 56);
  data.setUint8(4, 0x73);
  data.setUint8(5, 0x69);
  data.setUint8(6, 0x64);
  data.setUint8(7, 0x78);
  data.setUint8(8, 0);
  data.setUint32(12, 1);
  data.setUint32(16, 1000);
  data.setUint32(20, 0);
  data.setUint32(24, 7);
  data.setUint16(30, 2);
  data.setUint32(32, 100);
  data.setUint32(36, 5000);
  data.setUint32(44, 200);
  data.setUint32(48, 4000);
  return data.buffer.asUint8List();
}

const _mpd =
    '<MPD type="static"><Period><AdaptationSet mimeType="video/mp4">'
    '<Representation id="v"><BaseURL>v.mp4</BaseURL>'
    '<SegmentBase indexRange="0-55"><Initialization range="0-0"/>'
    '</SegmentBase></Representation></AdaptationSet></Period></MPD>';

Future<HttpServer> _startServer(
  Future<void> Function(HttpRequest request) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen(handler);
  return server;
}

Future<String> _readResponse(HttpClient client, Uri uri) async {
  final request = await client.getUrl(uri);
  final response = await request.close();
  expect(response.statusCode, HttpStatus.ok);
  expect(response.headers.contentType?.mimeType, 'application/dash+xml');
  return utf8.decode(
    await response.fold<List<int>>(<int>[], (all, chunk) {
      all.addAll(chunk);
      return all;
    }),
  );
}

void main() {
  test(
    'follows the MPD redirect and ranges the relative media URL at its final path',
    () async {
      final paths = <String>[];
      final ranges = <String?>[];
      final server = await _startServer((request) async {
        paths.add(request.uri.path);
        ranges.add(request.headers.value(HttpHeaders.rangeHeader));
        if (request.uri.path == '/entry.mpd') {
          request.response.statusCode = HttpStatus.found;
          request.response.headers.set(
            HttpHeaders.locationHeader,
            '/cdn/final.mpd',
          );
        } else if (request.uri.path == '/cdn/final.mpd') {
          request.response.headers.contentType = ContentType(
            'application',
            'dash+xml',
          );
          request.response.write(_mpd);
        } else if (request.uri.path == '/cdn/v.mp4') {
          final bytes = _sidx();
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-55/1000',
          );
          request.response.add(bytes);
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final prepared = await DashManifestInput.prepare(
        'http://127.0.0.1:${server.port}/entry.mpd',
        const <String, String>{},
      );

      expect(prepared, isNotNull);
      expect(paths, <String>['/entry.mpd', '/cdn/final.mpd', '/cdn/v.mp4']);
      expect(ranges, <String?>[null, null, 'bytes=0-55']);
      await prepared!.close();
    },
  );

  test(
    'forwards Referer and User-Agent headers to the index request',
    () async {
      String? referer;
      String? userAgent;
      final server = await _startServer((request) async {
        if (request.uri.path == '/manifest.mpd') {
          request.response.write(_mpd);
        } else if (request.uri.path == '/v.mp4') {
          referer = request.headers.value(HttpHeaders.refererHeader);
          userAgent = request.headers.value(HttpHeaders.userAgentHeader);
          final bytes = _sidx();
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-55/1000',
          );
          request.response.add(bytes);
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final prepared = await DashManifestInput.prepare(
        'http://127.0.0.1:${server.port}/manifest.mpd',
        const <String, String>{
          'Referer': 'https://ref.example/page',
          'User-Agent': 'DashInputTest/1.0',
        },
      );

      expect(prepared, isNotNull);
      expect(referer, 'https://ref.example/page');
      expect(userAgent, 'DashInputTest/1.0');
      await prepared!.close();
    },
  );

  test(
    'returns null when an index response has an invalid Content-Range',
    () async {
      final server = await _startServer((request) async {
        if (request.uri.path == '/manifest.mpd') {
          request.response.write(_mpd);
        } else if (request.uri.path == '/v.mp4') {
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 1-56/1000',
          );
          request.response.add(_sidx());
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final prepared = await DashManifestInput.prepare(
        'http://127.0.0.1:${server.port}/manifest.mpd',
        const <String, String>{},
      );

      expect(prepared, isNull);
    },
  );

  test(
    'serves the converted MPD through loopback and stops serving after close',
    () async {
      final server = await _startServer((request) async {
        if (request.uri.path == '/manifest.mpd') {
          request.response.write(_mpd);
        } else if (request.uri.path == '/v.mp4') {
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-55/1000',
          );
          request.response.add(_sidx());
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));

      final prepared = await DashManifestInput.prepare(
        'http://127.0.0.1:${server.port}/manifest.mpd',
        const <String, String>{},
      );
      expect(prepared, isNotNull);

      expect(prepared!.uri.scheme, 'http');
      expect(InternetAddress(prepared.uri.host).isLoopback, isTrue);
      final loopbackClient = HttpClient();
      addTearDown(() => loopbackClient.close(force: true));
      final converted = await _readResponse(loopbackClient, prepared.uri);
      expect(converted, contains('SegmentList'));
      expect(converted, isNot(contains('SegmentBase')));
      expect(converted, contains('mediaRange="63-162"'));
      expect(converted, contains('mediaRange="163-362"'));
      expect(converted, contains('http://127.0.0.1:${server.port}/v.mp4'));
      loopbackClient.close(force: true);

      await prepared.close();
      final closedClient = HttpClient()
        ..connectionTimeout = const Duration(seconds: 2);
      addTearDown(() => closedClient.close(force: true));
      await expectLater(
        _readResponse(closedClient, prepared.uri),
        throwsA(isA<SocketException>()),
      );
    },
  );

  test('does not prepare an unrelated URL candidate', () async {
    var requests = 0;
    final server = await _startServer((request) async {
      requests++;
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));

    final prepared = await DashManifestInput.prepare(
      'http://127.0.0.1:${server.port}/video.ts',
      const <String, String>{},
    );

    expect(prepared, isNull);
    expect(requests, 0);
  });
}
