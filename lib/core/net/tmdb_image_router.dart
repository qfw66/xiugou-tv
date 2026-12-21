import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

import '../settings/models/tmdb_preferences.dart';
import 'http_client_factory.dart';

class TmdbConnection {
  TmdbConnection._(this.client, this.api, this._imageCandidates);

  final Dio client;
  final TmdbEndpoint api;
  List<TmdbImageEndpoint> _imageCandidates;

  List<TmdbImageEndpoint> get imageCandidates => _imageCandidates;
  TmdbImageEndpoint? get image => _imageCandidates.firstOrNull;
}

/// 卡片预取、详情资料和图片共用同一次测速结果。
class TmdbRouteScope {
  TmdbRouteScope._(this._owner, Future<TmdbConnection> Function() select)
    : _select = select;

  final TmdbImageRouter _owner;
  final Future<TmdbConnection> Function() _select;
  Future<TmdbConnection>? _connection;
  bool _selectionFailed = false;
  Future<TmdbConnection> get connection => _connection ??= _select();

  /// Explicit page refresh retries a failed probe, not a healthy page route.
  Future<TmdbConnection> retryFailedConnection() {
    if (_selectionFailed) {
      _selectionFailed = false;
      _connection = null;
    }
    return connection;
  }
  DateTime? _measuredAt;
  DateTime? _imagesMeasuredAt;
  Future<List<TmdbImageEndpoint>>? _imageRetry;
  bool _verified = false;
}

class TmdbImageRouter {
  TmdbImageRouter({Dio? client}) : _injectedClient = client;

  static final shared = TmdbImageRouter();
  static const _probePath = 'w185/1pdfLvkbY9ohJlCjQH2CZjjYVvJ.jpg';
  static const _probeTimeout = Duration(seconds: 6);
  static const _loadTimeout = Duration(seconds: 10);
  static const _loadBudget = Duration(seconds: 24);
  static const _retryInterval = Duration(seconds: 15);
  static const _failedScopeRetryInterval = Duration(seconds: 5);
  static const _defaultInterval = Duration(
    minutes: TmdbPreferences.defaultImageProbeMinutes,
  );
  static const _imageLimit = 16 * 1024 * 1024;

  final Dio? _injectedClient;
  var _interval = _defaultInterval;
  TmdbRouteScope? _current;
  TmdbConnection? _lastVerified;

  void configure(Duration? interval) {
    _interval = interval ?? _defaultInterval;
    if (interval == null) {
      _current = null;
      _lastVerified = null;
    }
  }

  TmdbRouteScope openScope({TmdbRouteScope? reuse}) {
    if (reuse != null && identical(reuse._owner, this)) {
      return reuse;
    }
    final current = _current;
    if (current != null) {
      final measuredAt = current._measuredAt;
      final cooldown = current._verified
          ? _interval
          : current._selectionFailed
          ? _failedScopeRetryInterval
          : _retryInterval;
      if (measuredAt == null || DateTime.now().difference(measuredAt) < cooldown) {
        return current;
      }
    }
    final fallback = _lastVerified;
    late final TmdbRouteScope scope;
    scope = TmdbRouteScope._(this, () async {
      final client =
          _injectedClient ??
          fallback?.client ??
          // TMDB 自行选择服务线路，不继承站源、播放等请求的全局代理。
          HttpClientFactory.createDirectDio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 12),
            ),
          );
      try {
        final (connection, verified) = await _select(client, fallback);
        scope._verified = verified;
        if (identical(_current, scope)) _lastVerified = connection;
        if (kDebugMode) {
          debugPrint(
            '[TMDB] 独立自动选线 · 资料 ${connection.api.host} · 图片 '
            '${connection.image?.name ?? '暂不可用'} · ${verified ? '测速' : '资料可用，等待复测'}',
          );
        }
        return connection;
      } catch (_) {
        scope._selectionFailed = true;
        if (_injectedClient == null && fallback == null) {
          client.close(force: true);
        }
        rethrow;
      } finally {
        scope._measuredAt = DateTime.now();
        scope._imagesMeasuredAt = scope._measuredAt;
      }
    });
    return _current = scope;
  }

  Future<(TmdbConnection, bool)> _select(
    Dio client,
    TmdbConnection? fallback,
  ) async {
    // 资料与图片分别并发测速；图片服务故障不阻断集名等资料，测速不携带密钥。
    final apiTimes = Future.wait([
      for (final api in TmdbEndpoint.automaticRoutes)
        _timed(api, () async {
          final bytes = await _download(
            client,
            Uri.https(api.host, '/3/configuration'),
            timeout: _probeTimeout,
            limit: 4096,
            status: 401,
            mime: 'application/json',
          );
          final body = jsonDecode(utf8.decode(bytes));
          if (body is! Map || body['status_code'] != 7) {
            throw const FormatException('Invalid TMDB API probe');
          }
        }),
    ]);
    final imageCandidates = _probeImages(client);
    final apis = (await apiTimes).whereType<(TmdbEndpoint, int)>().toList()
      ..sort((a, b) => a.$2.compareTo(b.$2));
    final images = await imageCandidates;
    final api = apis.firstOrNull?.$1 ?? fallback?.api;
    if (api == null) throw StateError('没有可用的 TMDB 资料线路');
    return (
      TmdbConnection._(client, api, images),
      apis.isNotEmpty && images.isNotEmpty,
    );
  }

  Future<List<TmdbImageEndpoint>> _probeImages(Dio client) async {
    final samples = await Future.wait([
      for (final image in TmdbImageEndpoint.automaticRoutes)
        _timed(
          image,
          () async => _checkImage(
            await _download(
              client,
              Uri.parse('${image.baseUrl}$_probePath'),
              timeout: _probeTimeout,
              limit: 256 * 1024,
              status: 200,
              mime: 'image/',
            ),
          ),
        ),
    ]);
    final verified = samples.whereType<(TmdbImageEndpoint, int)>().toList()
      ..sort((a, b) => a.$2.compareTo(b.$2));
    return List.unmodifiable(verified.map((sample) => sample.$1));
  }

  Future<List<TmdbImageEndpoint>> _imagesFor(
    TmdbRouteScope scope,
    TmdbConnection route,
  ) async {
    if (route.imageCandidates.isNotEmpty) return route.imageCandidates;
    if (scope._imageRetry case final pending?) return pending;
    final measuredAt = scope._imagesMeasuredAt;
    final retryInterval = _interval < _retryInterval
        ? _interval
        : _retryInterval;
    if (measuredAt != null &&
        DateTime.now().difference(measuredAt) < retryInterval) {
      return const [];
    }
    try {
      final pending = scope._imageRetry = _probeImages(route.client);
      return route._imageCandidates = await pending;
    } finally {
      scope._imagesMeasuredAt = DateTime.now();
      scope._imageRetry = null;
    }
  }

  static Future<(T, int)?> _timed<T>(
    T endpoint,
    Future<void> Function() probe,
  ) async {
    final watch = Stopwatch()..start();
    try {
      await probe();
      return (endpoint, watch.elapsedMicroseconds);
    } on Exception {
      return null;
    }
  }

  Future<Uint8List> readBytes(String url, {TmdbRouteScope? scope}) async {
    final path = TmdbImageEndpoint.requestPath(url);
    if (path == null) throw const FormatException('Invalid TMDB image path');
    final page = scope ?? openScope();
    final route = await page.connection;
    final candidates = await page._owner._imagesFor(page, route);
    if (candidates.isEmpty) throw StateError('没有可用的 TMDB 图片代理线路');
    final elapsed = Stopwatch()..start();
    Exception? lastError;
    StackTrace? lastStack;
    for (final image in candidates) {
      final remaining = _loadBudget - elapsed.elapsed;
      if (remaining <= Duration.zero) break;
      try {
        final bytes = await _download(
          route.client,
          Uri.parse('${image.baseUrl}$path'),
          timeout: remaining < _loadTimeout ? remaining : _loadTimeout,
          limit: _imageLimit,
          status: 200,
          mime: 'image/',
        );
        await _checkImage(bytes);
        return bytes;
      } on Exception catch (error, stack) {
        lastError = error;
        lastStack = stack;
      }
    }
    if (lastError != null) Error.throwWithStackTrace(lastError, lastStack!);
    throw TimeoutException('TMDB 图片代理线路请求超时', _loadBudget);
  }

  Future<Uint8List> read(String url, {TmdbRouteScope? scope}) =>
      readBytes(url, scope: scope);

  static Future<void> _checkImage(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (_, _) => const ui.TargetImageSize(width: 1, height: 1),
    );
    try {
      final frame = await codec.getNextFrame();
      frame.image.dispose();
    } finally {
      codec.dispose();
    }
  }

  static Future<Uint8List> _download(
    Dio client,
    Uri uri, {
    required Duration timeout,
    required int limit,
    required int status,
    required String mime,
  }) {
    final cancel = CancelToken();
    Future<Uint8List> transfer() async {
      final response = await client.getUri<ResponseBody>(
        uri,
        cancelToken: cancel,
        options: Options(
          followRedirects: false,
          validateStatus: (_) => true,
          responseType: ResponseType.stream,
          headers: {'Accept': mime == 'image/' ? 'image/*' : mime},
        ),
      );
      final stream = response.data!.stream;
      final contentType =
          response.headers.value(Headers.contentTypeHeader) ?? '';
      final length = int.tryParse(
        response.headers.value(Headers.contentLengthHeader) ?? '',
      );
      if (response.statusCode != status ||
          !contentType.toLowerCase().startsWith(mime) ||
          (length != null && length > limit)) {
        await stream.listen(null).cancel();
        throw const HttpException('Invalid TMDB route response');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in stream) {
        if (bytes.length + chunk.length > limit) {
          throw const HttpException('TMDB response exceeds size limit');
        }
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    }

    return transfer().timeout(
      timeout,
      onTimeout: () {
        cancel.cancel();
        throw TimeoutException('TMDB route timed out', timeout);
      },
    );
  }
}
