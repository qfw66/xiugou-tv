import 'dart:async';

/// A confirmed, contiguous cached interval on the absolute media timeline.
///
/// An endpoint alone (for example media_kit's buffer) is not an interval.
class PlaybackCacheRange {
  const PlaybackCacheRange({required this.start, required this.end});

  final Duration start;
  final Duration end;
}

/// Optional cache evidence for the current media and backend.
///
/// Empty means unknown or no cached data. Implementations must clear evidence
/// on media changes, refresh, seek and backend handoff, and discard samples
/// from an earlier load. Only backend-reported intervals belong here.
abstract interface class PlaybackCacheRanges {
  /// The current snapshot, including synchronous invalidation on transitions.
  List<PlaybackCacheRange> get cachedRanges;

  /// Broadcast changes so the timeline and the mini track can both listen.
  Stream<List<PlaybackCacheRange>> get cachedRangesStream;
}

/// One poll of the current VOD. [elapsed] is monotonic within an observation.
/// [aheadSeconds] is mpv's current demuxer reserve, independent of seekable ranges.
typedef VodCacheSample = ({
  Duration elapsed,
  int fileSize,
  bool pausedForCache,
  double? aheadSeconds,
});

/// Per-engine side channel from the cache observer to an armed line controller.
/// Engines without a native observer never publish. Null breaks continuity
/// (seek, explicit pause, media change, or unavailable native evidence).
extension VodCacheSamples on PlaybackCacheRanges {
  static final _streams = Expando<StreamController<VodCacheSample?>>();

  Stream<VodCacheSample?> get vodCacheSamples =>
      (_streams[this] ??= StreamController<VodCacheSample?>.broadcast(sync: true)).stream;

  void reportVodCacheSample(VodCacheSample? sample) => _streams[this]?.add(sample);
}

/// Clip, sort and merge confirmed intervals without bridging uncached gaps.
List<PlaybackCacheRange> visiblePlaybackCacheRanges(
  Iterable<PlaybackCacheRange> ranges, {
  required Duration duration,
  bool completed = false,
}) {
  final durationUs = duration.inMicroseconds;
  if (durationUs <= 0 || completed) return const [];
  final clipped = <PlaybackCacheRange>[];
  for (final range in ranges) {
    final start = range.start.inMicroseconds.clamp(0, durationUs);
    final end = range.end.inMicroseconds.clamp(0, durationUs);
    if (end > start) {
      clipped.add(
        PlaybackCacheRange(
          start: Duration(microseconds: start),
          end: Duration(microseconds: end),
        ),
      );
    }
  }
  clipped.sort((a, b) => a.start.compareTo(b.start));
  final merged = <PlaybackCacheRange>[];
  for (final range in clipped) {
    if (merged.isNotEmpty && range.start <= merged.last.end) {
      final previous = merged.removeLast();
      merged.add(
        PlaybackCacheRange(
          start: previous.start,
          end: previous.end > range.end ? previous.end : range.end,
        ),
      );
    } else {
      merged.add(range);
    }
  }
  return merged;
}

/// The ordinary slider can represent only cache connected to the playhead.
/// A separate interval farther ahead must not fill the gap between them.
Duration? contiguousPlaybackCacheEnd(
  Iterable<PlaybackCacheRange> ranges, {
  required Duration position,
  required Duration duration,
  bool completed = false,
}) {
  if (position < Duration.zero) return null;
  for (final range in visiblePlaybackCacheRanges(
    ranges,
    duration: duration,
    completed: completed,
  )) {
    if (range.start <= position && range.end > position) return range.end;
  }
  return null;
}
