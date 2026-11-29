import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_data_files.dart';
import 'data_directory_manager.dart';
import 'data_restore_guard.dart';

/// 关于页「重置所有设置」= 全部清空（2026-10-27 用户口径）。
///
/// 为什么分两步：运行中的仓库持有内存快照，关闭链还会落盘（窗口几何、历史、配置快照…）；
/// 直接删目录会被这些写入重新填回。所以：
/// 1. 现在（[schedule]）：在默认目录写标记 `reset_pending.json`，并置
///    [dataRestorePendingRestart] 让本次会话后续写入全部跳过；随后重启；
/// 2. 下次启动、创建任何存储**之前**（[applyPendingAtStartup]）：把数据目录（默认目录，
///    以及当时在用的自定义目录）里的内容全部删掉——含自定义目录指针，回到全新安装状态。
///
/// 默认目录可能随安装位置变化（便携版在 exe 旁的 `user_data`），所以 [applyPendingAtStartup]
/// 必须在 [DataDirectoryManager.initialize] **之后**调用：标记文件写在解析出的默认目录里。
///
/// 只删修狗TV 自己的数据目录内容；自定义目录本身保留（可能是用户建的文件夹），只清里面的东西。
/// 站源服务目录里的网盘登录态一并清掉（2026-11-02 用户口径），下载缓存保留。
abstract final class AppDataReset {
  static const String markerFileName = appDataResetMarkerFileName;

  static File _marker(String defaultPath) => File(p.join(defaultPath, markerFileName));

  /// 第 1 步：安排清空（写标记 + 冻结本次会话的落盘）。
  static Future<void> schedule({String? defaultDirectory, String? activeDirectory}) async {
    final defaultPath = defaultDirectory ?? DataDirectoryManager.defaultDirectoryPath();
    final marker = _marker(defaultPath);
    await marker.parent.create(recursive: true);
    await marker.writeAsString(
      jsonEncode({
        'format': 'xiugou-tv-reset',
        'version': 1,
        'active': activeDirectory ?? DataDirectoryManager.currentPath,
      }),
      flush: true,
    );
    dataRestorePendingRestart = true;
  }

  /// 第 2 步：启动时执行（必须在 [DataDirectoryManager.initialize] 之后、创建任何存储之前）。
  /// 返回是否执行了清空。任何失败都不阻断启动。
  ///
  /// 站源服务（companion）里的网盘登录态（Cookie / token / 偏好）也一并清掉：
  /// 优先清理当前副本的站源账号，只有旧布局才清系统用户的站源目录；
  /// 测试只传 [defaultDirectory] 时**不碰**真实用户目录，需显式传 [companionHome] / [tempDirectory]。
  static Future<bool> applyPendingAtStartup({
    String? defaultDirectory,
    String? companionHome,
    String? tempDirectory,
  }) async {
    final production = defaultDirectory == null && companionHome == null && tempDirectory == null;
    final defaultPath = p.normalize(p.absolute(defaultDirectory ?? DataDirectoryManager.defaultDirectoryPath()));
    final marker = _marker(defaultPath);
    if (!await marker.exists()) return false;
    String? active;
    try {
      final decoded = jsonDecode(await marker.readAsString());
      if (decoded is Map && decoded['active'] is String) active = decoded['active'] as String;
    } catch (_) {
      // 标记损坏：仍然清空默认目录（用户已确认过要清空）
    }

    final resolved = DataDirectoryManager.status;
    // 便携目录可能在安排重置之后被移动，不能用标记里的旧绝对路径去清另一份数据。
    if (resolved != null && p.equals(resolved.defaultPath, defaultPath)) {
      active = resolved.activePath;
    }
    final activeRoot = active == null || active.trim().isEmpty
        ? defaultPath
        : p.normalize(p.absolute(active));
    const profileName = DataDirectoryManager.companionDirectoryName;
    final activeType = await FileSystemEntity.type(p.join(activeRoot, profileName), followLinks: false);
    for (final root in [activeRoot, if (!p.equals(activeRoot, defaultPath)) defaultPath]) {
      await _emptyDirectory(Directory(root));
      final profile = Directory(p.join(root, profileName));
      final isActive = p.equals(root, activeRoot);
      final type = isActive
          ? activeType
          : await FileSystemEntity.type(profile.path, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        await _clearCompanionLoginState(
          profile.path,
          includePrivateDirs: isActive,
        );
        await _deleteQuietly(Directory(p.join(profile.path, 'tmp')));
      } else if (type == FileSystemEntityType.notFound && activeType == FileSystemEntityType.directory) {
        // 自定义目录指针已清除：默认目录也要保留空的便携账号，不能重新接上系统账号。
        await profile.create(recursive: true);
      }
    }
    // 已选便携目录（含损坏的目录）时，绝不清理另一个系统账号。
    if (activeType == FileSystemEntityType.notFound) {
      final home = companionHome ?? (production ? _defaultCompanionHome() : null);
      if (home != null && await FileSystemEntity.type(home, followLinks: false) == FileSystemEntityType.directory) {
        await _clearCompanionLoginState(home, includePrivateDirs: true);
      }
      final temp =
          tempDirectory ?? (production ? Directory.systemTemp.path : null);
      if (temp != null) await _clearLegacyTempDirs(temp);
    }
    return true;
  }

  /// 站源服务里保存网盘登录态（Cookie、token、扫码结果、载荷偏好）的目录，
  /// 与 android-bridge 的 `Context` / `Environment` / `SharedPreferencesImpl` 落盘位置一一对应。
  /// `jars/`、`native/` 等是下载缓存，不含登录态，保留以免下次冷启动重新下载。
  static const List<String> companionLoginStateDirs = [
    'prefs', 'files', 'cache', 'no_backup', 'sdcard', 'data', 'py-cache',
    'py-local', 'py-net-cache',
  ];

  /// 旧版本放在系统临时目录的同名目录：`Context.persistentDir` 在新目录缺失时会整体复制回来，
  /// 不删就会把刚清掉的登录态又迁回去；`xiugou_tv_data` / `xiugou_tv_download_cache` 是 `Environment` 的临时映射。
  static const List<String> legacyTempDirs = [
    'xiugou_tv_files', 'xiugou_tv_cache', 'xiugou_tv_no_backup', 'xiugou_tv_data', 'xiugou_tv_download_cache',
  ];

  static String? _defaultCompanionHome() {
    final home =
        Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
    return home == null
        ? null
        : p.join(home, DataDirectoryManager.companionDirectoryName);
  }

  static final _invalidPrivateDirChar = RegExp(r'[<>:"/\\|?*\x00-\x1f]');

  static Future<void> _clearCompanionLoginState(
    String companionHome, {
    required bool includePrivateDirs,
  }) async {
    for (final name in companionLoginStateDirs) {
      await _deleteQuietly(Directory(p.join(companionHome, name)));
    }
    if (!includePrivateDirs) return;

    // Context.getDir() creates ordinary app_<name> directories beside files/.
    const prefix = 'app_';
    final profile = Directory(companionHome);
    try {
      await for (final entry in profile.list(followLinks: false)) {
        if (entry is! Directory) continue;
        final name = p.basename(entry.path);
        if (!name.startsWith(prefix) ||
            name.length == prefix.length ||
            name.endsWith('.') ||
            name.endsWith(' ') ||
            _invalidPrivateDirChar.hasMatch(name)) {
          continue;
        }
        await _deleteQuietly(entry);
      }
    } on FileSystemException {
      // An unavailable profile must not block startup.
    }
  }

  static Future<void> _clearLegacyTempDirs(String tempDirectory) async {
    for (final name in legacyTempDirs) {
      await _deleteQuietly(Directory(p.join(tempDirectory, name)));
    }
  }

  static Future<void> _deleteQuietly(Directory dir) async {
    try {
      if (await FileSystemEntity.type(dir.path, followLinks: false) == FileSystemEntityType.link) {
        await Link(dir.path).delete();
        return;
      }
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {
      // 被占用（站源服务尚未退出）时尽力而为：逐项删掉能删的
      try {
        if (await FileSystemEntity.type(dir.path, followLinks: false) != FileSystemEntityType.directory) return;
        await for (final entity in dir.list(recursive: false, followLinks: false)) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {}
        }
      } catch (_) {}
    }
  }

  /// 清空目录内容（目录本身保留）。删不掉的文件（被占用）跳过，不抛。
  static Future<void> _emptyDirectory(Directory dir) async {
    if (!await dir.exists()) return;
    // 防呆：不允许清空盘符根目录或用户主目录
    final normalized = p.normalize(p.absolute(dir.path));
    final home = Platform.environment['USERPROFILE'];
    if (p.rootPrefix(normalized) == normalized ||
        (home != null && p.equals(normalized, p.normalize(home)))) {
      return;
    }
    await for (final entity in dir.list(followLinks: false)) {
      if (p.equals(
        p.basename(entity.path),
        DataDirectoryManager.companionDirectoryName,
      )) {
        continue;
      }
      try {
        await entity.delete(recursive: true);
      } catch (_) {}
    }
  }
}
