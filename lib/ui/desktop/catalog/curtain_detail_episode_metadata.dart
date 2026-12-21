part of 'vod_detail_dialog.dart';

final _extraEpisodeLabel = RegExp(
  r'番外|花絮|预告|預告|特辑|特輯|特别篇|特別篇|片花|(?<![a-z])(?:trailer|preview)\b|(?<![a-z])(?:ova|oad|ona|sp|special)(?=\d|\b)|^正片$',
  caseSensitive: false,
);
final _seasonLabel = RegExp(
  r'第\s*([\d零〇一二两三四五六七八九十百]+)\s*季|(?<![a-z0-9])(?:season[\s._-]*|s)(\d{1,2})(?![a-z0-9])',
  caseSensitive: false,
);
final _splitEpisodeLabel = RegExp(
  r'[（(]?\s*[上下中][）)]?(?:集|篇|部|\.\w+|$)|part\s*\d+|加长版|纯享版|精编版|未删减|导演剪辑|抢先看|彩蛋|幕后|粤语|国语|台语|日语|英语|原声',
  caseSensitive: false,
);
final _netdiskQualityCopy = RegExp(
  r'\[\s*\d+(?:\.\d+)?\s*(?:gb|mb|g|m)\s*\]|\.(?:mkv|mp4|avi|ts|iso|flv|mov|m2ts)$|(?<![a-z0-9])(?:[248]k|1080p|720p|2160p|hdr|sdr|remux|hq)(?![a-z0-9])',
  caseSensitive: false,
);
final _multipleEpisodeLabel = RegExp(
  r'(?<![a-z0-9])(?:s\d{1,2})?(?:episode|ep|e)\s*\d{1,4}\s*(?:[-~～—–+&,、/]\s*(?:s\d{1,2})?(?:episode|ep|e)?\s*\d{1,4}(?![a-z0-9])|[._ ]*(?:episode|ep|e)\s*\d{1,4}(?!\d))'
  r'|第\s*[\d零〇一二两三四五六七八九十百]+\s*[集话話期回]?\s*[-~～—–+&,、至到]\s*第?\s*[\d零〇一二两三四五六七八九十百]+\s*[集话話期回]'
  r'|第\s*[\d零〇一二两三四五六七八九十百]+\s*[集话話期回]\s*第\s*[\d零〇一二两三四五六七八九十百]+\s*[集话話期回]'
  r'|(?<![a-z0-9.])\d{1,4}\s*[-~～—–+&,、至到]\s*\d{1,4}(?![a-z0-9]|\.\d)',
  caseSensitive: false,
);

int? _seasonFromLabel(String label) {
  final match = _seasonLabel.firstMatch(label);
  final token = match?.group(1) ?? match?.group(2);
  return token == null ? null : parseChineseNumber(token);
}

typedef _MatchedEpisode = ({int number, TmdbEpisode metadata});

class _DetailEpisodeNumbers {
  const _DetailEpisodeNumbers(this.season, this.numbers);

  static const empty = _DetailEpisodeNumbers(null, []);

  final int? season;
  // null marks extras; EpisodeNumber.none is an ordinary, unnumbered entry.
  final List<EpisodeNumber?> numbers;

  factory _DetailEpisodeNumbers.forLine(
    String title,
    PlayFrom line,
    List<int> officialSeasons, {
    int? seasonNumber,
  }) {
    final numbers = [
      for (final episode in line.episodes) _parse(episode.name, title: title),
    ];
    final explicit = {for (final episode in numbers) ?episode?.season};
    final regular = officialSeasons.where((season) => season > 0);
    final season =
        seasonNumber ??
        _seasonFromLabel(normalizeHistoryTitle(title)) ??
        _seasonFromLabel(normalizeHistoryTitle(line.name)) ??
        (explicit.isNotEmpty
            ? explicit.singleOrNull
            : officialSeasons.isEmpty
            ? (_hasUnlabeledSeasonReset(line.episodes, numbers) ? null : 1)
            : regular.singleOrNull);
    return _DetailEpisodeNumbers(
      officialSeasons.isEmpty || officialSeasons.contains(season)
          ? season
          : null,
      numbers,
    );
  }

  /// 无 TMDB 季数且线路/集名未标注季号时，若连续递增的集号重新从低集号起跳
  /// （例如第 1 季 1..12 后紧接第 2 季 1..12），且并非网盘多画质副本文件，
  /// 则视作多季混排，避免按单季去重把后续季吞掉。
  static bool _hasUnlabeledSeasonReset(
    List<VodEpisode> episodes,
    List<EpisodeNumber?> numbers,
  ) {
    if (episodes.length < 4) return false;
    if (episodes.any((e) => _netdiskQualityCopy.hasMatch(e.name))) {
      return false;
    }
    var ascendingSteps = 0;
    int? previous;
    var sawReset = false;
    var postResetAscending = 0;
    for (final ep in numbers) {
      final n = ep?.number;
      if (n == null) continue;
      if (previous != null) {
        if (!sawReset) {
          if (n > previous) {
            ascendingSteps++;
          } else if (n < previous && ascendingSteps >= 1 && n <= 2) {
            sawReset = true;
            postResetAscending = 0;
          }
        } else if (n > previous) {
          postResetAscending++;
          if (postResetAscending >= 1) return true;
        }
      }
      previous = n;
    }
    return false;
  }

  static EpisodeNumber? _parse(String label, {required String title}) {
    final normalized = normalizeHistoryTitle(label);
    if (_extraEpisodeLabel.hasMatch(normalized) ||
        _multipleEpisodeLabel.hasMatch(normalized)) {
      return null;
    }
    final numbered = normalized
        .replaceAll(
          RegExp(r'(?<=\d)\s*\(\d+\)(?=\.(?:mkv|mp4|avi|ts|iso)$)'),
          '',
        )
        .replaceAll(
          RegExp(r'(?<![a-z0-9])[248]k(?:sdr|hdr|hq)?(?:\d+(?:fps|帧))?'),
          ' ',
        )
        .replaceAll(RegExp(r'\d{2,3}\s*(?:fps|帧)'), ' ');
    final parsed = EpisodeNumber.parse(
      numbered.replaceAll(_seasonLabel, ' '),
      title: title,
      requireUnambiguous: true,
    );
    final number = parsed.number ?? 0;
    return EpisodeNumber(
      number > 0 ? number : null,
      season: parsed.season ?? _seasonFromLabel(normalized),
    );
  }

  bool _inSeason(EpisodeNumber? episode) =>
      episode != null && (episode.season ?? season) == season;

  List<int> displayIndices(List<VodEpisode> source, {int? preferred}) {
    final indices = <int>[];
    final slots = <(int, int), int>{};
    for (var i = 0; i < source.length; i++) {
      final episode = numbers.elementAtOrNull(i);
      final number = episode?.number;
      final selectedSeason = episode?.season ?? season;
      // 分段、花絮与无法确定季集身份的条目始终保留。
      final split = _splitEpisodeLabel.hasMatch(source[i].name);
      if (number == null || selectedSeason == null || split) {
        indices.add(i);
        continue;
      }
      final identity = (selectedSeason, number);
      final slot = slots[identity];
      if (slot == null) {
        slots[identity] = indices.length;
        indices.add(i);
      } else if (i == preferred) {
        indices[slot] = i;
      }
    }
    return indices;
  }

  Map<int, _MatchedEpisode> match(
    List<VodEpisode> source,
    Map<int, TmdbEpisode> official,
  ) {
    if (season == null || official.isEmpty) return const {};
    final byName = <String, int?>{};
    for (final entry in official.entries) {
      final name = normalizeHistoryTitle(entry.value.name);
      if (name.isNotEmpty) {
        byName[name] = byName.containsKey(name) ? null : entry.key;
      }
    }
    final candidates = <int, int>{};
    for (var i = 0; i < source.length; i++) {
      final episode = numbers[i];
      if (!_inSeason(episode) || _splitEpisodeLabel.hasMatch(source[i].name)) {
        continue;
      }
      final number = episode?.number;
      final byLabel = byName[normalizeHistoryTitle(source[i].name)];
      if (number != null && byLabel != null && number != byLabel) continue;
      final candidate = number ?? byLabel;
      if (candidate == null || !official.containsKey(candidate)) continue;
      candidates[i] = candidate;
    }
    return {
      for (final entry in candidates.entries)
        entry.key: (number: entry.value, metadata: official[entry.value]!),
    };
  }
}
