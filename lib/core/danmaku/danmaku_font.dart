import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 用户自选弹幕字体（§43 扩展）。
///
/// 桌面端字体在编译期无法预知，运行时用 `FontLoader` 把用户挑的
/// `.ttf / .otf / .ttc` 注册成一个固定家族名，弹幕层只要引用这个名字即可。
///
/// 约束：
/// - 同一个路径只加载一次（切设置、重进播放页都会调用 [ensureDanmakuFontLoaded]）；
/// - 加载失败（文件被删 / 格式不支持）不抛异常，回落到系统默认字体，避免整块弹幕消失；
/// - 只影响弹幕文字，不动视频字幕（字幕字号 / 字体由 mpv 管）。
const String kDanmakuUserFontFamily = 'XiugouDanmakuUserFont';

/// 允许选择的字体扩展名（与 `file_selector` 的 XTypeGroup 共用）。
const List<String> kDanmakuFontExtensions = ['ttf', 'otf', 'ttc', 'otc'];

String? _loadedPath;
Future<bool>? _loading;

/// 把 [path] 上的字体注册为 [kDanmakuUserFontFamily]，返回是否可用。
///
/// 空路径直接返回 false（表示「用默认字体」）；同一路径重复调用复用上一次结果。
Future<bool> ensureDanmakuFontLoaded(String path) {
  final trimmed = path.trim();
  if (trimmed.isEmpty) return Future.value(false);
  if (_loadedPath == trimmed) return Future.value(true);
  final inFlight = _loading;
  if (inFlight != null) return inFlight;
  final future = _load(trimmed);
  _loading = future;
  return future.whenComplete(() {
    if (identical(_loading, future)) _loading = null;
  });
}

Future<bool> _load(String path) async {
  try {
    final file = File(path);
    if (!file.existsSync()) return false;
    final bytes = await file.readAsBytes();
    if (bytes.lengthInBytes < 1024) return false;
    final loader = FontLoader(kDanmakuUserFontFamily)
      ..addFont(Future.value(ByteData.sublistView(Uint8List.fromList(bytes))));
    await loader.load();
    _loadedPath = path;
    return true;
  } catch (error) {
    debugPrint('[danmaku] 字体加载失败：$path（$error）');
    return false;
  }
}

/// 弹幕层用的字体家族名：没选字体时为 null（跟随系统默认）。
String? danmakuFontFamily(String path) =>
    path.trim().isEmpty ? null : kDanmakuUserFontFamily;

/// 仅用于测试：清掉已加载状态（`FontLoader` 本身没法卸载，测试里用子进程隔离即可）。
@visibleForTesting
void resetDanmakuFontCacheForTest() {
  _loadedPath = null;
  _loading = null;
}
