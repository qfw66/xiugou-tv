import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 用户自选弹幕字体的家族名前缀。每个路径独立注册，避免切换时覆盖旧资源。
const String kDanmakuUserFontFamily = 'XiugouDanmakuUserFont';

/// 允许选择的字体扩展名（与 `file_selector` 的 XTypeGroup 共用）。
const List<String> kDanmakuFontExtensions = ['ttf', 'otf', 'ttc', 'otc'];

final _families = <String, String>{};
final _loads = <String, Future<bool>>{};
int _nextFamily = 0;

/// 同一路径复用加载；不同路径互不等待，也不会写入同一个字体家族。
/// 失败时回落系统字体，下次可重试。仅影响弹幕文字。
Future<bool> ensureDanmakuFontLoaded(String path) {
  final trimmed = path.trim();
  if (trimmed.isEmpty) return Future.value(false);
  return _loads.putIfAbsent(trimmed, () {
    final family = _families.putIfAbsent(
      trimmed,
      () => '${kDanmakuUserFontFamily}_${++_nextFamily}',
    );
    late final Future<bool> future;
    future = _load(trimmed, family).then((ok) {
      if (!ok && identical(_loads[trimmed], future)) _loads.remove(trimmed);
      return ok;
    });
    return future;
  });
}

Future<bool> _load(String path, String family) async {
  try {
    final file = File(path);
    if (!await file.exists()) return false;
    final bytes = await file.readAsBytes();
    if (bytes.lengthInBytes < 1024) return false;
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
    return true;
  } catch (error) {
    debugPrint('[danmaku] 字体加载失败：$error');
    return false;
  }
}

/// 仅在该路径加载成功后使用；空路径跟随系统默认。
String? danmakuFontFamily(String path) => _families[path.trim()];

/// FontLoader 无法卸载字体，因此保留递增编号，避免旧加载影响新缓存。
@visibleForTesting
void resetDanmakuFontCacheForTest() {
  _families.clear();
  _loads.clear();
}
