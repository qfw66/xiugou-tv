part of 'site_detail_web.dart';

/// Reads declared playlists in an identified movie document. No navigation,
/// script execution, guessed episode IDs, or netdisk directory expansion.
List<PlayFrom> parseSiteDetailPlaybackHtml(
  String html,
  Uri page,
  String title, {
  bool requirePageIdentity = false,
}) {
  if (!_eligiblePage(page) ||
      !_validTitle(title) ||
      html.length > siteDetailHtmlMaxBytes ||
      _challengeHtml(html)) {
    return const [];
  }
  try {
    if (!_sameDocument(
      _document(html),
      page,
      _key(title),
      requirePageIdentity: requirePageIdentity,
    )) {
      return const [];
    }
    final document = html5.parse(html);
    bool relevant(dom.Element node) {
      for (
        dom.Element? current = node;
        current != null;
        current = current.parent
      ) {
        final attributes = <String, String>{
          for (final attr in current.attributes.entries)
            if (attr.key is String) attr.key as String: attr.value,
        };
        final marker = _Element(
          current.localName == 'script' ? 'div' : current.localName!,
          attributes,
        );
        if (_excluded(marker) ||
            !_ownerMatches(marker, page, _key(title)) ||
            _foreignDetail(marker, page) ||
            current.classes.contains('module-downlist') ||
            current.classes.contains('downtab-item') ||
            current.id == 'download-list') {
          return false;
        }
      }
      return true;
    }

    // A literal JSON playlist retains the plugin's opaque IDs and exact flags.
    // Only complete JSON / one simple literal assignment is accepted, never JS
    // expressions (JSON.parse, atob, eval, function calls, concatenation, etc.).
    final scripted = <PlayFrom>[];
    for (final script in document.querySelectorAll('script').take(64)) {
      if (!relevant(script) || script.attributes.containsKey('src')) continue;
      var text = script.text.trim();
      var playerObject = false;
      if (script.attributes['type']?.toLowerCase() != 'application/json') {
        final assignment = RegExp(
          r'^(?:(?:var|let|const)\s+)?(?:detail|vod|vod_detail|player_[a-zA-Z0-9_]+)\s*=\s*',
        ).firstMatch(text);
        if (assignment == null) continue;
        playerObject = assignment[0]!.contains('player_');
        text = text.substring(assignment.end).trim();
        if (text.endsWith(';')) {
          text = text.substring(0, text.length - 1).trim();
        }
      }
      if (!text.startsWith('{')) continue;
      try {
        final data = jsonDecode(text);
        if (data is Map && !_playbackOwnerMatches(data, page, title)) continue;
        if (playerObject &&
            data is Map &&
            (data['encrypt'] == null || data['encrypt'].toString() == '0') &&
            data['from'] is String &&
            data['url'] is String) {
          final flag = (data['from'] as String).trim();
          final id = _htmlPlaybackId(data['url'] as String, page);
          final name = data['name'] is String
              ? (data['name'] as String).trim()
              : '正片';
          if (id != null &&
              flag.isNotEmpty &&
              flag.length <= 200 &&
              name.isNotEmpty &&
              name.length <= 300) {
            scripted.add(
              PlayFrom(
                name: flag,
                episodes: [VodEpisode(name: name, url: id)],
              ),
            );
          }
        } else {
          scripted.addAll(_literalPlayback(data, page, title));
        }
      } on FormatException {
        // Unrecognized script syntax is not a playlist.
      }
      if (scripted.length > 64) return const [];
    }
    if (scripted.isNotEmpty) return List.unmodifiable(scripted);

    final sources = <PlayFrom>[];
    // MacCMS tabs and their lists must share one module and align one-to-one.
    // Downloads also use module-player-list, hence the explicit exclusion above.
    for (final module in document.querySelectorAll('.module').where(relevant)) {
      bool belongs(dom.Element node) {
        if (!relevant(node)) return false;
        for (var parent = node.parent; parent != null; parent = parent.parent) {
          if (parent.classes.contains('module')) {
            return identical(parent, module);
          }
        }
        return false;
      }

      final tabs = module
          .querySelectorAll('.module-tab-item')
          .where(belongs)
          .toList();
      final lists = module
          .querySelectorAll('.module-player-list')
          .where(belongs)
          .toList();
      if (tabs.isEmpty || tabs.length != lists.length || tabs.length > 64) {
        continue;
      }
      for (var i = 0; i < tabs.length; i++) {
        final label = tabs[i].clone(true);
        for (final count in label.querySelectorAll('small')) {
          count.remove();
        }
        final flag =
            (tabs[i].attributes['data-from'] ??
                    tabs[i].attributes['data-flag'] ??
                    label.text)
                .trim();
        if (flag.isEmpty || flag.length > 200) continue;
        final episodes = <VodEpisode>[];
        for (final link
            in lists[i]
                .querySelectorAll('a[href]')
                .where(relevant)
                .take(4096)) {
          final name = link.text.trim();
          final id = _htmlPlaybackId(link.attributes['href']!, page);
          if (id != null && name.isNotEmpty && name.length <= 300) {
            episodes.add(VodEpisode(name: name, url: id));
          }
        }
        if (episodes.isNotEmpty) {
          sources.add(
            PlayFrom(name: flag, episodes: List.unmodifiable(episodes)),
          );
        }
      }
      if (sources.length > 64) return const [];
    }
    return List.unmodifiable(sources);
  } on FormatException {
    return const [];
  }
}

List<PlayFrom> _literalPlayback(
  Object? value,
  Uri page,
  String title, [
  int depth = 0,
]) {
  if (depth > 4 || value is! Map) return const [];
  if (value['list'] is List) {
    final entries = value['list'] as List;
    // A multi-film payload must explicitly identify the current movie.
    return [
      for (final row in entries.take(64))
        if (entries.length == 1 || row is Map && row['vod_id'] != null)
          ..._literalPlayback(row, page, title, depth + 1),
    ];
  }
  if (value['data'] is Map) {
    return _literalPlayback(value['data'], page, title, depth + 1);
  }
  if (!_playbackOwnerMatches(value, page, title)) return const [];
  final from = value['vod_play_from'], urls = value['vod_play_url'];
  if (from is! String || urls is! String) return const [];
  final flags = from.split(r'$$$'), groups = urls.split(r'$$$');
  if (flags.length != groups.length || flags.length > 64) return const [];
  final result = <PlayFrom>[];
  for (var i = 0; i < flags.length; i++) {
    final flag = flags[i].trim();
    if (flag.isEmpty || flag.length > 200) continue;
    final episodes = <VodEpisode>[];
    for (final entry in groups[i].split('#').take(4096)) {
      final split = entry.indexOf(r'$');
      if (split < 1) continue;
      final name = entry.substring(0, split).trim();
      final id = _htmlPlaybackId(
        entry.substring(split + 1),
        page,
        allowOpaque: true,
      );
      if (id != null && name.isNotEmpty && name.length <= 300) {
        episodes.add(VodEpisode(name: name, url: id));
      }
    }
    if (episodes.isNotEmpty) {
      result.add(PlayFrom(name: flag, episodes: List.unmodifiable(episodes)));
    }
  }
  return result;
}

bool _playbackOwnerMatches(Map value, Uri page, String title) {
  final owner = value['vod_id'];
  return (owner == null ||
          owner.toString() == page.pathSegments.last.split('.').first ||
          page.resolve(owner.toString()) == page) &&
      (value['vod_name'] == null ||
          _key(value['vod_name'].toString()) == _key(title));
}

String? _htmlPlaybackId(String value, Uri page, {bool allowOpaque = false}) {
  final id = value.trim();
  if (id.isEmpty ||
      id.length > 8192 ||
      RegExp(r'[<>\x00-\x1f\x7f]').hasMatch(id)) {
    return null;
  }
  final uri = Uri.tryParse(id);
  if (uri == null) return null;
  if (uri.hasScheme && !uri.isScheme('http') && !uri.isScheme('https')) {
    return null;
  }
  final isUrl =
      uri.hasScheme ||
      id.startsWith('/') ||
      id.startsWith('./') ||
      id.startsWith('../');
  if (!isUrl) return allowOpaque ? id : null;
  final resolved = page.resolveUri(uri);
  if (resolved.host.isEmpty ||
      resolved.userInfo.isNotEmpty ||
      isNetdiskShareHost(resolved.host) ||
      resolved == page ||
      _detailPath.hasMatch(resolved.path)) {
    return null;
  }
  final play = RegExp(
    r'^/(?:index\.php/)?vodplay/([a-z0-9_-]+)-(\d+)-(\d+)\.html$',
    caseSensitive: false,
  ).firstMatch(resolved.path);
  if (play != null) {
    if (resolved.origin != page.origin ||
        play[1] != page.pathSegments.last.split('.').first) {
      return null;
    }
  } else if (!RegExp(
    r'\.(?:m3u8|mp4|mkv|mpd|flv|webm|mov)$',
    caseSensitive: false,
  ).hasMatch(resolved.path)) {
    return null;
  }
  return resolved.toString();
}
