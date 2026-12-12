import 'package:dio/dio.dart';

import '../net/http_client_factory.dart';
import 'mdblist_oauth_credential_store.dart';

/// The result of a quiet check of the locally stored personal API key.
enum MdblistApiKeyStatus { notConfigured, valid, invalid, unavailable }

class MdblistApiKeyException implements Exception {
  const MdblistApiKeyException(this.message);

  final String message;

  @override
  String toString() => message;
}

class MdblistApiKeyAccount {
  MdblistApiKeyAccount({required this._store, Dio? client})
    : _client =
          client ??
          HttpClientFactory.createDio(
            BaseOptions(
              baseUrl: 'https://api.mdblist.com',
              connectTimeout: const Duration(seconds: 6),
              receiveTimeout: const Duration(seconds: 8),
              responseType: ResponseType.json,
              headers: const {'Accept': 'application/json'},
            ),
          ),
      _ownsClient = client == null;

  final MdblistApiKeyStore _store;
  final Dio _client;
  final bool _ownsClient;
  String? _key;
  bool _loaded = false;
  Future<MdblistApiKeyStatus>? _checking;

  Future<String?> apiKey() async {
    if (!_loaded) {
      final stored = await _store.read();
      if (!_loaded) {
        _key = stored;
        _loaded = true;
      }
    }
    return _key;
  }

  /// Checks a saved key without exposing it to the UI or clearing it on failure.
  Future<MdblistApiKeyStatus> checkStoredKey() {
    final active = _checking;
    if (active != null) return active;
    final check = _checkStoredKey();
    _checking = check;
    return check.whenComplete(() {
      if (identical(_checking, check)) _checking = null;
    });
  }

  Future<MdblistApiKeyStatus> _checkStoredKey() async {
    final key = await apiKey();
    if (key == null || key.isEmpty) return MdblistApiKeyStatus.notConfigured;
    return _validate(key);
  }

  Future<void> save(String value) async {
    final key = value.trim();
    if (key.isEmpty) throw const MdblistApiKeyException('请输入 MDBList API Key');
    final status = await _validate(key);
    if (status == MdblistApiKeyStatus.invalid) {
      throw const MdblistApiKeyException('MDBList 未接受此 Key，请检查后重试');
    }
    if (status != MdblistApiKeyStatus.valid) {
      throw const MdblistApiKeyException('暂时无法验证个人 Key，请稍后重试');
    }
    await _store.write(key);
    _key = key;
    _loaded = true;
  }

  Future<void> clear() async {
    await _store.clear();
    _key = null;
    _loaded = true;
  }

  Future<MdblistApiKeyStatus> _validate(String key) async {
    try {
      final response = await _client.get<Object?>(
        '/user',
        queryParameters: {'apikey': key},
        options: Options(followRedirects: false),
      );
      final profile = response.data;
      return response.statusCode == 200 &&
              profile is Map &&
              profile['user_id'] is int &&
              (profile['user_id'] as int) > 0
          ? MdblistApiKeyStatus.valid
          : MdblistApiKeyStatus.unavailable;
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      return status == 401 || status == 403
          ? MdblistApiKeyStatus.invalid
          : MdblistApiKeyStatus.unavailable;
    } catch (_) {
      return MdblistApiKeyStatus.unavailable;
    }
  }

  void dispose() {
    if (_ownsClient) _client.close(force: true);
  }
}
