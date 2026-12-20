part of 'mpv_player_engine.dart';

extension _MpvTimelineThumbnail on MpvPlayerEngine {
  void _clearTimelineThumbnail() {
    _timelineThumbnailSource.value = null;
  }

  void _refreshTimelineThumbnail() {
    final media = _timelineMedia;
    if (media != null) {
      unawaited(_publishTimelineThumbnail(media, _sessionEpoch, _openEpoch));
    }
  }

  Future<void> _publishTimelineThumbnail(
    Media media,
    int session,
    int open,
  ) async {
    final platform = _player.platform;
    bool current() =>
        !_disposed &&
        session == _sessionEpoch &&
        open == _openEpoch &&
        _mpvOwnsPlayback &&
        !_externalPlaybackPaused &&
        _currentSpec?.isLive == false &&
        _openedMediaUri == media.uri;
    if (platform is! NativePlayer || !current()) return;
    try {
      final path = await platform.getProperty('path');
      if (!current() ||
          path.isEmpty ||
          path != media.uri && Media(path).uri != media.uri) {
        return;
      }
      final proxy = await platform.getProperty('http-proxy');
      if (!current()) return;
      final lavf = await platform.getProperty('stream-lavf-o');
      if (!current()) return;
      final curl = await platform.getProperty('curl-enabled');
      if (!current()) return;
      final report = hlsAds.report;
      // A rejected splice leaves the original manifest on its own clock.
      final indexed = report != null && identical(report.splice, hlsAds.activeSplice) &&
          (report.splice == null || _hlsFile != null);
      _timelineThumbnailSource.value = TimelineThumbnailSource(
        sessionKey: (session, open),
        url: media.uri,
        httpHeaders: media.httpHeaders ?? const {},
        httpProxy: proxy,
        streamLavfOptions: lavf,
        curlEnabled: curl != 'no',
        convertedDash: _dashInput?.uri.toString() == media.uri,
        segments: indexed ? report.thumbnails : null,
      );
    } catch (_) {
      // Missing transport evidence keeps the time-only preview available.
    }
  }
}
