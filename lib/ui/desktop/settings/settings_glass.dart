import 'package:flutter/material.dart';

import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import 'settings_search.dart';

/// The prototype's container queries use the space beside the navigation,
/// before the centered document's gutters and maximum width are applied.
class SettingsPane extends InheritedWidget {
  const SettingsPane({super.key, required this.width, required super.child});

  final double width;

  static double widthOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsPane>()?.width ??
      MediaQuery.sizeOf(context).width;

  static bool narrow(BuildContext context) => widthOf(context) <= 650;

  static double gutter(BuildContext context) {
    final width = widthOf(context);
    if (width <= 650) return 10;
    if (width <= 905) return 18;
    return (MediaQuery.sizeOf(context).width * .04).clamp(16, 64);
  }

  @override
  bool updateShouldNotify(SettingsPane oldWidget) => width != oldWidget.width;
}

class GlassSettingsGroup extends StatelessWidget {
  const GlassSettingsGroup({
    super.key,
    required this.title,
    required this.children,
    this.action,
    this.note,
    this.searchTitle,
    this.searchDescription = '',
    this.searchLabels = const [],
    this.source = false,
  });

  final String title, searchDescription;
  final List<Widget> children;
  final Widget? action, note;
  final String? searchTitle;
  final List<String> searchLabels;
  // Source rows already carry their own padding and inter-card spacing.
  final bool source;

  static const _icons = {
    '启动': Icons.power_settings_new_rounded,
    '桌面控制': Icons.desktop_windows_outlined,
    '搜索与筛选': Icons.search_rounded,
    '播放历史': Icons.history_rounded,
    '站点服务': Icons.dns_outlined,
    '网络': Icons.language_rounded,
    '存储与缓存': Icons.storage_rounded,
    '影片详情': Icons.movie_outlined,
    'MDBList 多平台评分': Icons.star_outline_rounded,
    '界面样式': Icons.dashboard_outlined,
    '主题': Icons.brightness_6_outlined,
    '主题样式': Icons.palette_outlined,
    '壁纸': Icons.wallpaper_rounded,
    '首页': Icons.home_outlined,
    '多仓全量导入': Icons.library_add_outlined,
    '当前配置': Icons.folder_open_outlined,
    '当前直播源': Icons.live_tv_rounded,
    '直播脚本服务': Icons.code_rounded,
    '解码': Icons.memory_rounded,
    '音频': Icons.volume_up_outlined,
    '屏显': Icons.subtitles_outlined,
    '播放页': Icons.play_circle_outline_rounded,
    '弹幕': Icons.chat_bubble_outline_rounded,
    '画面': Icons.tune_rounded,
    '第三方播放器': Icons.open_in_new_rounded,
    'HLS 广告': Icons.block_outlined,
    '片头片尾': Icons.skip_next_outlined,
    '全局快捷键': Icons.keyboard_outlined,
    '播放操作': Icons.keyboard_outlined,
    '版本与更新': Icons.update_rounded,
    '支持与维护': Icons.help_outline_rounded,
    '重置': Icons.restore_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final inset = SettingsPane.narrow(context) ? 13.0 : 18.0;
    final divider = Divider(
      height: 1,
      thickness: 1,
      indent: inset,
      endIndent: inset,
      color: p.line,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: source ? 0 : 15),
      child: DecoratedBox(
        decoration: GlassTokens.decoration(context),
        child: Padding(
          padding: const EdgeInsets.only(top: 3, bottom: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                constraints: const BoxConstraints(minHeight: 44),
                alignment: Alignment.centerLeft,
                padding: EdgeInsets.fromLTRB(inset, 8, inset, 5),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 9,
                  runSpacing: 6,
                  children: [
                    SettingsSearchTarget(
                      title: searchTitle ?? title,
                      description: searchDescription,
                      labels: searchLabels,
                      child: Semantics(
                        header: true,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(_icons[title] ?? Icons.settings_outlined,
                                size: 17, color: p.ink),
                            const SizedBox(width: 9),
                            Flexible(
                              child: Text(
                                title,
                                style: TextStyle(
                                  color: p.t1,
                                  fontSize: 15,
                                  height: 1.4,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    ?action,
                  ],
                ),
              ),
              for (final child in children) ...[
                divider,
                if (source)
                  child
                else
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset, vertical: 11),
                    child: child,
                  ),
              ],
              if (note case final note?) ...[
                divider,
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: inset, vertical: 10),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(fontSize: 12.5, height: 1.6, color: p.t2),
                    child: note,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
