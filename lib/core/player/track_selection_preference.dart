import 'dart:collection';
import 'dart:convert';

import 'models/track_info.dart';

enum TrackSelectionMode { automatic, disabled, selected }

enum TrackSelectionOrigin { embedded, source }

class TrackSelectionIntent {
  const TrackSelectionIntent({
    required this.mode,
    this.title,
    this.language,
    this.origin = TrackSelectionOrigin.embedded,
  });

  final TrackSelectionMode mode;
  final String? title;
  final String? language;
  final TrackSelectionOrigin origin;

  factory TrackSelectionIntent.fromTrack(TrackInfo track) {
    final mode = switch (track.id) {
      'auto' => TrackSelectionMode.automatic,
      'no' => TrackSelectionMode.disabled,
      _ => TrackSelectionMode.selected,
    };
    return TrackSelectionIntent(
      mode: mode,
      title: mode == TrackSelectionMode.selected ? _clean(track.title) : null,
      language: mode == TrackSelectionMode.selected
          ? _clean(track.language)
          : null,
    );
  }

  factory TrackSelectionIntent.fromJson(Object? value) {
    if (value is! Map) throw const FormatException('轨道选择偏好无效');
    final modeName = value['mode'];
    final mode = TrackSelectionMode.values
        .where((entry) => entry.name == modeName)
        .firstOrNull;
    if (mode == null) throw const FormatException('轨道选择模式无效');

    final title = value['title'];
    final language = value['language'];
    if ((title != null && title is! String) ||
        (language != null && language is! String)) {
      throw const FormatException('轨道描述无效');
    }
    if (mode != TrackSelectionMode.selected &&
        (title != null || language != null)) {
      throw const FormatException('自动或关闭轨道不能带有轨道描述');
    }

    final originName = value['origin'];
    if (originName != null && originName is! String) {
      throw const FormatException('轨道来源无效');
    }
    final origin = originName == null
        ? TrackSelectionOrigin.embedded
        : TrackSelectionOrigin.values
              .where((entry) => entry.name == originName)
              .firstOrNull;
    if (origin == null ||
        (mode != TrackSelectionMode.selected &&
            origin != TrackSelectionOrigin.embedded)) {
      throw const FormatException('轨道来源无效');
    }

    return TrackSelectionIntent(
      mode: mode,
      title: _clean(title as String?),
      language: _clean(language as String?),
      origin: origin,
    );
  }

  Map<String, Object?> toJson() => {
    'mode': mode.name,
    if (title != null) 'title': title,
    if (language != null) 'language': language,
    if (origin != TrackSelectionOrigin.embedded) 'origin': origin.name,
  };

  bool get hasSemanticIdentity =>
      _normalized(title) != null || _normalized(language) != null;
}

class TrackSelectionPreferences {
  const TrackSelectionPreferences({this.audio, this.subtitle, this.video});

  final TrackSelectionIntent? audio;
  final TrackSelectionIntent? subtitle;
  final TrackSelectionIntent? video;

  TrackSelectionIntent? forType(TrackType type) => switch (type) {
    TrackType.audio => audio,
    TrackType.subtitle => subtitle,
    TrackType.video => video,
  };

  TrackSelectionPreferences withIntent(
    TrackType type,
    TrackSelectionIntent? intent,
  ) => switch (type) {
    TrackType.audio => TrackSelectionPreferences(
      audio: intent,
      subtitle: subtitle,
      video: video,
    ),
    TrackType.subtitle => TrackSelectionPreferences(
      audio: audio,
      subtitle: intent,
      video: video,
    ),
    TrackType.video => TrackSelectionPreferences(
      audio: audio,
      subtitle: subtitle,
      video: intent,
    ),
  };

  factory TrackSelectionPreferences.fromJson(Object? value) {
    if (value is! Map) throw const FormatException('轨道偏好条目无效');
    return TrackSelectionPreferences(
      audio: value['audio'] == null
          ? null
          : TrackSelectionIntent.fromJson(value['audio']),
      subtitle: value['subtitle'] == null
          ? null
          : TrackSelectionIntent.fromJson(value['subtitle']),
      video: value['video'] == null
          ? null
          : TrackSelectionIntent.fromJson(value['video']),
    );
  }

  Map<String, Object?> toJson() => {
    if (audio != null) 'audio': audio!.toJson(),
    if (subtitle != null) 'subtitle': subtitle!.toJson(),
    if (video != null) 'video': video!.toJson(),
  };
}

TrackInfo? matchTrackPreference(
  TrackSelectionIntent intent,
  List<TrackInfo> tracks,
) {
  if (intent.mode != TrackSelectionMode.selected ||
      !intent.hasSemanticIdentity) {
    return null;
  }

  final title = _normalized(intent.title);
  final language = _normalized(intent.language);
  final candidates = tracks
      .where((track) {
        final titleMatches = title == null || _normalized(track.title) == title;
        final languageMatches =
            language == null || _normalized(track.language) == language;
        return titleMatches && languageMatches;
      })
      .toList(growable: false);
  return candidates.length == 1 ? candidates.single : null;
}

String? _clean(String? value) {
  final cleaned = value?.trim();
  return cleaned == null || cleaned.isEmpty ? null : cleaned;
}

String? _normalized(String? value) => _clean(value)?.toLowerCase();

String? trackPreferenceKey({
  required String siteIdentity,
  required String vodId,
  required String sourceName,
}) {
  final site = siteIdentity.trim();
  final title = vodId.trim();
  final line = sourceName.trim();
  if (site.isEmpty || title.isEmpty || line.isEmpty) return null;
  return jsonEncode([site, title, line]);
}
