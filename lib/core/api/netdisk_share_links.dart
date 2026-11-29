import 'models/vod_models.dart';
import 'netdisk_public_share.dart';

export 'netdisk_public_share.dart'
    show
        NetdiskShareLink,
        extractNetdiskShareLinksFromText,
        extractNetdiskShareLinksFromValue;

/// Only use evidence supplied in the original catalog/line data. Resolving a
/// playable URL, reading headers and looking up stored credentials are unrelated.
List<NetdiskShareLink> extractNetdiskShareLinks(VodDetail detail) {
  final item = detail.item;
  return extractNetdiskShareLinksFromValue([
    item.id,
    // For native model construction, episode URLs are still original inputs.
    // JSON/XML playlist fragments may instead have come from inside a proxy URL.
    for (final source in detail.sources)
      if (!source.originalPlaylistScanned)
        for (final episode in source.episodes) episode.url,
    ...item.siteShareUrls,
    ...detail.siteShareTexts,
    item.content,
    item.remarks,
  ]);
}
