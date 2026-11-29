import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import '../player/models/player_state.dart';

final _bootstrap = RegExp(
  r'<script\b[^>]*>\s*window\.__HHJX_BOOTSTRAP__\s*=\s*(\{[\s\S]*?\})\s*;?\s*</script\s*>',
  caseSensitive: false,
);
const _browserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';

/// 读取页面显式声明的 JSON 桥；不执行脚本，不猜测接口，不把网页当媒体返回。
Future<MediaPlaySpec?> resolveWebJsonPlayback(
  Dio client,
  String pageUrl, {
  Map<String, String>? requestHeaders,
  CancelToken? cancelToken,
}) async {
  final page = Uri.tryParse(pageUrl);
  if (!_httpAddress(page)) return null;
  final headers = <String, String>{...?requestHeaders};
  if (!headers.keys.any((key) => key.toLowerCase() == 'user-agent')) {
    headers['User-Agent'] = _browserAgent;
  }
  final response = await client.get<String>(
    pageUrl,
    cancelToken: cancelToken,
    options: Options(
      headers: headers,
      responseType: ResponseType.plain,
      followRedirects: false,
    ),
  );
  final html = response.data ?? '';
  if (html.length > 2 * 1024 * 1024) return null;
  final match = _bootstrap.firstMatch(html);
  if (match == null) return null;
  final Object? bootstrap;
  try {
    bootstrap = jsonDecode(match[1]!);
  } on FormatException {
    return null;
  }
  if (bootstrap is! Map ||
      bootstrap['error'] != null ||
      bootstrap['url'] is! String ||
      (bootstrap['url'] as String).isEmpty ||
      (bootstrap['url'] as String).length > 16384 ||
      bootstrap['t'] is! int ||
      bootstrap['key'] is! String ||
      (bootstrap['key'] as String).isEmpty ||
      (bootstrap['key'] as String).length > 1024) {
    return null;
  }
  final endpoint = page!.resolve('/api/parse');
  final bridgeHeaders = <String, String>{
    for (final entry in headers.entries)
      if (!{
        'origin',
        'referer',
        'content-type',
        'content-length',
        'host',
      }.contains(entry.key.toLowerCase()))
        entry.key: entry.value,
    'Origin': page.origin,
    'Referer': pageUrl,
    'Content-Type': 'application/json',
  };
  final cookies = <String, String>{};
  for (final header in bridgeHeaders.entries.where(
    (entry) => entry.key.toLowerCase() == 'cookie',
  )) {
    for (final pair in header.value.split(';')) {
      final split = pair.indexOf('=');
      if (split > 0) {
        cookies[pair.substring(0, split).trim()] = pair
            .substring(split + 1)
            .trim();
      }
    }
  }
  for (final header in response.headers['set-cookie'] ?? const <String>[]) {
    try {
      final cookie = Cookie.fromSetCookieValue(header);
      final domain = cookie.domain?.replaceFirst(RegExp(r'^\.'), '');
      if (domain != null &&
          page.host != domain &&
          !page.host.endsWith('.$domain')) {
        continue;
      }
      if (cookie.secure && page.scheme != 'https') continue;
      if (cookie.maxAge == 0 ||
          (cookie.expires?.isBefore(DateTime.now()) ?? false)) {
        cookies.remove(cookie.name);
        continue;
      }
      final lastSlash = page.path.lastIndexOf('/');
      final path =
          cookie.path ??
          (lastSlash <= 0 ? '/' : page.path.substring(0, lastSlash));
      if (endpoint.path != path &&
          !endpoint.path.startsWith(path.endsWith('/') ? path : '$path/')) {
        continue;
      }
      cookies[cookie.name] = cookie.value;
    } on FormatException {
      continue;
    }
  }
  bridgeHeaders.removeWhere((key, _) => key.toLowerCase() == 'cookie');
  if (cookies.isNotEmpty) {
    bridgeHeaders['Cookie'] = cookies.entries
        .map((entry) => '${entry.key}=${entry.value}')
        .join('; ');
  }
  final result = await client.post<String>(
    endpoint.toString(),
    cancelToken: cancelToken,
    data: {
      'url': bootstrap['url'],
      't': bootstrap['t'],
      'key': bootstrap['key'],
      'client_fallback': false,
      if (bootstrap['act'] == 99) 'act': 99,
    },
    options: Options(
      headers: bridgeHeaders,
      responseType: ResponseType.plain,
      followRedirects: false,
    ),
  );
  final Object? decoded;
  try {
    if ((result.data?.length ?? 0) > 1024 * 1024) return null;
    decoded = jsonDecode(result.data ?? '');
  } on FormatException {
    return null;
  }
  if (decoded is! Map ||
      decoded['code'] != 200 ||
      decoded['url'] is! String ||
      (decoded['ext'] != null && decoded['ext'] != '')) {
    return null;
  }
  final media = (decoded['url'] as String).trim();
  if (!_httpAddress(Uri.tryParse(media))) return null;
  return MediaPlaySpec(
    url: media,
    headers: {
      for (final entry in headers.entries)
        if ({'user-agent', 'referer'}.contains(entry.key.toLowerCase()))
          entry.key: entry.value,
      if (!headers.keys.any((key) => key.toLowerCase() == 'referer'))
        'Referer': pageUrl,
    },
  );
}

bool _httpAddress(Uri? uri) =>
    uri != null &&
    {'http', 'https'}.contains(uri.scheme) &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty;
