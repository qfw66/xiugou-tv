part of 'mpv_player_engine.dart';

extension _MpvTrackPreferences on MpvPlayerEngine {
  Future<void> _loadTrackPreferences(MediaPlaySpec spec, int session) async {
    _trackSelectionPreferences = null;
    _restoredTrackTypes.clear();
    final choice = ++_trackPreferenceChoiceRevision;
    final key = spec.isLive ? null : spec.trackPreferenceKey;
    if (key == null) return;
    try {
      final preferences = await _trackPreferenceStore.read(key);
      if (_isCurrentSession(session) &&
          choice == _trackPreferenceChoiceRevision &&
          identical(spec, _currentSpec)) {
        _trackSelectionPreferences = preferences;
      }
    } catch (_) {
      if (_isCurrentSession(session) &&
          choice == _trackPreferenceChoiceRevision &&
          identical(spec, _currentSpec)) {
        _recentLogs.add('[track-preference] 无法读取轨道偏好，保留默认选择');
      }
    }
  }

  Future<void> _restoreTrackPreferences() async {
    final running = _restoringTrackPreferences;
    if (running != null) {
      _restoreTrackPreferencesAgain = true;
      await running;
      return;
    }
    final work = _restoreTrackPreferencesOnce();
    late final Future<void> tracked;
    tracked = work.whenComplete(() {
      if (!identical(_restoringTrackPreferences, tracked)) return;
      _restoringTrackPreferences = null;
      if (_restoreTrackPreferencesAgain && !_disposed) {
        _restoreTrackPreferencesAgain = false;
        unawaited(_restoreTrackPreferences());
      }
    });
    _restoringTrackPreferences = tracked;
    await tracked;
  }

  Future<void> _restoreTrackPreferencesOnce() async {
    final spec = _currentSpec;
    final preferences = _trackSelectionPreferences;
    final key = spec?.trackPreferenceKey;
    if (spec == null ||
        spec.isLive ||
        key == null ||
        preferences == null ||
        !_mpvOwnsPlayback ||
        !_acceptMediaEvents) {
      return;
    }

    final session = _sessionEpoch;
    final open = _openEpoch;
    final choice = _trackPreferenceChoiceRevision;
    final player = _player;
    bool current() =>
        !_disposed &&
        _isCurrentSession(session) &&
        open == _openEpoch &&
        identical(player, _player) &&
        identical(spec, _currentSpec) &&
        spec.trackPreferenceKey == key &&
        choice == _trackPreferenceChoiceRevision &&
        _mpvOwnsPlayback &&
        _acceptMediaEvents;

    final platform = player.platform;
    if (platform is NativePlayer) {
      final path = await platform.getProperty('path');
      final expected = _openedMediaUri;
      if (!current() ||
          expected == null ||
          !MpvPlayerEngine._sameSnapshotMediaPath(expected, path)) {
        return;
      }
    }

    Future<void> restoreNativeTrack(
      TrackType type,
      List<TrackInfo> tracks,
      Future<void> Function(TrackInfo) select,
      void Function(String) publishSelection,
    ) async {
      // media_kit 尚未探测出真实轨道时，tracks.audio 仍含 auto/no 占位项；
      // 必须等真实轨道到达后再尝试恢复，避免提前锁死并回退到 auto。
      final realTracks = tracks
          .where((track) => track.id != 'auto' && track.id != 'no')
          .toList(growable: false);
      if (_restoredTrackTypes.contains(type) || realTracks.isEmpty) return;
      final intent = preferences.forType(type);
      _restoredTrackTypes.add(type);
      if (intent == null) return;

      final TrackInfo target;
      if (intent.mode == TrackSelectionMode.disabled) {
        target = TrackInfo(id: 'no', type: type, title: '关闭');
      } else if (intent.mode == TrackSelectionMode.automatic) {
        target = TrackInfo(id: 'auto', type: type, title: '自动选择');
      } else {
        final match = matchTrackPreference(intent, realTracks);
        target = match ?? TrackInfo(id: 'auto', type: type, title: '自动选择');
      }

      try {
        await select(target);
        if (!current()) return;
        publishSelection(target.id);
      } catch (_) {
        if (!current()) return;
        _recentLogs.add('[track-preference] ${type.name}轨恢复失败，回退自动选择');
        if (target.id != 'auto' && target.id != 'no') {
          try {
            final automatic = TrackInfo(id: 'auto', type: type, title: '自动选择');
            await select(automatic);
            if (current()) publishSelection('auto');
          } catch (_) {
            // The engine's built-in default remains the only safe fallback.
          }
        }
      }
    }

    await restoreNativeTrack(
      TrackType.audio,
      _audioTracks,
      (track) async {
        final native = switch (track.id) {
          'no' => AudioTrack.no(),
          'auto' => AudioTrack.auto(),
          _ => player.state.tracks.audio.firstWhere(
            (candidate) => candidate.id == track.id,
          ),
        };
        await player.setAudioTrack(native);
      },
      (selected) {
        _audioTracks = markTrackSelection(_audioTracks, selected);
        _audioTracksController.add(_audioTracks);
      },
    );
    if (!current()) return;

    await restoreNativeTrack(
      TrackType.video,
      _videoTracks,
      (track) async {
        final native = switch (track.id) {
          'no' => VideoTrack.no(),
          'auto' => VideoTrack.auto(),
          _ => player.state.tracks.video.firstWhere(
            (candidate) => candidate.id == track.id,
          ),
        };
        await player.setVideoTrack(native);
      },
      (selected) {
        _videoTracks = markTrackSelection(_videoTracks, selected);
        _videoTracksController.add(_videoTracks);
      },
    );
    if (!current() || _restoredTrackTypes.contains(TrackType.subtitle)) return;

    final intent = preferences.subtitle;
    if (intent == null) {
      _restoredTrackTypes.add(TrackType.subtitle);
      return;
    }

    if (intent.mode == TrackSelectionMode.disabled) {
      _restoredTrackTypes.add(TrackType.subtitle);
      await _selectSubtitleTrack(
        const TrackInfo(id: 'no', type: TrackType.subtitle, title: '关闭'),
        persistPreference: false,
      );
      return;
    }
    if (intent.mode == TrackSelectionMode.automatic) {
      _restoredTrackTypes.add(TrackType.subtitle);
      await _selectSubtitleTrack(
        const TrackInfo(id: 'auto', type: TrackType.subtitle, title: '自动选择'),
        persistPreference: false,
      );
      return;
    }

    if (intent.origin == TrackSelectionOrigin.source &&
        _subtitleSelection?.sourceIndex != null &&
        _subtitleSelection?.sourceName == intent.title) {
      _restoredTrackTypes.add(TrackType.subtitle);
      return;
    }
    final List<TrackInfo> candidates;
    if (intent.origin == TrackSelectionOrigin.source) {
      candidates = spec.subtitles
          .asMap()
          .entries
          .map(
            (entry) => TrackInfo(
              id: 'source:$open:${entry.key}',
              type: TrackType.subtitle,
              title: entry.value.name,
            ),
          )
          .toList(growable: false);
    } else {
      candidates = player.state.tracks.subtitle
          .where(
            (track) =>
                track.id != 'auto' &&
                track.id != 'no' &&
                !track.data &&
                !track.uri,
          )
          .map(
            (track) => TrackInfo(
              id: track.id,
              type: TrackType.subtitle,
              title: track.title,
              language: track.language,
            ),
          )
          .toList(growable: false);
    }
    // 内嵌字幕轨可能晚于 open() 到达，尚无内嵌轨时不提前锁死。
    if (intent.origin == TrackSelectionOrigin.embedded && candidates.isEmpty) {
      return;
    }
    _restoredTrackTypes.add(TrackType.subtitle);

    final match = matchTrackPreference(intent, candidates);
    if (match != null) {
      try {
        await _selectSubtitleTrack(match, persistPreference: false);
        if (current()) _subtitleAutoFallback = false;
        return;
      } catch (_) {
        if (!current()) return;
        _recentLogs.add('[track-preference] subtitle轨恢复失败，回退自动选择');
      }
    }

    await _selectSubtitleTrack(
      const TrackInfo(id: 'auto', type: TrackType.subtitle, title: '自动选择'),
      persistPreference: false,
    );
    if (current()) _subtitleAutoFallback = true;
  }

  void _saveTrackPreference(
    TrackType type,
    TrackSelectionIntent? intent, {
    required String? key,
    required int session,
    required int open,
    required int choice,
  }) {
    bool current() =>
        !_disposed &&
        key != null &&
        _isCurrentSession(session) &&
        open == _openEpoch &&
        choice == _trackPreferenceChoiceRevision &&
        _currentSpec?.trackPreferenceKey == key &&
        _currentSpec?.isLive == false;
    if (!current()) return;

    if (intent?.mode == TrackSelectionMode.automatic ||
        intent?.mode == TrackSelectionMode.selected &&
            !intent!.hasIdentity) {
      intent = null;
    }
    _restoredTrackTypes.add(type);
    _trackSelectionPreferences =
        (_trackSelectionPreferences ?? const TrackSelectionPreferences())
            .withIntent(type, intent);
    unawaited(
      _trackPreferenceStore.write(key!, type, intent).catchError((Object _) {
        if (current()) _recentLogs.add('[track-preference] 保存轨道偏好失败');
      }),
    );
  }
}
