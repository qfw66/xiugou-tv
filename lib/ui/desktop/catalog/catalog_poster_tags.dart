import 'package:flutter/widgets.dart';

import '../../../core/api/models/vod_models.dart';
import '../library/emby_tag.dart';

/// 按筛选后的列表或单条轨道判断，目录和操作入口不算影片。
EmbyPosterTags? Function(VodItem) posterTagsFor(Iterable<VodItem> items) {
  bool isVideo(VodItem item) =>
      !item.isFolder && (item.action?.trim().isEmpty ?? true);
  final hasSiteVideo = items.any(
    (item) => item.sourceType == VodSourceType.site && isVideo(item),
  );
  return (item) {
    if (item.sourceType != VodSourceType.emby || !isVideo(item)) return null;
    if (!hasSiteVideo && !item.embyPlayed) return null;
    return EmbyPosterTags(showSource: hasSiteVideo, played: item.embyPlayed);
  };
}

/// 小尺寸分集图和搜索缩略图也要把角标限制在图内。
Widget posterWithTags(Widget image, Widget? tags, {double inset = 6}) {
  if (tags == null) return image;
  return Stack(
    fit: StackFit.expand,
    children: [
      image,
      Positioned.fill(
        left: inset,
        top: inset,
        right: inset,
        bottom: inset,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topLeft,
          child: tags,
        ),
      ),
    ],
  );
}
