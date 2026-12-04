import 'dart:math';

import '../config/models/home_site_preference.dart';
import '../config/models/vod_config.dart';
import 'cross_site_search_service.dart';

/// Gives each displayed alternative site one chance, irrespective of how many
/// matching cards that site returned. A changed configuration invalidates a hit.
CrossSiteDetailCandidate? chooseDetailSite(
  Iterable<CrossSiteDetailCandidate> candidates, {
  required String currentSiteKey,
  required List<Site> configuredSites,
  Random? random,
}) {
  final identities = {
    for (final site in configuredSites)
      site.key: HomeSitePreference.requestIdentity(site),
  };
  final distinct = <String, CrossSiteDetailCandidate>{};
  for (final candidate in candidates) {
    final site = candidate.site;
    if (site.key == currentSiteKey || site.key.trim().isEmpty ||
        candidate.item.id.trim().isEmpty || candidate.item.isFolder ||
        candidate.item.action != null ||
        identities[site.key] != HomeSitePreference.requestIdentity(site)) {
      continue;
    }
    distinct.putIfAbsent(site.key, () => candidate);
  }
  if (distinct.isEmpty) return null;
  return distinct.values.elementAt((random ?? Random()).nextInt(distinct.length));
}
