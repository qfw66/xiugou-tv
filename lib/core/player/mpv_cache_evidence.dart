part of 'mpv_player_engine.dart';

@visibleForTesting
List<PlaybackCacheRange> parseMpvCacheRanges(String? raw, Duration duration) =>
    _cacheRangesFromState(_decodeCacheState(raw), duration);

Map<String, dynamic>? _decodeCacheState(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final state = jsonDecode(raw);
    return state is Map<String, dynamic> ? state : null;
  } on FormatException {
    return null;
  }
}

List<PlaybackCacheRange> _cacheRangesFromState(Map<String, dynamic>? state, Duration duration) {
  if (duration <= Duration.zero || state == null || state['seekable-ranges'] is! List) {
    return const [];
  }
  final ranges = <PlaybackCacheRange>[];
  for (final entry in state['seekable-ranges'] as List) {
    if (entry is! Map) continue;
    final start = entry['start'];
    final end = entry['end'];
    if (start is! num || end is! num ||
        !start.isFinite || !end.isFinite || end <= start) {
      continue;
    }
    final length = duration.inMicroseconds;
    Duration timestamp(num seconds) => Duration(microseconds:
        (seconds * Duration.microsecondsPerSecond).clamp(0, length).round());
    ranges.add(PlaybackCacheRange(start: timestamp(start), end: timestamp(end)));
  }
  return List.unmodifiable(visiblePlaybackCacheRanges(ranges, duration: duration));
}

extension _MpvCacheEvidence on MpvPlayerEngine {
  bool get _canObserveCache => _nativeCreated && _acceptMediaEvents &&
      !_awaitingOpenPosition && !_hasPendingSeek && _openedMediaUri != null &&
      _currentSpec?.isLive == false && _status != PlaybackStatus.completed &&
      _status != PlaybackStatus.error;

  bool get _preloadHasReserve {
    final cachedUntil = contiguousPlaybackCacheEnd(_cacheRanges,
        position: _position, duration: _duration);
    return cachedUntil != null && hasPreloadBufferReserve(
        position: _position, duration: _duration, cachedUntil: cachedUntil,
        cacheSecs: playbackSettings.cacheSecs);
  }

  bool get _preserveReadyPreloadAtVodTail {
    final warm = _episodePreload;
    final remaining = _duration - _position;
    final horizon = Duration(seconds: playbackSettings.cacheSecs.clamp(5, 10));
    return warm != null && warm.ready && _currentSpec?.isLive == false &&
        _sawVodProgress && !_awaitingOpenPosition && !_hasPendingSeek &&
        _duration > Duration.zero && remaining > Duration.zero &&
        remaining <= horizon &&
        (_status == PlaybackStatus.playing ||
            _status == PlaybackStatus.buffering ||
            _status == PlaybackStatus.paused);
  }

  void _cancelPreloadWithoutReserve() {
    final finishingVod = _status == PlaybackStatus.completed ||
        _preserveReadyPreloadAtVodTail;
    if (_episodePreload?.ready == true &&
        _currentSpec?.isLive == false && finishingVod) {
      return;
    }
    if (_episodePreload != null && !canPreloadNextEpisode) {
      cancelNextEpisodePreload();
    }
  }

  void _clearCacheEvidence() {
    _pauseCache?.close();
    _pauseCache = null;
    reportVodCacheSample(null);
    _cacheEpoch++;
    _cachePoll?.cancel();
    _cachePoll = null;
    final observation = _cacheObservation;
    if (observation?.appliedBudget case final applied?) _cacheBudget = applied;
    _cacheObservation = null;
    observation?.close();
    _publishCacheRanges(const []);
  }

  void _publishCacheRanges(List<PlaybackCacheRange> next) {
    if (listEquals(
        _cacheRanges.map((r) => (r.start, r.end)).toList(),
        next.map((r) => (r.start, r.end)).toList())) return;
    _cacheRanges = next;
    _cacheRangesController.add(next);
    _cancelPreloadWithoutReserve();
  }

  void _startCacheEvidence() {
    if (!_canObserveCache || _cacheAttemptEpoch == _cacheEpoch) return;
    final player = _player;
    if (player.platform is! NativePlayer) return;
    final epoch = _cacheAttemptEpoch = _cacheEpoch;
    final identity = decodeSessionIdentity;
    final expected = _openedMediaUri!;
    bool current() => _canObserveCache && _cacheEpoch == epoch &&
        identity == decodeSessionIdentity && _openedMediaUri == expected &&
        identical(_player, player);
    unawaited(() async {
      try {
        final handle = await player.handle;
        if (!current()) {
          if (_cacheAttemptEpoch == epoch) _cacheAttemptEpoch = null;
          return;
        }
        final observation = _cacheObservation = MpvNativeObservation(handle);
        observation.appliedBudget = _cacheBudget;
        final clock = Stopwatch()..start();
        void poll(Timer timer) {
          if (!current()) {
            if (_cacheEpoch == epoch) _clearCacheEvidence();
            return;
          }
          final sample = observation.read();
          final path = sample['path'];
          if (path == null || !MpvPlayerEngine._sameSnapshotMediaPath(expected, path)
              || sample['seeking'] != 'no') {
            _pauseCache?.close();
            reportVodCacheSample(null);
            _publishCacheRanges(const []);
            return;
          }
          final seconds = double.tryParse(sample['duration'] ?? '');
          final duration = seconds != null && seconds.isFinite && seconds > 0 && seconds < 1e9
              ? Duration(microseconds: (seconds * Duration.microsecondsPerSecond).round())
              : Duration.zero;
          final state = _decodeCacheState(sample['demuxer-cache-state']);
          _publishCacheRanges(_cacheRangesFromState(state, duration));
          if (!current()) return;
          final fileSize = int.tryParse(sample['file-size'] ?? '');
          final paused = sample['paused-for-cache'];
          _pauseCache?.update(state, seconds: playbackSettings.cacheSecs,
              size: fileSize, duration: duration);
          reportVodCacheSample(!_pauseIntent && fileSize != null &&
                  (paused == 'yes' || paused == 'no')
              ? (elapsed: clock.elapsed, fileSize: fileSize, pausedForCache: paused == 'yes',
                  aheadSeconds: double.tryParse(sample['demuxer-cache-duration'] ?? ''))
              : null);
          observation.updateBudget(vodCacheByteBudget(cacheSecs: playbackSettings.cacheSecs,
              fileSize: fileSize, duration: duration));
        }
        _cachePoll = Timer.periodic(const Duration(milliseconds: 250), poll);
      } catch (_) {
        // A backend without observable properties publishes no cache evidence.
      }
    }());
  }
}
