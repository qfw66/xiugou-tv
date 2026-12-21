import 'dart:async';
import 'package:flutter/foundation.dart';
import '../api/models/vod_models.dart';
import 'emby_api.dart';
import 'emby_repository.dart';
import 'emby_detail.dart';
export 'emby_detail.dart';

const String embyLatestCategoryId = '__emby_latest__';
const embyShelves = {EmbyShelf.views: '媒体库', EmbyShelf.latest: '最新添加'};

const _unsupportedLibraryTypes = {
  'music',
  'audiobooks',
  'books',
  'photos',
  'livetv',
};

typedef EmbyBreadcrumb = ({String id, String title});

typedef _CatalogCacheKey = ({
  String categoryId,
  String? folderId,
  String? query,
  String sort,
  String status,
  String type,
  String genre,
});

/// Only public display fields cross into the common catalog. Playback and
/// artwork are resolved against the account that produced the selected row.
VodItem embyCatalogCard(
  EmbyVideo video,
  String owner, {
  bool detail = false,
  bool hideKind = false,
}) {
  final kind = switch (video.type) {
    'Series' => '剧集',
    'Season' => '季',
    'Episode' => '单集',
    'Movie' => '电影',
    'BoxSet' => '合集',
    'CollectionFolder' => '媒体库',
    _ => video.folder ? '文件夹' : '视频',
  };
  final folder =
      video.type == 'CollectionFolder' ||
      video.type == 'BoxSet' ||
      (video.folder && video.type != 'Series' && video.type != 'Season');
  final progress = video.hasProgress
      ? '已看 ${video.position.inMinutes}:${(video.position.inSeconds % 60).toString().padLeft(2, '0')}'
      : null;
  final firstGenre = !folder && video.genres.isNotEmpty
      ? video.genres.first
      : null;
  return VodItem(
    sourceType: VodSourceType.emby,
    embyPlayed: !folder && video.played,
    embyFavorite: !folder && video.favorite,
    siteKey: 'emby:$owner',
    siteName: 'Emby',
    id: video.id,
    pic: '',
    name: detail && video.type == 'Episode' && video.seriesName.isNotEmpty
        ? video.seriesName
        : video.displayTitle,
    typeName: detail && video.type == 'Episode' ? '剧集' : kind,
    year: video.year,
    area: video.countries.join(' / '),
    actor: video.actors.map((p) => p.name).join('、'),
    director: video.directors,
    content: video.overview,
    score: video.rating,
    tag: folder ? 'folder' : null,
    remarks: [
      if (!detail && !hideKind && !folder) kind,
      if (detail && video.duration.inMinutes > 0)
        '${video.duration.inMinutes} 分钟',
      if (detail && video.classification.isNotEmpty) video.classification,
      if (!detail) ?progress,
      if (!detail && progress == null) ?firstGenre,
    ].join(' · '),
  );
}

class EmbyCatalog extends ChangeNotifier {
  EmbyCatalog(this.repo)
    : _account = repo.current,
      _revision = repo.library.version {
    repo.addListener(_changed);
  }

  final EmbyRepository repo;
  EmbyAccount? _account;
  int _revision, _generation = 0, _offset = 0;
  bool _disposed = false;

  List<EmbyVideo> _libraries = const [];
  bool _librariesLoaded = false;
  String _activeCategoryId = embyLatestCategoryId;
  bool _userPickedCategory = false;
  final List<EmbyBreadcrumb> _folderStack = [];
  String? _searchQuery;
  Map<String, String> _filters = const {};
  final Map<String, List<String>> _genreCache = {};

  final _pages =
      <
        _CatalogCacheKey,
        ({List<EmbyVideo> rows, int offset, bool more, int? total})
      >{};
  final _rows = <String, EmbyVideo>{};

  List<VodItem> items = const [];
  int? totalCount;
  bool loading = false, loadingMore = false, hasMore = false;
  String? error;

  List<EmbyVideo> get libraries => _libraries;
  String get activeCategoryId => _activeCategoryId;
  EmbyVideo? get activeLibrary =>
      _libraries.where((lib) => lib.id == _activeCategoryId).firstOrNull;
  List<EmbyBreadcrumb> get breadcrumbs => List.unmodifiable(_folderStack);
  bool get inSubfolder => _folderStack.isNotEmpty;
  String? get query => _searchQuery;
  bool get canBack => _folderStack.isNotEmpty || _searchQuery != null;
  bool get connected => _account?.loggedIn == true;
  EmbyShelf get shelf {
    if (_searchQuery != null) return EmbyShelf.search;
    if (_folderStack.isNotEmpty) return EmbyShelf.items;
    if (_activeCategoryId == embyLatestCategoryId) {
      return hasActiveFilters ? EmbyShelf.items : EmbyShelf.latest;
    }
    return EmbyShelf.items;
  }

  Object get location => _cacheKey;

  String get rootLabel => _activeCategoryId == embyLatestCategoryId
      ? '最新添加'
      : (activeLibrary?.title.isNotEmpty == true
            ? activeLibrary!.title
            : '媒体库');

  String get label {
    if (_searchQuery != null) return '搜索「$_searchQuery」';
    if (_folderStack.isNotEmpty) return _folderStack.last.title;
    return rootLabel;
  }

  List<VodCategory> get categories => [
    const VodCategory(id: embyLatestCategoryId, name: '最新添加'),
    for (final lib in _libraries) VodCategory(id: lib.id, name: lib.title),
  ];

  bool get _hideCardKind {
    if (_folderStack.isNotEmpty || _searchQuery != null) return false;
    final type = activeLibrary?.collectionType ?? '';
    return type == 'movies' || type == 'tvshows';
  }

  bool get _showTypeFilter {
    if (_searchQuery != null || _folderStack.isNotEmpty) return false;
    if (_activeCategoryId == embyLatestCategoryId) return true;
    final type = activeLibrary?.collectionType ?? '';
    return type != 'movies' && type != 'tvshows';
  }

  List<String> get availableGenres {
    if (_searchQuery != null) return const [];
    final key = _folderStack.isNotEmpty
        ? _folderStack.last.id
        : _activeCategoryId;
    return _genreCache[key] ?? const [];
  }

  Map<String, String> get filterSelection => Map.unmodifiable(_filters);

  bool get hasActiveFilters => _filters.values.any((v) => v.isNotEmpty);

  List<VodFilter> get filterDefinitions {
    if (_searchQuery != null) return const [];
    final genres = availableGenres;
    return [
      const VodFilter(
        key: 'sort',
        name: '排序',
        options: [
          VodFilterOption(value: '', name: '最近添加'),
          VodFilterOption(value: 'name', name: '名称 A-Z'),
          VodFilterOption(value: 'year', name: '上映年份'),
          VodFilterOption(value: 'rating', name: '评分最高'),
          VodFilterOption(value: 'watched', name: '最近观看'),
        ],
      ),
      const VodFilter(
        key: 'status',
        name: '状态',
        options: [
          VodFilterOption(value: '', name: '全部'),
          VodFilterOption(value: 'unplayed', name: '未观看'),
          VodFilterOption(value: 'played', name: '已观看'),
          VodFilterOption(value: 'favorite', name: '仅收藏'),
        ],
      ),
      if (_showTypeFilter)
        const VodFilter(
          key: 'type',
          name: '类型',
          options: [
            VodFilterOption(value: '', name: '全部'),
            VodFilterOption(value: 'Movie', name: '电影'),
            VodFilterOption(value: 'Series', name: '剧集'),
          ],
        ),
      if (genres.isNotEmpty)
        VodFilter(
          key: 'genre',
          name: '流派',
          options: [
            const VodFilterOption(value: '', name: '全部'),
            for (final g in genres.take(18)) VodFilterOption(value: g, name: g),
          ],
        ),
    ];
  }

  EmbyVideo? videoFor(VodItem item) =>
      item.sourceType == VodSourceType.emby &&
          item.siteKey == 'emby:${_account?.key}'
      ? _rows[item.id]
      : null;

  _CatalogCacheKey get _cacheKey => (
    categoryId: _activeCategoryId,
    folderId: _folderStack.isEmpty ? null : _folderStack.last.id,
    query: _searchQuery,
    sort: _filters['sort'] ?? '',
    status: _filters['status'] ?? '',
    type: _filters['type'] ?? '',
    genre: _filters['genre'] ?? '',
  );

  void _changed() {
    if (!identical(_account, repo.current)) {
      _account = repo.current;
      _libraries = const [];
      _librariesLoaded = false;
      _activeCategoryId = embyLatestCategoryId;
      _userPickedCategory = false;
      _folderStack.clear();
      _searchQuery = null;
      _filters = const {};
      _genreCache.clear();
      _pages.clear();
      _revision = repo.library.version;
      unawaited(refresh());
    } else if (_revision != repo.library.version) {
      _revision = repo.library.version;
      _project();
      notifyListeners();
    }
  }

  Future<void> selectCategory(String categoryId) async {
    _searchQuery = null;
    _folderStack.clear();
    _userPickedCategory = true;
    final target =
        categoryId == embyLatestCategoryId ||
            _libraries.any((lib) => lib.id == categoryId)
        ? categoryId
        : embyLatestCategoryId;
    final changed = target != _activeCategoryId;
    _activeCategoryId = target;
    if (changed) {
      // 切换媒体库时保留排序与观看状态，重置与单库强相关的类型与流派。
      final kept = <String, String>{};
      if ((_filters['sort'] ?? '').isNotEmpty) kept['sort'] = _filters['sort']!;
      if ((_filters['status'] ?? '').isNotEmpty) {
        kept['status'] = _filters['status']!;
      }
      _filters = Map.unmodifiable(kept);
    }
    unawaited(_ensureGenresLoaded(target));
    await _restore();
  }

  /// 向后兼容入口：`EmbyShelf.latest` 切至「最新添加」，`EmbyShelf.views` 切至首个真实媒体库。
  Future<void> select(EmbyShelf shelf) {
    if (shelf == EmbyShelf.latest) {
      return selectCategory(embyLatestCategoryId);
    }
    final first = _libraries.firstOrNull;
    return selectCategory(first?.id ?? embyLatestCategoryId);
  }

  Future<void> setFilters(Map<String, String> next) {
    final cleaned = <String, String>{};
    for (final entry in next.entries) {
      final value = entry.value.trim();
      if (value.isNotEmpty) cleaned[entry.key] = value;
    }
    if (mapEquals(cleaned, _filters)) return Future.value();
    _filters = Map.unmodifiable(cleaned);
    return _restore();
  }

  Future<void> resetFilters() => setFilters(const {});

  Future<void> enter(VodItem item, {EmbyVideo? folder}) async {
    if (item.siteKey != 'emby:${_account?.key}' ||
        item.sourceType != VodSourceType.emby ||
        (folder != null && folder.id != item.id)) {
      return;
    }
    final video = folder ?? videoFor(item);
    if (video == null || !item.isFolder) return;
    _searchQuery = null;
    if (video.type == 'CollectionFolder' &&
        _libraries.any((lib) => lib.id == video.id)) {
      await selectCategory(video.id);
      return;
    }
    _folderStack.add((id: video.id, title: video.title));
    unawaited(_ensureGenresLoaded(video.id));
    await _restore();
  }

  Future<void> popToBreadcrumb(int index) async {
    if (index < 0) {
      await clearFolders();
      return;
    }
    if (index >= _folderStack.length - 1) return;
    _folderStack.removeRange(index + 1, _folderStack.length);
    await _restore();
  }

  Future<void> clearFolders() async {
    if (_folderStack.isEmpty) return;
    _folderStack.clear();
    await _restore();
  }

  Future<void> search(String text) async {
    final value = text.trim();
    if (value.isEmpty) {
      if (_searchQuery != null) {
        _searchQuery = null;
        await _restore();
      }
      return;
    }
    _searchQuery = value;
    await _restore();
  }

  Future<void> back() async {
    if (_searchQuery != null) {
      _searchQuery = null;
      await _restore();
      return;
    }
    if (_folderStack.isEmpty) return;
    _folderStack.removeLast();
    await _restore();
  }

  void _project() {
    final owner = _account?.key;
    final hideKind = _hideCardKind;
    items = [
      if (owner != null)
        for (final video in _rows.values)
          embyCatalogCard(repo.library.apply(video), owner, hideKind: hideKind),
    ];
  }

  Future<void> _restore() async {
    final key = _cacheKey;
    final page = _pages.remove(key);
    if (page == null) return _load(append: false);
    _pages[key] = page;
    _generation++;
    _rows
      ..clear()
      ..addEntries(page.rows.map((v) => MapEntry(v.id, v)));
    _offset = page.offset;
    totalCount = page.total;
    hasMore = page.more;
    loading = loadingMore = false;
    error = null;
    _project();
    notifyListeners();
  }

  Future<void> refresh({bool keepRows = false, bool reloadLibraries = false}) =>
      _load(
        append: false,
        keepRows: keepRows,
        reloadLibraries: reloadLibraries || !_librariesLoaded,
      );

  Future<void> more() async {
    if (!loading && !loadingMore && hasMore && error == null) {
      await _load(append: true);
    }
  }

  EmbyQueryOptions? _buildQueryOptions({required bool isLatestFiltered}) {
    final sort = _filters['sort'] ?? '';
    final status = _filters['status'] ?? '';
    final type = _filters['type'] ?? '';
    final genre = _filters['genre'] ?? '';

    final (sortBy, sortOrder) = switch (sort) {
      'name' => ('SortName', 'Ascending'),
      'year' => ('PremiereDate,ProductionYear,SortName', 'Descending'),
      'rating' => ('CommunityRating,SortName', 'Descending'),
      'watched' => ('DatePlayed,SortName', 'Descending'),
      _ => (null, null),
    };
    final filters = switch (status) {
      'unplayed' => 'IsUnplayed',
      'played' => 'IsPlayed',
      'favorite' => 'IsFavorite',
      _ => null,
    };
    final includeTypes = type.isNotEmpty
        ? type
        : (isLatestFiltered ? 'Movie,Series' : null);
    final activeType = activeLibrary?.collectionType ?? '';
    final recursive =
        isLatestFiltered ||
        ((filters != null || genre.isNotEmpty || type.isNotEmpty) &&
            !inSubfolder &&
            (activeType == 'movies' ||
                activeType == 'tvshows' ||
                activeType.isEmpty));

    final options = EmbyQueryOptions(
      sortBy: sortBy,
      sortOrder: sortOrder,
      filters: filters,
      includeItemTypes: includeTypes,
      genres: genre.isEmpty ? null : genre,
      recursive: recursive,
    );
    return options.isEmpty ? null : options;
  }

  Future<void> _ensureGenresLoaded(String scopeId) async {
    if (_disposed || !connected || _genreCache.containsKey(scopeId)) return;
    final owner = _account;
    final parentId = scopeId == embyLatestCategoryId ? null : scopeId;
    final fetched = await repo.genres(parentId: parentId);
    if (_disposed || !identical(_account, owner)) return;
    _genreCache[scopeId] = fetched;
    if (fetched.isNotEmpty) notifyListeners();
  }

  static List<EmbyVideo> _selectDisplayLibraries(List<EmbyVideo> raw) {
    final valid = raw.where((v) => v.id.isNotEmpty && v.title.isNotEmpty).toList();
    if (valid.isEmpty) return const [];
    final videoLibs = valid
        .where((v) => !_unsupportedLibraryTypes.contains(v.collectionType))
        .toList();
    return videoLibs.isNotEmpty ? videoLibs : valid;
  }

  Future<void> _load({
    required bool append,
    bool keepRows = false,
    bool reloadLibraries = false,
  }) async {
    if (_disposed) return;
    final generation = ++_generation;
    final oldCount = _offset;
    if (!append && !keepRows) {
      _rows.clear();
      items = const [];
      totalCount = null;
      _offset = 0;
    }
    loading = connected && !append && items.isEmpty;
    loadingMore = connected && !loading;
    error = null;
    hasMore = false;
    if (keepRows && !append) _pages.clear();
    notifyListeners();
    if (!connected) return;

    try {
      if (!_librariesLoaded || reloadLibraries) {
        final viewsPage = await repo.browse(EmbyShelf.views, start: 0, limit: 100);
        if (generation != _generation) return;
        _libraries = _selectDisplayLibraries(viewsPage.items);
        _librariesLoaded = true;
        if (!_userPickedCategory && _libraries.isNotEmpty) {
          _activeCategoryId = _libraries.first.id;
        } else if (_activeCategoryId != embyLatestCategoryId &&
            !_libraries.any((lib) => lib.id == _activeCategoryId)) {
          _activeCategoryId = _libraries.isNotEmpty
              ? _libraries.first.id
              : embyLatestCategoryId;
          _folderStack.clear();
        }
        unawaited(_ensureGenresLoaded(_activeCategoryId));
      }

      final EmbyShelf targetShelf;
      final String? parentId;
      final EmbyQueryOptions? options;

      if (_searchQuery != null) {
        targetShelf = EmbyShelf.search;
        parentId = null;
        options = null;
      } else if (_folderStack.isNotEmpty) {
        targetShelf = EmbyShelf.items;
        parentId = _folderStack.last.id;
        options = _buildQueryOptions(isLatestFiltered: false);
      } else if (_activeCategoryId == embyLatestCategoryId) {
        if (hasActiveFilters) {
          targetShelf = EmbyShelf.items;
          parentId = null;
          options = _buildQueryOptions(isLatestFiltered: true);
        } else {
          targetShelf = EmbyShelf.latest;
          parentId = null;
          options = null;
        }
      } else {
        targetShelf = EmbyShelf.items;
        parentId = _activeCategoryId;
        options = _buildQueryOptions(isLatestFiltered: false);
      }

      final page = await repo.browseFiltered(
        targetShelf,
        parentId: parentId,
        query: _searchQuery,
        options: options,
        start: append ? _offset : 0,
        limit: keepRows ? oldCount.clamp(40, 400) : 40,
      );
      if (generation != _generation) return;
      if (!append) {
        _rows.clear();
        _offset = 0;
      }
      final before = _rows.length;
      for (final video in page.items) {
        _rows[video.id] = video;
      }
      _offset += page.items.length;
      totalCount = page.totalCount ?? _rows.length;
      hasMore = page.hasMore && _rows.length > before;
      _project();
      _pages[_cacheKey] = (
        rows: _rows.values.toList(),
        offset: _offset,
        more: hasMore,
        total: totalCount,
      );
      if (_pages.length > 32) _pages.remove(_pages.keys.first);
    } catch (e) {
      if (generation == _generation) error = embyMessage(e);
    } finally {
      if (generation == _generation) {
        loading = loadingMore = false;
        notifyListeners();
      }
    }
  }

  Future<EmbyCatalogDetail> loadDetail(EmbyVideo card) =>
      loadEmbyDetail(repo, card, disposed: () => _disposed);

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    repo.removeListener(_changed);
    super.dispose();
  }
}

Future<EmbyCatalogDetail> loadEmbyDetail(
  EmbyRepository repo,
  EmbyVideo card, {
  bool Function()? disposed,
}) async {
  final owner = repo.current;
  if (owner == null || !owner.loggedIn || disposed?.call() == true) {
    throw const EmbyException('请先登录 Emby。');
  }
  final data = await repo.details.load(
    card.id,
    () => _fetchDetail(repo, card),
    accept: (detail) => !detail.video.offline && detail.complete,
  );
  if (repo.current != owner || disposed?.call() == true) {
    throw const EmbyException('账号已切换。');
  }
  repo.library.apply(data.video);
  for (final episode in data.episodes) {
    repo.library.apply(episode);
  }
  return data;
}

Future<EmbyCatalogDetail> _fetchDetail(
  EmbyRepository repo,
  EmbyVideo card,
) async {
  final owner = repo.current;
  void check() {
    if (owner == null || !identical(owner, repo.current) || !owner.loggedIn) {
      throw const EmbyException('当前账号已切换，请重新选择影片。');
    }
  }

  check();
  final video = await repo.detail(card.id);
  check();
  final seasons = <String, List<EmbyVideo>>{};
  final series = video.type == 'Series' ? video.id : video.seriesId;
  final season = video.type == 'Season' ? video.id : video.seasonId;
  var complete = true;
  Future<List<EmbyVideo>> optional(EmbyShelf shelf) async {
    if (video.offline || (shelf == EmbyShelf.seasons && series.isEmpty)) {
      return const [];
    }
    try {
      if (shelf == EmbyShelf.similar) {
        final page = await repo.browse(shelf, parentId: video.id, limit: 12);
        final ids = {video.id};
        return page.items
            .where(
              (e) => e.id.isNotEmpty && e.title.isNotEmpty && ids.add(e.id),
            )
            .take(12)
            .toList();
      }
      return await repo.seasons.load(series, () async {
        final page = await repo.browse(
          EmbyShelf.seasons,
          parentId: series,
          limit: 1000,
        );
        return page.items
            .where((e) => e.type == 'Season' || e.type.isEmpty)
            .toList();
      });
    } on EmbyException {
      complete = false;
      return const [];
    }
  }

  final similar = optional(EmbyShelf.similar);
  final labels = await optional(EmbyShelf.seasons);
  check();
  final byId = {
    for (final s in labels)
      if (s.id.isNotEmpty) s.id: s,
  };
  final byNumber = {
    for (final s in labels)
      if (s.episode.isNotEmpty) s.episode: s,
  };
  final lineNames = <String, String>{};
  String line(EmbyVideo row) {
    final group =
        byId[row.seasonId] ??
        byNumber[row.season] ??
        byId[season] ??
        labels.singleOrNull;
    final identity =
        group?.id ?? (row.seasonId.isEmpty ? row.season : row.seasonId);
    return lineNames.putIfAbsent(identity, () {
      final name = group?.title.isNotEmpty == true
          ? group!.title
          : row.season.isEmpty
          ? '选集'
          : '第 ${row.season} 季';
      if (!seasons.containsKey(name)) return name;
      var suffix = int.tryParse(row.season) ?? lineNames.length + 1;
      while (seasons.containsKey('$name · $suffix')) {
        suffix++;
      }
      return '$name · $suffix';
    });
  }

  if (!video.offline &&
      (video.type == 'Series' ||
          video.type == 'Season' ||
          video.type == 'Episode' && series.isNotEmpty)) {
    final ids = <String>{};
    var start = 0;
    try {
      while (true) {
        final page = await repo.browse(
          series.isEmpty ? EmbyShelf.items : EmbyShelf.episodes,
          parentId: series.isEmpty ? video.id : series,
          seasonId: season.isEmpty ? null : season,
          start: start,
          limit: 200,
        );
        check();
        final before = ids.length;
        for (final row in page.items) {
          if (row.type != 'Episode' || !ids.add(row.id)) continue;
          final name = line(row);
          (seasons[name] ??= []).add(row.id == video.id ? video : row);
        }
        if (!page.hasMore || ids.length == before) break;
        start += page.items.length;
      }
    } on EmbyException {
      check();
      if (video.type != 'Episode') rethrow;
      seasons.clear();
    }
    if (video.type == 'Episode' && !ids.contains(video.id)) seasons.clear();
  }
  if (seasons.isEmpty &&
      !video.folder &&
      video.type != 'Series' &&
      video.type != 'Season') {
    seasons[video.type == 'Episode' ? line(video) : 'Emby'] = [video];
  }
  final recommendations = await similar;
  check();
  return EmbyCatalogDetail(
    video,
    embyCatalogCard(video, owner!.key, detail: true),
    seasons,
    similar: recommendations,
    complete: complete,
  );
}
