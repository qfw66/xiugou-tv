import 'package:flutter/material.dart';

import '../../../core/api/models/vod_models.dart';
import '../../../core/config/models/history_record.dart';
import '../../../core/emby/emby_activity.dart';
import '../../../core/emby/emby_repository.dart';
import '../../../core/player/watch_snapshot_store.dart';
import '../emby/emby_catalog_controls.dart';

/// Shared by history and Continue Watching. Mount the next source
/// only after a miss or decode error, so a valid snapshot needs no network.
class WatchArtwork {
  WatchArtwork({
    required this.store,
    required this.configIdentity,
    required this.emby,
    required this.activity,
    this.loadBackdrop,
    this.backdropScope,
  });

  final WatchSnapshotStore store;
  final String? configIdentity;
  final EmbyRepository emby;
  final EmbyActivitySnapshot activity;
  final Future<ImageProvider?> Function(VodItem)? loadBackdrop;
  final Object? backdropScope;

  static VodItem _item(HistoryRecord record) => VodItem(
    id: record.vodId,
    name: record.vodName,
    pic: record.vodPic,
    siteKey: record.siteKey,
    siteName: record.siteName,
  );

  Widget history(HistoryRecord record, Widget fallback) => record.isEmby
      ? _remote(record.vodId, record.siteKey, fallback)
      : _site(_item(record), record, fallback);

  Widget _site(VodItem item, HistoryRecord record, Widget fallback) {
    final load = loadBackdrop;
    final config = record.configIdentity ?? configIdentity;
    final poster = load == null ? fallback : _SiteBackdrop(
      key: ValueKey((config, item.favoriteIdentity, item.name, backdropScope)),
      load: () => load(item),
      fallback: fallback,
    );
    return _snapshot(WatchSnapshotStore.keyFor(config, record), poster);
  }

  Widget _remote(String id, String? siteKey, Widget fallback) {
    final account = emby.current;
    final video = activity.videos[id];
    if (account == null || !account.loggedIn || account.key != activity.ownerKey ||
        siteKey != 'emby:${activity.ownerKey}' || video == null || video.id != id) {
      return fallback;
    }
    final root = video.rootCard;
    final backdrop = video.hasBackdrop ? video : video.parentBackdropId.isNotEmpty
        ? EmbyVideo({
            'Id': video.parentBackdropId,
            'BackdropImageTags': [video.parentBackdropTag],
          })
        : activity.videos[root.id] ?? root;
    // Recent-only entries can omit all image tags. Emby also accepts an ID.
    Widget poster = _image(embyArtwork(emby, root, allowUntaggedPoster: true), fallback);
    if (video.type == 'Episode' && video.hasImage && video.id != root.id) {
      poster = _image(embyArtwork(emby, video), poster);
    }
    poster = _image(embyArtwork(emby, backdrop, backdrop: true, allowUntaggedBackdrop: true), poster);
    return _snapshot(WatchSnapshotStore.embyKeyFor(activity.ownerKey, id), poster);
  }

  Widget _snapshot(String key, Widget fallback) => ValueListenableBuilder<int>(
    key: ValueKey(key),
    valueListenable: store.revision,
    builder: (_, _, _) {
      final file = store.fileForKey(key);
      return file == null ? fallback : _image(FileImage(file), fallback);
    },
  );
}

Widget _image(ImageProvider? image, Widget fallback) => image == null ? fallback : Image(
  image: image,
  fit: BoxFit.cover,
  excludeFromSemantics: true,
  errorBuilder: (_, _, _) => fallback,
);

class _SiteBackdrop extends StatefulWidget {
  const _SiteBackdrop({super.key, required this.load, required this.fallback});
  final Future<ImageProvider?> Function() load;
  final Widget fallback;

  @override
  State<_SiteBackdrop> createState() => _SiteBackdropState();
}

class _SiteBackdropState extends State<_SiteBackdrop> {
  late final _request = widget.load();

  @override
  Widget build(BuildContext context) => FutureBuilder<ImageProvider?>(
    future: _request,
    builder: (_, result) => _image(result.data, widget.fallback),
  );
}
