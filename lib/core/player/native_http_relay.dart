part of 'embedded_playback.dart';

final _controlChars = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]');
final _videoExtension = RegExp(
  r'\.(mp4|m4v|mov|mkv|avi|webm|wmv)$',
  caseSensitive: false,
);

enum _LocalMediaRoute { fixed, guard, companion, blocked }

final _localAppPath = RegExp(
  r'^/(proxy|script-proxy|java-proxy|netdisk|kaiser|spider|cat|ui|script-danmaku|health|shutdown|config)(/|$)',
  caseSensitive: false,
);
final _guardTokenPath = RegExp(r'^/proxy/([A-Za-z0-9_-]+)$');
final _javaProxyPath = RegExp(r'^/java-proxy/[A-Za-z0-9_-]{32}$');
final _netdiskPath = RegExp(r'^/netdisk/[0-9a-f]{24}$');
final _scriptToken = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');
const _localControlParameters = {
  'x-catvod-settings',
  'settings',
  'settings_token',
  'settings_data',
};
const _localOperationNames = {'do', 'action', 'op', 'type'};
const _localControlOperations = {
  'ck',
  'config',
  'settings',
  'login',
  'logout',
  'qrcode',
  'save',
  'reset',
};

bool _isLocalControl(String name, String value) =>
    _localControlParameters.contains(name) ||
    (_localOperationNames.contains(name) &&
        _localControlOperations.contains(value.trim().toLowerCase()));

bool _isLocalAppPath(Uri uri) {
  // The Java HTTP server routes using the decoded path.
  try {
    return _localAppPath.hasMatch(Uri.decodeComponent(uri.path));
  } on FormatException {
    return true;
  } on ArgumentError {
    return true;
  }
}

_LocalMediaRoute _localMediaRoute(Uri uri, int? companionPort) {
  final canonical = uri.host == '127.0.0.1' && uri.isScheme('http');
  final path = uri.path;
  if (uri.port == companionPort) {
    if (!canonical) return _LocalMediaRoute.blocked;
    if (_netdiskPath.hasMatch(path) && !uri.hasQuery) {
      return _LocalMediaRoute.companion;
    }
    final params = _mediaProxyQuery(uri.query);
    if (params != null &&
        (_javaProxyPath.hasMatch(path) ||
            (path == '/script-proxy' || path.startsWith('/script-proxy/')) &&
                params['do'] == 'py' &&
                _scriptToken.hasMatch(params['token'] ?? '') &&
                params['sitekey']?.isNotEmpty == true)) {
      return _LocalMediaRoute.companion;
    }
    return _LocalMediaRoute.blocked;
  }
  // GuardProxyServer has its own listeners, not the manager RPC port.
  // These two forms are the only ones it publishes to players.
  if (uri.port >= 9978 && uri.port < 10000) {
    if (!canonical) return _LocalMediaRoute.blocked;
    String? query;
    if (path == '/proxy' && uri.hasQuery) {
      query = uri.query;
    } else if (!uri.hasQuery) {
      final token = _guardTokenPath.firstMatch(path);
      if (token == null) return _LocalMediaRoute.blocked;
      try {
        query = utf8.decode(base64Url.decode(base64Url.normalize(token[1]!)));
      } on FormatException {
        return _LocalMediaRoute.blocked;
      }
    }
    final params = query == null ? null : _mediaProxyQuery(query);
    if (params == null || params['do']?.isNotEmpty != true) {
      return _LocalMediaRoute.blocked;
    }
    return _LocalMediaRoute.guard;
  }
  return _isLocalAppPath(uri)
      ? _LocalMediaRoute.blocked
      : _LocalMediaRoute.fixed;
}

Map<String, String>? _mediaProxyQuery(String query) {
  if (_controlChars.hasMatch(query) || query.contains('#')) return null;
  try {
    final params = <String, String>{};
    final decoded = Uri.parse('http://localhost/?$query').queryParametersAll;
    for (final entry in decoded.entries) {
      final name = entry.key.toLowerCase();
      if (entry.value.length != 1 ||
          params.containsKey(name) ||
          _isLocalControl(name, entry.value.single)) {
        return null;
      }
      params[name] = entry.value.single;
    }
    return params;
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

final _httpAuthority = RegExp(r'^https?://([^/?#]+)', caseSensitive: false);
final _unsafeUrl = RegExp(
  r'[\\<>"{}|^` ]|%(?:[01][0-9a-f]|7f|(?![0-9a-f]{2}))',
  caseSensitive: false,
);
final _headerValueChars = RegExp(r'[^\x09\x20-\x7e]');
final _headerNameChars = RegExp(r"[^!#$%&'*+.^_`|~0-9A-Za-z-]");
const _reservedHeaders = {
  'connection',
  'content-encoding',
  'content-length',
  'expect',
  'host',
  'if-range',
  'keep-alive',
  'proxy-authenticate',
  'proxy-authorization',
  'proxy-connection',
  'range',
  'te',
  'trailer',
  'transfer-encoding',
  'upgrade',
};

bool _isHttpOrigin(String raw, Uri? uri) {
  final authority = _httpAuthority.firstMatch(raw)?.group(1);
  return uri != null &&
      authority != null &&
      !authority.contains(RegExp(r'[@%]')) &&
      uri.host.isNotEmpty &&
      uri.port > 0 &&
      uri.port <= 65535 &&
      !uri.hasFragment &&
      !_controlChars.hasMatch(raw) &&
      !_unsafeUrl.hasMatch(raw);
}

// invariant: don't let URI normalization change a signed request target.
bool _preservesHttpTarget(String raw, Uri uri) =>
    raw.substring(_httpAuthority.firstMatch(raw)!.end) ==
    '${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';

bool _isLoopback(Uri uri) {
  final host = uri.host;
  if (const {'localhost', 'localhost.', '0.0.0.0', '::'}.contains(host)) {
    return true;
  }
  final ip = InternetAddress.tryParse(host);
  if (ip == null || ip.isLoopback) return ip != null;
  final bytes = ip.rawAddress;
  return bytes.length == 16 &&
      bytes[10] == 0xff &&
      bytes[11] == 0xff &&
      bytes[12] == 127 &&
      bytes.take(10).every((byte) => byte == 0);
}

Map<String, String>? _relayHeaders(Map<String, String>? original) {
  final headers = <String, String>{};
  var size = 0;
  for (final entry in (original ?? const <String, String>{}).entries) {
    final name = entry.key.toLowerCase();
    final value = entry.value;
    size += name.length + value.length;
    if (size > 32 * 1024 ||
        name.isEmpty ||
        _headerNameChars.hasMatch(entry.key) ||
        _headerValueChars.hasMatch(value) ||
        headers.containsKey(name) ||
        _reservedHeaders.contains(name) ||
        (name == HttpHeaders.acceptEncodingHeader &&
            value.toLowerCase() != 'identity')) {
      return null;
    }
    headers[name] = value;
  }
  return headers;
}

class _RelaySource {
  const _RelaySource(this.origin, this.extension, this.headers, this.route);
  final Uri origin;
  final String? extension;
  final Map<String, String> headers;
  final _LocalMediaRoute route;

  HttpClient createClient() {
    final legacyProxy = HttpClientFactory.hasExplicitOutboundProxy
        ? null
        : DanmakuApi.systemProxy();
    return HttpClientFactory.createHttpClient(
        connectionTimeout: _readTimeout,
        // Keep environment fallback when no Windows proxy is configured.
        // External manifest resources still select their own target route.
        proxy: legacyProxy == null ? null : () => legacyProxy,
        bypassLoopback: true,
      )
      ..autoUncompress = false
      ..userAgent = null;
  }

  Future<HttpClientResponse> open(
    HttpClient client,
    String method,
    String? range,
    String? ifRange,
  ) async {
    var target = origin;
    for (var redirects = 0; ; redirects++) {
      final request = await client
          .openUrl(method, target)
          .timeout(_readTimeout);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      headers.forEach(request.headers.set);
      if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
      if (ifRange != null) {
        request.headers.set(HttpHeaders.ifRangeHeader, ifRange);
      }
      final upstream = await request.close().timeout(_readTimeout);
      if (!const {301, 302, 303, 307, 308}.contains(upstream.statusCode)) {
        return upstream;
      }
      final next = _redirect(
        target,
        upstream.headers.value(HttpHeaders.locationHeader),
      );
      if (next == null || redirects >= 3 || next == target) {
        throw const FormatException('Unsupported media redirect');
      }
      await upstream.listen(null).cancel();
      target = next;
    }
  }

  Uri? _redirect(Uri from, String? location) {
    // Capabilities and extensionless inputs only authorize the selected URL.
    if (route != _LocalMediaRoute.fixed ||
        extension == null ||
        location == null ||
        location.isEmpty ||
        _controlChars.hasMatch(location) ||
        _unsafeUrl.hasMatch(location)) {
      return null;
    }
    final reference = Uri.tryParse(location);
    if (reference == null || reference.hasFragment) return null;
    if (reference.hasScheme || reference.hasAuthority) {
      final raw = reference.hasScheme ? location : '${origin.scheme}:$location';
      final absolute = Uri.tryParse(raw);
      if (absolute == null ||
          !_isHttpOrigin(raw, absolute) ||
          !_preservesHttpTarget(raw, absolute)) {
        return null;
      }
    } else if (reference.hasQuery &&
        location.substring(location.indexOf('?') + 1) != reference.query) {
      return null;
    }
    final target = from.resolveUri(reference);
    return target.scheme == origin.scheme &&
            target.host == origin.host &&
            target.port == origin.port &&
            target.userInfo.isEmpty &&
            _videoExtension.hasMatch(target.path) &&
            !(_isLoopback(target) && _isLocalAppPath(target))
        ? target
        : null;
  }
}

final _rangeRequest = RegExp(r'^bytes=(\d{0,19})-(\d{0,19})$');
final _rangeResponse = RegExp(r'^bytes (\d{1,19})-(\d{1,19})/(\d{1,19})$');
final _unsatisfiedRange = RegExp(r'^bytes \*/\d{1,19}$');
const _mediaTypes = {
  'application/octet-stream',
  'binary/octet-stream',
  'application/mp4',
  'video/mp4',
  'video/x-m4v',
  'video/quicktime',
  'video/x-quicktime',
  'video/x-matroska',
  'video/webm',
  'video/x-msvideo',
  'video/avi',
  'video/msvideo',
  'video/x-ms-wmv',
  'video/x-ms-asf',
  'application/vnd.ms-asf',
};

const _readTimeout = Duration(seconds: 8);
const _maxActiveReads = 8;

typedef _DetectedMedia = ({String extension, String type, int total});
typedef _ByteSpan = ({int start, int end, int total});

String? _mediaResponseType(HttpClientResponse response, {required bool sniff}) {
  final type = response.headers.contentType?.mimeType.toLowerCase();
  final encoding = response.headers.value(HttpHeaders.contentEncodingHeader);
  if ((response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) ||
      (encoding != null && encoding.toLowerCase() != 'identity') ||
      (type != null &&
          !_mediaTypes.contains(type) &&
          !(sniff &&
              (type == 'text/plain' ||
                  type.startsWith('video/') ||
                  _hlsTypes.contains(type))))) {
    throw const FormatException('Unsupported media response');
  }
  return type;
}

_ByteSpan _partialSpan(HttpClientResponse response, String? range) {
  final bounds = _rangeResponse.firstMatch(
    response.headers.value(HttpHeaders.contentRangeHeader) ?? '',
  );
  final start = int.tryParse(bounds?[1] ?? '') ?? -1;
  final end = int.tryParse(bounds?[2] ?? '') ?? -1;
  final total = int.tryParse(bounds?[3] ?? '') ?? -1;
  final length = response.contentLength;
  final request = _rangeRequest.firstMatch(range ?? '');
  final openStart = int.tryParse(request?[1] ?? '');
  final edge = int.tryParse(request?[2] ?? '');
  final requestedStart =
      openStart ?? (edge != null ? max(0, total - edge) : -1);
  if (start < 0 ||
      end < start ||
      total <= end ||
      start != requestedStart ||
      (openStart != null && edge != null && end > edge) ||
      (length >= 0 && end - start + 1 != length)) {
    throw const FormatException('Invalid byte range');
  }
  return (start: start, end: end, total: total);
}

Future<_DetectedMedia> _probeMedia(
  _RelaySource source,
  HttpClient client,
) async {
  // Use a real GET: Guard omits the full length on HEAD, and a URL/MIME
  // alone cannot distinguish progressive media from a playlist or a page.
  const range = 'bytes=0-63';
  final upstream = await source.open(client, 'GET', range, null);
  final type = _mediaResponseType(upstream, sniff: true);
  final total = upstream.statusCode == HttpStatus.partialContent
      ? _partialSpan(upstream, range).total
      : upstream.contentLength;
  final body = StreamIterator(upstream.timeout(_readTimeout));
  try {
    final (prefix, _) = await _readPrefix(body, 64);
    if (_hlsPrefix(prefix)) {
      return (
        extension: 'm3u8',
        type: 'application/vnd.apple.mpegurl',
        total: total,
      );
    }
    if (prefix.length >= 16) {
      if (_matchesContainer(prefix, 'mp4')) {
        final quickTime =
            type == 'video/quicktime' ||
            type == 'video/x-quicktime' ||
            String.fromCharCodes(prefix, 8, 12) == 'qt  ';
        return quickTime
            ? (extension: 'mov', type: 'video/quicktime', total: total)
            : (extension: 'mp4', type: 'video/mp4', total: total);
      }
      if (_matchesContainer(prefix, 'mkv')) {
        final webm =
            type == 'video/webm' ||
            String.fromCharCodes(prefix).contains('webm');
        return webm
            ? (extension: 'webm', type: 'video/webm', total: total)
            : (extension: 'mkv', type: 'video/x-matroska', total: total);
      }
      if (_matchesContainer(prefix, 'avi')) {
        return (extension: 'avi', type: 'video/x-msvideo', total: total);
      }
      if (_matchesContainer(prefix, 'wmv')) {
        return (extension: 'wmv', type: 'video/x-ms-wmv', total: total);
      }
    }
    throw const FormatException('Unsupported media container');
  } finally {
    await body.cancel();
  }
}

class _NativeHttpRelay implements _NativeMediaRelay {
  _NativeHttpRelay._(this._server, this._source, this._media, this.uri);
  final HttpServer _server;
  final _RelaySource _source;
  final _DetectedMedia? _media;
  String get _extension => _media?.extension ?? _source.extension!;
  @override
  final Uri uri;
  final _active = <HttpClient>{};
  final _downstreamSockets = <Socket>{};
  Future<void>? _closing;
  bool _closed = false;
  @override
  bool failed = false;

  static Future<_NativeHttpRelay> start(
    _RelaySource source,
    _DetectedMedia? media,
  ) async {
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(24, (_) => random.nextInt(256)),
    );
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
      backlog: 8,
    );
    final uri = Uri(
      scheme: 'http',
      host: server.address.address,
      port: server.port,
      path: '/$token.${media?.extension ?? source.extension!}',
    );
    final relay = _NativeHttpRelay._(server, source, media, uri);
    server.listen(relay._serve);
    return relay;
  }

  @override
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    for (final socket in _downstreamSockets) {
      socket.destroy();
    }
    for (final client in _active) {
      client.close(force: true);
    }
    await _server.close(force: true);
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    response.done.ignore();
    HttpClient? client;
    StreamIterator<List<int>>? body;
    Socket? downstream;
    StreamSubscription<List<int>>? peer;
    var writing = false;
    var disconnected = false;
    try {
      response.persistentConnection = false;
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (_closed ||
          request.headers.value(HttpHeaders.hostHeader) != uri.authority ||
          request.uri.toString() != uri.path) {
        return await _empty(response, HttpStatus.notFound);
      }
      if ((request.method != 'GET' && request.method != 'HEAD') ||
          request.contentLength > 0 ||
          request.headers.chunkedTransferEncoding) {
        return await _empty(response, HttpStatus.methodNotAllowed);
      }
      final range = request.headers.value(HttpHeaders.rangeHeader);
      final ifRange = request.headers.value(HttpHeaders.ifRangeHeader);
      if (range != null) {
        final bounds = _rangeRequest.firstMatch(range);
        if (bounds == null || (bounds[1]!.isEmpty && bounds[2]!.isEmpty)) {
          return await _empty(response, HttpStatus.badRequest);
        }
      }
      if (ifRange != null &&
          (range == null ||
              ifRange.length > 1024 ||
              _headerValueChars.hasMatch(ifRange))) {
        return await _empty(response, HttpStatus.badRequest);
      }
      if (_active.length >= _maxActiveReads) {
        return await _empty(response, HttpStatus.serviceUnavailable);
      }
      // A decoder cancelling a seek must not cancel another read of this session.
      final upstreamClient = client = _source.createClient();
      _active.add(upstreamClient);
      final upstream = await _source.open(
        upstreamClient,
        request.method,
        range,
        ifRange,
      );
      final status = upstream.statusCode;
      final contentRange = upstream.headers.value(
        HttpHeaders.contentRangeHeader,
      );
      if (status == HttpStatus.requestedRangeNotSatisfiable && range != null) {
        if (contentRange != null && _unsatisfiedRange.hasMatch(contentRange)) {
          response.headers.set(HttpHeaders.contentRangeHeader, contentRange);
        }
        return await _empty(response, status);
      }

      final type = _mediaResponseType(upstream, sniff: _media != null);
      var start = 0;
      var responseLength = upstream.contentLength;
      if (status == HttpStatus.partialContent) {
        final span = _partialSpan(upstream, range);
        start = span.start;
        responseLength = span.end - start + 1;
      } else if (request.method == 'HEAD' &&
          range == null &&
          responseLength < 0 &&
          _source.route == _LocalMediaRoute.guard) {
        responseLength = _media!.total;
      }

      var prefix = <List<int>>[];
      if (request.method == 'GET') {
        body = StreamIterator(upstream.timeout(_readTimeout));
        if (start == 0 && (status == HttpStatus.ok || responseLength >= 16)) {
          prefix = await _verifiedPrefix(body, _extension);
        }
      }
      response.statusCode = status;
      if (responseLength >= 0) response.contentLength = responseLength;
      if ((_media?.type ?? type) case final mime?) {
        response.headers.set(HttpHeaders.contentTypeHeader, mime);
      }
      if (status == HttpStatus.partialContent) {
        response.headers.set(HttpHeaders.contentRangeHeader, contentRange!);
      }
      for (final name in [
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
      if (body == null) return await response.close();
      // HttpResponse stops observing peer EOF while an upstream body is stalled.
      // Keep the SDK's headers; use Content-Length or EOF framing on this connection.
      response.headers.chunkedTransferEncoding = false;
      writing = true;
      final socket = downstream = await response.detachSocket();
      socket.done.ignore();
      if (_closed) return;
      _downstreamSockets.add(socket);
      void disconnect() {
        disconnected = true;
        upstreamClient.close(force: true);
        socket.destroy();
      }

      peer = socket.listen(
        (_) => disconnect(),
        onDone: disconnect,
        onError: (Object _, StackTrace __) => disconnect(),
      );
      var remaining = responseLength;
      Future<void> send(List<int> chunk) async {
        if (_closed || disconnected) return;
        if (remaining >= 0) {
          if (chunk.length > remaining) {
            throw const FormatException('Invalid media length');
          }
          remaining -= chunk.length;
        }
        socket.add(chunk);
        try {
          await socket.flush();
        } on SocketException {
          disconnect();
        }
      }

      for (final chunk in prefix) {
        await send(chunk);
      }
      while (!_closed && !disconnected && await body.moveNext()) {
        await send(body.current);
      }
      if (!_closed && !disconnected) {
        if (remaining > 0) {
          throw const FormatException('Incomplete media response');
        }
        await socket.close();
      }
    } catch (_) {
      if (client != null &&
          request.method == 'GET' &&
          !_closed &&
          !disconnected) {
        failed = true;
      }
      if (writing) return;
      try {
        response.headers.clear();
        response.persistentConnection = false;
        response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        await _empty(response, HttpStatus.badGateway);
      } catch (_) {
        // The decoder may already have cancelled the request.
      }
    } finally {
      if (downstream != null) {
        _downstreamSockets.remove(downstream);
        downstream.destroy();
      }
      await peer?.cancel();
      if (client != null) {
        client.close(force: true);
        _active.remove(client);
      }
      await body?.cancel();
    }
  }

  static Future<void> _empty(HttpResponse response, int status) async {
    response.statusCode = status;
    response.contentLength = 0;
    await response.close();
  }
}

Future<(List<int>, List<List<int>>)> _readPrefix(
  StreamIterator<List<int>> body,
  int size,
) async {
  final chunks = <List<int>>[];
  final prefix = <int>[];
  while (prefix.length < size && await body.moveNext()) {
    chunks.add(body.current);
    prefix.addAll(body.current.take(size - prefix.length));
  }
  return (prefix, chunks);
}

Future<List<List<int>>> _verifiedPrefix(
  StreamIterator<List<int>> body,
  String extension,
) async {
  final (prefix, chunks) = await _readPrefix(body, 16);
  if (prefix.length < 16 || !_matchesContainer(prefix, extension)) {
    throw const FormatException('Unsupported media container');
  }
  return chunks;
}

bool _matchesContainer(List<int> prefix, String extension) {
  bool starts(List<int> magic, [int offset = 0]) {
    for (var i = 0; i < magic.length; i++) {
      if (prefix[offset + i] != magic[i]) return false;
    }
    return true;
  }

  return switch (extension) {
    'mp4' || 'm4v' || 'mov' => const {
      'ftyp',
      'moov',
      'mdat',
      'wide',
      'free',
      'skip',
    }.contains(String.fromCharCodes(prefix, 4, 8)),
    'mkv' || 'webm' => starts(const [0x1a, 0x45, 0xdf, 0xa3]),
    'avi' =>
      starts(const [0x52, 0x49, 0x46, 0x46]) &&
          starts(const [0x41, 0x56, 0x49, 0x20], 8),
    'wmv' => starts(const [
      0x30,
      0x26,
      0xb2,
      0x75,
      0x8e,
      0x66,
      0xcf,
      0x11,
      0xa6,
      0xd9,
      0,
      0xaa,
      0,
      0x62,
      0xce,
      0x6c,
    ]),
    _ => false,
  };
}
