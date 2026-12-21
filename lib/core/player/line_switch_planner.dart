import 'dart:convert';

import '../api/models/vod_models.dart';

/// 同站线路按详情页原始选集顺序定位。
enum LineMatchKind { sameIndex }

/// 单条备用线路候选。
class LineCandidate {
  final PlayFrom source;
  final VodEpisode episode;
  final int sourceIndex;
  final int episodeIndex;
  final LineMatchKind matchedBy;

  /// 会话内唯一键：线路下标 + 线路名（避免同名线路互相覆盖）。
  String get key => '$sourceIndex\u0000${source.name}';

  const LineCandidate({
    required this.source,
    required this.episode,
    required this.sourceIndex,
    required this.episodeIndex,
    this.matchedBy = LineMatchKind.sameIndex,
  });
}

/// 会话内的线路键（与 [LineCandidate.key] 同一规则）。
String lineSwitchKey(int sourceIndex, String sourceName) =>
    '$sourceIndex\u0000$sourceName';

/// 集名归一化：只做**确定性**变换，不做语义猜测。
///
/// - 全角数字 / 字母 → 半角；全角空格 → 半角，再去掉所有空白；
/// - 去掉前缀「第」、后缀「集 / 话 / 期 / 回」；
/// - 纯数字去前导 0（`01` → `1`，`0` 仍是 `0`）；
/// - 转小写。
///
/// 例：`第01集` / `01` / `第1集` / ` 1 集 ` → `1`。
String normalizeEpisodeName(String value) {
  final buffer = StringBuffer();
  for (final rune in value.trim().runes) {
    if (rune >= 0xFF01 && rune <= 0xFF5E) {
      buffer.writeCharCode(rune - 0xFEE0);
    } else if (rune == 0x3000) {
      buffer.write(' ');
    } else {
      buffer.writeCharCode(rune);
    }
  }
  var text = buffer.toString().toLowerCase().replaceAll(RegExp(r'\s+'), '');
  if (text.startsWith('第')) text = text.substring(1);
  text = text.replaceFirst(RegExp(r'(集|话|期|回)$'), '');
  if (RegExp(r'^\d+$').hasMatch(text)) {
    text = text.replaceFirst(RegExp(r'^0+(?=\d)'), '');
  }
  return text;
}

/// 某条线路上与目标选集下标的匹配结果。
class LineEpisodeMatch {
  final int episodeIndex;
  final LineMatchKind matchedBy;

  const LineEpisodeMatch(this.episodeIndex, this.matchedBy);
}

/// 手动和自动换线共用原始选集下标，缺集时不回退到其他选集。
LineEpisodeMatch? matchEpisodeOnLine(PlayFrom source, int episodeIndex) {
  if (episodeIndex < 0 || episodeIndex >= source.episodes.length) return null;
  return LineEpisodeMatch(episodeIndex, LineMatchKind.sameIndex);
}

/// 规划同站同片相同选集下标的备用线路。
/// 其余规则：
/// - 排除当前线路与 `tried` 中已尝试的线路；
/// - 跳过与当前集 URL 相同的候选（换了也没用）；
/// - 按详情页顺序最多返回 [maxCandidates] 条。
/// 缓冲救援可按不同 flag 解析相同的 Spider 选集句柄。实际地址仍须不同。
List<LineCandidate> planLineCandidates({
  required List<PlayFrom> sources,
  required int currentSourceIndex,
  required int episodeIndex,
  required String currentEpisodeUrl,
  required Set<String> tried,
  int maxCandidates = 2,
  bool forBuffering = false,
}) {
  if (episodeIndex < 0 || maxCandidates <= 0 ||
      currentSourceIndex < 0 || currentSourceIndex >= sources.length ||
      episodeIndex >= sources[currentSourceIndex].episodes.length) {
    return const [];
  }
  final targetUrl = currentEpisodeUrl.trim();
  final candidates = <LineCandidate>[];
  final attempted = <(String, String)>{};
  if (forBuffering) {
    for (var i = 0; i < sources.length; i++) {
      final source = sources[i];
      if (i != currentSourceIndex && !tried.contains(lineSwitchKey(i, source.name))) continue;
      final match = matchEpisodeOnLine(source, episodeIndex);
      if (match != null) {
        attempted.add((source.name.trim(), source.episodes[match.episodeIndex].url.trim()));
      }
    }
  }

  for (var sourceIndex = 0; sourceIndex < sources.length; sourceIndex++) {
    if (sourceIndex == currentSourceIndex) continue;
    final source = sources[sourceIndex];
    if (tried.contains(lineSwitchKey(sourceIndex, source.name))) continue;

    final match = matchEpisodeOnLine(source, episodeIndex);
    if (match == null) continue;

    final episode = source.episodes[match.episodeIndex];
    final url = episode.url.trim();
    if (url == targetUrl && !(forBuffering &&
        currentSourceIndex >= 0 && currentSourceIndex < sources.length &&
        source.name.trim() != sources[currentSourceIndex].name.trim() &&
        _isOpaqueEpisodeId(url))) {
      continue;
    }
    if (forBuffering && (url.isEmpty || !attempted.add((source.name.trim(), url)))) continue;

    candidates.add(LineCandidate(
      source: source,
      episode: episode,
      sourceIndex: sourceIndex,
      episodeIndex: match.episodeIndex,
      matchedBy: match.matchedBy,
    ));
    if (candidates.length >= maxCandidates) break;
  }
  return candidates;
}

/// 只有文件型选集声明的大小与实际媒体一致时，才允许提前换线。
/// 同名短编号和已经转码的媒体不能证明当前播放的是该原文件。
bool episodeDeclaresFileSize(String handle, int fileSize) {
  if (fileSize <= 0 || !handle.trimLeft().startsWith('{')) return false;
  try {
    final file = jsonDecode(handle);
    if (file is! Map || file['file_name'] is! String ||
        (file['file_name'] as String).trim().isEmpty) {
      return false;
    }
    final size = file['size'];
    return size == fileSize || (size is String && int.tryParse(size) == fileSize);
  } on FormatException {
    return false;
  }
}

// JSON resolver parameters may themselves contain filenames, slashes or URLs.
// For unstructured IDs, conservatively exclude schemes and local paths.
bool _isOpaqueEpisodeId(String value) {
  if (value.startsWith('{')) {
    try {
      return jsonDecode(value) is Map;
    } on FormatException {
      return false;
    }
  }
  return value.isNotEmpty && !_mediaAddress.hasMatch(value);
}

final _mediaAddress = RegExp(
    r'^[a-zA-Z][a-zA-Z0-9+.-]*:|[/\\]|^\.|\.[a-zA-Z0-9]{1,6}(?:[?#].*)?$');
