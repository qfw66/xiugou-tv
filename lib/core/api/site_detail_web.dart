import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' show sha256;
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html5;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart'
    show getApplicationCacheDirectory;

import '../config/models/vod_config.dart';
import '../net/http_client_factory.dart';
import 'models/vod_models.dart';
import 'netdisk_public_share.dart';

part 'site_detail_web_html.dart';
part 'site_detail_playback_html.dart';
part 'site_detail_webview.dart';

enum SiteDetailWebStatus {
  shares,
  verificationRequired,
  noShares,
  unavailable,
  cancelled,
  verificationTimeout,
  runtimeMissing,
  browserUnavailable,
}

class SiteDetailWebResult {
  final SiteDetailWebStatus status;

  /// Always the declared detail URL, never a challenge redirect or share URL.
  final Uri page;
  final List<NetdiskShareLink> links;

  SiteDetailWebResult({
    required this.status,
    required this.page,
    Iterable<NetdiskShareLink> links = const [],
  }) : links = List.unmodifiable(links);
}

const siteDetailHtmlMaxBytes = 1024 * 1024;
const _maxPages = 6;
const _requestTime = Duration(seconds: 5);
const _totalTime = Duration(seconds: 15);
final _rootPattern = RegExp(
  r'^https?://([a-z0-9.-]+)(?::([0-9]{1,5}))?/?$',
  caseSensitive: false,
);
final _dnsLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _publicSuffix = RegExp(r'^(?:[a-z]{2,63}|xn--[a-z0-9-]+)$');
final _detailPath = RegExp(
  r'^/(?:index\.php/)?(?:voddetail/|(?:vod/)?detail/(?:id/)?)'
  r'[a-z0-9][a-z0-9_-]{0,127}\.s?html?$',
  caseSensitive: false,
);

Uri? _siteRoot(String value) {
  if (value.length > 320) return null;
  final match = _rootPattern.firstMatch(value);
  if (match == null || match.end != value.length) return null;
  final host = match[1]!.toLowerCase();
  final labels = host.split('.');
  if (host.length > 253 ||
      labels.length < 2 ||
      !labels.every(_dnsLabel.hasMatch) ||
      !_publicSuffix.hasMatch(labels.last) ||
      host.endsWith('.home.arpa') ||
      const {
        'local',
        'localhost',
        'internal',
        'lan',
        'onion',
      }.contains(labels.last)) {
    return null;
  }
  final port = match[2] == null ? null : int.tryParse(match[2]!);
  if (port != null && (port == 0 || port > 65535)) return null;
  if (isNetdiskShareHost(host)) return null;
  return Uri(
    scheme: value.substring(0, value.indexOf(':')).toLowerCase(),
    host: host,
    port: port,
  );
}

bool _eligiblePage(Uri page) =>
    page.hasAuthority &&
    (page.isScheme('http') || page.isScheme('https')) &&
    !page.hasQuery &&
    !page.hasFragment &&
    _detailPath.hasMatch(page.path) &&
    _siteRoot('${page.scheme}://${page.authority}') != null;

/// Needs BOTH an explicit HTML route from this card/plugin and site roots
/// from this site's named `ext.site` field. Neither an opaque/numeric ID nor
/// an API, subscription, poster, script or jar URL is evidence of a page.
List<Uri> siteDetailPageCandidates(Site site, String vodId) {
  final ext = site.ext;
  if (ext == null || ext.length > 32768 || vodId.length > 640) return const [];
  final Object? decoded;
  try {
    decoded = jsonDecode(ext);
  } on FormatException {
    return const [];
  }
  final field = decoded is Map ? decoded['site'] : null;
  final values = field is List
      ? field.take(32).whereType<String>()
      : field is String
      ? [field]
      : const <String>[];
  final roots = <Uri>{};
  for (final value in values) {
    final root = _siteRoot(value.trim());
    if (root != null) roots.add(root);
    if (roots.length == _maxPages) break;
  }
  if (roots.isEmpty) return const [];
  var path = vodId.trim();
  // Check the literal path before Uri can normalize dot segments or escapes.
  final scheme = path.indexOf('://');
  if (scheme >= 0) {
    final slash = path.indexOf('/', scheme + 3);
    if (slash < 0) return const [];
    final root = _siteRoot(path.substring(0, slash));
    path = path.substring(slash);
    if (root == null || !roots.contains(root) || !_detailPath.hasMatch(path)) {
      return const [];
    }
    return [root.replace(path: path)];
  } else if (!path.startsWith('/')) {
    path = '/$path';
  }
  if (!_detailPath.hasMatch(path)) return const [];
  return List.unmodifiable(roots.map((root) => root.replace(path: path)));
}

SiteDetailWebResult _result(Uri page, SiteDetailWebStatus status) =>
    SiteDetailWebResult(page: page, status: status);

void _checkCancelled(CancelToken token) {
  final error = token.cancelError;
  if (error != null) throw error;
}

/// Only inaccessible mirrors are retried. A challenge belongs to the current
/// origin: the user and the DOM reader continue in the same WebView2 instance.
Future<SiteDetailWebResult> loadSiteDetailWeb(
  List<Uri> pages,
  String title, {
  required CancelToken cancelToken,
  bool Function()? mayPresentVerification,
  void Function()? onVerificationShown,
}) async {
  _checkCancelled(cancelToken);
  if (pages.isEmpty || !_eligiblePage(pages.first)) {
    return _result(Uri(), SiteDetailWebStatus.unavailable);
  }
  var result = _result(pages.first, SiteDetailWebStatus.unavailable);
  if (!_validTitle(title)) return result;
  final clock = Stopwatch()..start();
  final candidates = pages
      .take(_maxPages)
      .where((p) => p.path == pages.first.path && _eligiblePage(p))
      .toSet();
  for (final page in candidates) {
    _checkCancelled(cancelToken);
    final remaining = _totalTime - clock.elapsed;
    if (remaining <= Duration.zero) break;
    final client = HttpClientFactory.createHttpClient(
      connectionTimeout: const Duration(seconds: 3),
    );
    final cancelled = Completer<SiteDetailWebResult>();
    final listener = cancelToken.whenCancel.asStream().listen(
      cancelled.completeError,
    );
    try {
      result = await Future.any([
        _getPage(client, page, title),
        cancelled.future,
      ]).timeout(remaining < _requestTime ? remaining : _requestTime);
    } on Exception {
      _checkCancelled(cancelToken);
      result = _result(page, SiteDetailWebStatus.unavailable);
    } on StateError {
      // For example, an invalid explicitly configured outbound proxy.
      result = _result(page, SiteDetailWebStatus.unavailable);
    } finally {
      client.close(force: true);
      unawaited(listener.cancel());
    }
    _checkCancelled(cancelToken);
    if (result.status == SiteDetailWebStatus.verificationRequired) {
      return _readVerifiedPage(
        page,
        title,
        cancelToken,
        mayPresentVerification,
        onVerificationShown,
      );
    }
    if (result.status != SiteDetailWebStatus.unavailable) break;
  }
  return result;
}

final _cfChallenge = RegExp(
  r'''\b_cf_chl_opt\s{0,16}=|/cdn-cgi/(?:challenge-platform/[^\s"'<>]{0,100}orchestrate/|l/chk_(?:jschl|captcha))'''
  r'''|\bid\s{0,16}=\s{0,16}["']?(?:cf-browser-verification|cf-challenge-running|cf-chl-[\w-]+|challenge-running|challenge-stage|challenge-form)\b'''
  r'''|<title\b[^<>]{0,200}>\s{0,24}(?:just a moment[.\s…]{0,24}|attention required[^<>]{0,80}cloudflare\s{0,24})</title'''
  r'''|enable javascript and cookies to continue''',
  caseSensitive: false,
);
final _cfAsset = RegExp(
  r'cloudflare|/cdn-cgi/challenge-platform/|cf-turnstile',
  caseSensitive: false,
);
final _cfWidget = RegExp(
  r'''<iframe\b[^<>]{0,768}\bsrc\s*=\s*["'](?:https:)?//challenges\.cloudflare\.com/'''
  r'''|<(?:div|form)\b[^<>]{0,768}\bclass\s*=\s*["'][^"'<>]{0,128}\bcf-turnstile\b''',
  caseSensitive: false,
);
final _humanCheck = RegExp(
  r'verify(?:ing)? (?:that |if )?you are human|checking (?:your browser|if you are human)|'
  r'security verification|人机验证|安全验证|验证您是否是真人|验证您是真人',
  caseSensitive: false,
);
bool _challengeHtml(String html) =>
    _cfChallenge.hasMatch(html) ||
    (_cfAsset.hasMatch(html) && _humanCheck.hasMatch(html));

Future<SiteDetailWebResult> _getPage(
  HttpClient client,
  Uri page,
  String title,
) async {
  final request = await client.getUrl(page);
  request.followRedirects = false;
  request.headers.set(
    HttpHeaders.acceptHeader,
    'text/html, application/xhtml+xml',
  );
  final response = await request.close();
  final headers = response.headers;
  final verification = _result(page, SiteDetailWebStatus.verificationRequired);
  final unavailable = _result(page, SiteDetailWebStatus.unavailable);
  if ((headers['cf-mitigated'] ?? const <String>[]).any(
    (v) => v.trim().toLowerCase() == 'challenge',
  )) {
    return verification;
  }
  // Do not follow Location, Refresh, <base>, scripts, links, or subresources.
  // In particular there is no cookie jar or browser/site header state here.
  if (response.isRedirect) {
    final location = headers.value(HttpHeaders.locationHeader) ?? '';
    if (location.contains('/cdn-cgi/challenge-platform/') ||
        location.contains('/cdn-cgi/l/chk_') ||
        location.contains('__cf_chl_')) {
      return verification;
    }
  }
  final mime = headers.contentType?.mimeType.toLowerCase();
  final acceptBody =
      response.statusCode == HttpStatus.ok &&
      const {
        null,
        'text/html',
        'application/xhtml+xml',
        'text/plain',
      }.contains(mime) &&
      response.contentLength <= siteDetailHtmlMaxBytes;
  // On error/oversize/non-HTML responses inspect a prefix for a challenge,
  // but never collect shares. Count decompressed bytes, not Content-Length.
  final limit = acceptBody ? siteDetailHtmlMaxBytes : 32768;
  var size = 0, overflow = false;
  Stream<List<int>> boundedBody() async* {
    await for (final chunk in response) {
      final room = limit - size;
      if (chunk.length > room) {
        overflow = true;
        if (room > 0) yield chunk.sublist(0, room);
        return;
      }
      size += chunk.length;
      yield chunk;
      if (!acceptBody && size == limit) return;
    }
  }

  final html = StringBuffer();
  var tail = '';
  var sawAsset = false, sawHuman = false;
  await for (final part in const Utf8Decoder(
    allowMalformed: true,
  ).bind(boundedBody())) {
    final window = '$tail$part';
    sawAsset = sawAsset || _cfAsset.hasMatch(window);
    sawHuman = sawHuman || _humanCheck.hasMatch(window);
    if (_cfChallenge.hasMatch(window) ||
        (sawAsset && sawHuman) ||
        (!acceptBody && _cfWidget.hasMatch(window))) {
      return verification;
    }
    tail = window.substring(math.max(0, window.length - 512));
    if (acceptBody) html.write(part);
  }
  if (!acceptBody || overflow) return unavailable;
  return parseSiteDetailHtml(html.toString(), page, title);
}

/// 正文未绑定实际请求 URL 时，还须核对页面地址或原站标记的影片 ID。
SiteDetailWebResult parseSiteDetailHtml(
  String html,
  Uri page,
  String title, {
  bool requirePageIdentity = false,
}) {
  if (!_eligiblePage(page)) {
    return _result(Uri(), SiteDetailWebStatus.unavailable);
  }
  if (_challengeHtml(
    html.length <= siteDetailHtmlMaxBytes ? html : html.substring(0, 32768),
  )) {
    return _result(page, SiteDetailWebStatus.verificationRequired);
  }
  if (!_validTitle(title) || html.length > siteDetailHtmlMaxBytes) {
    return _result(page, SiteDetailWebStatus.unavailable);
  }
  try {
    final detail = _parseMoviePage(
      html,
      page,
      title,
      requirePageIdentity: requirePageIdentity,
    );
    // An embedded widget alone is not evidence against an identified movie;
    // a widget-only interstitial, however, must not trigger mirror fallback.
    if (detail.status == SiteDetailWebStatus.unavailable &&
        _cfWidget.hasMatch(html)) {
      return _result(page, SiteDetailWebStatus.verificationRequired);
    }
    return detail;
  } on FormatException {
    return _result(page, SiteDetailWebStatus.unavailable);
  }
}
