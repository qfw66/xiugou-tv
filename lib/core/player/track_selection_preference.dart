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
    this.ordinal,
    this.origin = TrackSelectionOrigin.embedded,
  });

  final TrackSelectionMode mode;
  final String? title;
  final String? language;
  final int? ordinal;
  final TrackSelectionOrigin origin;

  factory TrackSelectionIntent.fromTrack(TrackInfo track, {int? ordinal}) {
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
      ordinal: mode == TrackSelectionMode.selected && ordinal != null && ordinal >= 0
          ? ordinal
          : null,
    );
  }

  /// 从用户实际选中的轨道构建偏好：当语义元数据足以唯一标识时仅保存语义信息，
  /// 无元数据或同元数据多轨冲突时附带真实轨道序号以稳定恢复。
  factory TrackSelectionIntent.fromSelection(
    TrackInfo track,
    List<TrackInfo> tracks,
  ) {
    final base = TrackSelectionIntent.fromTrack(track);
    if (base.mode != TrackSelectionMode.selected) return base;
    final realTracks = _realTracks(tracks);
    if (base.hasSemanticIdentity &&
        matchTrackPreference(base, realTracks)?.id == track.id) {
      return base;
    }
    final index = realTracks.indexWhere((candidate) => candidate.id == track.id);
    return TrackSelectionIntent.fromTrack(
      track,
      ordinal: index >= 0 ? index : null,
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
    final ordinal = value['ordinal'];
    if ((title != null && title is! String) ||
        (language != null && language is! String)) {
      throw const FormatException('轨道描述无效');
    }
    if (ordinal != null && (ordinal is! int || ordinal < 0)) {
      throw const FormatException('轨道序号无效');
    }
    if (mode != TrackSelectionMode.selected &&
        (title != null || language != null || ordinal != null)) {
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
      ordinal: ordinal as int?,
      origin: origin,
    );
  }

  Map<String, Object?> toJson() => {
    'mode': mode.name,
    if (title != null) 'title': title,
    if (language != null) 'language': language,
    if (ordinal != null) 'ordinal': ordinal,
    if (origin != TrackSelectionOrigin.embedded) 'origin': origin.name,
  };

  bool get hasSemanticIdentity =>
      _normalized(title) != null || _normalized(language) != null;

  bool get hasIdentity => hasSemanticIdentity || ordinal != null;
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

List<TrackInfo> _realTracks(List<TrackInfo> tracks) => tracks
    .where((track) => track.id != 'auto' && track.id != 'no')
    .toList(growable: false);

TrackInfo? matchTrackPreference(
  TrackSelectionIntent intent,
  List<TrackInfo> tracks,
) {
  if (intent.mode != TrackSelectionMode.selected || !intent.hasIdentity) {
    return null;
  }

  final realTracks = _realTracks(tracks);
  if (realTracks.isEmpty) return null;

  if (intent.hasSemanticIdentity) {
    final title = _normalized(intent.title);
    final language = _normalized(intent.language);
    final candidates = realTracks
        .where((track) {
          final titleMatches = title == null || _normalized(track.title) == title;
          final languageMatches =
              language == null || _normalized(track.language) == language;
          return titleMatches && languageMatches;
        })
        .toList(growable: false);
    if (candidates.length == 1) return candidates.single;
    if (candidates.length > 1) {
      final exact = candidates
          .where(
            (track) =>
                _normalized(track.title) == title &&
                _normalized(track.language) == language,
          )
          .toList(growable: false);
      if (exact.length == 1) return exact.single;
      final ordinal = intent.ordinal;
      if (ordinal != null && ordinal < realTracks.length) {
        final atOrdinal = realTracks[ordinal];
        if (candidates.contains(atOrdinal)) return atOrdinal;
      }
    }
    return null;
  }

  final ordinal = intent.ordinal;
  if (ordinal == null || ordinal >= realTracks.length) return null;
  final candidate = realTracks[ordinal];
  if (_normalized(candidate.title) != null ||
      _normalized(candidate.language) != null) {
    return null;
  }
  return candidate;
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

/// Older sessions can carry an opaque preference key with no source name.
String? trackPreferenceSource(String? key) {
  if (key == null) return null;
  try {
    final parts = jsonDecode(key);
    if (parts is List && parts.length == 3 &&
        parts.every((part) => part is String && part.trim().isNotEmpty)) {
      return parts.last as String;
    }
  } on FormatException {
    return null;
  }
  return null;
}
