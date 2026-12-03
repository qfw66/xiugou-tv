import 'package:file_selector/file_selector.dart';

import '../../../core/danmaku/danmaku_font.dart';

/// 选一个本地字体文件（设置中心与播放页抽屉共用）。
///
/// 只收 `.ttf / .otf / .ttc`；取消时返回 null。
Future<String?> pickDanmakuFontFile() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(label: '字体文件', extensions: kDanmakuFontExtensions),
    ],
  );
  return file?.path;
}

/// 展示用的短名：`C:\Windows\Fonts\msyh.ttc` → `msyh.ttc`。
String danmakuFontDisplayName(String path) {
  final trimmed = path.trim();
  if (trimmed.isEmpty) return '默认字体';
  final cut = trimmed.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).toList();
  return cut.isEmpty ? trimmed : cut.last;
}
