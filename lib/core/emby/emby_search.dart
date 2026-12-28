import 'dart:async';

import '../api/models/vod_models.dart';
import '../api/search_cancel_token.dart';
import '../api/search_engine.dart';
import '../config/models/vod_config.dart';
import 'emby_catalog.dart';
import 'emby_repository.dart';

/// The synthetic site is used only by search grouping and retries. It never
/// enters the TVBox configuration or its network/companion dispatch.
Site? embySearchSite(EmbyAccount? owner) => owner == null || !owner.loggedIn
    ? null
    : Site(key: 'emby:${owner.key}', name: 'Emby', api: '');

Stream<SearchBatch> searchWithEmby({
  required SearchEngine engine,
  required List<Site> sites,
  required Site? emby,
  required EmbyRepository repo,
  required String query,
  required SearchCancelToken cancel,
  required Map<String, EmbyVideo> videos,
  Map<String, int> pages = const {},
}) {
  final tv = sites.where(engine.supportsSearch).toList();
  final stream = engine.searchAllIncremental(tv, query, pages: pages, cancelToken: cancel);
  if (emby == null) return stream;
  final owner = repo.current;
  final total = tv.length + 1;
  final outstanding = tv.toSet();
  final output = StreamController<SearchBatch>();
  StreamSubscription<SearchBatch>? subscription;
  var completed = 0;
  var pending = 2;
  void finish() {
    if (--pending == 0 && !output.isClosed) unawaited(output.close());
  }

  void emit(Site site, List<VodItem> items, Object? error, {SearchPageInfo? page}) {
    if (cancel.isCancelled || output.isClosed) return;
    output.add(
      SearchBatch(
        site: site,
        items: items,
        page: page,
        error: error,
        completed: ++completed,
        total: total,
      ),
    );
  }

  Future<void> searchLibrary() async {
    bool current() =>
        !cancel.isCancelled &&
        owner != null &&
        owner.loggedIn &&
        repo.current == owner &&
        emby.key == 'emby:${owner.key}';
    try {
      if (!current()) return;
      final cached = repo.searches.read(query);
      final rows = {for (final v in cached ?? const <EmbyVideo>[]) v.id: v};
      var start = 0;
      while (cached == null && current()) {
        final page = await repo.browse(
          EmbyShelf.search,
          query: query,
          start: start,
          limit: 100,
          cancel: cancel,
        );
        if (!current()) return;
        final before = rows.length;
        for (final video in page.items) {
          if (video.id.isNotEmpty) rows[video.id] = video;
        }
        if (!page.hasMore || rows.length == before) break;
        start += page.items.length;
      }
      if (!current()) return;
      if (cached == null) repo.searches.put(query, rows.values.toList());
      videos.addAll(rows);
      emit(emby, [
        for (final v in rows.values)
          embyCatalogCard(repo.library.apply(v), owner!.key),
      ], null);
    } catch (e) {
      if (current()) emit(emby, const [], embyMessage(e));
    } finally {
      finish();
    }
  }

  output.onListen = () {
    subscription = stream.listen(
      (batch) {
        outstanding.remove(batch.site);
        emit(batch.site, batch.items, batch.error, page: batch.page);
      },
      onError: (Object e) {
        for (final site in outstanding) {
          emit(site, const [], e);
        }
        outstanding.clear();
      },
      onDone: finish,
      cancelOnError: false,
    );
    unawaited(searchLibrary());
  };
  output.onCancel = () {
    if (output.isClosed) return;
    cancel.cancel();
    unawaited(subscription?.cancel());
  };
  return output.stream;
}
