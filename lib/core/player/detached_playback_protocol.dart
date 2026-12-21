import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../api/models/vod_models.dart';
import '../segments/intro_media.dart';
import 'models/player_state.dart';
import 'source_subtitle.dart';

typedef PlaybackRpcHandler = Future<Object?> Function(
  String method, Map<String, dynamic> arguments,
);

/// A single authenticated loopback connection. Replies never dispatch as commands.
class PlaybackRpcPeer {
  PlaybackRpcPeer(this.socket, {required this.handle}) {
    _subscription = socket.listen(_receive, onDone: _disconnected,
        onError: (Object _) => _disconnected());
  }
  final WebSocket socket;
  final PlaybackRpcHandler handle;
  final _pending = <int, Completer<Object?>>{};
  final _closed = Completer<void>();
  late final StreamSubscription<dynamic> _subscription;
  int _sequence = 0;
  bool _disposed = false;
  Future<void> get done => _closed.future;
  bool get connected => !_disposed;

  Future<Object?> call(String method, [Map<String, dynamic> arguments = const {},
      Duration timeout = const Duration(seconds: 60)]) async {
    if (_disposed) throw StateError('播放窗口连接已关闭');
    final id = ++_sequence;
    final result = Completer<Object?>();
    _pending[id] = result;
    try {
      socket.add(jsonEncode({'id': id, 'method': method, 'arguments': arguments}));
      return await result.future.timeout(timeout);
    } finally {
      _pending.remove(id);
    }
  }

  void _receive(dynamic raw) {
    if (_disposed || raw is! String || raw.length > 8 * 1024 * 1024) return;
    try {
      final message = playbackMap(jsonDecode(raw));
      final reply = message['reply'];
      if (reply is int) {
        final pending = _pending[reply];
        if (pending == null || pending.isCompleted) return;
        if (message['error'] is String) {
          pending.completeError(StateError(message['error'] as String));
        } else {
          pending.complete(message['value']);
        }
        return;
      }
      final id = message['id'];
      final method = message['method'];
      if (id is! int || method is! String) return;
      unawaited(_dispatch(id, method, playbackMap(message['arguments'])));
    } on FormatException {
      unawaited(close());
    }
  }

  Future<void> _dispatch(int id, String method, Map<String, dynamic> arguments) async {
    try {
      final value = await handle(method, arguments);
      if (!_disposed) socket.add(jsonEncode({'reply': id, 'value': value}));
    } catch (error) {
      if (!_disposed) socket.add(jsonEncode({'reply': id, 'error': error.toString()}));
    }
  }

  void _disconnected() {
    if (_disposed) return;
    _disposed = true;
    for (final pending in _pending.values) {
      if (!pending.isCompleted) pending.completeError(StateError('播放窗口连接已断开'));
    }
    _pending.clear();
    if (!_closed.isCompleted) _closed.complete();
  }

  Future<void> close() async {
    _disconnected();
    await socket.close();
    await _subscription.cancel();
  }
}

Map<String, dynamic> playbackMap(Object? value) => value is Map
    ? Map<String, dynamic>.from(value) : <String, dynamic>{};

Map<String, String> _headers(Object? raw) =>
    playbackMap(raw).map((key, value) => MapEntry(key, value.toString()));

Map<String, dynamic> encodePlaybackSpec(MediaPlaySpec spec) => {
  'url': spec.url,
  'headers': spec.headers,
  if (spec.adDomains.isNotEmpty) 'adDomains': spec.adDomains,
  'title': spec.title,
  if (spec.embyId != null) 'emby': spec.embyId,
  if (!spec.isLive && spec.introMedia != null) 'introMedia': spec.introMedia!.toJson(),
  'subtitleGroupKey': spec.subtitleGroupKey,
  if (spec.trackPreferenceKey != null) 'trackPreferenceKey': spec.trackPreferenceKey,
  'mode': spec.mode.name,
  'modeSource': spec.modeSource.name,
  'modeDetail': spec.modeDetail,
  'startMs': spec.startPosition?.inMilliseconds,
  'qualityIndex': spec.qualityIndex,
  'qualities': [for (final q in spec.qualities)
    {'name': q.name, 'url': q.url, 'headers': q.headers, 'needsParse': q.needsParse}],
  'danmaku': [for (final d in spec.liveDanmakuSources) {'name': d.name, 'url': d.url}],
  'subtitles': [for (final s in spec.subtitles) {'name': s.name, 'url': s.uri.toString()}],
};

MediaPlaySpec decodePlaybackSpec(Object? raw) {
  final value = playbackMap(raw);
  final url = value['url'];
  final emby = value['emby'];
  if (emby != null) {
    final uri = url is String ? Uri.tryParse(url) : null;
    if (emby is! String || !RegExp(r'^[a-f0-9]{32}$').hasMatch(emby) ||
        uri == null || !uri.isScheme('http') || uri.host != '127.0.0.1' ||
        uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment || !uri.hasPort ||
        value['headers'] != null || value['mode'] != 'vod') {
      throw const FormatException('无效的 Emby 播放会话');
    }
  }
  if (url is! String || url.trim().isEmpty) throw const FormatException('播放地址缺失');
  return MediaPlaySpec(
    url: url,
    headers: value['headers'] == null ? null : _headers(value['headers']),
    adDomains: value['adDomains'] is List ? (value['adDomains'] as List).whereType<String>().toList() : const [],
    title: value['title'] as String?,
    embyId: emby as String?,
    introMedia: value['mode'] == 'vod' ? IntroMedia.fromJson(value['introMedia']) : null,
    subtitleGroupKey: value['subtitleGroupKey'] as String?,
    trackPreferenceKey: value['trackPreferenceKey'] as String?,
    mode: value['mode'] == 'live' ? PlaybackMode.live : PlaybackMode.vod,
    modeSource: PlaybackModeSource.values.firstWhere(
      (s) => s.name == value['modeSource'], orElse: () => PlaybackModeSource.defaultMode),
    modeDetail: value['modeDetail'] as String?,
    startPosition: value['startMs'] is int ? Duration(milliseconds: value['startMs'] as int) : null,
    qualityIndex: (value['qualityIndex'] as int?) ?? 0,
    qualities: [for (final raw in (value['qualities'] as List? ?? const []))
      (() { final q = playbackMap(raw); return PlaybackQuality(
        name: q['name'] as String, url: q['url'] as String,
        headers: _headers(q['headers']), needsParse: q['needsParse'] == true); })()],
    liveDanmakuSources: [for (final raw in (value['danmaku'] as List? ?? const []))
      (() { final d = playbackMap(raw); return LiveDanmakuSource(
        name: d['name'] as String, url: d['url'] as String); })()],
    subtitles: SourceSubtitle.parse(value['subtitles']),
  );
}

List<Map<String, dynamic>> encodePlaybackSources(List<PlayFrom> sources) => [
  for (final source in sources) {
    'name': source.name,
    'scanned': source.originalPlaylistScanned,
    'episodes': [for (final e in source.episodes) {'name': e.name, 'url': e.url}],
  },
];

List<PlayFrom> decodePlaybackSources(Object? raw) => [
  for (final entry in raw as List? ?? const [])
    (() { final source = playbackMap(entry); return PlayFrom(
      name: source['name'] as String,
      originalPlaylistScanned: source['scanned'] == true,
      episodes: [for (final e in source['episodes'] as List)
        VodEpisode(name: playbackMap(e)['name'] as String, url: playbackMap(e)['url'] as String)],
    ); })(),
];

Map<String, dynamic> encodePlaybackDetail(VodDetail detail) => {
  'item': detail.item.toJson(), 'sources': encodePlaybackSources(detail.sources),
  'siteCardPic': detail.siteCardPic, 'siteShareTexts': detail.siteShareTexts,
};
VodDetail decodePlaybackDetail(Object? raw) {
  final detail = playbackMap(raw);
  return VodDetail(item: VodItem.fromJson(playbackMap(detail['item'])),
    sources: decodePlaybackSources(detail['sources']),
    siteCardPic: detail['siteCardPic'] as String?,
    siteShareTexts: (detail['siteShareTexts'] as List? ?? const []).cast<String>());
}

Map<String, dynamic> encodePlaybackPage(VodPageResult page) => {
  'page': page.page, 'pageCount': page.pageCount, 'total': page.total, 'limit': page.limit,
  'list': [for (final item in page.list) item.toJson()],
};
VodPageResult decodePlaybackPage(Object? raw) {
  final page = playbackMap(raw);
  return VodPageResult(page: page['page'] as int, pageCount: page['pageCount'] as int,
    total: page['total'] as int, limit: page['limit'] as int,
    list: [for (final item in page['list'] as List) VodItem.fromJson(playbackMap(item))]);
}

/// Monotonic ownership guard shared by commands, summaries and persistence.
class PlaybackMessageOwner {
  String? session;
  int generation = 0;
  int sequence = 0;
  bool accept(String candidate, int nextGeneration, int nextSequence) {
    if (nextGeneration < generation ||
        (nextGeneration == generation && session != null && session != candidate) ||
        (nextGeneration == generation && nextSequence <= sequence)) return false;
    session = candidate;
    generation = nextGeneration;
    sequence = nextSequence;
    return true;
  }
}
