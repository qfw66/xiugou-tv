/// 播放片段分类（供 TheIntroDB 在线片段与播放时间轴共用）。
enum SegmentCategory {
  intro('intro', '片头'),
  outro('outro', '片尾'),
  recap('recap', '前情回顾'),
  preview('preview', '下集预告'),
  ad('ad', '广告'),
  other('other', '其他');

  const SegmentCategory(this.key, this.label);
  final String key;
  final String label;

  static SegmentCategory? of(String? key) {
    for (final c in values) {
      if (c.key == key) return c;
    }
    return null;
  }
}

/// 片段动作：播放到这一段时做什么。
enum SegmentAction {
  skip('skip', '跳过'),
  mute('mute', '静音'),
  highlight('highlight', '精彩时刻');

  const SegmentAction(this.key, this.label);
  final String key;
  final String label;

  static SegmentAction? of(String? key) {
    for (final a in values) {
      if (a.key == key) return a;
    }
    return null;
  }
}

/// 播放器时间轴与跳过执行器使用的只读片段契约。
abstract interface class PlaybackSegment {
  SegmentCategory get category;
  SegmentAction get action;
  int get startMs;
  int get endMs;
  String get id;
}
