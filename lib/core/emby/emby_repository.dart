import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import '../api/search_cancel_token.dart';
import 'emby_api.dart';
import 'emby_store.dart';
import 'emby_detail.dart';
import 'emby_session.dart';
import 'emby_video.dart';
export 'emby_store.dart' show EmbyAccount;
export 'emby_video.dart';

String embyMessage(Object e) =>
    e is EmbyException ? e.message : 'Emby 操作失败，请检查连接或本机数据目录后重试。';
String _device() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

EmbyApi clientFor(EmbyAccount a) => EmbyApi(
  address: a.address,
  deviceId: a.deviceId,
  userId: a.userId,
  token: a.token,
);

class EmbyRepository extends ChangeNotifier {
  EmbyRepository({EmbyStore? storage}) : store = storage ?? EmbyStore();
  final EmbyStore store;
  final library = EmbyUserLibrary();
  final details = EmbyMemoryCache<EmbyCatalogDetail>(32);
  final searches = EmbyMemoryCache<List<EmbyVideo>>(
    16,
    ttl: const Duration(minutes: 5),
  );
  final seasons = EmbyMemoryCache<List<EmbyVideo>>(32);
  final _roots = EmbyMemoryCache<EmbyVideo>(64);
  // Series detail is already fetched by the catalogue. Keep its public IDs
  // even if an optional shelf failed and the full detail was not cached.
  final _introSeries = EmbyMemoryCache<EmbyIntroSeries>(32);
  static const _watchShelves = {
    EmbyShelf.resume,
    EmbyShelf.nextUp,
    EmbyShelf.played,
  };
  static const _activityShelves = {
    ..._watchShelves,
    EmbyShelf.recent,
    EmbyShelf.favorites,
  };
  final _pending = {..._activityShelves};
  final _requests = <EmbyShelf, Object>{};
  Future<void>? _favoriteRestore;
  Object _session = Object();

  // A new request supersedes only reads of the same shelf.
  List<EmbyShelf> beginActivity(Object request) {
    final shelves = (_pending.isEmpty ? _activityShelves : _pending).toList();
    _pending.clear();
    for (final shelf in shelves) {
      _requests[shelf] = request;
    }
    return shelves;
  }

  bool acceptsActivity(Object request, EmbyShelf shelf) =>
      !_dead && _requests[shelf] == request;

  void clearMediaCache() {
    details.clear();
    searches.clear();
    seasons.clear();
    _roots.clear();
    _introSeries.clear();
  }

  void activityUpdated() {
    if (!_dead) notifyListeners();
  }

  Future<void> restoreFavorites(EmbyAccount owner) =>
      _favoriteRestore ??= _restoreFavorites(owner, _session);

  Future<void> _restoreFavorites(EmbyAccount owner, Object session) async {
    try {
      final cached = await store.favorites(owner.key);
      if (_dead ||
          session != _session ||
          owner != current ||
          cached.items.isEmpty && cached.pending.isEmpty) {
        return;
      }
      library.restoreFavorites(cached.items, cached.pending);
      activityUpdated();
    } catch (_) {
      // A damaged local projection must never block a live server read.
    }
  }

  Future<void> saveFavorites(EmbyAccount owner) async {
    if (_dead || owner != current) return;
    try {
      await store.saveFavorites(
        owner,
        library.rows(EmbyShelf.favorites).toList(),
        library.pendingFavorites,
      );
    } catch (_) {
      if (!_dead && owner == current) {
        error = 'Emby 收藏已同步，本机收藏缓存未能保存。';
        notifyListeners();
      }
    }
  }

  Future<Map<String, bool>> favoriteStates(List<String> ids) =>
      request((api) => api.favoriteStates(ids));

  Future<void> setUserFlag(
    EmbyVideo video, {
    required bool isFavorite,
    required bool enabled,
  }) async {
    final owner = current;
    if (owner == null || !owner.loggedIn) {
      throw const EmbyException('请先登录 Emby。');
    }
    final session = _session;
    if (isFavorite) {
      await favorite(video.id, enabled);
      if (!_dead && session == _session && current == owner) {
        await restoreFavorites(owner);
      }
    } else {
      await played(video.id, enabled);
    }
    if (_dead || session != _session || current != owner) {
      throw const EmbyException('账号已切换。');
    }
    library.changed(video, favorite: isFavorite, enabled: enabled);
    final changedHistory = !isFavorite && (!enabled || library.hidden(video));
    final cut = enabled
        ? null
        : (at: DateTime.now().millisecondsSinceEpoch, unplayed: true);
    if (changedHistory) {
      _requests.remove(EmbyShelf.recent);
      library.setHistoryCut(video.rootId, cut);
    }
    _refresh(isFavorite ? const {EmbyShelf.favorites} : _watchShelves);
    if (isFavorite) await saveFavorites(owner);
    if (changedHistory) {
      await saveHistoryChanges(owner, {video.rootId: cut});
    }
  }

  Future<void> saveHistoryChanges(
    EmbyAccount owner,
    Map<String, HistoryCut?> changes,
  ) async {
    if (changes.isEmpty || current != owner || _dead) return;
    try {
      await store.updateHistory(owner.key, changes);
    } catch (_) {
      // Emby has already confirmed the change. Keep the in-memory state.
      if (!_dead && current == owner) {
        error = 'Emby 状态已同步，本机历史未能保存。';
        notifyListeners();
      }
    }
  }

  Future<void> removeHistory(EmbyVideo video) async {
    final owner = current;
    if (owner == null || !owner.loggedIn || _dead) {
      throw const EmbyException('请先登录 Emby。');
    }
    final cut = (at: DateTime.now().millisecondsSinceEpoch, unplayed: false);
    await store.updateHistory(owner.key, {video.rootId: cut});
    if (current != owner || _dead) throw const EmbyException('账号已切换。');
    _requests.remove(EmbyShelf.recent);
    library.setHistoryCut(video.rootId, cut);
    activityUpdated();
  }

  List<EmbyAccount> accounts = const [];
  String? defaultKey, _selected, error;
  bool loading = false, _dead = false;
  int revision = 0;
  EmbyAccount? get current =>
      accounts.where((a) => a.key == _selected).firstOrNull ??
      accounts.where((a) => a.key == defaultKey).firstOrNull ??
      accounts.firstOrNull;
  EmbyApi? _client;
  Future<void> _tail = Future.value();
  Future<void> _write(Future<void> Function() operation) {
    final next = _tail.then((_) => operation());
    _tail = next.catchError((Object _) {});
    return next;
  }

  final Map<String, String> status = {};
  final Set<String> playing = {};
  void refreshed() => _refresh(_activityShelves);

  void _refresh(Set<EmbyShelf> shelves) {
    if (!_dead) {
      _pending.addAll(shelves);
      for (final shelf in shelves) {
        _requests.remove(shelf);
      }
      revision++;
      notifyListeners();
    }
  }

  void _reset() {
    _session = Object();
    _favoriteRestore = null;
    library.reset();
    clearMediaCache();
    _client?.close();
    _client = null;
    refreshed();
  }

  @override
  void dispose() {
    _requests.clear();
    library.reset();
    clearMediaCache();
    _dead = true;
    _client?.close();
    super.dispose();
  }

  Future<void> reload() => _write(() async {
    if (_dead) return;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final state = await store.read();
      accounts = state.accounts;
      defaultKey = state.defaultKey;
    } catch (_) {
      error = '无法读取本机 Emby 账号。请用原 Windows 用户重试，原文件已保留。';
    } finally {
      loading = false;
      _reset();
    }
  });
  void select(String key) {
    if (current?.key == key || !accounts.any((e) => e.key == key)) return;
    _selected = key;
    _reset();
  }

  Future<void> _save(
    List<EmbyAccount> next,
    String? preferred, {
    String? selected,
  }) async {
    final was = current;
    await store.save(next, preferred);
    accounts = List.unmodifiable(next);
    defaultKey = preferred;
    _selected = selected ?? _selected;
    if (!identical(was, current)) {
      _reset();
    } else if (!_dead) {
      notifyListeners();
    }
  }

  Future<Json> probe(String address) async {
    final api = EmbyApi(address: address, deviceId: _device());
    try {
      return await api.probe();
    } finally {
      api.close();
    }
  }

  Future<EmbyAccount> login(
    String address,
    String username,
    String password, {
    EmbyAccount? replacing,
  }) async {
    final base = normalizeEmbyAddress(address);
    final existing =
        replacing ??
        accounts
            .where((e) => e.address == base && e.username == username.trim())
            .firstOrNull;
    if (existing != null) _guard(existing);
    final device = existing?.deviceId.isNotEmpty == true
        ? existing!.deviceId
        : _device();
    final api = EmbyApi(address: base, deviceId: device);
    late final EmbyAccount account;
    try {
      final info = await api.probe();
      final data = await api.login(username.trim(), password);
      final user = objectOf(data['User']);
      final id = textOf(user['Id']), token = textOf(data['AccessToken']);
      final server = textOf(data['ServerId'] ?? info['Id'] ?? user['ServerId']);
      if (id.isEmpty ||
          token.isEmpty ||
          server.isEmpty ||
          (replacing != null &&
              replacing.userId.isNotEmpty &&
              (replacing.userId != id || replacing.serverId != server))) {
        throw const EmbyException('服务器或账号身份不匹配，请重新添加服务器。');
      }
      account = EmbyAccount(
        address: base,
        serverId: server,
        userId: id,
        username: textOf(user['Name'] ?? username.trim()),
        name: textOf(info['ServerName'] ?? Uri.parse(base).host),
        version: textOf(info['Version']),
        token: token,
        deviceId: device,
      );
    } finally {
      api.close();
    }
    final verify = clientFor(account);
    try {
      final views = await verify.list('views');
      status[account.key] = '已连接 · ${rowsOf(views['Items']).length} 个媒体库';
      await _write(() async {
        _guard(account);
        final next = [
          for (final a in accounts)
            if (a.key != account.key &&
                !(a.userId.isEmpty && a.address == base))
              a,
          account,
        ];
        await _save(
          next,
          next.any((e) => e.key == defaultKey && e.loggedIn)
              ? defaultKey
              : account.key,
          selected: account.key,
        );
      });
    } catch (_) {
      try {
        await verify.logout();
      } catch (_) {}
      rethrow;
    } finally {
      verify.close();
    }
    return account;
  }

  void _guard(EmbyAccount a) {
    if (playing.contains(a.key)) throw const EmbyException('请先关闭该账号的播放窗口。');
  }

  Future<void> makeDefault(EmbyAccount a) => _write(() async {
    if (!accounts.contains(a) || !a.loggedIn) return;
    await _save(accounts, a.key, selected: a.key);
  });
  Future<void> test(EmbyAccount a) async {
    final api = clientFor(a);
    try {
      final info = await api.probe();
      if (a.serverId.isNotEmpty && textOf(info['Id']) != a.serverId) {
        throw const EmbyException('服务器身份发生变化，请重新添加。');
      }
      final message = a.loggedIn
          ? '已连接 · ${rowsOf((await api.list('views'))['Items']).length} 个媒体库'
          : '可连接 · 请登录';
      status[a.key] = message;
    } catch (e) {
      status[a.key] = embyMessage(e);
      if (e is EmbyException && e.status == 401) await expired(a);
      rethrow;
    } finally {
      api.close();
      if (!_dead) notifyListeners();
    }
  }

  Future<void> remove(EmbyAccount a, {required bool delete}) =>
      _write(() async {
        _guard(a);
        if (!accounts.contains(a)) return;
        if (!delete && a.loggedIn) {
          final api = clientFor(a);
          try {
            await api.logout();
          } on EmbyException catch (e) {
            if (e.status != 401) rethrow;
          } finally {
            api.close();
          }
        }
        if (delete) await store.clearRecent(a.key);
        final next = [
          for (final item in accounts)
            if (item.key != a.key) item else if (!delete) item.signedOut(),
        ];
        status.remove(a.key);
        await _save(
          next,
          defaultKey == a.key
              ? next.where((e) => e.loggedIn).firstOrNull?.key
              : defaultKey,
        );
        if (delete) await store.saveFavorites(a, const [], const {});
      });
  Future<void> expired(EmbyAccount a) => _write(() async {
    final saved = accounts
        .where((e) => e.key == a.key && e.token == a.token)
        .firstOrNull;
    if (saved == null || !saved.loggedIn) return;
    status[a.key] = '登录已失效，请重新登录';
    final next = [
      for (final e in accounts)
        if (e == saved) e.signedOut() else e,
    ];
    try {
      await _save(next, defaultKey);
    } catch (_) {
      accounts = next;
      error = '登录已失效，本机凭据文件未能更新。';
      _reset();
    }
  });
  Future<T> request<T>(Future<T> Function(EmbyApi) operation) async {
    final account = current;
    if (account == null || !account.loggedIn) {
      throw const EmbyException('请先登录 Emby。');
    }
    final api = _client ??= clientFor(account);
    try {
      final data = await operation(api);
      if (!identical(api, _client) || _dead) {
        throw const EmbyException('账号已切换。');
      }
      return data;
    } on EmbyException catch (e) {
      if (e.status == 401 && identical(api, _client)) await expired(account);
      rethrow;
    }
  }

  Future<EmbyPage> browse(
    EmbyShelf shelf, {
    String? parentId,
    String? seasonId,
    String? query,
    int start = 0,
    int limit = 0,
    SearchCancelToken? cancel,
  }) async {
    if (limit == 0) limit = shelf == EmbyShelf.similar ? 12 : 40;
    final owner = current;
    if (owner == null || !owner.loggedIn) {
      throw const EmbyException('请登录 Emby。');
    }
    if (shelf == EmbyShelf.recent) {
      final history = await store.history(owner.key);
      if (current != owner || _dead) throw const EmbyException('账号已切换。');
      if (start == 0) library.restoreHistory(history.cuts);
      final rows = history.items;
      return EmbyPage(
        rows.skip(start).take(limit).map(EmbyVideo.new).toList(),
        rows.length > start + limit,
      );
    }
    final result = await request(
      (api) => api.list(
        shelf.name,
        parentId: parentId,
        seasonId: seasonId,
        query: query,
        start: start,
        limit: limit,
        cancel: cancel,
      ),
    );
    final items = rowsOf(
      result['Items'],
    ).map(EmbyVideo.new).where((e) => e.id.isNotEmpty).toList();
    final count = int.tryParse(textOf(result['TotalRecordCount']));
    return EmbyPage(
      items,
      shelf == EmbyShelf.favorites &&
              count != null &&
              start < count &&
              items.isEmpty ||
          items.isNotEmpty &&
              (count == null
                  ? items.length >= limit
                  : start + items.length < count),
      totalCount: count,
    );
  }

  /// 支持服务端排序/观看状态/类型/流派筛选的片库浏览入口；无附加条件时委托给 [browse] 以保持兼容。
  Future<EmbyPage> browseFiltered(
    EmbyShelf shelf, {
    String? parentId,
    String? seasonId,
    String? query,
    EmbyQueryOptions? options,
    int start = 0,
    int limit = 0,
    SearchCancelToken? cancel,
  }) async {
    if (options == null || options.isEmpty || shelf != EmbyShelf.items) {
      return browse(
        shelf,
        parentId: parentId,
        seasonId: seasonId,
        query: query,
        start: start,
        limit: limit,
        cancel: cancel,
      );
    }
    if (limit == 0) limit = 40;
    final owner = current;
    if (owner == null || !owner.loggedIn) {
      throw const EmbyException('请登录 Emby。');
    }
    final result = await request(
      (api) => api.list(
        shelf.name,
        parentId: parentId,
        seasonId: seasonId,
        query: query,
        sortBy: options.sortBy,
        sortOrder: options.sortOrder,
        filters: options.filters,
        includeItemTypes: options.includeItemTypes,
        genres: options.genres,
        recursive: options.recursive,
        start: start,
        limit: limit,
        cancel: cancel,
      ),
    );
    final items = rowsOf(
      result['Items'],
    ).map(EmbyVideo.new).where((e) => e.id.isNotEmpty).toList();
    final count = int.tryParse(textOf(result['TotalRecordCount']));
    return EmbyPage(
      items,
      items.isNotEmpty &&
          (count == null
              ? items.length >= limit
              : start + items.length < count),
      totalCount: count,
    );
  }

  /// 查询指定媒体库或全库可用的流派列表；服务端不支持时返回空列表。
  Future<List<String>> genres({String? parentId}) async {
    final owner = current;
    if (owner == null || !owner.loggedIn) return const [];
    try {
      return await request((api) => api.genres(parentId: parentId));
    } catch (_) {
      return const [];
    }
  }

  Future<EmbyVideo> activityRoot(EmbyVideo item) async {
    if (item.type != 'Episode' && item.type != 'Season' ||
        item.rootId != item.id) {
      return item.rootCard;
    }
    final owner = current;
    return _roots.load(item.id, () async {
      var full = await detail(item.id);
      if (current != owner) throw const EmbyException('账号已切换。');
      if (full.seriesId.isEmpty && item.type == 'Episode') {
        final season = full.seasonId.isNotEmpty ? full.seasonId : item.seasonId;
        if (season.isNotEmpty) full = await detail(season);
      }
      if (current != owner) throw const EmbyException('账号已切换。');
      if (full.seriesId.isEmpty) {
        throw const EmbyException('Emby 没有返回所属剧集，无法打开全部线路。');
      }
      return full.rootCard;
    });
  }

  Future<EmbyVideo> detail(String id) async {
    final owner = current;
    try {
      final data = await request((api) => api.detail(id));
      final key = owner == current ? owner?.key : null;
      final video = EmbyVideo.fromDetail(
        data,
        key,
        series: data['Type'] == 'Episode'
            ? _introSeries.read('$key:${textOf(data['SeriesId'])}')
            : null,
      );
      if (video.id != id) throw const EmbyException('服务器未返回所选影片。');
      final series = video.intro?.series;
      if (video.type == 'Series' && series != null) {
        _introSeries.put('$key:$id', series);
      }
      return video;
    } on EmbyException catch (e) {
      if (owner == null ||
          owner != current ||
          !owner.loggedIn ||
          e.status != null) {
        rethrow;
      }
      final row = (await store.recent(
        owner.key,
      )).where((r) => r['Id'] == id).firstOrNull;
      if (row == null || owner != current) rethrow;
      return EmbyVideo(row, offline: true);
    }
  }

  Future<Uint8List> image(EmbyVideo item, {bool backdrop = false}) => request(
    (api) => api.image(
      item.id,
      backdrop: backdrop,
      tag: backdrop ? item.backdropTag : item.imageTag,
    ),
  );
  Future<void> favorite(String id, bool enabled) =>
      request((api) => api.mark(id, favorite: true, enabled: enabled));
  Future<void> played(String id, bool enabled) =>
      request((api) => api.mark(id, favorite: false, enabled: enabled));
}
