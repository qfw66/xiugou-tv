import '../../../core/api/site_api.dart';
import '../../../core/bounded_map.dart';
import '../../../core/config/models/builtin_sites.dart';
import '../../../core/config/models/home_site_preference.dart';
import '../../../core/config/models/vod_config.dart';

/// Artwork lookups mounted on demand by continue-watching cards.
class HomeResumePosters {
  HomeResumePosters(this._api);

  final SiteApi _api;
  VodConfig? _config;
  final _posters = <(Site, String), Future<String?>>{};

  void _useConfig(VodConfig config) {
    if (identical(_config, config)) return;
    _config = config;
    _posters.clear();
  }

  Future<String?> load(VodConfig config, String siteKey, String vodId) {
    _useConfig(config);
    final site = config.sites.where((site) => site.key == siteKey).firstOrNull;
    // Plugin detail calls can open interactive login or verification UI.
    if (site == null ||
        site.usesCompanion ||
        isBuiltinSite(site) ||
        !HomeSitePreference.canSelect(site) ||
        vodId.trim().isEmpty) {
      return Future.value();
    }
    final key = (site, vodId);
    final cached = _posters[key];
    if (cached != null) return cached;
    final requested = _fetch(site, vodId);
    _posters.putBounded(key, requested, 150);
    return requested;
  }

  Future<String?> _fetch(Site site, String vodId) async {
    try {
      final item = (await _api.fetchDetail(site, vodId: vodId))?.item;
      if (item == null ||
          item.id != vodId ||
          item.isFolder ||
          item.action != null) {
        return null;
      }
      final pic = item.pic.trim();
      return pic.isEmpty ? null : pic;
    } catch (_) {
      // A failed artwork lookup leaves the card's placeholder usable.
      return null;
    }
  }
}
