import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../config/windows_config_storage.dart';
import '../storage/data_restore_guard.dart';
import 'emby_api.dart' show normalizeEmbyAddress;
import 'emby_video.dart' show EmbyVideo, HistoryCut;

class EmbyAccount {
  const EmbyAccount({
    required this.address,
    required this.serverId,
    required this.userId,
    required this.username,
    required this.name,
    required this.version,
    required this.token,
    required this.deviceId,
  });

  final String address;
  final String serverId;
  final String userId;
  final String username;
  final String name;
  final String version;
  final String token;
  final String deviceId;

  String get key {
    final identity = [normalizeEmbyAddress(address), serverId, userId];
    return sha256.convert(utf8.encode(jsonEncode(identity))).toString();
  }

  bool get loggedIn => userId.trim().isNotEmpty && token.trim().isNotEmpty;

  EmbyAccount signedOut() => EmbyAccount(
    address: address,
    serverId: serverId,
    userId: userId,
    username: username,
    name: name,
    version: version,
    token: '',
    deviceId: deviceId,
  );

  Map<String, String> _toJson() => {
    'address': normalizeEmbyAddress(address),
    'serverId': serverId,
    'userId': userId,
    'username': username,
    'name': name,
    'version': version,
    'token': token,
    'deviceId': deviceId,
  };
}

class EmbyStore {
  EmbyStore({Future<Directory> Function()? directory, MethodChannel? channel})
    : _directory = directory ?? WindowsConfigStorage().getStorageDirectory,
      _channel = channel ?? const MethodChannel('xiugou/webdav_secrets');

  static const _profiles = 'emby_profiles.bin';
  static const _lock = 'emby_profiles.lock';
  static const serversFileName = 'emby_servers.json';
  static const recentFileName = 'emby_recent.json';
  static const favoritesFileName = 'emby_favorites.json';
  static const _maxFavoriteBytes = 16 * 1024 * 1024;
  static const _maxBytes = 1024 * 1024;
  static const _maxRecent = 150;
  static const _maxCuts = 1024;
  static Future<void> _pending = Future<void>.value();
  static int _sequence = 0;

  final Future<Directory> Function() _directory;
  final MethodChannel _channel;

  Future<({List<EmbyAccount> accounts, String? defaultKey})> read() =>
      _locked((dir) async {
        final profiles = await _readProfiles(File(p.join(dir.path, _profiles)));
        if (profiles != null) return profiles;
        // 仅密文缺失才使用备份中的地址。解密失败不能降级为空账号。
        final addresses = await _readList(dir, serversFileName);
        return (
          accounts: [
            for (final address in addresses.cast<String>())
              EmbyAccount(
                address: address,
                serverId: '',
                userId: '',
                username: '',
                name: Uri.parse(address).host,
                version: '',
                token: '',
                deviceId: '',
              ),
          ],
          defaultKey: null,
        );
      });

  Future<void> save(List<EmbyAccount> accounts, String? defaultKey) {
    final snapshot = List<EmbyAccount>.of(accounts);
    return _locked((dir) async {
      final file = File(p.join(dir.path, _profiles));
      final existing = await _readProfiles(file);
      final servers = File(p.join(dir.path, serversFileName));
      final previous = await _readBytes(servers);
      final previousText = previous == null ? null : utf8.decode(previous);
      if (previousText != null) validateBackup(serversFileName, previousText);

      _checkProfiles(snapshot, defaultKey);
      final entries = snapshot.map((account) => account._toJson()).toList();
      final addresses = entries.map((e) => e['address']!).toSet().toList();
      final publicData = jsonEncode(addresses);
      validateBackup(serversFileName, publicData);
      _rejectTokens([
        ...?existing?.accounts,
        ...snapshot,
      ], addresses.map(Uri.decodeComponent));
      final clear = utf8.encode(
        jsonEncode({
          'version': 1,
          'defaultKey': defaultKey,
          'accounts': entries,
        }),
      );
      final Uint8List encrypted;
      try {
        if (clear.length > _maxBytes) throw const FormatException();
        final result = await _channel.invokeMethod<Uint8List>('protect', clear);
        if (result == null ||
            result.isEmpty ||
            result.length > _maxBytes ||
            listEquals(clear, result)) {
          throw const FormatException();
        }
        encrypted = result;
      } finally {
        clear.fillRange(0, clear.length, 0);
      }
      // 先写可恢复的地址投影，最后提交密文。凭据提交失败时还原旧投影。
      final changed = previousText != publicData;
      if (changed) await _replace(servers, utf8.encode(publicData));
      try {
        await _replace(file, encrypted);
      } catch (_) {
        if (changed && !dataRestorePendingRestart) {
          if (previous == null) {
            await servers.delete();
          } else {
            await _replace(servers, previous);
          }
        }
        rethrow;
      }
    }, write: true);
  }

  Future<({List<EmbyAccount> accounts, String? defaultKey})?> _readProfiles(
    File file,
  ) async {
    final encrypted = await _readBytes(file);
    if (encrypted == null) return null;
    final clear = await _channel.invokeMethod<Uint8List>(
      'unprotect',
      encrypted,
    );
    if (clear == null || clear.isEmpty || clear.length > _maxBytes) {
      throw const FormatException();
    }
    // 系统返回的明文可能是只读视图。
    final text = utf8.decode(clear);
    final raw = jsonDecode(text) as Map<String, dynamic>;
    if (raw.length != 3 ||
        raw['version'] != 1 ||
        !raw.containsKey('defaultKey') ||
        jsonEncode(raw) != text) {
      throw const FormatException();
    }
    final defaultKey = raw['defaultKey'] as String?;
    final accounts = <EmbyAccount>[];
    for (final entry
        in (raw['accounts'] as List).cast<Map<String, dynamic>>()) {
      if (entry.length != 8) throw const FormatException();
      accounts.add(
        EmbyAccount(
          address: entry['address'] as String,
          serverId: entry['serverId'] as String,
          userId: entry['userId'] as String,
          username: entry['username'] as String,
          name: entry['name'] as String,
          version: entry['version'] as String,
          token: entry['token'] as String,
          deviceId: entry['deviceId'] as String,
        ),
      );
    }
    _checkProfiles(accounts, defaultKey);
    return (accounts: accounts, defaultKey: defaultKey);
  }

  static void _checkProfiles(List<EmbyAccount> accounts, String? defaultKey) {
    final keys = <String>{};
    for (final account in accounts) {
      if (!keys.add(account.key) ||
          (account.userId.isNotEmpty && account.serverId.trim().isEmpty) ||
          (account.token.isNotEmpty && !account.loggedIn)) {
        throw const FormatException();
      }
    }
    if (defaultKey != null && !keys.contains(defaultKey)) {
      throw const FormatException();
    }
  }

  // Only the projection needed for a cold start. Never store a server DTO,
  // playback URL, artwork URL or account credentials in the snapshot.
  static Map<String, dynamic> _favoriteItem(EmbyVideo video) => _item({
    'Id': video.id,
    'Name': video.title,
    if (video.type.isNotEmpty) 'Type': video.type,
    if (video.seriesId.isNotEmpty) 'SeriesId': video.seriesId,
    if (video.seriesName.isNotEmpty) 'SeriesName': video.seriesName,
    if (video.seasonId.isNotEmpty) 'SeasonId': video.seasonId,
    if (video.played) 'UserData': {'Played': true},
  });

  static Future<Map<String, dynamic>> _favoriteAccounts(Directory dir) async {
    final bytes = await _readBytes(
      File(p.join(dir.path, favoritesFileName)),
      maxBytes: _maxFavoriteBytes,
    );
    if (bytes == null) return {};
    final text = utf8.decode(bytes);
    final accounts = jsonDecode(text) as Map<String, dynamic>;
    if (jsonEncode(accounts) != text) throw const FormatException();
    for (final entry in accounts.entries) {
      final data = entry.value as Map<String, dynamic>;
      if (!_key.hasMatch(entry.key) || data.length != 2) {
        throw const FormatException();
      }
      final seen = <String>{};
      for (final item in (data['items'] as List).cast<Map<String, dynamic>>()) {
        final clean = _favoriteItem(EmbyVideo(item));
        if (!seen.add(clean['Id'] as String) ||
            jsonEncode(clean) != jsonEncode(item)) {
          throw const FormatException();
        }
      }
      for (final change in (data['pending'] as Map).entries) {
        if (!_id.hasMatch(change.key as String) || (change.value as int) <= 0) {
          throw const FormatException();
        }
      }
    }
    return accounts;
  }

  Future<({List<EmbyVideo> items, Map<String, int> pending})> favorites(
    String key,
  ) => _locked((dir) async {
    final data = (await _favoriteAccounts(dir))[key];
    if (data == null) return (items: <EmbyVideo>[], pending: <String, int>{});
    return (
      items: (data['items'] as List)
          .cast<Map<String, dynamic>>()
          .map(EmbyVideo.new)
          .toList(),
      pending: Map<String, int>.from(data['pending'] as Map),
    );
  });

  Future<void> saveFavorites(
    EmbyAccount owner,
    List<EmbyVideo> videos,
    Map<String, int> pending,
  ) => _locked((dir) async {
    final accounts = await _favoriteAccounts(dir);
    final key = owner.key;
    if (videos.isEmpty && pending.isEmpty) {
      if (accounts.remove(key) == null) return;
    } else {
      final items = <Map<String, dynamic>>[];
      final profiles = await _readProfiles(File(p.join(dir.path, _profiles)));
      final users = [owner, ...?profiles?.accounts];
      for (final video in videos) {
        try {
          final item = _favoriteItem(video);
          _rejectTokens(users, item.values.whereType<String>());
          items.add(item);
        } on FormatException {
          // An unsafe title must not prevent caching unrelated favorites.
        }
      }
      _rejectTokens(users, [key, ...pending.keys]);
      if (pending.keys.any((id) => !_id.hasMatch(id))) {
        throw const FormatException();
      }
      final data = {'items': items, 'pending': pending};
      if (jsonEncode(accounts[key]) == jsonEncode(data)) return;
      accounts[key] = data;
    }
    final bytes = utf8.encode(jsonEncode(accounts));
    if (bytes.length > _maxFavoriteBytes) throw const FormatException();
    await _replace(File(p.join(dir.path, favoritesFileName)), bytes);
  }, write: true);

  Future<List<Map<String, dynamic>>> recent(String key) async =>
      (await history(key)).items;

  Future<({List<Map<String, dynamic>> items, Map<String, HistoryCut> cuts})>
  history(String key) => _locked((dir) async {
    final items = <Map<String, dynamic>>[];
    final cuts = <String, HistoryCut>{};
    for (final entry in await _readList(dir, recentFileName)) {
      if (entry['accountKey'] != key) continue;
      if (entry['sourceKind'] == 'hidden') {
        cuts[entry['root']] = (
          at: entry['at'] as int,
          unplayed: entry['unplayed'] as bool,
        );
      } else {
        items.add(entry['item'] as Map<String, dynamic>);
      }
    }
    return (items: items, cuts: cuts);
  });

  Future<void> updateHistory(String key, Map<String, HistoryCut?> changes) =>
      _locked((dir) async {
        final entries = await _readList(dir, recentFileName);
        final before = entries.length;
        entries.removeWhere((e) {
          if (e['accountKey'] != key) return false;
          if (e['sourceKind'] == 'hidden') {
            return changes.containsKey(e['root']);
          }
          final video = EmbyVideo(e['item']);
          final cut = changes[video.rootId];
          return cut != null &&
              (video.lastPlayed?.millisecondsSinceEpoch ?? 0) <= cut.at;
        });
        if (before == entries.length &&
            changes.values.every((cut) => cut == null)) {
          return;
        }
        final profiles = await _readProfiles(File(p.join(dir.path, _profiles)));
        if (profiles != null) {
          _rejectTokens(profiles.accounts, [key, ...changes.keys]);
        }
        for (final change in changes.entries) {
          if (change.value case final cut?) {
            entries.insert(0, {
              'sourceKind': 'hidden',
              'accountKey': key,
              'root': change.key,
              'at': cut.at,
              'unplayed': cut.unplayed,
            });
          }
        }
        var hidden = 0;
        entries.removeWhere(
          (e) => e['sourceKind'] == 'hidden' && ++hidden > _maxCuts,
        );
        await _writeRecent(dir, entries);
      }, write: true);

  Future<void> remember(String key, Map<String, dynamic> item) async {
    try {
      _guard();
      final clean = _item(item);
      await _locked((dir) async {
        final profiles = await _readProfiles(File(p.join(dir.path, _profiles)));
        if (profiles != null) {
          _rejectTokens(profiles.accounts, [
            key,
            ...clean.values.whereType<String>(),
          ]);
        }
        final entries = await _readList(dir, recentFileName);
        final root = EmbyVideo(clean).rootId;
        entries.removeWhere(
          (e) =>
              e['accountKey'] == key &&
              (e['sourceKind'] == 'hidden'
                  ? e['root'] == root
                  : e['item']['Id'] == clean['Id']),
        );
        entries.insert(0, {
          'sourceKind': 'emby',
          'accountKey': key,
          'item': clean,
        });
        var count = 0;
        entries.removeWhere(
          (e) => e['sourceKind'] == 'emby' && ++count > _maxRecent,
        );
        await _writeRecent(dir, entries);
      }, write: true);
    } on DataRestorePendingRestartException {
      // 播放中的后台进度不应打断用户，也不能覆盖刚恢复的数据。
    }
  }

  Future<void> clearRecent(String key) => _locked((dir) async {
    final entries = await _readList(dir, recentFileName);
    final before = entries.length;
    entries.removeWhere((entry) => entry['accountKey'] == key);
    if (entries.length != before) await _writeRecent(dir, entries);
  }, write: true);

  static Future<void> _writeRecent(Directory dir, List<dynamic> entries) {
    final text = jsonEncode(entries);
    validateBackup(recentFileName, text);
    return _replace(File(p.join(dir.path, recentFileName)), utf8.encode(text));
  }

  static void _rejectTokens(
    List<EmbyAccount> accounts,
    Iterable<String> values,
  ) {
    for (final account in accounts) {
      final token = account.token;
      if (token.isEmpty) continue;
      // 短令牌按字段或完整路径段比对，避免单字符与协议名等普通文本误撞。
      if (values.any(
        (value) => token.length >= 8
            ? value.contains(token)
            : value.split(_separator).contains(token),
      )) {
        throw const FormatException('Emby 数据包含凭据');
      }
    }
  }

  static final _separator = RegExp(r'[/\s]');
  static final _key = RegExp(r'^[a-f0-9]{64}$');
  static final _id = RegExp(r'^[a-zA-Z0-9_-]{1,128}$');
  static final _type = RegExp(r'^[A-Za-z][A-Za-z0-9]{0,63}$');
  static final _sensitive = RegExp(
    r'[\x00-\x1f\x7f]|x[-_ ]?(?:emby|mediabrowser)[-_ ]?(?:token|authorization)|'
    r'''(?:api[-_ ]?key|(?:access[-_ ]?)?token|password|authorization|cookie)["']?\s*[=:：/]|'''
    r'\bbearer\s+\S|\bbasic\s+[a-z0-9+/]+={1,2}(?:\s|$)|%[0-9a-f]{2}',
    caseSensitive: false,
  );

  // 输入为完整服务端 Item 时仅投影所需字段，磁盘/备份则严格拒绝额外字段。
  static Map<String, dynamic> _item(
    Map<String, dynamic> raw, {
    bool strict = false,
  }) {
    final item = <String, dynamic>{};
    for (final field in const [
      'Id',
      'SeriesId',
      'SeasonId',
      'Type',
      'Name',
      'SeriesName',
    ]) {
      final value = raw[field];
      if (value == null && field != 'Id') continue;
      if (value is! String ||
          value.length > 1024 ||
          value.contains('://') ||
          _sensitive.hasMatch(value) ||
          (field.endsWith('Id') && !_id.hasMatch(value)) ||
          (field == 'Type' && !_type.hasMatch(value))) {
        throw const FormatException('Emby 历史字段无效');
      }
      item[field] = value;
    }
    for (final field in const [
      'RunTimeTicks',
      'IndexNumber',
      'ParentIndexNumber',
    ]) {
      final value = raw[field];
      if (value == null) continue;
      if (value is! int || value < 0) {
        throw const FormatException('Emby 历史进度无效');
      }
      item[field] = value;
    }
    final data = raw['UserData'];
    if (data != null) {
      if (data is! Map) throw const FormatException('Emby 历史进度无效');
      final ticks = data['PlaybackPositionTicks'];
      final played = data['Played'];
      final date = data['LastPlayedDate'];
      if (date != null &&
          (date is! String ||
              date.length > 32 ||
              DateTime.tryParse(date)?.toUtc().toIso8601String() != date)) {
        throw const FormatException('Emby 播放时间无效');
      }
      if ((ticks != null && (ticks is! int || ticks < 0)) ||
          (played != null && played is! bool)) {
        throw const FormatException('Emby 历史进度无效');
      }
      final progress = {
        if (ticks != null) 'PlaybackPositionTicks': ticks,
        if (played != null) 'Played': played,
        if (date != null) 'LastPlayedDate': date,
      };
      if (strict && data.length != progress.length) {
        throw const FormatException();
      }
      item['UserData'] = progress;
    }
    if (strict && raw.length != item.length) throw const FormatException();
    return item;
  }

  static Future<List<dynamic>> _readList(Directory dir, String name) async {
    final bytes = await _readBytes(File(p.join(dir.path, name)));
    return bytes == null ? [] : _decodeList(name, utf8.decode(bytes));
  }

  static void validateBackup(String name, String content) {
    try {
      _decodeList(name, content);
    } catch (_) {
      throw const FormatException('Emby 数据无效或含敏感字段');
    }
  }

  static List<dynamic> _decodeList(String name, String content) {
    if (utf8.encode(content).length > _maxBytes) throw const FormatException();
    final values = jsonDecode(content) as List;
    // 备份按原文导出。只接受存储自身的编码，避免重复键藏入解码时被覆盖的凭据。
    if (name == serversFileName) {
      final seen = <String>{};
      for (final address in values.cast<String>()) {
        final decoded = Uri.decodeComponent(address);
        if (normalizeEmbyAddress(address) != address ||
            !seen.add(address) ||
            RegExp(r'[@?#&=;\\]').hasMatch(decoded) ||
            _sensitive.hasMatch(decoded)) {
          throw const FormatException();
        }
      }
    } else if (name == recentFileName &&
        values.length <= _maxRecent + _maxCuts) {
      final hidden = <(String, String)>{};
      final seen = <(String, String)>{};
      for (final entry in values.cast<Map<String, dynamic>>()) {
        final key = entry['accountKey'] as String;
        if (entry['sourceKind'] == 'hidden') {
          final root = entry['root'] as String;
          if (entry.length != 5 ||
              !_key.hasMatch(key) ||
              !_id.hasMatch(root) ||
              entry['unplayed'] is! bool ||
              (entry['at'] as int) <= 0 ||
              !hidden.add((key, root)) ||
              hidden.length > _maxCuts) {
            throw const FormatException();
          }
          continue;
        }
        final item = _item(entry['item'] as Map<String, dynamic>, strict: true);
        if (entry.length != 3 ||
            entry['sourceKind'] != 'emby' ||
            !_key.hasMatch(key) ||
            !seen.add((key, item['Id'] as String)) ||
            seen.length > _maxRecent) {
          throw const FormatException();
        }
      }
    } else {
      throw const FormatException();
    }
    if (jsonEncode(values) != content) throw const FormatException();
    return values;
  }

  static void _guard() {
    if (dataRestorePendingRestart) {
      throw const DataRestorePendingRestartException();
    }
  }

  // 同一 isolate 排队，其他进程/窗口由同一把文件锁保护整个读改写过程。
  Future<T> _locked<T>(
    Future<T> Function(Directory) action, {
    bool write = false,
  }) {
    final operation = _pending.then<T>((_) async {
      try {
        if (write) _guard();
        final dir = await _directory();
        await dir.create(recursive: true);
        final lockFile = File(p.join(dir.path, _lock));
        await _exists(lockFile);
        final lock = await lockFile.open(mode: FileMode.append);
        try {
          await lock.lock(FileLock.blockingExclusive);
          if (write) _guard();
          return await action(dir);
        } finally {
          await lock.close();
        }
      } on DataRestorePendingRestartException {
        rethrow;
      } catch (_) {
        // 不回显 JSON、地址、通道错误或明文。
        throw FormatException(
          write ? 'Emby 数据保存失败，请检查原有数据和权限' : 'Emby 本地数据无法读取',
        );
      }
    });
    _pending = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  static Future<bool> _exists(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.file) throw const FormatException();
    return true;
  }

  static Future<Uint8List?> _readBytes(
    File file, {
    int maxBytes = _maxBytes,
  }) async {
    if (!await _exists(file)) return null;
    if (await file.length() > maxBytes) throw const FormatException();
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException();
    }
    return bytes;
  }

  static Future<void> _replace(File file, Uint8List bytes) async {
    _guard();
    final temp = File('${file.path}.tmp-$pid-${++_sequence}');
    await temp.create(exclusive: true);
    try {
      await temp.writeAsBytes(bytes, flush: true);
      _guard();
      await temp.rename(file.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }
}
