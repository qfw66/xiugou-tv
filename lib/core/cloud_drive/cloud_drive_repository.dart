import 'dart:async';

import 'package:flutter/foundation.dart';

import 'cloud_drive_auth_service.dart';
import 'cloud_drive_credential_store.dart';
import 'cloud_drive_models.dart';

/// 统一管理 11 项网盘/账号与挂载直链的本机加密凭据，并在变更时通知伴随服务同步。
class CloudDriveRepository extends ChangeNotifier {
  CloudDriveRepository({
    CloudDriveCredentialStore? store,
    CloudDriveAuthService? authService,
    this.onSyncCompanion,
  }) : _store = store ?? FileCloudDriveCredentialStore(),
       _authService = authService ?? CloudDriveAuthService();

  final CloudDriveCredentialStore _store;
  final CloudDriveAuthService _authService;
  Future<void> Function(Map<String, dynamic> payload)? onSyncCompanion;

  Map<CloudDriveProvider, CloudDriveCredential> _accounts = const {};
  bool _loaded = false;
  Future<void>? _loading;
  int _revision = 0;
  String? _loadError;

  CloudDriveAuthService get authService => _authService;
  bool get loaded => _loaded;
  int get revision => _revision;
  String? get loadError => _loadError;

  Map<CloudDriveProvider, CloudDriveCredential> get accounts => _accounts;

  CloudDriveCredential credentialOf(CloudDriveProvider provider) =>
      _accounts[provider] ?? CloudDriveCredential(provider: provider);

  int get configuredCount =>
      _accounts.values.where((entry) => entry.isConfigured).length;

  /// 构建下发给本地伴随服务的快照载荷。
  Map<String, dynamic> companionPayload() => {
    'revision': _revision,
    'accounts': {
      for (final entry in _accounts.entries)
        if (entry.value.isConfigured)
          entry.key.id: entry.value.toCompanionJson(),
    },
  };

  Future<void> ensureLoaded() => _loaded ? Future.value() : load();

  Future<void> load() async {
    final pending = _loading;
    if (pending != null) {
      await pending;
      return;
    }
    final task = _readStore();
    _loading = task;
    try {
      await task;
    } finally {
      if (identical(_loading, task)) _loading = null;
    }
    await _syncNow();
  }

  Future<void> _readStore() async {
    try {
      _accounts = Map.unmodifiable(await _store.readAll());
      _loadError = null;
    } catch (error) {
      _accounts = const {};
      _loadError = error is FormatException ? error.message : '无法读取已保存的网盘凭据';
    } finally {
      _loaded = true;
      _revision++;
      notifyListeners();
    }
  }

  Future<void> saveCredential(
    CloudDriveCredential credential, {
    bool verify = false,
  }) async {
    var normalized = credential.copyWith(
      cookie: credential.provider.isMount
          ? ''
          : normalizeCookieHeader(credential.cookie),
      token: credential.token.trim(),
      mountUrl: credential.mountUrl.trim(),
      username: credential.username.trim(),
      updatedAt: DateTime.now(),
    );
    if (!normalized.isConfigured) {
      await removeCredential(credential.provider);
      return;
    }
    if (verify) {
      final result = await _authService.verifyCredential(normalized);
      normalized = normalized.copyWith(
        accountName: result.accountName.isNotEmpty
            ? result.accountName
            : normalized.accountName,
        token: result.updatedToken ?? normalized.token,
        cookie: result.updatedCookie ?? normalized.cookie,
        verifiedAt: DateTime.now(),
        verified: result.valid,
        statusMessage: result.message,
      );
    }
    final next = Map<CloudDriveProvider, CloudDriveCredential>.from(_accounts)
      ..[normalized.provider] = normalized;
    await _store.writeAll(next);
    _accounts = Map.unmodifiable(next);
    _loadError = null;
    _revision++;
    notifyListeners();
    await _syncNow();
  }

  Future<CloudVerifyResult> verifyProvider(CloudDriveProvider provider) async {
    final current = credentialOf(provider);
    final result = await _authService.verifyCredential(current);
    if (current.isConfigured) {
      final updated = current.copyWith(
        accountName: result.accountName.isNotEmpty
            ? result.accountName
            : current.accountName,
        token: result.updatedToken ?? current.token,
        cookie: result.updatedCookie ?? current.cookie,
        verifiedAt: DateTime.now(),
        verified: result.valid,
        statusMessage: result.message,
      );
      final next = Map<CloudDriveProvider, CloudDriveCredential>.from(_accounts)
        ..[provider] = updated;
      await _store.writeAll(next);
      _accounts = Map.unmodifiable(next);
      _revision++;
      notifyListeners();
      await _syncNow();
    }
    return result;
  }

  Future<void> removeCredential(CloudDriveProvider provider) async {
    if (!_accounts.containsKey(provider)) return;
    final next = Map<CloudDriveProvider, CloudDriveCredential>.from(_accounts)
      ..remove(provider);
    await _store.writeAll(next);
    _accounts = Map.unmodifiable(next);
    _revision++;
    notifyListeners();
    await _syncNow();
  }

  Future<void> _syncNow() async {
    final sync = onSyncCompanion;
    if (sync == null) return;
    try {
      await sync(companionPayload());
    } catch (_) {
      // 伴随服务未启动或暂时不可用时不阻断本地保存；下次拉起时自动补发。
    }
  }
}
