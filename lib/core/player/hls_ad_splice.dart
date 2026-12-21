part of 'hls_ad_analysis.dart';

/// Keep the EXTINF report intact. In the programme each removed insert is a
/// point; every original programme URI and its duration remain in order.
class HlsAdSplice {
  const HlsAdSplice._(this.playlist, this.duration, this.cuts, this._replays);

  final String playlist;
  final Duration duration;
  final List<({Duration at, Duration length})> cuts;
  final List<String> _replays;
  String replay(int index) => _replays[index];
}

typedef HlsThumbnailSegment = ({Uri uri, Duration start, Duration length});

/// Only independent, same-origin, plain TS resources can be opened alone.
class HlsThumbnailIndex {
  HlsThumbnailIndex._(List<_PlaylistBlock> blocks) {
    var start = Duration.zero;
    for (var n = 0; n < blocks.length; n += 2) {
      final block = blocks[n];
      for (var j = 0; j < block.segments.length; j++) {
        final length = block.segmentDurations[j];
        _segments.add((uri: block.segments[j], start: start, length: length));
        start += length;
      }
    }
  }

  final _segments = <HlsThumbnailSegment>[];

  HlsThumbnailSegment? at(Duration position) {
    var low = 0, high = _segments.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      final segment = _segments[mid];
      if (position < segment.start) {
        high = mid;
      } else if (position >= segment.start + segment.length) {
        low = mid + 1;
      } else {
        return segment;
      }
    }
    return null;
  }
}

bool _plainTransportStream(
  Uri base,
  List<String> lines,
  List<_PlaylistBlock> blocks,
) {
  if (!{'http', 'https'}.contains(base.scheme) ||
      base.host.isEmpty ||
      base.userInfo.isNotEmpty) {
    return false;
  }
  final header = RegExp(
    r'^#EXT-X-(?:VERSION:\d+|TARGETDURATION:\d+|PLAYLIST-TYPE:VOD|MEDIA-SEQUENCE:\d+)$',
  );
  final cueOut = RegExp(r'^#(?:EXT-X|EXT)-CUE-OUT(?::.*)?$');
  final cueContinuation = RegExp(r'^#(?:EXT-X|EXT)-CUE-OUT-CONT:.+$');
  for (final raw in lines) {
    final line = raw.trim();
    final cue =
        line == '#EXT-X-CUE-IN' ||
        line == '#EXT-CUE-IN' ||
        cueOut.hasMatch(line) ||
        cueContinuation.hasMatch(line);
    if (!line.startsWith('#') ||
        line.startsWith('#EXTINF:') ||
        line == '#EXTM3U' ||
        line == '#EXT-X-DISCONTINUITY' ||
        line == '#EXT-X-ENDLIST' ||
        cue ||
        header.hasMatch(line)) {
      continue;
    }
    return false;
  }
  return blocks.every(
    (block) => block.segments.every(
      (uri) =>
          {'http', 'https'}.contains(uri.scheme) &&
          uri.host.isNotEmpty &&
          uri.origin == base.origin &&
          uri.userInfo.isEmpty &&
          !uri.hasFragment &&
          uri.path.endsWith('.ts'),
    ),
  );
}

HlsAdSplice? _splicePlaylist(
  List<_PlaylistBlock> blocks,
  List<HlsAdInterval> intervals,
  Duration duration,
) {
  if (intervals.isEmpty ||
      blocks.length != 2 * intervals.length + 1 ||
      !intervals.every((i) => i.spliceable)) {
    return null;
  }
  final occurrences = <Uri, int>{};
  for (final block in blocks) {
    for (final uri in block.segments) {
      occurrences.update(uri, (count) => count + 1, ifAbsent: () => 1);
    }
  }
  final body = StringBuffer();
  final replays = <String>[];
  final cuts = <({Duration at, Duration length})>[];
  var removed = Duration.zero;
  var longest = Duration.zero;
  for (var n = 0; n < blocks.length; n++) {
    final block = blocks[n];
    if (n.isOdd) {
      final interval = intervals[n ~/ 2];
      if (interval.start != block.start || interval.end != block.end) {
        return null;
      }
      if (!interval.inserted &&
          block.segments.any((uri) => occurrences[uri] != 1)) {
        return null;
      }
      final length = block.end - block.start;
      cuts.add((at: block.start - removed, length: length));
      removed += length;
    }
    final output = n.isOdd ? StringBuffer() : body;
    for (var j = 0; j < block.segments.length; j++) {
      final length = block.segmentDurations[j];
      if (length > longest) longest = length;
      final seconds = length.inMicroseconds / Duration.microsecondsPerSecond;
      output.writeln('#EXTINF:${seconds.toStringAsFixed(6)},');
      output.writeln(block.segments[j]);
      if (output.length > 1024 * 1024) return null;
    }
    if (n.isOdd) replays.add(output.toString());
  }
  final target = (longest.inMicroseconds + 999999) ~/ 1000000;
  String document(Object segments) =>
      '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:$target\n'
      '#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-MEDIA-SEQUENCE:0\n$segments#EXT-X-ENDLIST\n';
  return HlsAdSplice._(
    document(body),
    duration - removed,
    List.unmodifiable(cuts),
    List.unmodifiable(replays.map(document)),
  );
}
