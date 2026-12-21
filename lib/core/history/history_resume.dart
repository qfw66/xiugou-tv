import '../api/models/vod_models.dart';
import '../config/models/history_record.dart';
import '../config/models/vod_config.dart';
import '../danmaku/danmaku_matcher.dart' show EpisodeNumber;
import '../player/cross_site_failover_planner.dart';
import '../push/push_share_catalog.dart' show historyPushShare;
import 'history_match.dart';

typedef HistoryEpisodeLocation = ({int sourceIndex, int episodeIndex});

bool needsHistorySearch(
  HistoryRecord record,
  String? identity,
  VodConfig config,
) {
  if (record.isEmby || historyPushShare(record.vodId) != null) return false;
  if (record.configIdentity != null && record.configIdentity != identity) {
    return true;
  }
  final key = record.siteKey;
  if (key == null || key.isEmpty) {
    return record.episodeUrl.isNotEmpty &&
        !(Uri.tryParse(record.episodeUrl)?.hasScheme ?? false);
  }
  return !config.sites.any((site) => site.key == key);
}

final _fileNote = RegExp(
  r'(?<=\.(?:mp4|mkv))\s*【[^【】]*】\s*$',
  caseSensitive: false,
);
final _explicitNumber = RegExp(
  r'第\s*[0-9零〇一二两三四五六七八九十百]+\s*[集话話期回]|(?<![a-z0-9])(?:s\d{1,3}[ ._-]*)?e(?:p|pisode)?\s*\d{1,4}(?![a-z0-9])',
  caseSensitive: false,
);
final _fileSize = RegExp(
  r'^\[\s*\d+(?:\.\d+)?\s*[kmg]b\s*\]\s*',
  caseSensitive: false,
);
final _numberedFile = RegExp(
  r'^(?:(?:[a-z]-)?(\d{1,3})全集\s+)?(\d{1,3})\.(?:mp4|mkv)$',
  caseSensitive: false,
);

// Only normalize labels used for comparison. A confirmed selection must still
// point into the original detail, including its unchanged filename and URL.
String _episodeLabel(String name, String title) {
  final raw = name.trim();
  if (containsCrossSiteContentMarker(raw) ||
      _explicitNumber.allMatches(raw).take(2).length > 1) {
    return '';
  }
  final note = _fileNote.firstMatch(raw);
  if (note != null && _explicitNumber.hasMatch(note[0]!)) return '';
  final file = (note == null ? raw : raw.substring(0, note.start)).replaceFirst(
    _fileSize,
    '',
  );
  final prefix = title.trim();
  final stem = prefix.isNotEmpty && file.startsWith(prefix)
      ? file.substring(prefix.length).trimLeft()
      : file;
  final numbered = _numberedFile.firstMatch(stem);
  if (numbered == null) return file;
  final total = int.tryParse(numbered[1] ?? '');
  if (total != null && int.parse(numbered[2]!) > total) return '';
  return numbered[2]!;
}

List<HistoryEpisodeLocation> historyEpisodeLocations(
  HistoryRecord record,
  VodDetail detail,
) {
  final title = parseCrossSiteTitle(record.vodName);
  if (!title.matches(parseCrossSiteTitle(detail.item.name))) return const [];
  final label = _episodeLabel(record.episodeName, record.vodName);
  if (label.isEmpty) return const [];
  if (isMovieEpisodeName(label)) {
    return [
      for (final (i, line) in detail.sources.indexed)
        if (line.episodes.length == 1 &&
            line.episodes.single.url.trim().isNotEmpty &&
            isMovieEpisodeName(line.episodes.single.name))
          (sourceIndex: i, episodeIndex: 0),
    ];
  }
  final number = EpisodeNumber.parse(
    label,
    title: record.vodName,
    requireUnambiguous: true,
  );
  if (number.season != null &&
      title.season != null &&
      number.season != title.season) {
    return const [];
  }
  final episode = number.number;
  if (episode == null || episode <= 0) return const [];
  return [
    for (final (sourceIndex, source) in detail.sources.indexed)
      if (matchCrossSiteEpisode(
            source: PlayFrom(
              name: source.name,
              episodes: [
                for (final entry in source.episodes)
                  VodEpisode(
                    name: _episodeLabel(entry.name, detail.item.name),
                    url: entry.url,
                  ),
              ],
            ),
            targetEpisodeName: label,
            targetEpisodeNumber: episode,
            targetEpisodeCount: 0,
            season: title.season ?? number.season,
          )
          case final match?)
        (sourceIndex: sourceIndex, episodeIndex: match.episodeIndex),
  ];
}
