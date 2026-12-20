part of 'mpv_player_engine.dart';

extension _MpvHlsPlayback on MpvPlayerEngine {
  void _retirePlaylist() {
    final old = _hlsFile;
    _hlsFile = null;
    if (old != null) unawaited(old.close());
  }

  void _resumeHlsModeChange() {
    if (_hasPendingSeek || _openingMedia || _awaitingOpenPosition) return;
    // Leave the position callback before starting another media open.
    scheduleMicrotask(() {
      if (!_disposed && _hlsRefreshPending) {
        unawaited(
          _applyPendingHlsMode().catchError((Object _) {
            _recentLogs.add('[hls] 广告模式切换未完成');
          }),
        );
      }
    });
  }

  Future<void> _applyPendingHlsMode() async {
    final spec = _currentSpec;
    if (!_hlsRefreshPending ||
        spec == null ||
        !_acceptMediaEvents ||
        _awaitingOpenPosition ||
        _hasPendingSeek) {
      return;
    }
    final wasFiltered = _hlsFile != null;
    _hlsRefreshPending = false;
    final identity = decodeSessionIdentity;
    final settings = playbackSettings;
    final seek = _seekRecovery.value.generation;
    bool current() =>
        !_disposed &&
        identity == decodeSessionIdentity &&
        identical(spec, _currentSpec) &&
        settings.hlsAdMode == playbackSettings.hlsAdMode &&
        settings.browserHeaders == playbackSettings.browserHeaders &&
        _mpvOwnsPlayback &&
        !_externalPlaybackPaused &&
        !_openingMedia;
    final plan = await hlsAds.prepareSplice();
    if (!current()) return;
    if (_hasPendingSeek || seek != _seekRecovery.value.generation) {
      _hlsRefreshPending = true;
      _resumeHlsModeChange();
      return;
    }
    if (!wasFiltered && plan == null) return;
    final audio = _player.state.track.audio;
    // mpv exposes programme PTS on both sides of this type of insert.
    // EXTINF offsets describe playlist indices, not the decoded resume time.
    final position = _position;
    cancelNextEpisodePreload();
    await _open(spec, resumePosition: position, sessionEpoch: identity.$1);
    if (_isCurrentSession(identity.$1) &&
        _openEpoch == identity.$2 + 1 &&
        _mpvOwnsPlayback &&
        !_externalPlaybackPaused &&
        audio.id != 'auto') {
      await _player.setAudioTrack(audio);
    }
  }

  Future<Media?> _prepareHlsMedia(
    MediaPlaySpec spec,
    Duration? resume,
    int session,
    int open, {
    String? preparedUrl,
  }) async {
    bool active() =>
        _isCurrentSession(session) &&
        _openEpoch == open &&
        identical(_currentSpec, spec) &&
        _mpvOwnsPlayback &&
        !_externalPlaybackPaused;
    final plan = await hlsAds.prepareSplice();
    if (!active()) return null;
    Media original() => _mpvMedia(
      spec,
      browserHeaders: playbackSettings.browserHeaders,
      resumePosition: resume,
      preparedUrl: preparedUrl,
    );
    if (plan == null) return original();
    HlsPlaybackFile file;
    try {
      file = await HlsPlaybackFile.create(plan.playlist);
    } on FileSystemException {
      return active() ? original() : null;
    }
    if (!active() ||
        playbackSettings.hlsAdMode != HlsAdMode.autoSkip ||
        !identical(hlsAds.report?.splice, plan)) {
      await file.close();
      return active() ? original() : null;
    }
    final media = original();
    _hlsFile = file;
    hlsAds.useSplice(plan);
    return Media(file.path, httpHeaders: media.httpHeaders, start: media.start);
  }

  Future<void> _seekAdInterval(Duration target) async {
    final session = _sessionEpoch, open = _openEpoch;
    final route = _route;
    bool current() =>
        _isCurrentSession(session) &&
        _openEpoch == open &&
        identical(route, _route) &&
        !_externalPlaybackPaused;
    final watch = Stopwatch()..start();
    final request = _mpvOwnsPlayback
        ? _seekTo(target, originalPosition: _position)
        : _embeddedSeek(target);
    final generation = _seekRecovery.value.generation;
    await request;
    while (current() && watch.elapsed < _seekRecovery.timeout) {
      final state = _seekRecovery.value;
      // The recovery controller advances the generation on settlement.
      if (state.isRecoverable || state.generation > generation + 1) break;
      if (!_hasPendingSeek &&
          _position >= target &&
          _position - target <= _seekRecovery.targetTolerance) {
        if (route != null) return;
        if (state.generation == generation + 1 &&
            await _adMediaProperty('seeking') == 'no' &&
            await _adMediaProperty('paused-for-cache') == 'no' &&
            current() &&
            identical(state, _seekRecovery.value)) {
          return;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    throw StateError('HLS seek was cancelled or did not settle');
  }
}
