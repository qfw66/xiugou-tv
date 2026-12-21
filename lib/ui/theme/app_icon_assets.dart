import 'dart:io';

import 'package:path/path.dart' as p;

/// 由 `app_icon_newYear.png` 缩放生成，和 Windows ICO、macOS AppIcon 同源。
/// 各主题共用此资源，切换外观时不更换图标。
const String appIconAsset = 'assets/icons/app_icon.png';

/// 原生窗口 / 任务栏图标需要磁盘路径；Flutter 资源打包在
/// `<exe 目录>/data/flutter_assets/assets/icons/app_icon.png`（debug 与 release 布局一致）。
String appIconFilePath() => p.joinAll([
      p.dirname(Platform.resolvedExecutable),
      'data',
      'flutter_assets',
      ...appIconAsset.split('/'),
    ]);
