import 'package:flutter/foundation.dart';

/// 本机字面包含规则。键是裁去首尾空白的原文，值为启停状态。
@immutable
class DanmakuBlocklist {
  const DanmakuBlocklist.empty() : words = const {};
  DanmakuBlocklist._(Map<String, bool> words) : words = Map.unmodifiable(words);

  final Map<String, bool> words;

  factory DanmakuBlocklist.fromJson(Object? raw) {
    final result = <String, bool>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        if (entry.key is! String || entry.value is! bool) continue;
        final word = (entry.key as String).trim();
        if (word.isNotEmpty) {
          result.putIfAbsent(word, () => entry.value as bool);
        }
      }
    }
    return DanmakuBlocklist._(result);
  }

  bool blocks(String text) {
    for (final entry in words.entries) {
      if (entry.value && text.contains(entry.key)) return true;
    }
    return false;
  }

  /// 比对用户开始编辑时看到的旧规则，允许两扇窗口同时修改不同的词。
  DanmakuBlocklist edit({
    String? previous,
    bool? wasEnabled,
    String? word,
    bool enabled = true,
  }) {
    final next = word?.trim();
    if (previous != null &&
        (!words.containsKey(previous) || words[previous] != wasEnabled)) {
      throw const FormatException('规则已更新，请重新选择');
    }
    if (next == '' || (previous == null && next == null)) {
      throw const FormatException('请输入屏蔽词');
    }
    if (next != null && next != previous && words.containsKey(next)) {
      throw const FormatException('屏蔽词已存在');
    }
    return DanmakuBlocklist._({
      for (final entry in words.entries)
        if (entry.key != previous)
          entry.key: entry.value
        else if (next != null)
          next: enabled,
      if (previous == null && next != null) next: enabled,
    });
  }

  @override
  bool operator ==(Object other) =>
      other is DanmakuBlocklist && mapEquals(words, other.words);
  @override
  int get hashCode => Object.hashAllUnordered(
    words.entries.map((e) => Object.hash(e.key, e.value)),
  );
}
