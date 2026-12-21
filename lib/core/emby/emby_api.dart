import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../api/search_cancel_token.dart';
import '../app_info.dart';
import '../net/http_client_factory.dart';

class EmbyException implements Exception {
  const EmbyException(this.message, {this.status});

  final String message;
  final int? status;

  @override
  String toString() => message;
}

/// 保留反代子路径，重复规范化不会重复添加 /emby。
String normalizeEmbyAddress(String input) {
  final value = input.trim();
  final uri = Uri.tryParse(value);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.host.contains('%') ||
      uri.port < 1 ||
      uri.port > 65535 ||
      RegExp(r'[\x00-\x1f\x7f\\]').hasMatch(value)) {
    throw const EmbyException('请输入有效的 Emby HTTP 或 HTTPS 服务器地址。');
  }
  if (uri.userInfo.isNotEmpty ||
      RegExp(r'^[^/]+//[^/]*@').hasMatch(value) ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const EmbyException('服务器地址不能包含账号、密码、查询参数或片段。');
  }
  if (uri.scheme == 'http' && !_localHost(uri.host)) {
    throw const EmbyException('公网 Emby 服务器请使用 HTTPS。');
  }
  final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
  final prefix = path.replaceFirst(RegExp(r'/emby$', caseSensitive: false), '');
  return '${uri.origin}$prefix/emby';
}

bool _localHost(String host) {
  final name = host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  if (name == 'localhost' ||
      name.endsWith('.localhost') ||
      name.endsWith('.local')) {
    return true;
  }
  final ip = InternetAddress.tryParse(name);
  if (ip == null) return false;
  if (ip.isLoopback || ip.isLinkLocal) return true;
  var bytes = ip.rawAddress;
  if (bytes.length == 16) {
    if ((bytes[0] & 0xfe) == 0xfc) return true; // IPv6 ULA
    // IPv4-mapped IPv6 也必须检查内嵌的 IPv4 地址。
    if (bytes[10] != 255 ||
        bytes[11] != 255 ||
        !bytes.take(10).every((n) => n == 0)) {
      return false;
    }
    bytes = bytes.sublist(12);
  }
  return bytes[0] == 127 ||
      bytes[0] == 10 ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 && bytes[1] == 168);
}

String _segment(String? id) {
  if (id == null || id.trim().isEmpty || id == '.' || id == '..') {
    throw const EmbyException('缺少有效的 Emby 项目标识。');
  }
  return Uri.encodeComponent(id);
}

// 有些服务端或代理返回 camelCase。统一业务所需的键，保留其他字段和原值。
final _keys = {
  for (final name in const [
    'ServerName',
    'Version',
    'Id',
    'ServerId',
    'AccessToken',
    'User',
    'Name',
    'Items',
    'TotalRecordCount',
    'Type',
    'CollectionType',
    'IsFolder',
    'OriginalTitle',
    'Genres',
    'GenreItems',
    'People',
    'Role',
    'PrimaryImageTag',
    'ProductionLocations',
    'PremiereDate',
    'ProviderIds',
    'SeriesProviderIds',
    'Tvdb',
    'Tmdb',
    'Imdb',
    'DisplayOrder',
    'IsSpecial',
    'ExtraType',
    'ParentBackdropImageTags',
    'ParentBackdropItemId',
    'SeriesPrimaryImageTag',
    'ProductionYear',
    'Overview',
    'CommunityRating',
    'OfficialRating',
    'SeriesId',
    'SeriesName',
    'SeasonId',
    'IndexNumber',
    'IndexNumberEnd',
    'ParentIndexNumber',
    'RunTimeTicks',
    'ImageTags',
    'Primary',
    'BackdropImageTags',
    'UserData',
    'Played',
    'IsFavorite',
    'PlaybackPositionTicks',
    'PlayedPercentage',
    'LastPlayedDate',
    'MediaSources',
    'Size',
    'MediaStreams',
    'Container',
    'Bitrate',
    'Height',
    'Width',
    'Codec',
    'Language',
    'DisplayTitle',
    'Title',
    'Index',
    'IsExternal',
    'IsDefault',
    'PlaySessionId',
    'SupportsDirectPlay',
    'SupportsDirectStream',
    'SupportsTranscoding',
    'DirectStreamUrl',
    'TranscodingUrl',
    'TranscodingProtocol',
    'Protocol',
    'RequiredHttpHeaders',
    'DefaultAudioStreamIndex',
    'DefaultSubtitleStreamIndex',
    'DeliveryUrl',
    'Path',
    'ErrorCode',
  ])
    name.toLowerCase(): name,
};

dynamic _normalizeKeys(dynamic value) {
  if (value is List) return value.map(_normalizeKeys).toList();
  if (value is! Map) return value;
  final result = <String, dynamic>{};
  for (final entry in value.entries) {
    final name = entry.key.toString();
    final key = _keys[name.toLowerCase()] ?? name;
    result[key] = key == 'RequiredHttpHeaders'
        ? entry.value
        : _normalizeKeys(entry.value);
  }
  return result;
}

class EmbyApi {
  EmbyApi({
    required String address,
    required this._deviceId,
    this._userId = '',
    this._token = '',
    Dio? dio,
  }) : base = normalizeEmbyAddress(address),
       _dio = dio ?? HttpClientFactory.createDio(BaseOptions()) {
    _dio.options.connectTimeout ??= const Duration(seconds: 10);
    _dio.options.sendTimeout ??= const Duration(seconds: 15);
    _dio.options.receiveTimeout ??= const Duration(seconds: 25);
  }

  final String base;
  final String _deviceId;
  final Dio _dio;
  final _cancel = CancelToken();
  final _searchRequests = <CancelToken>{};
  String _userId;
  String _token;

  Map<String, String> get headers => _headers(anonymous: false);

  Map<String, String> _headers({required bool anonymous}) {
    final version = Uri.encodeComponent(appVersionLabel ?? '0.0.0');
    final user = anonymous ? '' : _userId;
    if (!anonymous && _token.contains(RegExp(r'[^\x21-\x7e]'))) {
      throw const EmbyException('Emby 登录凭据无效，请重新登录。');
    }
    return {
      'X-Emby-Authorization':
          'Emby '
          '${user.isEmpty ? '' : 'UserId="${Uri.encodeComponent(user)}", '}'
          'Client="XiugouTV", Device="Windows", '
          'DeviceId="${Uri.encodeComponent(_deviceId)}", Version="$version"',
      if (!anonymous && _token.isNotEmpty) 'X-Emby-Token': _token,
    };
  }

  void close() {
    if (_cancel.isCancelled) return;
    _cancel.cancel();
    for (final request in _searchRequests) {
      request.cancel();
    }
    _dio.close(force: true);
    _token = '';
  }

  String get _userPath => '/Users/${_segment(_userId)}';

  Future<Map<String, dynamic>> probe() async {
    return _object(await _send('/System/Info/Public', anonymous: true));
  }

  Future<Map<String, dynamic>> login(String username, String password) async {
    final result = _object(
      await _send(
        '/Users/AuthenticateByName',
        method: 'POST',
        anonymous: true,
        body: {'Username': username, 'Pw': password},
      ),
    );
    final user = result['User'];
    final id = user is Map ? user['Id'] : null;
    final token = result['AccessToken'];
    if (id is! String ||
        id.isEmpty ||
        token is! String ||
        token.isEmpty ||
        token.contains(RegExp(r'[^\x21-\x7e]'))) {
      throw const EmbyException('Emby 未返回有效的登录信息。');
    }
    _userId = id;
    _token = token;
    return result;
  }

  static const _itemOptions = {
    'EnableUserData': true,
    'EnableImages': true,
    'ImageTypeLimit': 1,
    'EnableImageTypes': 'Primary,Backdrop',
    'Fields': 'Overview,OriginalTitle',
  };

  Future<Map<String, dynamic>> detail(String id) async {
    final item = _segment(id);
    final query = {
      ..._itemOptions,
      'UserId': _userId,
      'Fields':
          'Overview,OriginalTitle,Genres,ProductionLocations,People,ProviderIds,MediaSources,MediaStreams',
    };
    try {
      return _object(await _send('/Items/$item', query: query));
    } on EmbyException catch (e) {
      // 部分版本只提供用户库下的详情接口。权限失败不得重试其他路径。
      if (e.status != 404 && e.status != 405) rethrow;
      return _object(await _send('$_userPath/Items/$item', query: query));
    }
  }

  Future<Map<String, dynamic>> list(
    String shelf, {
    String? parentId,
    String? seasonId,
    String? query,
    String? sortBy,
    String? sortOrder,
    String? filters,
    String? includeItemTypes,
    String? genres,
    bool? recursive,
    int start = 0,
    int? limit,
    SearchCancelToken? cancel,
  }) async {
    limit ??= shelf == 'similar' ? 12 : 40;
    if (start < 0 || limit < 1) throw const EmbyException('分页参数无效。');
    final path = switch (shelf) {
      'views' => '$_userPath/Views',
      'items' || 'search' || 'favorites' || 'played' => '$_userPath/Items',
      'similar' => '/Items/${_segment(parentId)}/Similar',
      'latest' => '$_userPath/Items/Latest',
      'resume' => '$_userPath/Items/Resume',
      'nextUp' => '/Shows/NextUp',
      'seasons' => '/Shows/${_segment(parentId)}/Seasons',
      'episodes' => '/Shows/${_segment(parentId)}/Episodes',
      _ => throw const EmbyException('不支持的 Emby 列表。'),
    };
    // Latest 仅支持 Limit，Views 和 Seasons 可能一次返回全部数据。
    final localPage =
        shelf == 'latest' || shelf == 'views' || shelf == 'seasons';
    final data = await _send(
      path,
      cancel: cancel,
      query: {
        ..._itemOptions,
        if (shelf == 'episodes') 'Fields': 'Overview,OriginalTitle,MediaSources',
        'UserId': _userId,
        if (!localPage && shelf != 'similar') 'StartIndex': start,
        if (!localPage || shelf == 'latest')
          'Limit': localPage ? start + limit : limit,
        if (parentId != null &&
            parentId.isNotEmpty &&
            !path.startsWith('/Shows/') &&
            shelf != 'similar')
          'ParentId': parentId,
        if (shelf == 'episodes' && seasonId != null && seasonId.isNotEmpty)
          'SeasonId': seasonId,
        if (shelf == 'favorites' ||
            shelf == 'search' ||
            shelf == 'played' ||
            recursive == true)
          'Recursive': true,
        if (shelf == 'played') ...{
          'Filters': 'IsPlayed',
          'SortBy': 'DatePlayed',
          'SortOrder': 'Descending',
          'IncludeItemTypes': 'Movie,Series,Episode,Video,Season',
        },
        if (shelf == 'favorites') ...{
          'Filters': 'IsFavorite',
          'IsFavorite': true,
          'GroupItemsIntoCollections': false,
          'IncludeItemTypes': 'Movie,Series,Episode,Video,Season,MusicVideo',
        },
        if (shelf == 'search') 'SearchTerm': query ?? '',
        if (shelf == 'items') ...{
          'SortBy': (sortBy != null && sortBy.isNotEmpty)
              ? sortBy
              : 'DateCreated,SortName',
          'SortOrder': (sortOrder != null && sortOrder.isNotEmpty)
              ? sortOrder
              : 'Descending',
          if (filters != null && filters.isNotEmpty) 'Filters': filters,
          if (filters != null && filters.contains('IsFavorite'))
            'IsFavorite': true,
          if (includeItemTypes != null && includeItemTypes.isNotEmpty)
            'IncludeItemTypes': includeItemTypes,
          if (genres != null && genres.isNotEmpty) 'Genres': genres,
        },
        if (shelf == 'resume') 'MediaTypes': 'Video',
      },
    );
    final page = data is List ? {'Items': data} : _object(data);
    final rows = page['Items'];
    if (!page.containsKey('Items') || rows != null && rows is! List) {
      throw const EmbyException('Emby 返回的列表格式无效。');
    }
    final items = rows is List
        ? rows.whereType<Map<String, dynamic>>()
        : const <Map<String, dynamic>>[];
    final count = page['TotalRecordCount'];
    final total = count is num && count.isFinite
        ? count.toInt()
        : int.tryParse('$count');
    return {
      'Items': (localPage ? items.skip(start).take(limit) : items).toList(),
      if (total != null && total >= 0) 'TotalRecordCount': total,
    };
  }

  Future<List<String>> genres({String? parentId}) async {
    final page = _object(
      await _send(
        '/Genres',
        query: {
          'UserId': _userId,
          if (parentId != null && parentId.isNotEmpty) 'ParentId': parentId,
          'SortBy': 'SortName',
          'SortOrder': 'Ascending',
          'Recursive': true,
          'EnableImages': false,
          'EnableUserData': false,
          'Limit': 50,
        },
      ),
    );
    final rows = page['Items'];
    if (rows is! List) return const [];
    final names = <String>{};
    for (final row in rows.whereType<Map>()) {
      final name = row['Name']?.toString().trim() ?? '';
      if (name.isNotEmpty) names.add(name);
    }
    return names.toList();
  }

  /// Query missing IDs without a favorites filter. An omitted flag is unknown.
  Future<Map<String, bool>> favoriteStates(List<String> ids) async {
    if (ids.isEmpty) return {};
    final page = _object(
      await _send(
        '$_userPath/Items',
        query: {
          'UserId': _userId,
          'Ids': ids.join(','),
          'Recursive': true,
          'GroupItemsIntoCollections': false,
          'EnableUserData': true,
          'EnableImages': false,
          'Limit': ids.length,
        },
      ),
    );
    final flags = <String, bool>{};
    if (page['Items'] case final List rows) {
      for (final item in rows.whereType<Map>()) {
        final id = item['Id'].toString();
        final data = item['UserData'];
        if (ids.contains(id) && data is Map && data['IsFavorite'] is bool) {
          flags[id] = data['IsFavorite'] as bool;
        }
      }
    }
    return flags;
  }

  Future<Uint8List> image(
    String id, {
    required bool backdrop,
    required String tag,
  }) async {
    final type = backdrop ? 'Backdrop' : 'Primary';
    final bytes = await _send(
      '/Items/${_segment(id)}/Images/$type',
      query: {
        'UserId': _userId,
        if (tag.isNotEmpty) 'Tag': tag,
        'MaxWidth': backdrop ? 1920 : 600,
      },
      image: true,
    );
    if (bytes is Uint8List && bytes.isNotEmpty) return bytes;
    throw const EmbyException('Emby 未返回有效的图片。');
  }

  Future<Map<String, dynamic>> playback(
    String id, {
    String? sourceId,
    Duration start = Duration.zero,
    bool transcodeOnly = false,
  }) async {
    final options = {
      'UserId': _userId,
      if (sourceId != null && sourceId.isNotEmpty) 'MediaSourceId': sourceId,
      'StartTimeTicks': start.isNegative ? 0 : start.inMicroseconds * 10,
      'IsPlayback': true,
      'AutoOpenLiveStream': true,
      'EnableDirectPlay': !transcodeOnly,
      'EnableDirectStream': !transcodeOnly,
      'AllowVideoStreamCopy': !transcodeOnly,
      'AllowAudioStreamCopy': !transcodeOnly,
      'EnableTranscoding': true,
      'MaxStreamingBitrate': 200000000,
    };
    // 兼容从查询参数读取播放选项的服务端，DeviceProfile 只放在 JSON 中。
    return _object(
      await _send(
        '/Items/${_segment(id)}/PlaybackInfo',
        method: 'POST',
        query: options,
        body: {
          ...options,
          'DeviceProfile': {
            'Name': 'XiugouTV',
            'MaxStreamingBitrate': options['MaxStreamingBitrate'],
            'DirectPlayProfiles': [
              if (!transcodeOnly)
                {
                  'Type': 'Video',
                  'Container': 'mp4,m4v,mkv,mov,webm,avi,ts,mpegts,m2ts,flv',
                  'VideoCodec': 'h264,hevc,av1,vp8,vp9,mpeg4,mpeg2video',
                  'AudioCodec': 'aac,ac3,eac3,dts,truehd,mp3,flac,opus,vorbis',
                },
            ],
            // Emby 通过 EnableDirectStream 和 StreamCopy 决定能否只换封装。
            'TranscodingProfiles': [
              {
                'Type': 'Video',
                'Context': 'Streaming',
                'Protocol': 'hls',
                'Container': 'ts',
                'VideoCodec': 'h264',
                'AudioCodec': 'aac',
              },
            ],
            'SubtitleProfiles': [
              {'Format': 'srt', 'Method': 'External'},
              {'Format': 'vtt', 'Method': 'External'},
              {'Format': 'ass', 'Method': 'External'},
            ],
          },
        },
      ),
    );
  }

  Future<void> mark(
    String id, {
    required bool favorite,
    required bool enabled,
  }) async {
    final category = favorite ? 'FavoriteItems' : 'PlayedItems';
    final result = await _send(
      '$_userPath/$category/${_segment(id)}',
      method: enabled ? 'POST' : 'DELETE',
      discard: !favorite,
    );
    if (favorite && result != null) {
      final response = _object(result);
      final data = response['UserData'] ?? response;
      if (data is Map &&
          data['IsFavorite'] is bool &&
          data['IsFavorite'] != enabled) {
        throw const EmbyException('Emby 未确认收藏状态变更，请刷新后重试。');
      }
    }
  }

  Future<void> report(String action, Map<String, dynamic> body) async {
    const actions = {'Playing', 'Playing/Progress', 'Playing/Stopped'};
    if (!actions.contains(action)) throw const EmbyException('播放回报类型无效。');
    await _send('/Sessions/$action', method: 'POST', body: body, discard: true);
  }

  Future<void> logout() async {
    await _send('/Sessions/Logout', method: 'POST', discard: true);
    _token = '';
    _userId = '';
  }

  Future<void> stopEncoding(String playSessionId) async {
    if (playSessionId.isEmpty) throw const EmbyException('缺少 Emby 播放会话。');
    await _send(
      '/Videos/ActiveEncodings',
      method: 'DELETE',
      query: {'DeviceId': _deviceId, 'PlaySessionId': playSessionId},
      discard: true,
    );
  }

  Map<String, dynamic> _object(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    throw const EmbyException('Emby 返回的数据格式无效。');
  }

  Future<dynamic> _send(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? query,
    Map<String, dynamic>? body,
    bool anonymous = false,
    bool image = false,
    bool discard = false,
    SearchCancelToken? cancel,
  }) async {
    if (_cancel.isCancelled) throw const EmbyException('Emby 连接已关闭。');
    if (!anonymous && (_userId.isEmpty || _token.isEmpty)) {
      throw const EmbyException('请先登录 Emby。');
    }
    final request = cancel == null ? _cancel : CancelToken();
    if (cancel != null) _searchRequests.add(request);
    final detach = cancel?.onCancel(request.cancel);
    try {
      final response = await _dio.request<dynamic>(
        '$base$path',
        queryParameters: query,
        data: body,
        cancelToken: request,
        options: Options(
          method: method,
          headers: {
            ..._headers(anonymous: anonymous),
            'Accept': image ? 'image/*' : 'application/json',
          },
          contentType: body == null ? null : Headers.jsonContentType,
          responseType: image ? ResponseType.bytes : ResponseType.plain,
          followRedirects: false,
          maxRedirects: 0,
          receiveDataWhenStatusError: false,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 300,
        ),
      );
      if (request.isCancelled) throw const EmbyException('Emby 请求已取消。');
      if (discard) return null;
      final data = response.data;
      if (image) return data;
      if (data is String && data.trim().isEmpty) return null;
      return _normalizeKeys(data is String ? jsonDecode(data) : data);
    } on DioException catch (e) {
      // 不把服务器响应、请求 URL、账号或底层异常文本带入提示和日志。
      final status = e.response?.statusCode;
      final message = switch (status ?? 0) {
        401 => anonymous ? 'Emby 用户名或密码错误。' : 'Emby 登录已失效，请重新登录。',
        400 => anonymous ? '登录请求被拒绝，请检查账号和服务器地址。' : '服务器不支持本次请求，请尝试其他媒体版本。',
        403 => '没有权限访问此 Emby 资源。',
        429 => 'Emby 请求过于频繁，请稍后重试。',
        404 => '未找到 Emby 资源，请检查服务器地址或刷新媒体库。',
        >= 300 && < 400 => '服务器要求重定向，请填写最终的 Emby 地址。',
        >= 500 => 'Emby 服务器异常，请稍后重试。',
        _ => switch (e.type) {
          DioExceptionType.cancel => 'Emby 请求已取消。',
          DioExceptionType.connectionTimeout ||
          DioExceptionType.sendTimeout ||
          DioExceptionType.receiveTimeout => 'Emby 请求超时，请检查网络。',
          DioExceptionType.badCertificate => 'Emby 服务器证书无效。',
          _ =>
            e.error is HandshakeException
                ? '无法建立安全连接，请检查 Emby 服务器证书。'
                : 'Emby 请求失败，请检查地址和网络。',
        },
      };
      throw EmbyException(message, status: status);
    } on EmbyException {
      rethrow;
    } catch (_) {
      throw const EmbyException('无法读取 Emby 响应，请检查服务器地址。');
    } finally {
      detach?.call();
      _searchRequests.remove(request);
    }
  }
}
