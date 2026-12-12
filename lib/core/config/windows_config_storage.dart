import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../api/models/vod_models.dart';
import '../storage/data_directory_manager.dart';
import '../storage/data_restore_guard.dart';
import 'config_credentials.dart';
import 'models/desktop_window_config.dart';
import 'models/config_snapshot.dart';
import 'models/history_record.dart';
import 'models/home_site_preference.dart';
import 'models/vod_config.dart';

/// Windows 平台本地持久化文件存储驱动
class WindowsConfigStorage {
  static const String _windowConfigFileName = 'desktop_window.json';
  static const String _vodConfigCacheFileName = 'cached_vod_config.json';
  static const String _historyFileName = 'history.json';
  static const String _favoritesFileName = 'favorites.json';

  /// 配置源凭据（按主机）：与订阅地址分开存，换地址不影响已记住的账号。
  static const String _configCredentialsFileName = 'config_credentials.json';

  /// 直播收藏单独落盘（§33）：与点播收藏刻意不共用文件 —— 两者的模型、失效判定
  /// 和点击行为都不同（点播要点详情，直播要直接起播），混存会让任一侧的格式演进
  /// 变成另一侧的迁移风险。
  static const String _liveFavoritesFileName = 'live_favorites.json';

  Directory? _baseDir;

  /// 存储目录路径（同步计算，不触盘）。
  ///
  /// 便携版默认是安装目录下的 `user_data`（安装目录不可写时回退 `%APPDATA%/XiugouTV`），
  /// 若用户在设置里选择了自定义目录，则由 [DataDirectoryManager] 在启动时解析并返回。
  /// 供不便等待异步 IO 的诊断展示等场景使用。
  static String storageDirectoryPath() => DataDirectoryManager.currentPath;

  /// 获取或初始化数据目录（便携版为 `<exe>/user_data`，只读安装目录回退 `%APPDATA%/XiugouTV`）
  Future<Directory> getStorageDirectory() async {
    if (_baseDir != null) return _baseDir!;

    final dir = Directory(storageDirectoryPath());
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _baseDir = dir;
    return dir;
  }

  /// 读取 Windows 桌面窗口配置
  Future<DesktopWindowConfig> readWindowConfig() async {
    try {
      final dir = await getStorageDirectory();
      final file = File(p.join(dir.path, _windowConfigFileName));
      if (!await file.exists()) {
        return const DesktopWindowConfig();
      }

      final content = await file.readAsString();
      if (content.trim().isEmpty) {
        return const DesktopWindowConfig();
      }

      final map = jsonDecode(content) as Map<String, dynamic>;
      return DesktopWindowConfig.fromJson(map);
    } catch (_) {
      return const DesktopWindowConfig();
    }
  }

  /// 保存 Windows 桌面窗口配置（原子写入）
  Future<void> saveWindowConfig(DesktopWindowConfig config) async {
    final dir = await getStorageDirectory();
    final targetPath = p.join(dir.path, _windowConfigFileName);
    await _atomicWrite(targetPath, jsonEncode(config.toJson()));
  }

  /// 读取本地缓存的影视配置 (VodConfig)
  Future<VodConfig?> readCachedVodConfig() async {
    try {
      final dir = await getStorageDirectory();
      final file = File(p.join(dir.path, _vodConfigCacheFileName));
      if (!await file.exists()) return null;

      final content = await file.readAsString();
      return VodConfig.parseRawString(content);
    } catch (_) {
      return null;
    }
  }

  /// 读取本地缓存的影视配置原文（用于导出；不存在时返回 null）
  Future<String?> readCachedVodConfigRaw() async {
    try {
      final dir = await getStorageDirectory();
      final file = File(p.join(dir.path, _vodConfigCacheFileName));
      if (!await file.exists()) return null;
      final content = await file.readAsString();
      return content.trim().isEmpty ? null : content;
    } catch (_) {
      return null;
    }
  }

  /// 缓存影视配置到本地文件
  Future<void> saveCachedVodConfig(String rawConfigContent) async {
    final dir = await getStorageDirectory();
    final targetPath = p.join(dir.path, _vodConfigCacheFileName);
    await _atomicWrite(targetPath, rawConfigContent);
  }

  /// 仅文件不存在时回退旧格式；读取失败不能将旧订阅误判为当前来源。
  Future<ConfigSnapshot?> readCurrentConfig() async {
    final dir = await getStorageDirectory();
    final file = File(p.join(dir.path, 'current_config.json'));
    if (!await file.exists()) return null;
    return ConfigSnapshot.fromJson(
        jsonDecode(await file.readAsString()) as Map<String, dynamic>);
  }

  /// 删除当前配置快照与旧版缓存（卸载配置时用；文件不存在视为成功）
  Future<void> deleteCurrentConfig() async {
    final dir = await getStorageDirectory();
    for (final name in ['current_config.json', _vodConfigCacheFileName]) {
      final file = File(p.join(dir.path, name));
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> saveCurrentConfig(ConfigSnapshot snapshot) async {
    final dir = await getStorageDirectory();
    final current = File(p.join(dir.path, 'current_config.json'));
    final rollback = File(p.join(dir.path, 'current_config_before_aggregate.json'));
    if (snapshot.aggregate && !await rollback.exists()) {
      final previous = await readCurrentConfig();
      if (previous != null && !previous.aggregate) {
        await _atomicWrite(rollback.path, jsonEncode(previous.toJson()), throwWhenBlocked: true);
      } else if (previous == null) {
        final legacy = await readCachedVodConfigRaw();
        if (legacy != null) {
          await _atomicWrite(rollback.path,
              jsonEncode(ConfigSnapshot(rawContent: legacy).toJson()), throwWhenBlocked: true);
        }
      }
    }
    await _atomicWrite(current.path, jsonEncode(snapshot.toJson()), throwWhenBlocked: true);
  }

  Future<ConfigSnapshot?> readBeforeAggregate() async {
    final file = File(p.join((await getStorageDirectory()).path, 'current_config_before_aggregate.json'));
    if (!await file.exists()) return null;
    return ConfigSnapshot.fromJson(jsonDecode(await file.readAsString()) as Map<String, dynamic>);
  }

  /// 读取配置源凭据（按主机）。
  ///
  /// 坏条目跳过、整份损坏时返回空表：凭据缺失只影响下一次加载需要重新输入，
  /// 不该让启动失败。
  Future<List<ConfigCredentials>> readConfigCredentials() async {
    try {
      final dir = await getStorageDirectory();
      final file = File(p.join(dir.path, _configCredentialsFileName));
      if (!await file.exists()) return const [];
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return const [];
      return decoded
          .map(ConfigCredentials.tryFromJson)
          .whereType<ConfigCredentials>()
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveConfigCredentials(
      List<ConfigCredentials> credentials) async {
    final dir = await getStorageDirectory();
    await _atomicWrite(
        p.join(dir.path, _configCredentialsFileName),
        jsonEncode(credentials.map((entry) => entry.toJson()).toList()));
  }

  Future<Map<String, HomeSitePreference>> readHomeSitePreferences() async {
    final dir = await getStorageDirectory();
    final file = File(p.join(dir.path, 'home_site_preferences.json'));
    if (!await file.exists()) return {};
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map ||
        decoded['version'] != 1 ||
        decoded['sources'] is! Map) {
      throw const FormatException('首页站源偏好格式无效');
    }
    final preferences = <String, HomeSitePreference>{};
    for (final entry in (decoded['sources'] as Map).entries) {
      final identity = entry.key;
      final preference = HomeSitePreference.tryFromJson(entry.value);
      if (identity is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(identity) ||
          preference == null) {
        throw const FormatException('首页站源偏好条目无效');
      }
      preferences[identity] = preference;
    }
    return preferences;
  }

  Future<void> saveHomeSitePreferences(
      Map<String, HomeSitePreference> preferences) async {
    final dir = await getStorageDirectory();
    await _atomicWrite(
        p.join(dir.path, 'home_site_preferences.json'),
        jsonEncode({
          'version': 1,
          'sources':
              preferences.map((key, value) => MapEntry(key, value.toJson())),
        }),
        throwWhenBlocked: true);
  }

  /// 读取播放历史记录列表
  Future<List<HistoryRecord>> readHistory() async {
    try {
      final dir = await getStorageDirectory();
      final file = File(p.join(dir.path, _historyFileName));
      if (!await file.exists()) return [];

      final content = await file.readAsString();
      if (content.trim().isEmpty) return [];

      final decoded = jsonDecode(content);
      if (decoded is! List) return [];

      return decoded
          .whereType<Map<String, dynamic>>()
          .map(HistoryRecord.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// 保存播放历史记录列表
  Future<void> saveHistory(List<HistoryRecord> records) async {
    final dir = await getStorageDirectory();
    final targetPath = p.join(dir.path, _historyFileName);
    final jsonList = records.map((e) => e.toJson()).toList();
    await _atomicWrite(targetPath, jsonEncode(jsonList));
  }

  /// 读取收藏列表
  Future<List<VodItem>> readFavorites() async {
    try {
      final dir = await getStorageDirectory();
      final file = File(p.join(dir.path, _favoritesFileName));
      if (!await file.exists()) return [];

      final content = await file.readAsString();
      if (content.trim().isEmpty) return [];

      final decoded = jsonDecode(content);
      if (decoded is! List) return [];

      return decoded
          .whereType<Map<String, dynamic>>()
          .map(VodItem.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// 保存收藏列表
  Future<void> saveFavorites(List<VodItem> items) async {
    final dir = await getStorageDirectory();
    final targetPath = p.join(dir.path, _favoritesFileName);
    final jsonList = items.map((e) => e.toJson()).toList();
    await _atomicWrite(targetPath, jsonEncode(jsonList),
        throwWhenBlocked: true);
  }

  /// 读取直播收藏（§33）。
  ///
  /// 坏条目跳过而不是整份丢弃：直播源换地址很常见，一条残缺记录不该让
  /// 其余收藏一起消失。缺 `url` 的条目直接判无效（点它必然播放失败）。
  Future<List<Live>> readLiveFavorites() async {
    try {
      final dir = await getStorageDirectory();
      final file = File(p.join(dir.path, _liveFavoritesFileName));
      if (!await file.exists()) return [];

      final content = await file.readAsString();
      if (content.trim().isEmpty) return [];

      final decoded = jsonDecode(content);
      if (decoded is! List) return [];

      final items = <Live>[];
      for (final entry in decoded.whereType<Map<String, dynamic>>()) {
        try {
          final live = Live.fromJson(entry);
          if (live.url.isNotEmpty) items.add(live);
        } catch (_) {
          // 单条坏数据不影响其余收藏。
        }
      }
      return items;
    } catch (_) {
      return [];
    }
  }

  /// 保存直播收藏。
  Future<void> saveLiveFavorites(List<Live> items) async {
    final dir = await getStorageDirectory();
    final targetPath = p.join(dir.path, _liveFavoritesFileName);
    final jsonList = items.map((e) => e.toJson()).toList();
    await _atomicWrite(targetPath, jsonEncode(jsonList),
        throwWhenBlocked: true);
  }

  static int _temporarySequence = 0;

  Future<void> _atomicWrite(String filePath, String content,
      {bool throwWhenBlocked = false}) async {
    // 数据恢复完成后禁止落盘，避免旧内存快照覆盖刚恢复的文件；重启后解除。
    // 收藏 / 首页站源是用户主动操作：抛出让调用方提示「本次修改未保存」；
    // 历史 / 窗口属于后台写入，保持静默跳过，不打断播放。
    if (dataRestorePendingRestart) {
      if (throwWhenBlocked) {
        throw const DataRestorePendingRestartException();
      }
      return;
    }
    final tempFile = File('$filePath.tmp-$pid-${++_temporarySequence}');
    try {
      await tempFile.writeAsString(content, flush: true);
      await tempFile.rename(filePath);
    } finally {
      try {
        if (await tempFile.exists()) await tempFile.delete();
      } catch (_) {
        // 清理失败不能掩盖原始保存异常。
      }
    }
  }
}
