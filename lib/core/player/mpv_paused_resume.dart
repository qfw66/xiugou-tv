part of 'mpv_player_engine.dart';

final class _PausedResumeOpen {
  _PausedResumeOpen(this.spec, this.position, this.duration);
  final MediaPlaySpec spec;
  final Duration position;
  final Duration duration;
  bool failed = false;
}

extension _MpvPausedResume on MpvPlayerEngine {
  bool _canMonitorPausedVod(MediaPlaySpec? spec) {
    if (spec == null || spec.isLive || !_acceptMediaEvents ||
        _awaitingOpenPosition || _hasPendingSeek ||
        _duration <= Duration.zero || _position >= _duration) return false;
    final uri = Uri.tryParse(spec.url);
    return uri != null && (uri.isScheme('http') || uri.isScheme('https'));
  }

  void _clearPausedResume() {
    _pausedResume.cancel();
    _pausedTransportError = null;
    _resumeEarlyEof = false;
    _resumeOpen = null;
    _resumeOpenDeadline?.cancel();
    _resumeOpenDeadline = null;
  }

  bool _isPausedTransportError(String error) =>
      isExpiredPlaybackUrl(error) ||
      RegExp(r'\b(?:HTTP error|status(?: code)?)\s*[:=]?\s*(?:502|503|504)\b',
          caseSensitive: false).hasMatch(error) ||
      classifyPlaybackFailure(error).kind == PlaybackFailureKind.transient;

  bool _deferPausedTransportError(MediaPlaySpec spec, String error) {
    if (!_pauseIntent || !_pausedResume.wasPausedLongEnough ||
        !_canMonitorPausedVod(spec) || !_isPausedTransportError(error)) return false;
    // A cache filled during pause can outlive its original HTTP connection.
    if (!isExpiredPlaybackUrl(_pausedTransportError ?? '')) {
      _pausedTransportError = error;
    }
    _updateStatus(PlaybackStatus.paused);
    return true;
  }

  bool _deferPrematureResumeEof() {
    final spec = _currentSpec;
    if (!_canMonitorPausedVod(spec) ||
        _duration - _position <= const Duration(seconds: 3) ||
        (!_pauseIntent && !_pausedResume.isArmed)) return false;
    _resumeEarlyEof = true;
    if (_pauseIntent) _updateStatus(PlaybackStatus.paused);
    return true;
  }

  void _armPausedResume(MediaPlaySpec spec) {
    final epoch = _sessionEpoch;
    final open = _openEpoch;
    _pausedResume.arm(
      position: _position,
      buffer: _buffer,
      knownFailure: _pausedTransportError != null || _resumeEarlyEof,
      isCurrent: () => _isCurrentSession(epoch) && open == _openEpoch &&
          identical(_currentSpec, spec) && !_pauseIntent &&
          _status != PlaybackStatus.completed && _status != PlaybackStatus.error &&
          _canMonitorPausedVod(spec),
      hasTransportStall: () => _nativeBuffering || _resumeEarlyEof ||
          _pausedTransportError != null,
      onStall: () => unawaited(_recoverPausedResume(spec)),
    );
  }

  Future<void> _recoverPausedResume(MediaPlaySpec spec) async {
    if (_pauseIntent || !_canMonitorPausedVod(spec) ||
        !identical(_currentSpec, spec) || _resumeOpen != null) return;
    _pausedResume.cancel();
    final recovery = _resumeOpen = _PausedResumeOpen(spec, _position, _duration);
    final reported = _pausedTransportError;
    _pausedTransportError = null;
    _resumeEarlyEof = false;
    cancelNextEpisodePreload();
    if (identical(_softRetrySpec, spec) ||
        (reported != null && isExpiredPlaybackUrl(reported))) {
      _failPausedResume(recovery, reported ?? '暂停后媒体连接未恢复');
      return;
    }
    _softRetrySpec = spec;
    _recentLogs.add('[resume] 长暂停后播放停滞，从原位置重开一次');
    _resumeOpenDeadline = Timer(const Duration(seconds: 15), () {
      if (identical(_resumeOpen, recovery)) {
        _failPausedResume(recovery, '暂停后媒体连接未恢复');
      }
    });
    final epoch = _sessionEpoch;
    try {
      await _open(spec, resumePosition: recovery.position, sessionEpoch: epoch);
    } catch (_) {
      if (_isCurrentSession(epoch) && identical(_resumeOpen, recovery)) {
        _failPausedResume(recovery, '暂停后媒体连接未恢复');
      }
    }
  }

  void _failPausedResume(_PausedResumeOpen recovery, String error) {
    if (_disposed || !identical(_resumeOpen, recovery)) return;
    _resumeOpenDeadline?.cancel();
    _resumeOpenDeadline = null;
    _cancelErrorConfirm();
    // Ignore events from the old open as soon as it no longer owns the clock.
    _openEpoch++;
    _clearCacheEvidence();
    _openingMedia = false;
    _awaitingOpenPosition = false;
    recovery.failed = true;
    _position = recovery.position;
    _duration = recovery.duration;
    _positionController.add(_position);
    _durationController.add(_duration);
    if (_pauseIntent) {
      _pausedTransportError = error;
      _updateStatus(PlaybackStatus.paused);
      return;
    }
    _currentError = error;
    _errorController.add(error);
    _updateStatus(PlaybackStatus.error);
  }
}
