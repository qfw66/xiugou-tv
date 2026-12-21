import 'dart:async';
import 'dart:math';
import '../api/search_cancel_token.dart';
import '../player/embedded_playback.dart';
import '../player/models/player_state.dart';
import '../player/track_selection_preference.dart';
import 'emby_api.dart';
import 'emby_media.dart';
import 'emby_repository.dart';
export 'emby_reporter.dart';

class EmbyPlayback {
  EmbyPlayback(this.repo, this.incognito, {this.notice});
  final EmbyRepository repo;
  final bool Function() incognito;
  final void Function(String)? notice;
  final _sessions = <String, _Session>{};
  final _random = Random.secure();
  // A detached window may prepare its next episode while the main window opens a film.
  final _preparing = <String?, SearchCancelToken>{};

  void cancelPreparation() => _preparing.remove(null)?.cancel();
  // Only retain public identifiers for retry after a failed or finished stream.
  final _origins =
      <
        String,
        ({
          String key,
          String item,
          String source,
          List<String> sources,
          bool failedDirect,
          List<String> episodes,
          EmbyIntroSeries? series,
        })
      >{};

  // Completion can remove the relay before the viewer leaves the player.
  // Keep the exact episode identity, independent of the series subtitle key.
  ({String account, String item})? snapshotOwner(String id) {
    final origin = _origins[id];
    final account = repo.current;
    if (origin == null ||
        origin.item.isEmpty ||
        account == null ||
        !account.loggedIn ||
        account.key != origin.key ||
        incognito()) {
      return null;
    }
    return (account: origin.key, item: origin.item);
  }

  ({String account, String item, String source})? versionOwner(String id) {
    final origin = _origins[id];
    final account = repo.current;
    if (origin == null ||
        origin.item.isEmpty ||
        origin.source.isEmpty ||
        account == null ||
        !account.loggedIn ||
        account.key != origin.key) {
      return null;
    }
    return (account: origin.key, item: origin.item, source: origin.source);
  }

  // The child can only select an index in the queue built by the parent.
  Future<MediaPlaySpec> episode(String id, int index) async {
    final origin = _origins[id];
    final account = repo.current;
    if (origin == null ||
        account == null ||
        !account.loggedIn ||
        account.key != origin.key ||
        index < 0 ||
        index >= origin.episodes.length ||
        origin.episodes[index] == origin.item) {
      throw const EmbyException('剧集或账号已变更，请重新打开详情。');
    }
    return _withPreparation(account, id, (cancel) async {
      final item = EmbyVideo.fromDetail(
        await _request(
          account,
          cancel,
          (api) => api.detail(origin.episodes[index]),
        ),
        origin.key,
        series: origin.series,
      );
      if (item.offline ||
          item.type != 'Episode' ||
          item.id != origin.episodes[index]) {
        throw const EmbyException('无法读取目标集，请返回详情重试。');
      }
      return _prepare(
        account,
        cancel,
        item,
        item.sources.firstOrNull,
        false,
        episodeIds: origin.episodes,
      );
    });
  }

  Future<MediaPlaySpec> switchVersion(
    String id,
    int index,
    Duration at,
  ) async {
    final origin = _origins[id];
    final account = repo.current;
    if (origin == null ||
        account == null ||
        !account.loggedIn ||
        origin.key != account.key ||
        index < 0 ||
        index >= origin.sources.length ||
        origin.sources[index] == origin.source) {
      throw const EmbyException('版本或账号已变更，请重新打开详情。');
    }
    final targetSourceId = origin.sources[index];
    return _withPreparation(account, id, (cancel) async {
      final item = EmbyVideo.fromDetail(
        await _request(account, cancel, (api) => api.detail(origin.item)),
        origin.key,
        series: origin.series,
      );
      if (item.id != origin.item || item.offline) {
        throw const EmbyException('服务器连接已断开，请返回媒体库重试。');
      }
      final source =
          item.sources.where((s) => s.id == targetSourceId).firstOrNull ??
          EmbySource({'Id': targetSourceId});
      return (await _prepare(
        account,
        cancel,
        item,
        source,
        true,
        episodeIds: origin.episodes,
      )).copyWith(startPosition: at);
    });
  }

  Future<MediaPlaySpec> reopen(String id, Duration at) async {
    final origin = _origins[id];
    final account = repo.current;
    if (origin == null ||
        account == null ||
        !account.loggedIn ||
        origin.key != account.key) {
      throw const EmbyException('账号已切换，请返回媒体库重新播放。');
    }
    return _withPreparation(account, id, (cancel) async {
      final item = EmbyVideo.fromDetail(
        await _request(account, cancel, (api) => api.detail(origin.item)),
        origin.key,
        series: origin.series,
      );
      if (item.id != origin.item || item.offline) {
        throw const EmbyException('服务器连接已断开，请返回媒体库重试。');
      }
      final source = EmbySource({'Id': origin.source});
      if (origin.failedDirect) {
        try {
          return (await _prepare(
            account,
            cancel,
            item,
            source,
            true,
            transcodeOnly: true,
            episodeIds: origin.episodes,
          )).copyWith(startPosition: at);
        } on EmbyException catch (error) {
          if (cancel.isCancelled ||
              error.status == 401 ||
              origin.key != repo.current?.key) {
            rethrow;
          }
          // Servers without transcoding can still issue a fresh direct stream.
        }
      }
      return (await _prepare(
        account,
        cancel,
        item,
        source,
        true,
        episodeIds: origin.episodes,
      )).copyWith(startPosition: at);
    });
  }

  Future<MediaPlaySpec> prepare(
    EmbyVideo video,
    EmbySource? source,
    bool fromStart, {
    bool transcodeOnly = false,
    List<String> episodeIds = const [],
  }) async {
    final account = repo.current;
    if (account == null || !account.loggedIn) {
      throw const EmbyException('请重新登录 Emby。');
    }
    return _withPreparation(
      account,
      null,
      (cancel) => _prepare(
        account,
        cancel,
        video,
        source,
        fromStart,
        transcodeOnly: transcodeOnly,
        episodeIds: episodeIds,
      ),
    );
  }

  void _check(SearchCancelToken cancel, EmbyAccount account) {
    if (repo.current != account) throw const EmbyException('当前账号已切换。');
    if (cancel.isCancelled) throw const EmbyException('Emby 起播已取消。');
  }

  // Preparing a stream must not cancel the repository's concurrent library reads.
  Future<Json> _request(
    EmbyAccount account,
    SearchCancelToken cancel,
    Future<Json> Function(EmbyApi) send,
  ) async {
    _check(cancel, account);
    final api = clientFor(account);
    final detach = cancel.onCancel(api.close);
    try {
      final data = await send(api);
      _check(cancel, account);
      return data;
    } on EmbyException catch (error) {
      _check(cancel, account);
      if (error.status == 401) await repo.expired(account);
      rethrow;
    } finally {
      detach();
      api.close();
    }
  }

  Future<MediaPlaySpec> _withPreparation(
    EmbyAccount account,
    String? owner,
    Future<MediaPlaySpec> Function(SearchCancelToken) open,
  ) async {
    _preparing[owner]?.cancel();
    final cancel = _preparing[owner] = SearchCancelToken();
    void changed() {
      if (repo.current != account) cancel.cancel();
    }

    repo.addListener(changed);
    try {
      return await open(cancel).timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          cancel.cancel();
          throw const EmbyException('Emby 起播准备超时，请检查服务器或更换版本。');
        },
      );
    } finally {
      repo.removeListener(changed);
      if (_preparing[owner] == cancel) _preparing.remove(owner);
    }
  }

  Future<MediaPlaySpec> _prepare(
    EmbyAccount account,
    SearchCancelToken cancel,
    EmbyVideo video,
    EmbySource? source,
    bool fromStart, {
    bool transcodeOnly = false,
    required List<String> episodeIds,
  }) async {
    _check(cancel, account);
    final start = fromStart || !video.hasProgress
        ? Duration.zero
        : video.position;
    Future<List<EmbyMedia>> choices(bool force) async {
      // Request a full VOD timeline. mpv applies the offset once for both HLS and static files.
      final info = await _request(
        account,
        cancel,
        (api) =>
            api.playback(video.id, sourceId: source?.id, transcodeOnly: force),
      );
      return EmbyMedia.options(
        account,
        video,
        info,
        selected: source?.id,
      ).where((m) => !force || m.transcode).toList();
    }

    var options = await choices(transcodeOnly);
    EmbyException? firstFailure, lastFailure;
    final tried = <(String, Uri)>{};
    EmbyMedia? retry;
    for (var attempt = 0; attempt < 2; attempt++) {
      for (final media in options) {
        _check(cancel, account);
        if (!identical(retry, media) &&
            !tried.add((media.source.id, media.url))) {
          continue;
        }
        final id = List.generate(
          16,
          (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        final session = _Session(
          repo,
          account,
          video,
          media,
          incognito,
          notice,
        );
        try {
          final spec = await session.open(id, start, cancel);
          _check(cancel, account);
          _sessions[id] = session;
          _origins[id] = (
            key: account.key,
            item: video.id,
            source: media.source.id,
            sources: List.unmodifiable(video.sources.map((s) => s.id)),
            failedDirect: false,
            episodes: episodeIds,
            series: video.intro?.owner == account.key
                ? video.intro?.series
                : null,
          );
          if (_origins.length > 64) _origins.remove(_origins.keys.first);
          repo.playing.add(account.key);
          return spec;
        } catch (error) {
          await session.dispose();
          _check(cancel, account);
          if (error is EmbyException) rethrow;
          if (error is ProtectedMediaFailure) {
            if (error.status == 401) {
              await repo.expired(account);
              throw const EmbyException(
                'Emby 登录已失效（HTTP 401），请重新登录。',
                status: 401,
              );
            }
            lastFailure = EmbyException(
              '${media.method} 起播失败，${error.message}',
              status: error.status,
            );
            firstFailure ??= lastFailure;
            if (error.timedOut && !media.transcode) retry ??= media;
          }
        }
      }
      if (transcodeOnly || attempt == 1 || options.any((e) => e.transcode)) {
        break;
      }
      try {
        final fallback = await choices(true);
        // Prefer a server-provided alternative; only retry an uncommitted timed-out GET.
        options = fallback.isEmpty && retry != null ? [retry] : fallback;
      } on EmbyException catch (error) {
        if (cancel.isCancelled || error.status == 401 || firstFailure == null) {
          rethrow;
        }
        lastFailure = EmbyException(
          '转码回退失败，${error.message}',
          status: error.status,
        );
        break;
      }
    }
    if (firstFailure != null) {
      final last = lastFailure?.message;
      final extra = last == null || firstFailure.message == last
          ? ''
          : '；$last';
      throw EmbyException(
        'Emby ${firstFailure.message}$extra。请重试或更换版本。',
        status: lastFailure?.status ?? firstFailure.status,
      );
    }
    throw const EmbyException('没有可播放的版本，请检查服务器转码权限或返回详情更换版本。');
  }

  Future<String?> event(String id, Json data) async {
    final session = _sessions[id];
    if (session == null) return null;
    if (data['event'] == 'stop') {
      if (data['failed'] == true) {
        final origin = _origins[id];
        if (origin != null && !session.media.transcode) {
          _origins[id] = (
            key: origin.key,
            item: origin.item,
            source: origin.source,
            sources: origin.sources,
            failedDirect: true,
            episodes: origin.episodes,
            series: origin.series,
          );
        }
        final failure = session.relay?.failure;
        unawaited(end(id, data));
        if (failure?.status == 401) await repo.expired(session.account);
        return failure?.message ?? '已确认文件头，播放器未能继续解码。请刷新或更换版本。';
      }
      await end(id, data);
    } else {
      session.accept(data);
    }
    return null;
  }

  final _ending = <Future<void>>{};
  Future<void> end(String id, [Json? data]) async {
    _preparing.remove(id)?.cancel();
    final session = _sessions.remove(id);
    if (session == null) return;
    final close = session.finish(data);
    _ending.add(close);
    try {
      await close;
    } finally {
      _ending.remove(close);
      final key = session.account.key;
      if (!_sessions.values.any((s) => s.account.key == key)) {
        repo.playing.remove(key);
      }
      if (repo.current?.key == key) repo.refreshed();
    }
  }

  Future<void> shutdown() async {
    for (final token in _preparing.values.toList()) {
      token.cancel();
    }
    _preparing.clear();
    _origins.clear();
    final jobs = [
      ..._ending,
      for (final id in _sessions.keys.toList()) end(id),
    ];
    try {
      await Future.wait(jobs).timeout(const Duration(seconds: 3));
    } catch (_) {
      /* exit must not wait on an offline server */
    }
  }
}

class _Session {
  _Session(
    this.repo,
    this.account,
    this.video,
    this.media,
    this.incognito,
    this.notice,
  ) : api = clientFor(account);
  final EmbyRepository repo;
  final EmbyAccount account;
  final EmbyVideo video;
  final EmbyMedia media;
  final EmbyApi api;
  final bool Function() incognito;
  final void Function(String)? notice;
  ProtectedVideoRelay? relay;
  final subtitles = EmbySubtitles();
  Future<MediaPlaySpec> open(
    String id,
    Duration start,
    SearchCancelToken cancel,
  ) async {
    final headers = {...api.headers, ...media.headers, 'Accept': '*/*'};
    final input = relay = await ProtectedVideoRelay.open(
      media.url,
      headers,
      container: media.transcode ? 'mp4' : media.source.container,
      hls: media.hls,
      cancel: cancel,
    );
    final subs = await subtitles.open(media, video, account, headers, id);
    final qualities = _embyVersionQualities(video.sources);
    final selectedIndex = qualities.isEmpty
        ? 0
        : max(0, video.sources.indexWhere((s) => s.id == media.source.id));
    return MediaPlaySpec.vod(
      url: input.uri.toString(),
      title: video.displayTitle,
      embyId: id,
      introMedia: !incognito() && video.intro?.owner == account.key
          ? video.intro?.media
          : null,
      startPosition: start,
      qualities: qualities,
      qualityIndex: selectedIndex,
      subtitles: subs,
      modeDetail: 'Emby · ${media.method}',
      subtitleGroupKey:
          'emby:${account.key}:${video.seriesId.isEmpty ? video.id : video.seriesId}',
      trackPreferenceKey: trackPreferenceKey(
        siteIdentity: 'emby:${account.key}',
        vodId: video.seriesId.isEmpty ? video.id : video.seriesId,
        sourceName: 'Emby',
      ),
    );
  }

  bool started = false, expired = false, closed = false, _warning = false;
  Json? latest, pending;
  Future<void>? sending;
  DateTime? retryAfter;
  int? _index(String type, String id) {
    if (id == 'no') return -1;
    if (id.startsWith('source:')) {
      final index = int.tryParse(id.split(':').last);
      return index != null && index >= 0
          ? subtitles.indices.elementAtOrNull(index)
          : null;
    }
    final position = int.tryParse(id);
    if (position == null || position < 1) return null;
    final track = media.source.streams
        .where((s) => s['Type'] == type && s['IsExternal'] != true)
        .elementAtOrNull(position - 1);
    return track == null ? null : numberOf(track['Index']);
  }

  Json body(Json data) => {
    'ItemId': video.id,
    'MediaSourceId': media.source.id,
    'PlaySessionId': media.sessionId,
    'PlayMethod': media.method,
    'PositionTicks': numberOf(data['at']),
    'CanSeek': true,
    'IsPaused': data['paused'] == true,
    'IsMuted': data['volume'] == 0,
    'PlaybackRate': data['rate'],
    'VolumeLevel': data['volume'],
    if (_index('Audio', textOf(data['audio'])) case final audio?)
      'AudioStreamIndex': audio,
    if (_index('Subtitle', textOf(data['subtitle'])) case final sub?)
      'SubtitleStreamIndex': sub,
    if (data['failed'] == true) 'Failed': true,
  };
  void accept(Json data) {
    if (closed || expired) return;
    latest = data;
    _remember(data);
    pending = data;
    if (retryAfter?.isAfter(DateTime.now()) == true) return;
    sending ??= _drain().whenComplete(() {
      sending = null;
    });
  }

  Future<void> _remember(Json data) async {
    if (incognito() || !repo.accounts.any((e) => e.key == account.key)) return;
    try {
      await repo.store.remember(
        account.key,
        video.snapshot(
          fromTicks(data['at']),
          fromTicks(data['length']),
          data['completed'] == true,
        ),
      );
    } catch (_) {
      if (!_warning) {
        _warning = true;
        notice?.call('Emby 本机最近播放未能保存。');
      }
    }
  }

  Future<void> _drain() async {
    while (pending != null && !closed && !expired) {
      final current = pending!;
      pending = null;
      try {
        if (!started) {
          await api.report('Playing', body(current));
          started = true;
        } else {
          await api.report('Playing/Progress', {
            ...body(current),
            'EventName': current['event'],
          });
        }
        retryAfter = null;
      } catch (e) {
        if (e is EmbyException && e.status == 401) {
          expired = true;
          await repo.expired(account);
        } else {
          retryAfter = DateTime.now().add(const Duration(seconds: 8));
          pending ??= current;
        }
        if (!_warning) {
          _warning = true;
          notice?.call(
            expired ? 'Emby 登录已失效，请重新登录。' : 'Emby 进度同步中断，将在连接恢复后更新。',
          );
        }
        return;
      }
    }
  }

  Future<void> finish(Json? data) async {
    closed = true;
    pending = null;
    final last = data ?? latest;
    final local = latest != null && last != null
        ? _remember(last)
        : Future<void>.value();
    try {
      await sending?.timeout(const Duration(milliseconds: 1200));
    } catch (_) {}
    try {
      if (!expired && latest != null && last != null) {
        await api
            .report('Playing/Stopped', body(last))
            .timeout(const Duration(seconds: 2));
        if (last['completed'] == true && last['failed'] != true) {
          await api
              .mark(video.id, favorite: false, enabled: true)
              .timeout(const Duration(seconds: 2));
        }
      }
    } catch (e) {
      if (e is EmbyException && e.status == 401) {
        expired = true;
        await repo.expired(account);
      } else {
        notice?.call('Emby 未确认最后一次播放进度。');
      }
    } finally {
      await Future.wait([local, dispose()]);
    }
  }

  Future<void> dispose() async {
    try {
      await relay?.close();
      await subtitles.close();
      if (media.transcode && !expired) {
        await api
            .stopEncoding(media.sessionId)
            .timeout(const Duration(seconds: 2));
      }
    } catch (_) {
      notice?.call('Emby 转码清理未确认。');
    } finally {
      api.close();
    }
  }
}

List<PlaybackQuality> _embyVersionQualities(List<EmbySource> sources) {
  if (sources.length < 2) return const [];
  final counts = <String, int>{};
  for (final source in sources) {
    counts[source.label] = (counts[source.label] ?? 0) + 1;
  }
  return [
    for (var i = 0; i < sources.length; i++)
      PlaybackQuality(
        name: (counts[sources[i].label] ?? 0) > 1
            ? (sources[i].description.isNotEmpty
                  ? '${sources[i].label} (${sources[i].description})'
                  : '${sources[i].label} #${i + 1}')
            : sources[i].label,
        url: 'emby-source:${sources[i].id}',
      ),
  ];
}
