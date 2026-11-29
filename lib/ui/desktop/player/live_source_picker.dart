import 'package:flutter/foundation.dart';

/// 「直播源」下拉的一个选项。
class LiveSourceOption {
  const LiveSourceOption({
    this.location,
    required this.name,
    required this.subtitle,
    this.current = false,
  });

  /// 独立直播源地址（`http(s)://` / `file://`）；null = 跟随主配置源。
  final String? location;
  final String name;
  final String subtitle;
  final bool current;
}

/// 首页「直播源」下拉的数据与操作。
///
/// [onSelect] 只切换直播，不修改点播使用的主配置源。
class LiveSourceNav {
  const LiveSourceNav({
    required this.label,
    required this.options,
    required this.onSelect,
    this.onManage,
  });

  /// 当前直播源名称。
  final String label;
  final List<LiveSourceOption> options;
  final Future<void> Function(LiveSourceOption option) onSelect;
  final VoidCallback? onManage;
}
