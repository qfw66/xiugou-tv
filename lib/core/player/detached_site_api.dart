import 'dart:async';

import '../api/models/vod_models.dart';
import '../api/parse_engine.dart';
import '../api/playback_resolution.dart';
import '../api/search_cancel_token.dart';
import '../api/site_api.dart';
import '../config/models/vod_config.dart';
import 'detached_playback_protocol.dart';
import 'models/player_state.dart';

/// Source requests use the parent's pinned configuration and JVM.
class DetachedSiteApi extends SiteApi {
  DetachedSiteApi(this.request, {this.companionPort});
  final PlaybackRpcHandler request;
  final int? Function()? companionPort;
  int _requestSequence = 0;

  @override
  int? get playbackCompanionPort => companionPort?.call();

  Future<Object?> _resolve(String method, Map<String, dynamic> args,
      PlaybackResolveRequest? resolution) async {
    resolution?.check();
    final id = ++_requestSequence;
    final remove = resolution?.cancelToken.onCancel(() {
      unawaited(request('request.cancel', {'requestId': id}).catchError((Object _) => null));
    });
    try {
      final result = await request(method, {...args, 'requestId': id,
        'remainingMs': resolution?.remaining.inMilliseconds ?? 60000,
        'background': resolution?.background == true});
      resolution?.check();
      return result;
    } finally {
      remove?.call();
    }
  }

  @override
  Future<void> prewarmCompanionJars(List<Site> sites, {bool force = false, int limit = 4}) async {}
  @override
  Future<void> resetCompanionSpiders() async {}
  @override
  Future<void> prepareHistorySite(Site site) async {
    await request('site.prepare', {'siteKey': site.key});
  }
  @override
  Future<VodPageResult> fetchHome(Site site, {bool filter = true}) async => const VodPageResult.empty();
  @override
  Future<VodDetail?> fetchDetail(Site site, {required String vodId}) async {
    final value = await request('site.detail', {'siteKey': site.key, 'vodId': vodId});
    return value == null ? null : decodePlaybackDetail(value);
  }
  @override
  Future<VodDetail?> fetchCardDetail(Site site, VodItem card) => fetchDetail(site, vodId: card.id);
  @override
  Future<VodPageResult> search(Site site, {required String keyword,
      int page = 1, bool quick = false, SearchCancelToken? cancelToken}) async {
    if (cancelToken?.isCancelled == true) return const VodPageResult.empty();
    final result = await request('site.search', {'siteKey': site.key, 'keyword': keyword,
      'page': page, 'quick': quick});
    return cancelToken?.isCancelled == true ? const VodPageResult.empty() : decodePlaybackPage(result);
  }
  @override
  Future<MediaPlaySpec> resolvePlayback(Site? site, {required String id, required String flag,
      required ParseEngine parseEngine, List<Parse> parses = const [],
      String? preferredQualityName, PlaybackResolveRequest? request}) async {
    return decodePlaybackSpec(await _resolve('site.resolve', {
      'siteKey': site?.key, 'id': id, 'flag': flag,
      'parses': [for (final parse in parses) parse.toJson()],
      'preferredQualityName': preferredQualityName,
    }, request));
  }
  @override
  Future<MediaPlaySpec> resolveQuality(MediaPlaySpec spec, {required int index, required String flag,
      required ParseEngine parseEngine, List<Parse> parses = const [], PlaybackResolveRequest? request}) async {
    return decodePlaybackSpec(await _resolve('site.quality', {
      'spec': encodePlaybackSpec(spec), 'index': index, 'flag': flag,
      'parses': [for (final parse in parses) parse.toJson()],
    }, request));
  }
  @override
  Future<String> performAction(Site site, String action) async =>
      await request('site.action', {'siteKey': site.key, 'action': action}) as String;
}
