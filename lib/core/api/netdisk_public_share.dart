import 'dart:convert';

/// A known public share route, not a playback or authorization URL.
class NetdiskShareLink {
  final String provider;
  final String url;

  const NetdiskShareLink({required this.provider, required this.url});

  @override
  bool operator ==(Object other) =>
      other is NetdiskShareLink && other.provider == provider && other.url == url;

  @override
  int get hashCode => Object.hash(provider, url);

  @override
  String toString() => '$provider $url';
}

const _providers = {
  'pan.quark.cn': '夸克网盘',
  'alipan.com': '阿里云盘',
  'aliyundrive.com': '阿里云盘',
  'pan.baidu.com': '百度网盘',
  'drive.uc.cn': 'UC 网盘',
  'fast.uc.cn': 'UC 网盘',
  'cloud.189.cn': '天翼云盘',
  '115.com': '115 网盘',
  '115cdn.com': '115 网盘',
  'anxia.com': '115 网盘',
  '123pan.com': '123 云盘',
  '123pan.cn': '123 云盘',
  '123684.com': '123 云盘',
  '123865.com': '123 云盘',
  '123912.com': '123 云盘',
  '123592.com': '123 云盘',
  'pan.xunlei.com': '迅雷云盘',
  'caiyun.139.com': '移动云盘',
  'yun.139.com': '移动云盘',
};

String? _shareProvider(String host) => _providers[host] ??
    (host.startsWith('www.') ? _providers[host.substring(4)] : null);

bool isNetdiskShareHost(String host) => _shareProvider(host.toLowerCase()) != null;

/// Classify the entire address. Never unwrap a parser URL, JSON or an embedded link.
NetdiskShareLink? publicNetdiskShareAddress(String address) {
  final value = address.trim();
  if (value.isEmpty || value.contains(RegExp(r'''[\s<>"'|\\]'''))) return null;
  final uri = Uri.tryParse(value);
  if (uri == null) return null;
  if (uri.hasScheme) return _publicShare(value);
  return _publicShare(value.startsWith('//') ? 'https:$value' : 'https://$value');
}

// Consume the outer URL including reserved characters in its path/query/fragment.
// A nested URL is not an independent share, even if it has a known share host.
final _linkPattern = RegExp(
  r'''(?<![\w./@?&=%-])(?:((?:[a-z][a-z0-9+.-]*:|(?<!:))//)|(?=(?:www\.)?(?:'''
  '${_providers.keys.map(RegExp.escape).join('|')}'
  r''')(?::\d+)?/))[^\s"'<>，。；、！？：（）【】「」《》]+''',
  caseSensitive: false,
);
final _trailingPunctuation = RegExp(r'[.,;:!?)\]}>]+$');
final _episodeLabel = RegExp(r'''[^#$/?&=%@<>"'{}\r\n]{1,128}\$''');
final _htmlAmpersand = RegExp(r'&(?:amp|#0*38|#x0*26);', caseSensitive: false);
final _shortShare = RegExp(r'^/s/[a-zA-Z0-9_-]{1,128}(?:\.html)?/?$');
final _aliShare = RegExp(r'^/s/[a-zA-Z0-9_-]{1,128}/folder/[a-zA-Z0-9_-]{1,128}/?$');
final _telecomShare = RegExp(r'^/t/[a-zA-Z0-9_-]{1,128}/?$');
final _mobileShare = RegExp(r'^/[wm]/i/[a-zA-Z0-9_-]{1,128}/?$');
final _shareCode = RegExp(r'^[a-zA-Z0-9_-]{1,128}$');
final _accessCode = RegExp(r'^[a-zA-Z0-9_-]{1,12}$');
final _base64Token = RegExp(r'^(?:base64:)?[A-Za-z0-9_+/\-]+=*$');
final _encodedToken = RegExp(r'^\S*%[a-fA-F0-9]{2}\S*$');
final _jsonArray = RegExp(r'^\[\s*(?:[\[\]{"]|null\b|true\b|false\b)');

String _fieldKey(String field) => field.toLowerCase().replaceAll('_', '');

/// Fields known to carry share evidence on a TVBox catalog row or line.
const netdiskShareFields = [
  'share', 'shares', 'share_url', 'share_urls', 'share_link', 'share_links',
  'share_info', 'share_list', 'vod_share', 'vod_shares', 'vod_share_url',
  'vod_share_urls', 'vod_share_link', 'vod_share_links', 'pan_share', 'pan_url',
  'netdisk_share', 'netdisk_url', 'vod_content', 'content', 'des', 'desc',
  'description', 'vod_description', 'vod_blurb', 'vod_remarks', 'remarks',
  'vod_remark', 'note', 'vod_note', 'state', 'vod_play_from', 'vod_play_url',
  'play_url', 'play_urls', 'play_list', 'play_sources',
];
final _siteFields = netdiskShareFields.map(_fieldKey).toSet();
const _payloadFields = {
  'url', 'urls', 'link', 'links', 'value', 'values', 'data', 'result',
  'originalurl', 'sourceurl', 'episodes', 'sources', 'lines', 'items',
  'quark', 'uc', 'baidu', 'ali', 'aliyun', 'alipan', '189', '115', '123',
  'xunlei', '139',
};
const _packedFields = {'vodplayurl', 'playurl', 'playurls', 'playlist'};

/// Retain only public URLs from a catalog response; don't preserve raw secrets
/// from a structured play/share payload in the catalog model.
List<String> netdiskShareUrlsFromSiteFields(Map<String, dynamic> json) {
  // Keep ID and playlist evidence ahead of descriptions regardless of field order.
  final links = [..._sharesIn(json['vod_id'] ?? json['id'], 0)];
  final descriptions = <NetdiskShareLink>[];
  for (final entry in json.entries) {
    final key = _fieldKey(entry.key);
    if (_packedFields.contains(key)) {
      links.addAll(_sharesIn(entry.value, 0, packed: true));
    } else if (_siteFields.contains(key)) {
      descriptions.addAll(_sharesIn(entry.value, 0));
    }
  }
  if (links.isEmpty && descriptions.isEmpty) return const [];
  links.addAll(descriptions);
  return List.unmodifiable(uniqueNetdiskShareLinks(links).map((link) => link.url));
}

List<NetdiskShareLink> extractNetdiskShareLinksFromValue(
  Object? value, {
  bool packed = false,
}) => uniqueNetdiskShareLinks(_sharesIn(value, 0, packed: packed));

List<NetdiskShareLink> extractNetdiskShareLinksFromText(String text) =>
    extractNetdiskShareLinksFromValue(text);

Iterable<NetdiskShareLink> _sharesIn(Object? value, int depth, {bool packed = false}) sync* {
  if (depth > 8) return;
  if (value is Map) {
    for (final entry in value.entries) {
      if (entry.key is! String) continue;
      final key = _fieldKey(entry.key as String);
      if (_siteFields.contains(key) || _payloadFields.contains(key)) {
        yield* _sharesIn(entry.value, depth + 1, packed: _packedFields.contains(key));
      }
    }
  } else if (value is List) {
    for (final part in value) {
      yield* _sharesIn(part, depth + 1, packed: packed);
    }
  } else if (value is String) {
    final trimmed = value.trim();
    final text = trimmed.contains('&') ? trimmed.replaceAll(_htmlAmpersand, '&') : trimmed;
    if (text.isEmpty) return;
    if (text.contains(r'$') && (packed || _episodeLabel.matchAsPrefix(text) != null)) {
      final fields = _playlistTokens(text).toList();
      if (fields.length != 1 || fields.single != text) {
        for (final field in fields) {
          yield* _sharesIn(field, depth + 1);
        }
        return;
      }
    }
    if (_isJson(text)) {
      try {
        yield* _sharesIn(jsonDecode(text), depth + 1, packed: packed);
      } on FormatException {
        // Don't scrape arbitrary fields from malformed JSON.
      }
      return;
    }
    // Every literal route requires a slash. Encoded tokens below need not have one.
    if (text.contains('/')) {
      final decoded = text.replaceAll(r'\/', '/');
      for (final match in _linkPattern.allMatches(decoded)) {
        final raw = match[0]!.replaceFirst(_trailingPunctuation, '');
        final url = switch (match[1]) {
          null => 'https://$raw',
          '//' => 'https:$raw',
          _ => raw,
        };
        final share = _publicShare(url);
        if (share != null) yield share;
      }
      if (decoded.contains('://')) return;
    }
    // Only unwrap a whole, reversible token. Never decode fields of an outer URL
    // or reconstruct a share from file IDs, session tokens, or credentials.
    if (text.length > 4096) return;
    String? unwrapped;
    try {
      if (text.contains('%') && _encodedToken.hasMatch(text)) {
        unwrapped = Uri.decodeComponent(text);
      } else if (text.length >= 16 && _base64Token.hasMatch(text)) {
        final body = text.startsWith('base64:') ? text.substring(7) : text;
        unwrapped = utf8.decode(base64.decode(base64.normalize(body)));
      }
    } on FormatException {
      return;
    }
    if (unwrapped == null) return;
    final inner = unwrapped.trim();
    if (_isJson(inner) || _linkPattern.matchAsPrefix(inner) != null ||
        (inner != text && _encodedToken.hasMatch(inner) && depth < 2)) {
      yield* _sharesIn(inner, depth + 1, packed: packed);
    }
  }
}

bool _isJson(String value) =>
    value.startsWith('{') || _jsonArray.hasMatch(value) || value.startsWith('"');

// TVBox's named entries are name$url#name$url, with $$$ between lines.
// Bare #/$ inside an address are not delimiters unless a new named entry follows.
Iterable<String> _playlistTokens(String value) sync* {
  var start = 0;
  var label = _episodeLabel.matchAsPrefix(value);
  var depth = 0;
  var quoted = false;
  var escaped = false;
  for (var i = 0; i < value.length; i++) {
    final char = value[i];
    if (quoted) {
      if (escaped) {
        escaped = false;
      } else if (char == '\\') {
        escaped = true;
      } else if (char == '"') {
        quoted = false;
      }
    } else if (char == '"' && (depth > 0 || i == start)) {
      quoted = true;
    } else if (char == '{' || char == '[') {
      depth++;
    } else if (depth > 0 && (char == '}' || char == ']')) {
      depth--;
    } else if (depth == 0) {
      if (label?.end == i + 1) {
        start = i + 1;
        label = null;
      } else if (char == '#' || value.startsWith(r'$$$', i)) {
        final next = i + (char == '#' ? 1 : 3);
        final nextLabel = _episodeLabel.matchAsPrefix(value, next);
        if (nextLabel == null) continue;
        if (i > start) yield value.substring(start, i);
        start = next;
        i = next - 1;
        label = nextLabel;
      }
    }
  }
  if (start < value.length) yield value.substring(start);
}

NetdiskShareLink? _publicShare(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.userInfo.isNotEmpty || uri.hasPort || uri.authority.contains('@')) {
    return null;
  }
  final host = uri.host;
  final provider = _shareProvider(host);
  if (provider == null) return null;

  final path = uri.path;
  final query = <String, String>{};
  String? mobileCode;
  String? mobileRoute;
  var codeQuery = uri.query;
  bool keep(String name) {
    final value = _queryValue(uri.query, name, _shareCode);
    if (value == null) return false;
    query[name] = value;
    return true;
  }
  final matched = _shortShare.hasMatch(path) || (switch (provider) {
    '阿里云盘' => _aliShare.hasMatch(path),
    '百度网盘' => ((path == '/share/init' || path == '/wap/init') && keep('surl')) ||
        (path == '/share/link' && keep('shareid') && keep('uk')),
    '天翼云盘' => _telecomShare.hasMatch(path) || (path == '/web/share' && keep('code')),
    '移动云盘' => switch (path) {
      '/m/i' => _shareCode.hasMatch(mobileCode = uri.query.split('&').first),
      '/shareweb/' => _mobileShare.hasMatch(mobileRoute = uri.fragment.split('?').first),
      _ => false,
    },
    _ => false,
  });
  if (!matched) return null;

  // Only short, public extraction codes can be carried through. Tokens, cookies,
  // signatures, redirect URLs and all unknown parameters are discarded.
  if (mobileRoute != null) {
    final start = uri.fragment.indexOf('?');
    codeQuery = start < 0 ? '' : uri.fragment.substring(start + 1);
  }
  final publicCodeNames = switch (provider) {
    '115 网盘' => const ['password', 'pwd'],
    '天翼云盘' => const ['accessCode', 'pwd'],
    _ => const ['pwd', 'passcode'],
  };
  for (final name in publicCodeNames) {
    final code = _queryValue(codeQuery, name, _accessCode);
    if (code != null) query[name] = code;
  }
  final params = [
    if (mobileCode != null) mobileCode,
    for (final entry in query.entries) '${entry.key}=${entry.value}',
  ];
  final suffix = params.isEmpty ? '' : '?${params.join('&')}';
  return NetdiskShareLink(
    provider: provider,
    url: 'https://$host$path${mobileRoute == null ? suffix : '#$mobileRoute$suffix'}',
  );
}

String? _queryValue(String query, String key, RegExp allowed) {
  final prefix = '$key=';
  for (final part in query.split('&')) {
    if (!part.startsWith(prefix)) continue;
    final raw = part.substring(prefix.length);
    try {
      final value = Uri.decodeComponent(raw);
      if (allowed.hasMatch(value)) return value;
    } on FormatException {
      continue;
    }
  }
  return null;
}

final _publicCodeTail = RegExp(
  r'[?&](?:pwd|passcode|password|accessCode)=[a-zA-Z0-9_-]+'
  r'(?:&(?:pwd|passcode|password|accessCode)=[a-zA-Z0-9_-]+)*$',
);

List<NetdiskShareLink> uniqueNetdiskShareLinks(Iterable<NetdiskShareLink> links) {
  final byUrl = {for (final link in links) link.url: link};
  final bare = {
    for (final url in byUrl.keys)
      if (_publicCodeTail.hasMatch(url)) url.replaceFirst(_publicCodeTail, ''),
  };
  return [for (final link in byUrl.values) if (!bare.contains(link.url)) link];
}
