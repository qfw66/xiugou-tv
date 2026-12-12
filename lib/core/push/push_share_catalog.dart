import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../api/models/vod_models.dart';
import '../api/netdisk_public_share.dart';
import '../config/models/vod_config.dart';

/// The public share adapters with known category/detail and player contracts.
bool isShareSpider(Site site) =>
    site.isJarSource &&
    (site.api == 'csp_Push' ||
        site.api == 'csp_PushGuard' ||
        site.api == 'csp_QuarkShare');
bool supportsPushShare(Site site, NetdiskShareLink share) =>
    isShareSpider(site) && share.provider == '夸克网盘';

const _sharePrefix = 'push-share:';
const _filePrefix = 'push-file:';
NetdiskShareLink? historyPushShare(String vodId) => vodId.startsWith(_sharePrefix)
    ? publicNetdiskShareAddress(vodId.substring(_sharePrefix.length).split('|').first)
    : null;

// QuarkShare supplies nested folder and detail IDs in categoryContent.
// Only retain an actual public file route belonging to the original share.
bool pgShareCardId(NetdiskShareLink share, String id) {
  final base = id.split('#').first;
  final url = publicNetdiskShareAddress(base);
  return url != null &&
      Uri.parse(url.url).path == Uri.parse(share.url).path &&
      Uri.parse(url.url).host == Uri.parse(share.url).host &&
      RegExp(
        r'^https?://[^?#]+(?:\?pwd=[\w-]{0,12})?#/list/share/(?:_FN__FOLDER|[a-fA-F0-9]{32}(?:_FN_[^?#|\x00-\x1f]+)?)(?:\?pwd=[\w-]{0,12})?$',
      ).hasMatch(id);
}

final _pgFolderFid = RegExp(r'#/list/share/([a-fA-F0-9]{32})(?:_|\?|$)');
String pgFolderKey(String id) => _pgFolderFid.firstMatch(id)?[1]?.toLowerCase() ?? id;

bool isPgPack(VodItem card) => !card.isFolder &&
    card.id.split('#').last.split('?').first.endsWith('_FOLDER');

// PG can expose sidecars alongside videos. Keep extensionless spider labels.
final _sidecar = RegExp(
  r'\.(?:srt|ass|ssa|vtt|sub|idx|sup|nfo|txt|pdf|md|docx?|xlsx?|jpe?g|png|gif|webp|bmp|torrent|zip|rar|7z|url)$',
  caseSensitive: false,
);

Future<List<VodItem>> pgShareFolder(
  NetdiskShareLink share,
  Future<VodPageResult> Function(int) load,
  void Function() check,
) async {
  final cards = <String, VodItem>{};
  var unchangedPages = 0;
  for (var page = 1;; page++) {
    final result = await load(page);
    check();
    final before = cards.length;
    for (final card in result.list) {
      if (card.action == null && pgShareCardId(share, card.id)) {
        cards.putIfAbsent(card.isFolder ? pgFolderKey(card.id) : card.id, () => card);
      }
    }
    if (result.list.isEmpty || page >= result.pageCount) break;
    // A single overlapping page can precede more files. Two pages without a
    // new card also bound spiders that replay the last page indefinitely.
    unchangedPages = cards.length == before ? unchangedPages + 1 : 0;
    if (unchangedPages >= 2) break;
  }
  final packs = cards.values.where(isPgPack).toList();
  final hasFolders = cards.values.any((c) => c.isFolder);
  final files = cards.values.where((c) => !c.isFolder && !isPgPack(c) && !_sidecar.hasMatch(c.name.trim()));
  // A single leaf pack provides the complete playlist (and episode switching).
  // In a mixed directory expose its actual child folders and individual files.
  if (!hasFolders && packs.length == 1) return packs;
  final items = [
    ...cards.values.where((c) => c.isFolder),
    ...files,
    if (files.isEmpty || !hasFolders) ...packs,
  ];
  items.sort((a, b) {
    if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
    final order = _compareNames(a.name, b.name);
    return order != 0 ? order : a.id.compareTo(b.id);
  });
  return items;
}

String shareDetailId(String vodId) {
  final share = historyPushShare(vodId)!;
  final split = vodId.indexOf('|');
  if (split < 0) return share.url;
  final id = Uri.decodeComponent(vodId.substring(split + 1));
  if (!pgShareCardId(share, id)) throw PushShareFailure.expired;
  return id;
}

/// In-memory session address. Preserve the raw handle for the owning spider.
/// Flag distinguishes different resolvers accepting the exact same handle.
String _sessionAddress(String fileId, String flag, String handle) =>
    '$_filePrefix$fileId:${Uri.encodeComponent(flag)}:$handle';

typedef PushFile = ({String id, String handle});
PushFile? pushFile(String address) {
  if (!address.startsWith(_filePrefix)) return null;
  const separator = _filePrefix.length + 64;
  if (address.length <= separator || address[separator] != ':') return null;
  final id = address.substring(_filePrefix.length, separator);
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(id)) return null;
  final flagEnd = address.indexOf(':', separator + 1);
  if (flagEnd < 0 || flagEnd == address.length - 1) return null;
  return (id: id, handle: address.substring(flagEnd + 1));
}

final _pgQuark = RegExp(r'^[a-zA-Z0-9_-]+\+[^+]*\+([a-fA-F0-9]{32})_[a-fA-F0-9]{32}\+');
String _identity(String handle) {
  // The first 32-digit field in PG's share+code+fid_suffix+... is the file ID.
  String? fid = _pgQuark.firstMatch(handle)?[1];
  if (fid == null && handle.startsWith('{')) {
    try {
      final obj = jsonDecode(handle);
      if (obj is Map) {
        final value = obj['fid'] ?? obj['file_id'];
        if (value is String && value.isNotEmpty || value is int) fid = '$value';
      }
    } on FormatException {
      /* An opaque spider ID is still usable. */
    }
  }
  if (fid == null && handle.length <= 32 * 1024) {
    try {
      final route = jsonDecode(utf8.decode(base64.decode(handle)));
      if (route is Map && route['a'] == 'quark' && route['b'] is String) {
        final file = jsonDecode(route['b'] as String);
        if (file is Map && file['a'] is String && file['c'] is String &&
            RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(file['a'] as String) &&
            RegExp(r'^[a-zA-Z0-9]{12}$').hasMatch(file['c'] as String)) {
          fid = (file['a'] as String).toLowerCase();
        }
      }
    } on FormatException {
      /* Unknown handles retain their existing opaque identity. */
    }
  }
  return sha256.convert(utf8.encode(fid == null ? 'handle:$handle' : 'fid:$fid')).toString();
}

final _numberRuns = RegExp(r'\d+|\D+');
final _sizePrefix = RegExp(r'^\s*\[\s*\d+(?:\.\d+)?\s*[KMGT]i?B\s*\]\s*', caseSensitive: false);
int _compareNames(String left, String right) {
  List<String> parts(String name) => _numberRuns
      .allMatches(name.replaceFirst(_sizePrefix, '').toLowerCase())
      .map((m) => m[0]!)
      .toList();
  final a = parts(left), b = parts(right);
  for (var i = 0; i < a.length && i < b.length; i++) {
    final x = a[i], y = b[i];
    if (x == y) continue;
    final n = BigInt.tryParse(x), m = BigInt.tryParse(y);
    final order = n != null && m != null ? n.compareTo(m) : x.compareTo(y);
    if (order != 0) return order;
  }
  return a.length.compareTo(b.length);
}

class PushShareFailure extends FormatException {
  const PushShareFailure(super.message);
  static const html = PushShareFailure('站源返回了分享页或 HTML 网页，请换一条线路或推送站');
  static const login = PushShareFailure('站源要求登录网盘，请在该站配置中心登录或更换推送站');
  static const expired = PushShareFailure('分享已失效或被取消，请检查分享地址');
  static const empty = PushShareFailure('站源没有列出可播文件，请检查分享和提取码或更换推送站');

  static PushShareFailure? fromMessage(String text) {
    if (RegExp(
      '登录|登陆|未认证|请先配置.*(?:Cookie|夸克)|login required|unauthorized',
      caseSensitive: false,
    ).hasMatch(text)) {
      return login;
    }
    if (RegExp('已失效|已取消|已过期|不存在|取消分享|分享失效|expired|not found', caseSensitive: false).hasMatch(text)) {
      return expired;
    }
    if (RegExp(r'^\s*(?:<!doctype\s+html|<html\b)', caseSensitive: false).hasMatch(text)) {
      return html;
    }
    return null;
  }
}

typedef PushFileLocation = ({int line, int index});

class PushShareCatalog {
  final VodDetail detail;
  final List<PushFileLocation> files;
  const PushShareCatalog._(this.detail, this.files);

  static PushFileLocation? locate(VodDetail detail, String fileId, {String? preferredLine}) {
    PushFileLocation? first;
    for (final (i, line) in detail.sources.indexed) {
      final index = line.episodes.indexWhere((e) => pushFile(e.url)?.id == fileId);
      if (index < 0) continue;
      final location = (line: i, index: index);
      if (line.name == preferredLine) return location;
      first ??= location;
    }
    return first;
  }

  factory PushShareCatalog.fromDetail(
    Site site,
    NetdiskShareLink share,
    VodDetail? raw, {
    String? title,
    String? detailId,
  }) {
    if (raw == null) throw PushShareFailure.empty;
    final lines = <(String, Map<String, String>)>[];
    final names = <String, String>{};
    for (final line in raw.sources) {
      final ids = <String, String>{};
      for (final ep in line.episodes) {
        final handle = ep.url.trim();
        if (handle.isEmpty || _sidecar.hasMatch(ep.name.trim())) continue;
        final id = _identity(handle);
        ids.putIfAbsent(id, () => handle);
        names.putIfAbsent(id, () => ep.name.trim().isEmpty ? '正片' : ep.name.trim());
      }
      if (ids.isNotEmpty) lines.add((line.name, ids));
    }
    if (names.isEmpty) {
      throw PushShareFailure.fromMessage(
            '${raw.item.name} ${raw.item.remarks ?? ''} ${raw.item.content ?? ''}',
          ) ??
          PushShareFailure.empty;
    }
    final ordered = names.keys.toList()
      ..sort((a, b) {
        final order = _compareNames(names[a]!, names[b]!);
        return order == 0 ? a.compareTo(b) : order;
      });
    final counts = <String, int>{};
    for (final name in names.values) {
      counts.update(name, (n) => n + 1, ifAbsent: () => 1);
    }
    final suffixes = <String, int>{};
    final labels = {
      for (final id in ordered)
        id: counts[names[id]] == 1
            ? names[id]!
            : '${names[id]}（${suffixes.update(names[id]!, (n) => n + 1, ifAbsent: () => 1)}）',
    };
    final sources = <PlayFrom>[];
    final positions = <String, PushFileLocation>{};
    for (final (flag, handles) in lines) {
      final episodes = <VodEpisode>[];
      for (final id in ordered) {
        final handle = handles[id];
        if (handle == null) continue;
        positions.putIfAbsent(id, () => (line: sources.length, index: episodes.length));
        episodes.add(VodEpisode(name: labels[id]!, url: _sessionAddress(id, flag, handle)));
      }
      sources.add(PlayFrom(name: flag, episodes: episodes));
    }
    final displayTitle = title?.trim() ?? '';
    final route = detailId == null || detailId == share.url ? '' : '|${Uri.encodeComponent(detailId)}';
    final vodId = '$_sharePrefix${share.url}$route';
    final item = raw.item.copyWith(
      id: vodId,
      siteKey: site.key,
      siteName: site.name,
      name: displayTitle.isNotEmpty
          ? displayTitle
          : raw.item.name.trim().isEmpty || publicNetdiskShareAddress(raw.item.name) != null
          ? '${share.provider}分享'
          : raw.item.name,
    );
    return PushShareCatalog._(VodDetail(item: item, sources: sources), [
      for (final id in ordered) positions[id]!,
    ]);
  }
}
