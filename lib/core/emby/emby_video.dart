import '../api/models/episode_size.dart';
import '../segments/intro_media.dart';

typedef Json = Map<String, dynamic>;
Json objectOf(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};
List<Json> rowsOf(Object? value) =>
    value is List ? value.whereType<Map>().map(objectOf).toList() : const [];
String textOf(Object? value) =>
    value is String || value is num ? '$value'.trim() : '';
int numberOf(Object? value) => int.tryParse(textOf(value)) ?? 0;
Duration fromTicks(Object? ticks) =>
    Duration(microseconds: numberOf(ticks).clamp(0, 9223372036854775807) ~/ 10);
int ticksOf(Duration duration) => duration.inMicroseconds * 10;

enum EmbyShelf {
  views,
  items,
  latest,
  resume,
  nextUp,
  favorites,
  recent,
  played,
  similar,
  seasons,
  episodes,
  search,
}

typedef HistoryCut = ({int at, bool unplayed});

class EmbyQueryOptions {
  const EmbyQueryOptions({
    this.sortBy,
    this.sortOrder,
    this.filters,
    this.includeItemTypes,
    this.genres,
    this.recursive = false,
  });

  final String? sortBy;
  final String? sortOrder;
  final String? filters;
  final String? includeItemTypes;
  final String? genres;
  final bool recursive;

  bool get isEmpty =>
      (sortBy == null || sortBy!.isEmpty) &&
      (sortOrder == null || sortOrder!.isEmpty) &&
      (filters == null || filters!.isEmpty) &&
      (includeItemTypes == null || includeItemTypes!.isEmpty) &&
      (genres == null || genres!.isEmpty) &&
      !recursive;

  @override
  bool operator ==(Object other) =>
      other is EmbyQueryOptions &&
      sortBy == other.sortBy &&
      sortOrder == other.sortOrder &&
      filters == other.filters &&
      includeItemTypes == other.includeItemTypes &&
      genres == other.genres &&
      recursive == other.recursive;

  @override
  int get hashCode => Object.hash(
    sortBy,
    sortOrder,
    filters,
    includeItemTypes,
    genres,
    recursive,
  );
}

class EmbyPage {
  const EmbyPage(this.items, this.hasMore, {this.totalCount});
  final List<EmbyVideo> items;
  final bool hasMore;
  final int? totalCount;
}

List<String> _namesOf(Object? raw) => raw is List
    ? raw
          .map((e) => textOf(e is Map ? e['Name'] : e))
          .where((name) => name.isNotEmpty)
          .toSet()
          .toList()
    : const [];

class EmbyPerson {
  EmbyPerson(Json data)
    : name = textOf(data['Name']),
      type = textOf(data['Type']).toLowerCase(),
      role = textOf(data['Role']),
      id = textOf(data['Id']),
      tag = textOf(data['PrimaryImageTag']);
  final String name, type, role, id, tag;
}

// Only these identifiers survive for retries. Never retain a whole series
// response (which might include stream URLs or credentials) in an origin.
typedef EmbyIntroSeries = ({
  String owner,
  String id,
  int? tvdb,
  int? tmdb,
  String? imdb,
  bool aired,
});

int? _decimal(Object? value) {
  final raw = textOf(value);
  return RegExp(r'^[0-9]+$').hasMatch(raw) ? int.tryParse(raw) : null;
}

class EmbyIntro {
  const EmbyIntro._(this.owner, this.series, this.media);

  final String owner;
  final EmbyIntroSeries? series;
  final IntroMedia? media;

  static EmbyIntro? _fromDetail(
    String owner,
    Json data,
    EmbyIntroSeries? known,
  ) {
    final id = textOf(data['Id']);
    final type = data['Type'];
    if (owner.isEmpty ||
        id.isEmpty ||
        known != null && known.owner != owner ||
        !const {'Movie', 'Series', 'Episode'}.contains(type)) {
      return null;
    }
    // ProviderIds on an episode describe the episode, never its parent.
    final episode = type == 'Episode';
    final providers = objectOf(
      data[episode ? 'SeriesProviderIds' : 'ProviderIds'],
    );
    final tvdb = IntroMedia.tryCreate(
      tvdbId: _decimal(providers['Tvdb']),
    )?.tvdbId;
    final tmdb = IntroMedia.tryCreate(
      tmdbId: _decimal(providers['Tmdb']),
    )?.tmdbId;
    final imdb = IntroMedia.tryCreate(
      imdbId: textOf(providers['Imdb']).toLowerCase(),
    )?.imdbId;
    final extra =
        data['IsSpecial'] == true || textOf(data['ExtraType']).isNotEmpty;
    if (type == 'Movie') {
      if (extra || data['IsFolder'] == true || known != null) return null;
      final movie = IntroMedia.tryCreate(
        tvdbId: tvdb,
        tmdbId: tmdb,
        imdbId: imdb,
      );
      return EmbyIntro._(owner, null, movie);
    }

    final root = episode ? textOf(data['SeriesId']) : id;
    if (root.isEmpty || episode && root == id) return null;
    if (known != null &&
        (known.id != root ||
            tvdb != null && known.tvdb != null && known.tvdb != tvdb ||
            tmdb != null && known.tmdb != null && known.tmdb != tmdb ||
            imdb != null && known.imdb != null && known.imdb != imdb)) {
      return null;
    }
    final order = textOf(data['DisplayOrder']).toLowerCase();
    final aired = const {'', 'aired', 'default'}.contains(order);
    final series = (
      owner: owner,
      id: root,
      tvdb: known?.tvdb ?? tvdb,
      tmdb: known?.tmdb ?? tmdb,
      imdb: known?.imdb ?? imdb,
      aired: (known?.aired ?? true) && aired,
    );
    final season = _decimal(data['ParentIndexNumber']);
    final number = _decimal(data['IndexNumber']);
    final end = data['IndexNumberEnd'];
    if (!episode ||
        extra ||
        !series.aired ||
        season == null ||
        number == null ||
        end != null && _decimal(end) != number) {
      return EmbyIntro._(owner, series, null);
    }
    final media = IntroMedia.tryCreate(
      tvdbId: series.tvdb,
      tmdbId: series.tmdb,
      imdbId: series.imdb,
      season: season,
      episode: number,
    );
    return EmbyIntro._(owner, series, media);
  }
}

class EmbyVideo {
  EmbyVideo(Json data, {bool offline = false}) : this._(data, offline, null);

  EmbyVideo.fromDetail(Json data, String? owner, {EmbyIntroSeries? series})
    : this._(
        data,
        false,
        owner == null ? null : EmbyIntro._fromDetail(owner, data, series),
      );

  EmbyVideo._(Json data, this.offline, this.intro)
    : id = textOf(data['Id']),
      title = textOf(data['Name']),
      type = textOf(data['Type']),
      collectionType = textOf(data['CollectionType']).toLowerCase(),
      originalTitle = textOf(data['OriginalTitle']),
      year = numberOf(data['ProductionYear']) > 0
          ? textOf(data['ProductionYear'])
          : DateTime.tryParse(textOf(data['PremiereDate']))?.year.toString() ??
                '',
      genres = _namesOf(data['Genres'] ?? data['GenreItems']),
      countries = _namesOf(data['ProductionLocations']),
      people = rowsOf(
        data['People'],
      ).map(EmbyPerson.new).where((p) => p.name.isNotEmpty).toList(),
      tmdbId = numberOf(objectOf(data['ProviderIds'])['Tmdb']),
      overview = textOf(data['Overview']),
      rating = (double.tryParse(textOf(data['CommunityRating'])) ?? 0) > 0
          ? textOf(data['CommunityRating'])
          : '',
      classification = textOf(data['OfficialRating']),
      seriesId = textOf(data['SeriesId']),
      seriesName = textOf(data['SeriesName']),
      seasonId = textOf(data['SeasonId']),
      episode = textOf(data['IndexNumber']),
      season = textOf(data['ParentIndexNumber']),
      folder = data['IsFolder'] == true,
      duration = fromTicks(data['RunTimeTicks']),
      played = objectOf(data['UserData'])['Played'] == true,
      favorite = objectOf(data['UserData'])['IsFavorite'] == true,
      position = fromTicks(objectOf(data['UserData'])['PlaybackPositionTicks']),
      lastPlayed = DateTime.tryParse(
        textOf(objectOf(data['UserData'])['LastPlayedDate']),
      ),
      imageTag = textOf(
        objectOf(data['ImageTags'])['Primary'] ?? data['PrimaryImageTag'],
      ),
      seriesImageTag = textOf(data['SeriesPrimaryImageTag']),
      parentBackdropId = textOf(data['ParentBackdropItemId']),
      parentBackdropTag =
          _namesOf(data['ParentBackdropImageTags']).firstOrNull ?? '',
      backdropTag = data['BackdropImageTags'] is List
          ? textOf((data['BackdropImageTags'] as List).firstOrNull)
          : '',
      _sourceCount = data['MediaSources'] is List
          ? (data['MediaSources'] as List).length
          : 0,
      sources = rowsOf(data['MediaSources']).map(EmbySource.new).toList();
  final String id,
      title,
      type,
      collectionType,
      originalTitle,
      year,
      overview,
      rating,
      classification;
  final String seriesId,
      seriesName,
      seasonId,
      episode,
      season,
      imageTag,
      backdropTag;
  final List<String> genres, countries;
  final List<EmbyPerson> people;
  final int tmdbId;
  final EmbyIntro? intro;
  final String seriesImageTag, parentBackdropId, parentBackdropTag;
  Iterable<EmbyPerson> get actors => people.where(
    (p) => const {'actor', 'gueststar', 'guest star'}.contains(p.type),
  );
  String get directors =>
      people.where((p) => p.type == 'director').map((p) => p.name).join('、');
  final bool folder, offline;
  final Duration duration;
  bool played, favorite;
  Duration position;
  DateTime? lastPlayed;
  String get rootId =>
      (type == 'Episode' || type == 'Season') && seriesId.isNotEmpty
      ? seriesId
      : id;
  String get rootName =>
      rootId != id && seriesName.isNotEmpty ? seriesName : title;
  EmbyVideo get rootCard => rootId == id
      ? this
      : EmbyVideo({
          'Id': rootId,
          'Name': rootName,
          'Type': 'Series',
          if (seriesImageTag.isNotEmpty) 'PrimaryImageTag': seriesImageTag,
        });
  bool get hasProgress =>
      position > Duration.zero &&
      (duration == Duration.zero || position < duration);
  int get historyPositionMs => hasProgress
      ? position.inMilliseconds
      : played
      ? duration.inMilliseconds
      : 0;
  final List<EmbySource> sources;
  final int _sourceCount;

  /// A highlighted episode is not a selected media version. Never default to
  /// the first source when versions disagree or some sizes are unknown.
  int? fileSizeBytes(String? selectedSourceId) {
    if (sources.isEmpty || sources.length != _sourceCount) return null;
    if (sources.length > 1 && selectedSourceId?.isNotEmpty == true) {
      return sources
          .where((s) => s.id == selectedSourceId)
          .singleOrNull
          ?.sizeBytes;
    }
    final size = sources.first.sizeBytes;
    return sources.every((s) => s.sizeBytes == size) ? size : null;
  }

  bool get hasImage => imageTag.isNotEmpty;
  bool get hasBackdrop => backdropTag.isNotEmpty;
  String get episodeLabel => [
    if (season.isNotEmpty) '第 $season 季',
    if (episode.isNotEmpty) '第 $episode 集',
  ].join(' · ');
  String get displayTitle => [
    if (seriesName.isNotEmpty) seriesName,
    if (episodeLabel.isNotEmpty) episodeLabel,
    title,
  ].join(' · ');
  Json snapshot(Duration at, Duration length, bool completed) => {
    'Id': id,
    'Name': title,
    'Type': type,
    'RunTimeTicks': ticksOf(length > Duration.zero ? length : duration),
    if (seriesName.isNotEmpty) 'SeriesName': seriesName,
    if (seriesId.isNotEmpty) 'SeriesId': seriesId,
    if (seasonId.isNotEmpty) 'SeasonId': seasonId,
    if (episode.isNotEmpty) 'IndexNumber': numberOf(episode),
    if (season.isNotEmpty) 'ParentIndexNumber': numberOf(season),
    'UserData': {
      'PlaybackPositionTicks': completed ? 0 : ticksOf(at),
      'Played': completed,
      'LastPlayedDate': DateTime.now().toUtc().toIso8601String(),
    },
  };
}

class EmbySource {
  EmbySource(Json data)
    : id = textOf(data['Id']),
      name = textOf(data['Name']),
      container = textOf(data['Container']).toLowerCase(),
      bitrate = numberOf(data['Bitrate']),
      sizeBytes = episodeSizeBytes(data['Size']),
      streams = rowsOf(data['MediaStreams']);
  final String id, name, container;
  final int bitrate;
  final int? sizeBytes;
  final List<Json> streams;
  String get label =>
      name.isEmpty ? (description.isEmpty ? '视频版本' : description) : name;
  String get description {
    final video = streams.where((e) => e['Type'] == 'Video').firstOrNull;
    return [
      if (container.isNotEmpty) container.toUpperCase(),
      if (numberOf(video?['Height']) > 0) '${video?['Height']}p',
      if (textOf(video?['Codec']).isNotEmpty)
        textOf(video?['Codec']).toUpperCase(),
      if (bitrate > 0) '${(bitrate / 1000000).toStringAsFixed(1)} Mbps',
    ].join(' · ');
  }

  List<String> _names(String type) => [
    for (final stream in streams)
      if (stream['Type'] == type) trackName(stream),
  ];
  static String trackName(Json stream) =>
      ['DisplayTitle', 'Title', 'Language', 'Codec']
          .map((k) => textOf(stream[k]))
          .firstWhere(
            (s) => s.isNotEmpty,
            orElse: () => '轨道 ${numberOf(stream['Index'])}',
          );
  List<String> get audio => _names('Audio');
  List<String> get subtitles => _names('Subtitle');
}
