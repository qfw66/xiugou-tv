import 'emby_video.dart';

/// Bound to a single login. Neither authentication nor playback URLs are stored.
class EmbyMemoryCache<T extends Object> {
  EmbyMemoryCache(this.capacity, {this.ttl = const Duration(minutes: 20)});
  final int capacity;
  final Duration ttl;
  final _entries = <String, ({DateTime expires, T value})>{};
  final _requests = <String, Future<T>>{};

  T? read(String key) {
    final entry = _entries.remove(key);
    if (entry == null || entry.expires.isBefore(DateTime.now())) return null;
    _entries[key] = entry;
    return entry.value;
  }

  void put(String key, T value) {
    _entries.remove(key);
    _entries[key] = (expires: DateTime.now().add(ttl), value: value);
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  Future<T> load(
    String key,
    Future<T> Function() fetch, {
    bool Function(T)? accept,
  }) {
    final hit = read(key);
    if (hit != null) return Future.value(hit);
    return _requests.putIfAbsent(key, () {
      late final Future<T> request;
      request = Future.sync(fetch)
          .then((value) {
            if (_requests[key] == request && (accept?.call(value) ?? true)) {
              put(key, value);
            }
            return value;
          })
          .whenComplete(() {
            if (_requests[key] == request) _requests.remove(key);
          });
      return request;
    });
  }

  void clear() {
    _entries.clear();
    _requests.clear();
  }
}

/// One account's last successful activity lists and confirmed user actions.
class EmbyUserLibrary {
  final _shelves = <EmbyShelf, Map<String, EmbyVideo>>{};
  final _favorite = <String, bool>{};
  final _played = <String, bool>{};
  final _recentChanges =
      <
        (EmbyShelf, String),
        ({EmbyVideo video, bool enabled, DateTime until})
      >{};
  final _progress = <String, EmbyVideo>{};
  bool _playedLoaded = false;
  final _hidden = <String, HistoryCut>{};
  bool _historyLoaded = false;

  static const _writeGrace = Duration(seconds: 8);

  Map<String, int> get pendingFavorites => {
    for (final entry in _recentChanges.entries)
      if (entry.key.$1 == EmbyShelf.favorites &&
          entry.value.until.isAfter(DateTime.now()))
        entry.key.$2: entry.value.until.millisecondsSinceEpoch,
  };

  // Restore the remaining grace period, never restart it on each launch.
  void restoreFavorites(List<EmbyVideo> items, Map<String, int> pending) {
    const shelf = EmbyShelf.favorites;
    final rows = _shelves[shelf] = {for (final v in items) v.id: v};
    for (final video in items) {
      _favorite[video.id] = video.favorite = true;
    }
    final now = DateTime.now();
    for (final entry in pending.entries) {
      if (entry.value <= now.millisecondsSinceEpoch ||
          entry.value > now.add(_writeGrace).millisecondsSinceEpoch) {
        continue;
      }
      final video = rows[entry.key];
      _favorite[entry.key] = video != null;
      _recentChanges[(shelf, entry.key)] = (
        video: video ?? EmbyVideo({'Id': entry.key}),
        enabled: video != null,
        until: DateTime.fromMillisecondsSinceEpoch(entry.value),
      );
    }
    version++;
  }

  void restoreHistory(Map<String, HistoryCut> cuts) {
    if (_historyLoaded) return;
    _historyLoaded = true;
    for (final entry in cuts.entries) {
      _hidden.putIfAbsent(entry.key, () => entry.value);
    }
  }

  bool hidden(EmbyVideo video) => _hidden.containsKey(video.rootId);

  void setHistoryCut(String root, HistoryCut? cut) {
    if (cut == null) {
      _hidden.remove(root);
    } else {
      _hidden[root] = cut;
      _shelves[EmbyShelf.recent]?.removeWhere((_, v) => v.rootId == root);
    }
    version++;
  }

  int version = 0;
  Iterable<EmbyVideo> rows(EmbyShelf shelf) =>
      _shelves[shelf]?.values ?? const [];

  void reset() {
    version++;
    _shelves.clear();
    _historyLoaded = false;
    _hidden.clear();
    _favorite.clear();
    _played.clear();
    _recentChanges.clear();
    _playedLoaded = false;
    _progress.clear();
  }

  void changed(
    EmbyVideo video, {
    required bool favorite,
    required bool enabled,
  }) {
    version++;
    final shelf = favorite ? EmbyShelf.favorites : EmbyShelf.played;
    final id = video.id;
    _recentChanges[(shelf, id)] = (
      video: video,
      enabled: enabled,
      until: DateTime.now().add(_writeGrace),
    );
    (_shelves[shelf] ??= {}).remove(id);
    if (enabled) _shelves[shelf]![id] = video;
    if (favorite) {
      _favorite[id] = video.favorite = enabled;
    } else {
      _played[id] = video.played = enabled;
      video.position = Duration.zero;
      video.lastPlayed = enabled ? DateTime.now() : null;
      _progress.remove(id);
      _shelves[EmbyShelf.resume]?.remove(id);
      if (enabled) _shelves[EmbyShelf.nextUp]?.remove(id);
    }
  }

  /// A failed request leaves that shelf intact. A successful empty list clears it.
  Map<String, HistoryCut?> reconcile(Map<EmbyShelf, List<EmbyVideo>> fresh) {
    final changes = <String, HistoryCut?>{};
    final now = DateTime.now();
    _recentChanges.removeWhere((key, change) => !change.until.isAfter(now));
    for (final entry in fresh.entries) {
      final shelf = entry.key;
      if (shelf == EmbyShelf.played) _playedLoaded = true;
      final rows = {for (final v in entry.value) v.id: v};
      _recentChanges.removeWhere(
        (key, change) =>
            key.$1 == shelf && rows.containsKey(key.$2) == change.enabled,
      );
      for (final pending in _recentChanges.entries) {
        final (kind, id) = pending.key;
        if (shelf == kind) {
          if (pending.value.enabled) {
            rows.putIfAbsent(id, () => pending.value.video);
          } else {
            rows.remove(id);
          }
        } else if (kind == EmbyShelf.played &&
            (shelf == EmbyShelf.resume ||
                shelf == EmbyShelf.nextUp && pending.value.enabled)) {
          rows.remove(id);
        }
      }
      final previous = _shelves[shelf] ?? const <String, EmbyVideo>{};
      if (shelf == EmbyShelf.played && previous.isNotEmpty) {
        final remaining = rows.values.map((v) => v.rootId).toSet();
        for (final removed in previous.values) {
          final root = removed.rootId;
          if (rows.containsKey(removed.id) ||
              (removed.id != root && remaining.contains(root)) ||
              _hidden[root]?.unplayed == true) {
            continue;
          }
          changes[root] = (at: now.millisecondsSinceEpoch, unplayed: true);
        }
      }
      if (_hidden.isNotEmpty &&
          shelf != EmbyShelf.favorites &&
          shelf != EmbyShelf.nextUp) {
        for (final video in rows.values) {
          final root = video.rootId;
          final cut = _hidden[root];
          if (cut == null) continue;
          final newer =
              (video.lastPlayed?.millisecondsSinceEpoch ?? 0) > cut.at;
          final marked =
              shelf == EmbyShelf.played && video.id == root && cut.unplayed;
          // Older local reads can finish after the action that hid this title.
          final localReplay =
              shelf == EmbyShelf.recent &&
              (video.lastPlayed?.millisecondsSinceEpoch ?? 0) >= cut.at;
          if (newer || marked || localReplay) {
            changes[root] = null;
          }
        }
      }
      if (shelf == EmbyShelf.favorites || shelf == EmbyShelf.played) {
        final flags = shelf == EmbyShelf.favorites ? _favorite : _played;
        for (final id in previous.keys) {
          if (!rows.containsKey(id)) flags[id] = false;
        }
        for (final id in rows.keys) {
          flags[id] = true;
        }
      }
      if (shelf == EmbyShelf.resume) {
        for (final id in previous.keys) {
          if (!rows.containsKey(id)) _progress[id] = EmbyVideo({'Id': id});
        }
        _progress.addAll(rows);
      }
      _shelves[shelf] = rows;
    }
    for (final change in changes.entries) {
      setHistoryCut(change.key, change.value);
      if (change.value == null) {
        for (final local in rows(EmbyShelf.recent)) {
          if (local.rootId == change.key &&
              local.hasProgress &&
              _shelves[EmbyShelf.resume]?[local.id] == null) {
            _progress[local.id] = local;
          }
        }
      }
    }
    version++;
    return changes;
  }

  bool includeRecent(EmbyVideo video) {
    if (_played[video.id] == false && !video.hasProgress) return false;
    // A finished local snapshot may predate an unwatch on another device.
    return !video.played || !_playedLoaded || _played[video.id] == true;
  }

  EmbyVideo apply(EmbyVideo video) {
    final id = video.id;
    video.favorite = _favorite[id] ?? video.favorite;
    if (_hidden[video.rootId]?.unplayed == true) {
      video.played = false;
      video.position = Duration.zero;
      video.lastPlayed = null;
      return video;
    }
    video.played = _played[id] ?? video.played;
    final progress = _progress[id];
    if (progress != null && progress.position > Duration.zero) {
      video.position = progress.position;
      video.lastPlayed = progress.lastPlayed ?? video.lastPlayed;
    } else if (video.played) {
      video.lastPlayed =
          _shelves[EmbyShelf.played]?[id]?.lastPlayed ?? video.lastPlayed;
      video.position = Duration.zero;
    } else if (progress != null || _played[id] == false) {
      video.position = Duration.zero;
    }
    return video;
  }
}
