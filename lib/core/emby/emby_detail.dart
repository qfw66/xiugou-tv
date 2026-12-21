import '../api/models/vod_models.dart';
import 'emby_video.dart';

class EmbyCatalogDetail {
  EmbyCatalogDetail(
    this.video,
    VodItem card,
    Map<String, List<EmbyVideo>> seasons, {
    this.similar = const [],
    this.complete = true,
  }) : _groups = seasons.values.toList(),
       vod = VodDetail(
         item: card,
         sources: [
           for (final e in seasons.entries)
             PlayFrom(
               name: e.key,
               episodes: [
                 for (final v in e.value)
                   VodEpisode(
                     name: v.type == 'Episode'
                         ? [
                             if (v.episode.isNotEmpty) '第 ${v.episode} 集',
                             if (v.title.isNotEmpty) v.title,
                           ].join(' · ')
                         : '正片',
                     url: 'emby:${Uri.encodeComponent(v.id)}',
                   ),
               ],
             ),
         ],
       );
  final EmbyVideo video;
  final VodDetail vod;
  final List<EmbyVideo> similar;
  final bool complete;
  final List<List<EmbyVideo>> _groups;
  EmbyVideo episode(int group, int index) => _groups[group][index];
  Iterable<EmbyVideo> get episodes => _groups.expand((group) => group);

  List<EmbyVideo> playbackQueue(EmbyVideo selected) {
    if (selected.type != 'Episode' || selected.id.isEmpty) return const [];
    final series = selected.seriesId.isNotEmpty
        ? selected.seriesId
        : video.rootId;
    final seen = <String>{};
    final rows = [
      for (final row in episodes)
        if (row.type == 'Episode' &&
            row.id.isNotEmpty &&
            (row.seriesId.isEmpty || row.seriesId == series) &&
            (row.season == '0') == (selected.season == '0') &&
            seen.add(row.id))
          row,
    ];
    if (!seen.contains(selected.id)) return const [];
    // Keep server order if the library does not supply usable episode numbers.
    if (rows.every((v) => int.tryParse(v.episode) != null) &&
        (rows.every((v) => int.tryParse(v.season) != null) ||
            _groups.length == 1)) {
      final index = {for (final (i, v) in rows.indexed) v.id: i};
      rows.sort((a, b) {
        final season = numberOf(a.season).compareTo(numberOf(b.season));
        if (season != 0) return season;
        final episode = numberOf(a.episode).compareTo(numberOf(b.episode));
        return episode != 0 ? episode : index[a.id]!.compareTo(index[b.id]!);
      });
    }
    return rows;
  }

  bool get missingEpisodes => episodes.any(
    (v) => v.type == 'Episode' && (!v.hasImage || v.title.isEmpty),
  );
}
