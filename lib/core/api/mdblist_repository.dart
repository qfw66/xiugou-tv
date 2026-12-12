import 'package:dio/dio.dart';

import '../net/http_client_factory.dart';

class MdblistRating {
  const MdblistRating({
    required this.source,
    required this.label,
    required this.value,
    this.votes,
  });

  final String source;
  final String label;
  final String value;
  final int? votes;
}

class MdblistAuthorizationRequired implements Exception {
  const MdblistAuthorizationRequired();
}

class MdblistRepository {
  MdblistRepository({
    required this._accessToken,
    Future<String?> Function()? apiKey,
    Dio? client,
  }) : _apiKey = apiKey ?? _noApiKey,
       _client =
           client ??
           HttpClientFactory.createDio(
             BaseOptions(
               baseUrl: 'https://api.mdblist.com',
               connectTimeout: const Duration(seconds: 6),
               receiveTimeout: const Duration(seconds: 8),
               responseType: ResponseType.json,
               headers: const {'Accept': 'application/json'},
             ),
           ),
       _ownsClient = client == null;

  static Future<String?> _noApiKey() async => null;

  final Future<String?> Function() _apiKey;
  final Future<String?> Function() _accessToken;
  final Dio _client;
  final bool _ownsClient;
  final _cache = <(String, String, int), _RatingsCacheEntry>{};
  static const _cacheDuration = Duration(hours: 6);
  static const _maxCacheEntries = 128;
  static const _labels = <String, String>{
    'imdb': 'IMDb',
    'tmdb': 'TMDB',
    'tomatoes': '烂番茄影评人',
    'audience': '烂番茄观众',
    'metacritic': 'Metacritic',
    'letterboxd': 'Letterboxd',
    'trakt': 'Trakt',
    'mal': 'MyAnimeList',
    'rogerebert': 'RogerEbert.com',
  };

  Future<List<MdblistRating>> ratingsFor({
    required int tmdbId,
    required String mediaType,
    CancelToken? cancel,
  }) async {
    if (tmdbId <= 0 || (mediaType != 'movie' && mediaType != 'show')) {
      return const [];
    }
    final storedApiKey = (await _apiKey())?.trim();
    final apiKey = storedApiKey == null || storedApiKey.isEmpty
        ? null
        : storedApiKey;
    final accessToken = apiKey == null ? (await _accessToken())?.trim() : null;
    if (apiKey == null && (accessToken == null || accessToken.isEmpty)) {
      throw const MdblistAuthorizationRequired();
    }

    final credential = apiKey == null
        ? 'bearer:$accessToken'
        : 'apikey:$apiKey';
    final cacheKey = (credential, mediaType, tmdbId);
    final cached = _cache[cacheKey];
    if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
      return cached.ratings;
    }
    if (cached != null) _cache.remove(cacheKey);

    final response = await _client.get<Object?>(
      '/tmdb/$mediaType/$tmdbId/',
      queryParameters: apiKey == null ? null : {'apikey': apiKey},
      options: Options(
        followRedirects: false,
        headers: apiKey == null
            ? {'Authorization': 'Bearer $accessToken'}
            : null,
      ),
      cancelToken: cancel,
    );
    final ratings = _parse(response.data);
    _cache[cacheKey] = _RatingsCacheEntry(
      ratings,
      DateTime.now().add(_cacheDuration),
    );
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    return ratings;
  }

  static List<MdblistRating> _parse(Object? data) {
    if (data is! Map || data['ratings'] is! List) {
      throw const FormatException('MDBList 评分响应格式无效');
    }
    final ratings = <MdblistRating>[];
    final seen = <String>{};
    for (final row in data['ratings'] as List) {
      if (row is! Map) continue;
      final source = row['source']?.toString().trim().toLowerCase() ?? '';
      final label = _labels[source];
      if (label == null || seen.contains(source)) continue;
      final raw = row['value'] ?? row['score'];
      final value = raw?.toString().trim() ?? '';
      if (value.isEmpty || value == '0' || value == '0.0' || value == '0%') {
        continue;
      }
      seen.add(source);
      final votes = switch (row['votes']) {
        final int count when count >= 0 => count,
        final num count when count >= 0 => count.toInt(),
        final String count => int.tryParse(count),
        _ => null,
      };
      ratings.add(
        MdblistRating(source: source, label: label, value: value, votes: votes),
      );
    }
    return List.unmodifiable(ratings);
  }

  void dispose() {
    _cache.clear();
    if (_ownsClient) _client.close(force: true);
  }
}

class _RatingsCacheEntry {
  const _RatingsCacheEntry(this.ratings, this.expiresAt);

  final List<MdblistRating> ratings;
  final DateTime expiresAt;
}
