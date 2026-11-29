import 'dart:convert';
import 'package:dio/dio.dart';
import '../config/models/vod_config.dart';
import '../net/http_client_factory.dart';
import '../player/models/player_state.dart';
import 'playback_parser_failure.dart';
import 'web_json_playback_bridge.dart';

/// 视频播放地址解析引擎 (处理第三方解析规则与直链提取)
class ParseEngine {
  final Dio _dio;

  ParseEngine({Dio? dio})
      : _dio = dio ??
            HttpClientFactory.createDio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 12),
              ),
            );

  /// 根据原始播放地址与平台旗标解析可直接播放的流媒体地址 (m3u8 / mp4)
  Future<MediaPlaySpec> parse(String rawUrl,
      {String? flag,
      List<Parse> parses = const [],
      bool requireResolved = false,
      Map<String, String>? requestHeaders,
      CancelToken? cancelToken}) async {
    _checkCancellation(cancelToken);
    final trimmed = rawUrl.trim();
    PlaybackParserFailure.checkAddress(trimmed);

    // 1. 如果本身已是标准直链媒体文件，无需调用解析接口
    if (!requireResolved && _isDirectMediaUrl(trimmed)) {
      return MediaPlaySpec(url: trimmed);
    }

    // 2. 遍历配置中的有效解析规则进行直链嗅探/接口解析
    PlaybackParserFailure? refusal;
    for (final parseItem in parses) {
      try {
        if (parseItem.type == 1) {
          // JSON 接口解析
          final parseApi = parseItem.url;
          final targetUrl = '$parseApi$trimmed';

          final headers = <String, dynamic>{
            'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 xiugou-tv/5.6.3',
          };
          if (parseItem.header != null) {
            headers.addAll(parseItem.header!);
          }

          final response = await _dio.get(
            targetUrl,
            cancelToken: cancelToken,
            options: Options(headers: headers, responseType: ResponseType.plain),
          );
          _checkCancellation(cancelToken);

          final result = _extractUrlFromJson(response.data);
          if (result != null && result.isNotEmpty) {
            PlaybackParserFailure.checkAddress(result);
            return MediaPlaySpec(
              url: result,
              headers: parseItem.header,
            );
          }
        }
      } on PlaybackParserFailure catch (error) {
        _checkCancellation(cancelToken);
        refusal ??= error;
      } catch (_) {
        _checkCancellation(cancelToken);
        // 单个解析接口失败时轮询下一个备用解析
        continue;
      }
    }

    if (requireResolved) {
      try {
        final resolved = await resolveWebJsonPlayback(_dio, trimmed,
            requestHeaders: requestHeaders, cancelToken: cancelToken);
        _checkCancellation(cancelToken);
        if (resolved != null) {
          PlaybackParserFailure.checkAddress(resolved.url);
          return resolved;
        }
      } on PlaybackParserFailure catch (error) {
        _checkCancellation(cancelToken);
        throw refusal ?? error;
      } on DioException {
        _checkCancellation(cancelToken);
        throw refusal ??
            const FormatException('网页解析服务请求失败，请稍后重试');
      }
      throw refusal ??
          const FormatException('没有可用的 JSON 解析结果，暂不支持网页嗅探');
    }
    if (refusal != null) throw refusal;

    // 3. 所有解析器失效或无解析配置时，尝试直连播放
    return MediaPlaySpec(url: trimmed);
  }

  /// 站点显式指定的 JSON 解析前缀；失败时不能把原始ID当成媒体返回。
  Future<MediaPlaySpec> parseSiteJson(String prefix, String rawUrl,
      {Map<String, String>? requestHeaders, CancelToken? cancelToken}) async {
    _checkCancellation(cancelToken);
    final endpoint = prefix.substring('json:'.length).trim();
    final uri = Uri.tryParse(endpoint);
    if (uri == null || !{'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty) {
      throw const FormatException('站点 JSON 解析地址无效');
    }
    final response = await _dio.get<String>(
      '$endpoint${Uri.encodeComponent(rawUrl.trim())}',
      cancelToken: cancelToken,
      options: Options(headers: requestHeaders, responseType: ResponseType.plain),
    );
    _checkCancellation(cancelToken);
    final dynamic decoded;
    try {
      decoded = jsonDecode(response.data ?? '');
    } on FormatException {
      throw const FormatException('站点 JSON 解析服务未返回有效 JSON');
    }
    if (decoded is! Map) throw const FormatException('站点 JSON 解析结果无效');
    PlaybackParserFailure.checkResponse(decoded);
    final data = decoded['data'];
    final result = data is Map && decoded['url'] == null ? data : decoded;
    final url = result['url']?.toString().trim() ?? '';
    PlaybackParserFailure.checkAddress(url);
    final media = Uri.tryParse(url);
    if (media == null || !{'http', 'https', 'rtmp', 'rtsp'}.contains(media.scheme) || media.host.isEmpty) {
      throw const FormatException('站点 JSON 解析未返回可播放地址');
    }
    final headers = <String, String>{};
    Object? rawHeaders = result['header'] ?? result['headers'];
    if (rawHeaders is String) {
      try { rawHeaders = jsonDecode(rawHeaders); } on FormatException { rawHeaders = null; }
    }
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        headers[entry.key.toString()] = entry.value.toString();
      }
    }
    return MediaPlaySpec(url: url, headers: headers.isEmpty ? null : headers);
  }

  static void _checkCancellation(CancelToken? token) {
    if (token?.cancelError case final error?) throw error;
  }

  bool _isDirectMediaUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains('.m3u8') ||
        lower.contains('.mp4') ||
        lower.contains('.flv') ||
        lower.contains('.ts') ||
        lower.contains('.mkv') ||
        lower.startsWith('rtmp://') ||
        lower.startsWith('rtsp://');
  }

  String? _extractUrlFromJson(dynamic raw) {
    if (raw == null) return null;
    final Object? decoded;
    try {
      decoded = raw is Map ? raw : jsonDecode(raw.toString());
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    PlaybackParserFailure.checkResponse(decoded);
    final url = decoded['url']?.toString();
    if (url != null && url.isNotEmpty) return url;
    final data = decoded['data'];
    return data is Map ? data['url']?.toString() : null;
  }
}
