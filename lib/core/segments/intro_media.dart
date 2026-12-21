/// Public catalogue identity only. Episode numbers use the provider's default
/// order, never the position in the player's queue.
final class IntroMedia {
  const IntroMedia._(this.tvdbId, this.tmdbId, this.imdbId, this.season, this.episode);

  final int? tvdbId, tmdbId, season, episode;
  final String? imdbId;

  static IntroMedia? tryCreate({int? tvdbId, int? tmdbId, String? imdbId, int? season, int? episode}) {
    if (season != null || episode != null) {
      if (season == null || episode == null || season <= 0 || season > 9999 || episode <= 0 || episode > 99999) return null;
    }
    bool valid(int? id) => id != null && id > 0 && id <= 2147483647;
    if (valid(tvdbId)) return IntroMedia._(tvdbId, null, null, season, episode);
    if (valid(tmdbId)) return IntroMedia._(null, tmdbId, null, season, episode);
    if (imdbId != null && RegExp(r'^tt[0-9]{7,10}$').hasMatch(imdbId)) {
      return IntroMedia._(null, null, imdbId, season, episode);
    }
    return null;
  }

  static IntroMedia? fromJson(Object? raw) {
    if (raw is! Map) return null;
    for (final key in ['tvdb_id', 'tmdb_id', 'season', 'episode']) {
      if (raw.containsKey(key) && raw[key] is! int) return null;
    }
    if (raw['imdb_id'] != null && raw['imdb_id'] is! String) return null;
    return tryCreate(tvdbId: raw['tvdb_id'], tmdbId: raw['tmdb_id'], imdbId: raw['imdb_id'], season: raw['season'], episode: raw['episode']);
  }

  Map<String, Object> toJson() => {
    if (tvdbId != null) 'tvdb_id': tvdbId!,
    if (tmdbId != null) 'tmdb_id': tmdbId!,
    if (imdbId != null) 'imdb_id': imdbId!,
    if (season != null) 'season': season!,
    if (episode != null) 'episode': episode!,
  };

  Uri uri(int durationMs) => Uri.https('api.theintrodb.org', '/v4/media', {
    ...toJson().map((key, value) => MapEntry(key, '$value')),
    'duration_ms': '$durationMs',
    'details': 'true',
  });
}
