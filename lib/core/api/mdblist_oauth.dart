import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'mdblist_oauth_credential_store.dart';
import 'mdblist_oauth_tokens.dart';

class MdblistOAuthException implements Exception {
  const MdblistOAuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

class MdblistAuthorizationRequest {
  const MdblistAuthorizationRequest({
    required this.uri,
    required this.codeVerifier,
  });

  final Uri uri;
  final String codeVerifier;
}

class MdblistOAuthClient {
  MdblistOAuthClient({Dio? client})
    : _client =
          client ??
          Dio(
            BaseOptions(
              baseUrl: 'https://api.mdblist.com',
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
              responseType: ResponseType.json,
              headers: const {'Accept': 'application/json'},
            ),
          ),
      _ownsClient = client == null;

  static const clientId = 'x4EWYPSU94XLAbWGwIdR6LmgbHmULZQ3hcRPwZWD';
  static const redirectUri = 'http://127.0.0.1:9999/callback';
  static final _redirect = Uri.parse(redirectUri);

  static bool get hasValidPublicAppConfiguration =>
      // Fingerprint of the confirmed public registration, not a client secret.
      sha256.convert(utf8.encode('$clientId|$redirectUri')).toString() ==
      'e1eed9521cdf5f3ce6cd4fe100786edaea0249d4df72b8fd5d4c03cb1c6ef510';

  void verifyPublicAppConfiguration() {
    if (!hasValidPublicAppConfiguration) {
      throw const MdblistOAuthException('MDBList 服务暂不可用，请稍后重试');
    }
  }

  final Dio _client;
  final bool _ownsClient;

  static MdblistAuthorizationRequest createAuthorizationRequest({
    required String codeVerifier,
    required String state,
  }) {
    final verifier = codeVerifier.trim();
    final challenge = base64Url
        .encode(sha256.convert(utf8.encode(verifier)).bytes)
        .replaceAll('=', '');
    final uri = Uri.https('mdblist.com', '/oauth/authorize/', {
      'client_id': clientId,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': 'write',
      'state': state,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
    });
    return MdblistAuthorizationRequest(uri: uri, codeVerifier: verifier);
  }

  static String authorizationCodeFromCallback(
    Uri callback, {
    required String expectedState,
  }) {
    if (callback.scheme != _redirect.scheme ||
        callback.host != _redirect.host ||
        callback.port != _redirect.port ||
        callback.path != _redirect.path) {
      throw const MdblistOAuthException('MDBList 授权回调地址不匹配');
    }
    final parameters = callback.queryParametersAll;
    if (parameters['error']?.isNotEmpty == true) {
      throw const MdblistOAuthException('MDBList 授权未完成');
    }
    final states = parameters['state'];
    final codes = parameters['code'];
    if (states == null ||
        states.length != 1 ||
        states.single != expectedState ||
        codes == null ||
        codes.length != 1 ||
        codes.single.trim().isEmpty) {
      throw const MdblistOAuthException('MDBList 授权回调校验失败，请重试');
    }
    return codes.single;
  }

  Future<MdblistOAuthTokens> exchangeCode({
    required String code,
    required String codeVerifier,
  }) => _exchange({
    'grant_type': 'authorization_code',
    'code': code,
    'redirect_uri': redirectUri,
    'client_id': clientId,
    'code_verifier': codeVerifier,
  });

  Future<MdblistOAuthTokens> refreshTokens(String refreshToken) => _exchange({
    'grant_type': 'refresh_token',
    'refresh_token': refreshToken,
    'client_id': clientId,
  }, fallbackRefreshToken: refreshToken);

  Future<MdblistOAuthTokens> _exchange(
    Map<String, String> body, {
    String? fallbackRefreshToken,
  }) async {
    verifyPublicAppConfiguration();
    try {
      final response = await _client.post<Object?>(
        '/oauth/token/',
        data: body,
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      return _parseTokens(
        response.data,
        fallbackRefreshToken: fallbackRefreshToken,
      );
    } on MdblistOAuthException {
      rethrow;
    } catch (_) {
      throw const MdblistOAuthException('MDBList 授权请求失败，请检查网络后重试');
    }
  }

  static MdblistOAuthTokens _parseTokens(
    Object? data, {
    String? fallbackRefreshToken,
  }) {
    if (data is! Map || data['access_token'] is! String) {
      throw const MdblistOAuthException('MDBList 未返回有效授权凭据');
    }
    final accessToken = (data['access_token'] as String).trim();
    final rawRefresh = data['refresh_token'];
    if (rawRefresh != null && rawRefresh is! String) {
      throw const MdblistOAuthException('MDBList 未返回有效授权凭据');
    }
    final responseRefreshToken = (rawRefresh as String?)?.trim();
    final refreshToken =
        responseRefreshToken == null || responseRefreshToken.isEmpty
        ? fallbackRefreshToken
        : responseRefreshToken;
    final rawExpires = data['expires_in'];
    final expires = switch (rawExpires) {
      final int seconds => seconds,
      final num seconds => seconds.toInt(),
      final String seconds => int.tryParse(seconds),
      _ => null,
    };
    if (accessToken.isEmpty || expires == null || expires < 0) {
      throw const MdblistOAuthException('MDBList 未返回有效授权凭据');
    }
    return MdblistOAuthTokens(
      accessToken: accessToken,
      refreshToken: refreshToken?.isEmpty == true ? null : refreshToken,
      expiresInSeconds: expires,
      issuedAt: DateTime.now().toUtc(),
    );
  }

  Future<MdblistOAuthTokens> authorize({
    required Future<bool> Function(String url) openUrl,
    Duration timeout = const Duration(minutes: 3),
  }) async {
    verifyPublicAppConfiguration();
    HttpServer server;
    try {
      server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        _redirect.port,
        shared: false,
      );
    } on SocketException {
      throw const MdblistOAuthException(
        '无法开启 MDBList 本机回调端口 9999，请关闭占用该端口的程序后重试',
      );
    } catch (_) {
      throw const MdblistOAuthException('无法启动 MDBList 本机授权回调');
    }

    final state = _randomUrlSafe(32);
    final request = createAuthorizationRequest(
      codeVerifier: _randomUrlSafe(64),
      state: state,
    );
    final callback = Completer<Uri>();
    final subscription = server.listen((incoming) {
      final isCallback = incoming.uri.path == _redirect.path;
      if (!isCallback) {
        incoming.response
          ..statusCode = HttpStatus.notFound
          ..write('Not found');
        unawaited(incoming.response.close());
        return;
      }
      final uri = _redirect.replace(query: incoming.uri.query);
      if (!callback.isCompleted) callback.complete(uri);
      incoming.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.html
        ..write(
          '<!doctype html><meta charset="utf-8">'
          '<title>修狗 TV</title><p>授权回调已收到，可以返回修狗 TV。</p>',
        );
      unawaited(incoming.response.close());
    });

    try {
      if (!await openUrl(request.uri.toString())) {
        throw const MdblistOAuthException('无法打开系统浏览器，请检查默认浏览器设置');
      }
      final uri = await callback.future.timeout(timeout);
      final code = authorizationCodeFromCallback(uri, expectedState: state);
      return await exchangeCode(code: code, codeVerifier: request.codeVerifier);
    } on TimeoutException {
      throw const MdblistOAuthException('等待 MDBList 授权超时，请重新尝试');
    } finally {
      await subscription.cancel();
      await server.close(force: true);
    }
  }

  static String _randomUrlSafe(int byteCount) {
    final random = Random.secure();
    final bytes = List<int>.generate(byteCount, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  void dispose() {
    if (_ownsClient) _client.close(force: true);
  }
}

class MdblistOAuthAccount {
  MdblistOAuthAccount({
    required this._store,
    MdblistOAuthClient? client,
    DateTime Function()? clock,
  }) : _client = client ?? MdblistOAuthClient(),
       _ownsClient = client == null,
       _clock = clock ?? DateTime.now;

  final MdblistOAuthCredentialStore _store;
  final MdblistOAuthClient _client;
  final bool _ownsClient;
  final DateTime Function() _clock;
  MdblistOAuthTokens? _tokens;
  bool _loaded = false;
  Future<MdblistOAuthTokens>? _refreshing;

  Future<MdblistOAuthTokens?> _load() async {
    if (_loaded) return _tokens;
    _tokens = await _store.read();
    _loaded = true;
    return _tokens;
  }

  Future<bool> isAuthorized() async {
    _client.verifyPublicAppConfiguration();
    return await _load() != null;
  }

  Future<String?> accessToken() async {
    final tokens = await _load();
    if (tokens == null) return null;
    if (tokens.expiresAt.isAfter(
      _clock().toUtc().add(const Duration(minutes: 1)),
    )) {
      return tokens.accessToken;
    }
    final activeRefresh = _refreshing;
    if (activeRefresh != null) return (await activeRefresh).accessToken;
    final refreshToken = tokens.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) return null;
    final refresh = _refresh(refreshToken);
    _refreshing = refresh;
    try {
      return (await refresh).accessToken;
    } finally {
      if (identical(_refreshing, refresh)) _refreshing = null;
    }
  }

  Future<MdblistOAuthTokens> _refresh(String refreshToken) async {
    final next = await _client.refreshTokens(refreshToken);
    await _store.write(next);
    _tokens = next;
    return next;
  }

  Future<void> authorize({
    required Future<bool> Function(String url) openUrl,
  }) async {
    final tokens = await _client.authorize(openUrl: openUrl);
    await _store.write(tokens);
    _tokens = tokens;
    _loaded = true;
  }

  Future<void> disconnect() async {
    await _store.clear();
    _tokens = null;
    _loaded = true;
  }

  void dispose() {
    if (_ownsClient) _client.dispose();
  }
}
