import '../api/models/vod_models.dart';
import '../config/models/history_record.dart';
import 'emby_catalog.dart';
import 'emby_repository.dart';

/// A view of one account. These records never enter the TVBox stores.
class EmbyActivitySnapshot {
  const EmbyActivitySnapshot({
    required this.ownerKey,
    required this.history,
    required this.favorites,
    required this.videos,
  });

  final String ownerKey;
  final List<HistoryRecord> history;
  final List<VodItem> favorites;
  final Map<String, EmbyVideo> videos;

  static const empty = EmbyActivitySnapshot(
    ownerKey: '',
    history: [],
    favorites: [],
    videos: {},
  );

  /// 未看完的 Emby 续看与下一集记录，用于 Emby 页顶部折叠续看条。
  List<HistoryRecord> get continueWatching => history
      .where(
        (r) =>
            !r.embyPlayed &&
            (r.resumePosition != null ||
                r.sourceName.contains('继续观看') ||
                r.sourceName.contains('下一集')),
      )
      .toList(growable: false);
  List<HistoryRecord> withHistory(List<HistoryRecord> local) {
    if (history.isEmpty) return local;
    // Keep the order supplied by NextUp when timestamps are absent or tied.
    final combined = [...local, ...history];
    final order = {for (final (index, row) in combined.indexed) row: index};
    return combined..sort((a, b) {
      final delta = b.timestamp.compareTo(a.timestamp);
      return delta != 0 ? delta : order[a]!.compareTo(order[b]!);
    });
  }
}

Future<EmbyActivitySnapshot> loadEmbyActivity(EmbyRepository repo) async {
  final owner = repo.current;
  if (owner == null || !owner.loggedIn) return EmbyActivitySnapshot.empty;
  final request = Object();
  final shelves = repo.beginActivity(request);
  bool current(EmbyShelf shelf) =>
      repo.current == owner && repo.acceptsActivity(request, shelf);

  Future<List<EmbyVideo>?> all(EmbyShelf shelf) async {
    final rows = <String, EmbyVideo>{};
    var start = 0;
    try {
      while (current(shelf)) {
        final page = await repo.browse(shelf, start: start, limit: 100);
        if (!current(shelf)) return null;
        final before = rows.length;
        for (final video in page.items) {
          if (video.id.isEmpty ||
              (shelf == EmbyShelf.played && !video.played)) {
            continue;
          }
          rows[video.id] = video;
        }
        if (!page.hasMore) break;
        if (rows.length == before) return null;
        start += page.items.length;
      }
    } catch (_) {
      return null;
    }
    return rows.values.toList();
  }

  Future<void> history() async {
    final history = shelves.where((s) => s != EmbyShelf.favorites).toList();
    final pages = await Future.wait(history.map(all));
    final fresh = {
      for (final (i, shelf) in history.indexed)
        if (current(shelf))
          if (pages[i] case final rows?) shelf: rows,
    };
    if (fresh.isEmpty) return;
    final changes = repo.library.reconcile(fresh);
    repo.activityUpdated();
    if (changes.isNotEmpty) await repo.saveHistoryChanges(owner, changes);
  }

  Future<void> favorites() async {
    const shelf = EmbyShelf.favorites;
    final remote = all(shelf);
    await repo.restoreFavorites(owner);
    final rows = await remote;
    if (rows == null || !current(shelf)) return;
    final received = rows.map((v) => v.id).toSet();
    final missing = {
      for (final v in repo.library.rows(shelf))
        if (!received.contains(v.id)) v.id: v,
    };
    // Collections and stale indexes can omit a title. Only a confirmed false
    // on the same account is evidence that another client removed it.
    final ids = missing.keys.toList();
    for (var i = 0; i < ids.length; i += 32) {
      final batch = ids.skip(i).take(32).toList();
      try {
        final states = await repo.favoriteStates(batch);
        if (!current(shelf)) return;
        for (final id in batch) {
          if (states[id] == false) missing.remove(id);
        }
      } catch (_) {
        // A failed verification is inconclusive. Retry on the next refresh.
        break;
      }
    }
    if (!current(shelf)) return;
    repo.library.reconcile({
      shelf: [...rows, ...missing.values],
    });
    repo.activityUpdated();
    await repo.saveFavorites(owner);
  }

  await Future.wait([
    if (shelves.contains(EmbyShelf.favorites)) favorites(),
    if (shelves.any((s) => s != EmbyShelf.favorites)) history(),
  ]);
  return shelves.any(current)
      ? cachedEmbyActivity(repo)
      : EmbyActivitySnapshot.empty;
}

EmbyActivitySnapshot cachedEmbyActivity(EmbyRepository repo) {
  final owner = repo.current;
  if (owner == null || !owner.loggedIn) return EmbyActivitySnapshot.empty;
  final library = repo.library;
  final videos = <String, EmbyVideo>{};
  final records = <String, HistoryRecord>{};
  void add(Iterable<EmbyVideo> entries, String source) {
    for (final video in entries) {
      if (library.hidden(video)) continue;
      library.apply(video);
      final id = video.id;
      if (videos[id]?.hasImage != true) videos[id] = video;
      final previous = records[id];
      final timestamp = video.lastPlayed?.millisecondsSinceEpoch ?? 0;
      if (previous != null) {
        // Resume is authoritative even if the local copy was previously finished.
        records[id] = previous.copyWith(
          sourceName: '${previous.sourceName} · $source',
          timestamp: previous.timestamp == 0 ? timestamp : previous.timestamp,
          durationMs: previous.durationMs > 0
              ? previous.durationMs
              : video.duration.inMilliseconds,
        );
        continue;
      }
      final duration = video.duration.inMilliseconds;
      records[id] = HistoryRecord(
        id: 'emby:${owner.key}:$id',
        vodId: id,
        vodName: video.seriesName.isNotEmpty ? video.seriesName : video.title,
        vodPic: '',
        episodeName: video.type == 'Episode'
            ? [
                video.episodeLabel,
                video.title,
              ].where((s) => s.isNotEmpty).join(' · ')
            : '正片',
        sourceName: source,
        playUrl: '',
        episodeUrl: 'emby:${Uri.encodeComponent(id)}',
        siteKey: 'emby:${owner.key}',
        siteName: 'Emby',
        isEmby: true,
        embyPlayed: video.played,
        timestamp: timestamp,
        positionMs: video.historyPositionMs,
        durationMs: duration,
      );
    }
  }

  add(library.rows(EmbyShelf.resume), '继续观看');
  add(library.rows(EmbyShelf.nextUp), '下一集');
  add(library.rows(EmbyShelf.played), '已看');
  add(library.rows(EmbyShelf.recent).where(library.includeRecent), '最近播放');
  // Keep the actual item ID for resume and favorite mutations, but display one
  // card per series. A completed series outranks stale NextUp entries.
  final grouped = <String, HistoryRecord>{};
  final upcoming = library.rows(EmbyShelf.nextUp).map((v) => v.id).toSet();
  int rank(HistoryRecord record) {
    final video = videos[record.vodId]!;
    if (video.type == 'Series' && video.played) return 4;
    if (video.hasProgress) return 3;
    if (upcoming.contains(record.vodId)) return 2;
    return 1;
  }

  for (final record in records.values) {
    final id = videos[record.vodId]!.rootId;
    final previous = grouped[id];
    if (previous == null ||
        rank(record) > rank(previous) ||
        rank(record) == rank(previous) &&
            record.timestamp > previous.timestamp) {
      grouped[id] = record;
    }
  }
  final favorites = <String, EmbyVideo>{};
  for (final video in library.rows(EmbyShelf.favorites)) {
    if (!favorites.containsKey(video.rootId) || video.id == video.rootId) {
      favorites[video.rootId] = video;
    }
    library.apply(video);
    if (videos[video.id]?.hasImage != true) videos[video.id] = video;
  }
  return EmbyActivitySnapshot(
    ownerKey: owner.key,
    history: List.unmodifiable(grouped.values),
    favorites: List.unmodifiable([
      for (final v in favorites.values)
        embyCatalogCard(v, owner.key).copyWith(name: v.rootName),
    ]),
    videos: Map.unmodifiable(videos),
  );
}
