part of 'embedded_playback.dart';

const _hlsTypes = {
  'application/vnd.apple.mpegurl',
  'application/x-mpegurl',
  'audio/mpegurl',
  'audio/x-mpegurl',
};
const _maxHlsManifestBytes = 2 * 1024 * 1024;
const _maxHlsResources = 8192;
const _maxHlsDepth = 4;
const _crossOriginMediaHeaders = {
  'user-agent',
  'referer',
  'accept',
  'accept-language',
};

bool _hlsPrefix(List<int> bytes) => utf8
    .decode(bytes.take(64).toList(), allowMalformed: true)
    .replaceFirst('\ufeff', '')
    .trimLeft()
    .startsWith('#EXTM3U');

enum _HlsResourceKind { playlist, media, key }

class _HlsResource {
  _HlsResource(this.origin, this.kind, this.depth, this.ancestors);
  final Uri origin;
  final _HlsResourceKind kind;
  final int depth;
  final Set<Uri> ancestors;
  Future<List<int>>? document;
}

/// 清单只授权它声明的资源；播放器拿到的 URL 不携带原地址或请求凭据。
class _NativeHlsRelay implements _NativeMediaRelay {
  _NativeHlsRelay._(this._server, this._source, this._prefix);
  final HttpServer _server;
  final _RelaySource _source;
  final String _prefix;
  final _resources = <String, _HlsResource>{};
  final _paths = <(Uri, _HlsResourceKind), String>{};
  final _clients = <HttpClient>{};
  final _sockets = <Socket>{};
  bool _closed = false;
  Future<void>? _closing;
  @override
  bool failed = false;
  @override
  late final Uri uri;

  static Future<_NativeHlsRelay> bind(_RelaySource source) async {
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
      backlog: 8,
    );
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(24, (_) => random.nextInt(256)),
    );
    final relay = _NativeHlsRelay._(server, source, '/$token');
    relay.uri = Uri(
      scheme: 'http',
      host: server.address.address,
      port: server.port,
      path: relay._register(
        source.origin,
        _HlsResourceKind.playlist,
        0,
        const {},
      ),
    );
    server.listen(relay._serve);
    return relay;
  }

  Future<void> prepare() async => _document(_resources[uri.path]!).then((_) {});

  String _register(
    Uri origin,
    _HlsResourceKind kind,
    int depth,
    Set<Uri> ancestors,
  ) {
    if (depth > _maxHlsDepth ||
        (kind == _HlsResourceKind.playlist && ancestors.contains(origin))) {
      throw const FormatException('HLS 清单层级或循环引用不受支持');
    }
    final key = (origin, kind);
    final existing = _paths[key];
    if (existing != null) return existing;
    if (_resources.length >= _maxHlsResources) {
      throw const FormatException('HLS 资源数量超出限制');
    }
    final suffix = switch (kind) {
      _HlsResourceKind.playlist => 'm3u8',
      _HlsResourceKind.key => 'key',
      _HlsResourceKind.media =>
        RegExp(
              r'\.(ts|m4s|mp4|aac|vtt)$',
              caseSensitive: false,
            ).firstMatch(origin.path)?.group(1)?.toLowerCase() ??
            'bin',
    };
    final path = '$_prefix/${_resources.length}.$suffix';
    _resources[path] = _HlsResource(
      origin,
      kind,
      depth,
      Set.unmodifiable(ancestors),
    );
    _paths[key] = path;
    return path;
  }

  bool _sameOrigin(Uri a, Uri b) =>
      a.scheme == b.scheme && a.host == b.host && a.port == b.port;

  Uri _resolve(Uri base, String raw) {
    if (raw.isEmpty ||
        _controlChars.hasMatch(raw) ||
        _unsafeUrl.hasMatch(raw)) {
      throw const FormatException('无效的 HLS 资源地址');
    }
    final reference = Uri.tryParse(raw);
    if (reference == null || reference.hasFragment) {
      throw const FormatException('无效的 HLS 资源地址');
    }
    if (reference.hasScheme || reference.hasAuthority) {
      final absolute = reference.hasScheme ? raw : '${base.scheme}:$raw';
      if (!_isHttpOrigin(absolute, Uri.tryParse(absolute)) ||
          !_preservesHttpTarget(absolute, Uri.parse(absolute))) {
        throw const FormatException('HLS 资源必须使用 HTTP(S)');
      }
    } else if (reference.hasQuery &&
        raw.substring(raw.indexOf('?') + 1) != reference.query) {
      throw const FormatException('HLS 签名地址无法原样转发');
    }
    final target = base.resolveUri(reference);
    if (!target.isScheme('http') && !target.isScheme('https') ||
        target.userInfo.isNotEmpty ||
        target.hasFragment ||
        _isLoopback(target) &&
            (!_sameOrigin(target, _source.origin) ||
                _isLocalAppPath(target) ||
                target.queryParametersAll.entries.any(
                  (entry) => entry.value.any(
                    (value) => _isLocalControl(entry.key.toLowerCase(), value),
                  ),
                ))) {
      throw const FormatException('HLS 资源不能访问本机控制接口');
    }
    if (_source.transfer != null) {
      if (!_sameOrigin(target, _source.origin)) {
        throw const FormatException('Emby 转码清单包含跨站资源');
      }
      return _protectedResource(target, _source.headers);
    }
    return target;
  }

  Future<(HttpClientResponse, Uri)> _open(
    HttpClient client,
    Uri target,
    String method,
    String? range,
    String? ifRange,
  ) async {
    for (var redirects = 0; ; redirects++) {
      if (_closed) throw const HttpException('HLS 会话已关闭');
      final request = await client
          .openUrl(method, target)
          .timeout(_readTimeout);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      for (final header in _source.headers.entries) {
        if (_sameOrigin(target, _source.origin) ||
            _crossOriginMediaHeaders.contains(header.key)) {
          request.headers.set(header.key, header.value);
        }
      }
      if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
      if (ifRange != null) {
        request.headers.set(HttpHeaders.ifRangeHeader, ifRange);
      }
      final response = await request.close().timeout(_readTimeout);
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        _source.transfer?.checkStatus(response);
        return (response, target);
      }
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.listen(null).cancel();
      if (redirects >= 3 || location == null) {
        throw const FormatException('HLS 重定向次数超出限制');
      }
      target = _resolve(target, location);
    }
  }

  HttpClient _client() {
    if (_closed || _clients.length >= _maxActiveReads) {
      throw const HttpException('HLS 会话不可用');
    }
    final client = _source.createClient();
    _clients.add(client);
    return client;
  }

  void _release(HttpClient client) {
    client.close(force: true);
    _clients.remove(client);
  }

  Future<List<int>> _document(_HlsResource resource) =>
      resource.document ??= _loadDocument(resource);

  Future<List<int>> _loadDocument(_HlsResource resource) async {
    final client = _client();
    try {
      final (response, finalUri) = await _open(
        client,
        resource.origin,
        'GET',
        null,
        null,
      );
      _validateResponse(response);
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > _maxHlsManifestBytes) {
        throw const FormatException('无效的 HLS 清单响应');
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(_readTimeout)) {
        if (bytes.length + chunk.length > _maxHlsManifestBytes) {
          throw const FormatException('HLS 清单过大');
        }
        bytes.addAll(chunk);
      }
      final text = utf8.decode(bytes).replaceFirst('\ufeff', '').trim();
      final lines = const LineSplitter().convert(text);
      if (lines.isEmpty || lines.first.trim() != '#EXTM3U') {
        throw const FormatException('响应不是 HLS 清单');
      }
      final master = lines.any(
        (line) =>
            line.startsWith('#EXT-X-STREAM-INF:') ||
            line.startsWith('#EXT-X-I-FRAME-STREAM-INF:'),
      );
      if (!master && !lines.any((line) => line.trim() == '#EXT-X-ENDLIST')) {
        if (_source.transfer == null) {
          throw const FormatException('原生切换仅支持完整 HLS 点播清单');
        }
        // A transcoder may publish new segments until ENDLIST arrives.
        resource.document = null;
      }
      final ancestors = {...resource.ancestors, resource.origin, finalUri};
      String local(String raw, _HlsResourceKind kind) => _register(
        _resolve(finalUri, raw),
        kind,
        resource.depth + (kind == _HlsResourceKind.playlist ? 1 : 0),
        ancestors,
      );
      final rewritten = <String>[];
      var nextPlaylist = false;
      var mediaCount = 0;
      for (final sourceLine in lines) {
        final line = sourceLine.trim();
        if (line.isEmpty) continue;
        if (!line.startsWith('#')) {
          final kind = nextPlaylist
              ? _HlsResourceKind.playlist
              : _HlsResourceKind.media;
          if (master && !nextPlaylist) {
            throw const FormatException('无效的 HLS 主清单');
          }
          rewritten.add(local(line, kind));
          nextPlaylist = false;
          mediaCount++;
          continue;
        }
        final tag = line.split(':').first;
        if (const {
          '#EXT-X-PART',
          '#EXT-X-PRELOAD-HINT',
          '#EXT-X-RENDITION-REPORT',
          '#EXT-X-SERVER-CONTROL',
          '#EXT-X-DEFINE',
          '#EXT-X-CONTENT-STEERING',
        }.contains(tag)) {
          throw const FormatException('不支持此 HLS 扩展');
        }
        if (tag == '#EXT-X-STREAM-INF') nextPlaylist = true;
        final kind = switch (tag) {
          '#EXT-X-MEDIA' ||
          '#EXT-X-I-FRAME-STREAM-INF' => _HlsResourceKind.playlist,
          '#EXT-X-KEY' || '#EXT-X-SESSION-KEY' => _HlsResourceKind.key,
          '#EXT-X-MAP' => _HlsResourceKind.media,
          _ => null,
        };
        if (kind == null) {
          if (RegExp(r'(?:^|[:,])[A-Z-]*URI=').hasMatch(line)) {
            throw const FormatException('不支持的 HLS 外部资源声明');
          }
          rewritten.add(line);
          continue;
        }
        final attributes = _hlsAttributes(
          line.substring(line.indexOf(':') + 1),
        );
        if (kind == _HlsResourceKind.key &&
            (!const {'NONE', 'AES-128'}.contains(attributes['METHOD']) ||
                (attributes['KEYFORMAT'] != null &&
                    attributes['KEYFORMAT'] != 'identity'))) {
          throw const FormatException('不支持此 HLS 加密方式');
        }
        final reference = attributes['URI'];
        if (reference == null) {
          if (kind == _HlsResourceKind.key && attributes['METHOD'] != 'NONE' ||
              tag == '#EXT-X-MAP' ||
              tag == '#EXT-X-I-FRAME-STREAM-INF') {
            throw const FormatException('HLS 资源声明缺少地址');
          }
          rewritten.add(line);
        } else {
          final path = local(reference, kind);
          rewritten.add(
            line.replaceFirst(RegExp(r'(?<=[:,])URI="[^"]*"'), 'URI="$path"'),
          );
          if (tag == '#EXT-X-I-FRAME-STREAM-INF') mediaCount++;
        }
      }
      if (nextPlaylist || mediaCount == 0) {
        throw const FormatException('HLS 清单没有可播放资源');
      }
      return utf8.encode('${rewritten.join('\n')}\n');
    } finally {
      _release(client);
    }
  }

  void _validateResponse(HttpClientResponse response) {
    final encoding = response.headers.value(HttpHeaders.contentEncodingHeader);
    if (!const {
          HttpStatus.ok,
          HttpStatus.partialContent,
        }.contains(response.statusCode) ||
        encoding != null && encoding.toLowerCase() != 'identity') {
      throw const FormatException('HLS 资源响应不可用');
    }
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    response.done.ignore();
    HttpClient? client;
    try {
      response.persistentConnection = false;
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      final resource = _resources[request.uri.path];
      if (_closed ||
          resource == null ||
          request.uri.toString() != request.uri.path ||
          request.headers.value(HttpHeaders.hostHeader) != uri.authority) {
        return await _NativeHttpRelay._empty(response, HttpStatus.notFound);
      }
      if (!const {'GET', 'HEAD'}.contains(request.method) ||
          request.contentLength > 0 ||
          request.headers.chunkedTransferEncoding) {
        return await _NativeHttpRelay._empty(
          response,
          HttpStatus.methodNotAllowed,
        );
      }
      if (_clients.length >= _maxActiveReads) {
        return await _NativeHttpRelay._empty(
          response,
          HttpStatus.serviceUnavailable,
        );
      }
      final range = request.headers.value(HttpHeaders.rangeHeader);
      final ifRange = request.headers.value(HttpHeaders.ifRangeHeader);
      final rangeMatch = range == null ? null : _rangeRequest.firstMatch(range);
      if (range != null &&
              (rangeMatch == null ||
                  rangeMatch[1]!.isEmpty && rangeMatch[2]!.isEmpty) ||
          ifRange != null &&
              (range == null ||
                  ifRange.length > 1024 ||
                  _headerValueChars.hasMatch(ifRange))) {
        return await _NativeHttpRelay._empty(response, HttpStatus.badRequest);
      }
      if (resource.kind == _HlsResourceKind.playlist) {
        final bytes = await _document(resource);
        response.headers.contentType = ContentType(
          'application',
          'vnd.apple.mpegurl',
        );
        response.contentLength = bytes.length;
        if (request.method == 'GET') response.add(bytes);
        return await response.close();
      }
      final upstreamClient = client = _client();
      final (upstream, _) = await _open(
        upstreamClient,
        resource.origin,
        request.method,
        range,
        ifRange,
      );
      if (upstream.statusCode == HttpStatus.requestedRangeNotSatisfiable &&
          range != null) {
        final value = upstream.headers.value(HttpHeaders.contentRangeHeader);
        if (value != null && _unsatisfiedRange.hasMatch(value)) {
          response.headers.set(HttpHeaders.contentRangeHeader, value);
        }
        return await _NativeHttpRelay._empty(response, upstream.statusCode);
      }
      _validateResponse(upstream);
      if (upstream.statusCode == HttpStatus.partialContent) {
        _partialSpan(upstream, range);
      }
      final type = upstream.headers.contentType?.mimeType.toLowerCase();
      if (type == 'text/html' ||
          type == 'application/json' ||
          _hlsTypes.contains(type)) {
        throw const FormatException('HLS 分片返回了非媒体内容');
      }
      response.statusCode = upstream.statusCode;
      for (final name in [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
        HttpHeaders.etagHeader,
        HttpHeaders.lastModifiedHeader,
      ]) {
        final value = upstream.headers.value(name);
        if (value != null &&
            value.length <= 1024 &&
            !_headerValueChars.hasMatch(value)) {
          response.headers.set(name, value);
        }
      }
      if (upstream.contentLength >= 0) {
        response.contentLength = upstream.contentLength;
      }
      if (request.method == 'HEAD') return await response.close();
      if (resource.kind == _HlsResourceKind.key) {
        final bytes = <int>[];
        await for (final chunk in upstream.timeout(_readTimeout)) {
          if (bytes.length + chunk.length > 16) {
            throw const FormatException('无效的 AES-128 密钥长度');
          }
          bytes.addAll(chunk);
        }
        if (bytes.length != 16) throw const FormatException('无效的 AES-128 密钥长度');
        response.contentLength = bytes.length;
        response.add(bytes);
        return await response.close();
      }
      await _stream(response, upstream, upstreamClient);
    } catch (error) {
      if (!_closed && request.method == 'GET') {
        failed = true;
        _source.transfer?.record(error);
      }
      try {
        response.headers.clear();
        response.persistentConnection = false;
        await _NativeHttpRelay._empty(response, HttpStatus.badGateway);
      } catch (_) {}
    } finally {
      if (client != null) _release(client);
    }
  }

  Future<void> _stream(
    HttpResponse response,
    HttpClientResponse upstream,
    HttpClient client,
  ) async {
    final status = response.statusCode;
    final headers = StringBuffer(
      'HTTP/1.1 $status ${status == HttpStatus.partialContent ? 'Partial Content' : 'OK'}\r\n'
      'Connection: close\r\nCache-Control: no-store\r\n',
    );
    for (final name in [
      HttpHeaders.contentTypeHeader,
      HttpHeaders.contentRangeHeader,
      HttpHeaders.acceptRangesHeader,
      HttpHeaders.etagHeader,
      HttpHeaders.lastModifiedHeader,
    ]) {
      final value = response.headers.value(name);
      if (value != null) headers.write('$name: $value\r\n');
    }
    if (upstream.contentLength >= 0) {
      headers.write('Content-Length: ${upstream.contentLength}\r\n');
    }
    headers.write('\r\n');
    // 首段校验前即观察下游 EOF；不能把 seek 撤销等到上游超时后记为媒体故障。
    final socket = await response.detachSocket(writeHeaders: false);
    socket.done.ignore();
    _sockets.add(socket);
    final body = StreamIterator(upstream.timeout(_readTimeout));
    var disconnected = false;
    var sentHeaders = false;
    void disconnect() {
      disconnected = true;
      client.close(force: true);
      socket.destroy();
    }

    final peer = socket.listen(
      (_) => disconnect(),
      onDone: disconnect,
      onError: (Object _, StackTrace __) => disconnect(),
    );
    try {
      if (_closed) return;
      final (prefix, chunks) = await _readPrefix(body, 64);
      if (_closed || disconnected) return;
      final text = utf8
          .decode(prefix, allowMalformed: true)
          .trimLeft()
          .toLowerCase();
      if (_hlsPrefix(prefix) ||
          text.startsWith('<!doctype') ||
          text.startsWith('<html')) {
        throw const FormatException('HLS 分片返回了清单或网页');
      }
      socket.add(ascii.encode(headers.toString()));
      sentHeaders = true;
      var remaining = upstream.contentLength;
      Future<void> send(List<int> chunk) async {
        if (_closed || disconnected) return;
        if (remaining >= 0) {
          remaining -= chunk.length;
          if (remaining < 0) throw const FormatException('HLS 分片长度不正确');
        }
        socket.add(chunk);
        try {
          await socket.flush();
        } on SocketException {
          disconnect();
        }
      }

      for (final chunk in chunks) {
        await send(chunk);
      }
      while (!_closed && !disconnected && await body.moveNext()) {
        await send(body.current);
      }
      if (!_closed && !disconnected && remaining > 0) {
        throw const FormatException('HLS 分片未完整返回');
      }
      await socket.close();
    } catch (error) {
      if (!_closed && !disconnected) {
        failed = true;
        _source.transfer?.record(error);
        if (!sentHeaders) {
          try {
            socket.add(
              ascii.encode(
                'HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n'
                'Cache-Control: no-store\r\nContent-Length: 0\r\n\r\n',
              ),
            );
            await socket.flush();
          } on SocketException {
            disconnect();
          }
        }
        rethrow;
      }
    } finally {
      socket.destroy();
      _sockets.remove(socket);
      await peer.cancel();
      await body.cancel();
    }
  }

  @override
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    for (final socket in _sockets) {
      socket.destroy();
    }
    for (final client in _clients) {
      client.close(force: true);
    }
    await _server.close(force: true);
  }
}

Map<String, String> _hlsAttributes(String value) {
  final attributes = <String, String>{};
  final pattern = RegExp(r'([A-Z0-9-]+)=(?:"([^"\r\n]*)"|([^,\s]+))(?:,|$)');
  var cursor = 0;
  for (final match in pattern.allMatches(value)) {
    if (match.start != cursor || attributes.containsKey(match[1])) {
      throw const FormatException('无效的 HLS 属性');
    }
    if (match[1] == 'URI' && match[2] == null) {
      throw const FormatException('HLS URI 必须使用引号');
    }
    attributes[match[1]!] = match[2] ?? match[3]!;
    cursor = match.end;
  }
  if (cursor != value.length) throw const FormatException('无效的 HLS 属性');
  return attributes;
}
