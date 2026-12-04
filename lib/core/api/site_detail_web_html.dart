part of 'site_detail_web.dart';

// Only visible markup and the few attributes used for identity and shares
// leave the HTML5 document. No scripts or subresources are executed.
class _Element {
  _Element(this.tag, this.attrs);
  final String tag;
  final Map<String, String> attrs;
  final children = <Object>[]; // _Element or visible text, in document order.
  String get marks =>
      '${attrs['id'] ?? ''} ${attrs['class'] ?? ''} ${attrs['role'] ?? ''}';
  String attr(String key) => attrs[key] ?? '';
}

const _skipTags = {
  'aside',
  'nav',
  'footer',
  'form',
  'template',
  'object',
  'embed',
  'svg',
  'math',
  'canvas',
  'dialog',
  'pre',
  'code',
  'script',
  'style',
  'iframe',
  'textarea',
  'noscript',
  'noembed',
  'noframes',
  'xmp',
  'plaintext',
};
const _copyAttrs = [
  'data-clipboard-text',
  'data-copy-text',
  'data-copy',
  'data-copy-url',
  'data-share-url',
  'data-clipboard',
  'copy-text',
  'data-url',
];
const _keepAttrs = {
  'class',
  'id',
  'role',
  'href',
  'hidden',
  'inert',
  'aria-hidden',
  'aria-label',
  'style',
  'title',
  'rel',
  'property',
  'name',
  'content',
  'type',
  'http-equiv',
  'data-vod-name',
  'data-movie-title',
  'data-vod-id',
  'data-movie-id',
  'data-mid',
  'data-id',
  ..._copyAttrs,
};
final _badRegion = RegExp(
  r'(?:^|[\s_-])(?:ads?\d*|adbox|adslot|adbanner|advert[a-z]*|sponsor[a-z]*|'
  r'promo[a-z]*|banner|popup|recommend[a-z]*|relate[a-z]*|suggest[a-z]*|guess[a-z]*|'
  r'you[-_]?like|hotlist|ranking|rank|carousel|sidebar|side[-_]bar|footer|nav(?:bar|igation)?|'
  r'breadcrumb|comments?|review[s]?|friendlink|history|hidden|d-none|movie[-_]card|'
  r'vod[-_]card|module[-_]poster[-_]item)(?:$|[\s_-])',
  caseSensitive: false,
);
final _hiddenStyle = RegExp(
  r'(?:display\s*:\s*none|visibility\s*:\s*hidden)',
  caseSensitive: false,
);
bool _excluded(_Element el) =>
    _skipTags.contains(el.tag) ||
    (el.tag == 'input' && !_copyInput(el)) ||
    el.attrs.containsKey('hidden') ||
    el.attrs.containsKey('inert') ||
    el.attr('aria-hidden').trim().toLowerCase() == 'true' ||
    _hiddenStyle.hasMatch(el.attr('style')) ||
    _badRegion.hasMatch(el.marks);

// A visible button may have a copy action; event handler bodies are never read.
bool _copyInput(_Element el) =>
    el.tag == 'input' &&
    el.attr('type').toLowerCase() == 'button' &&
    _copyAttrs.any(el.attrs.containsKey);

_Element _document(String html) {
  final root = _Element('#document', const {});
  var budget = 24000;
  void visit(dom.Node source, _Element parent, int depth) {
    if (--budget < 0 || depth > 80) {
      throw const FormatException('HTML tree exceeds budget');
    }
    if (source is dom.Text) {
      parent.children.add(source.data);
    } else if (source is dom.Element) {
      final tag = source.localName ?? '';
      if (_skipTags.contains(tag)) return;
      final el = _Element(tag, {
        for (final attribute in source.attributes.entries)
          if (_keepAttrs.contains(attribute.key))
            attribute.key as String: attribute.value,
      });
      if (_excluded(el)) return;
      parent.children.add(el);
      for (final child in source.nodes) {
        visit(child, el, depth + 1);
      }
    }
  }

  for (final node in html5.parse(html).nodes) {
    visit(node, root, 0);
  }
  return root;
}

final _space = RegExp(r'\s+');
bool _validTitle(String title) =>
    title.length <= 200 && title.trim().isNotEmpty;
String _key(String value) {
  final name = value.trim().replaceAll(_space, ' ').toLowerCase();
  return name.startsWith('《') && name.endsWith('》') && name.length > 2
      ? name.substring(1, name.length - 1).trim()
      : name;
}

String _caption(_Element node) {
  final out = StringBuffer();
  void append(_Element el) {
    for (final child in el.children) {
      if (out.length > 384) break;
      if (child is String) {
        out.write(child.substring(0, math.min(385 - out.length, child.length)));
      } else if (child is _Element) {
        append(child);
      }
    }
  }

  append(node);
  return out.toString().trim();
}

final _detailSuffix = RegExp(
  r'^\s*(?:剧情介绍|剧情简介|详情介绍|影片详情|详情|在线观看|下载地址)'
  r'(?:\s*$|\s*[-_|｜：:])',
);
final _brandSuffix = RegExp(r'^(?:\s+[-|｜]\s+|\s*(?:--|[|｜_]))');
bool _metadataMatches(String value, String wanted, {required bool hasHeading}) {
  final label = _key(value);
  if (label == wanted) return true;
  for (final name in [wanted, '《$wanted》']) {
    if (!label.startsWith(name)) continue;
    final tail = label.substring(name.length);
    if (_detailSuffix.hasMatch(tail) ||
        (hasHeading && _brandSuffix.hasMatch(tail))) {
      return true;
    }
  }
  return false;
}

final _sectionHeading = RegExp(r'^h[1-6]$');
final _headingMark = RegExp(
  r'(?:^|[\s_-])(?:heading|panel[-_]title|module[-_]title)(?:$|[\s_-])',
  caseSensitive: false,
);
final _filmMark = RegExp(
  r'(?:^|[\s_-])(?:(?:vod|movie|detail|video)[-_](?:name|title)|module-info-heading|video-info-header)(?:$|[\s_-])',
  caseSensitive: false,
);
final _negativeCaption = RegExp(
  r'相关推荐|相关影片|相关电影|相关资源|推荐影片|推荐资源|为你推荐|更多影片|猜你喜欢|大家在看|热门推荐|热门影片|其他影片|其它影片|'
  r'免责声明|赞助|广告|推广|福利|领红包|领会员|邀好友|加群|关注公众号|广告合作|'
  r'\b(?:related|recommend(?:ed|ations?)?|sponsored|advert(?:ising|isement)?|promotions?)\b',
  caseSensitive: false,
);
final _quotedName = RegExp(r'《([^《》]{1,200})》');
bool _otherCaption(String text, String wanted) =>
    _negativeCaption.hasMatch(text) ||
    _quotedName.allMatches(text).any((m) => _key(m[1]!) != wanted);

final _resourceMark = RegExp(
  r'(?:^|[\s_-])(?:module[-_]row[-_]info|down(?:load)?(?:[-_]?(?:wrap|list|item|card|url|link|box|panel|area|content))?|'
  r'play[-_]?list|play[-_]url|share(?:s|[-_]?(?:links?|list|url|box|item|row|panel|content|area))?|'
  r'netdisk|pan[-_]?(?:list|links?|url)|resources?(?:[-_]?(?:list|links?|box|item))?)(?:$|[\s_-])',
  caseSensitive: false,
);
final _resourceLabel = RegExp(
  r'^(?:(?:本片|影片|资源)?(?:网盘|云盘|下载|分享|磁力下载)(?:资源|地址|链接|列表|下载|分享)?|'
  r'(?:百度|夸克|uc|阿里(?:云)?|天翼|移动|迅雷|115|123)\s*(?:网盘|云盘)|'
  r'(?:复制|打开)(?:网盘|云盘|分享|下载)(?:地址|链接)|资源下载|下载资源|downloads?|share links?|netdisk)\s*(?:[：:]?\s*[（(]?\d+[)）]?)?\s*[：:]?$',
  caseSensitive: false,
);
final _resourcePrefix = RegExp(
  r'^(?:(?:本片|影片)?(?:网盘|云盘|下载|分享)(?:链接|地址)|'
  r'(?:百度|夸克|uc|阿里|天翼|迅雷|移动|115|123)\s*(?:网盘|云盘))\s*[：:]',
  caseSensitive: false,
);

bool _foreignDetail(_Element el, Uri page) {
  if (el.tag != 'a' || el.attr('href').isEmpty) return false;
  final uri = Uri.tryParse(el.attr('href'));
  if (uri == null) return false;
  final resolved = page.resolveUri(uri);
  return _detailPath.hasMatch(resolved.path) &&
      resolved.removeFragment() != page;
}

bool _ownerMatches(_Element node, Uri page, String wanted) {
  final name = node.attrs['data-vod-name'] ?? node.attrs['data-movie-title'];
  if (name != null && _key(name) != wanted) return false;
  final id = node.attrs['data-vod-id'] ?? node.attrs['data-movie-id'];
  if (id == null || id == page.pathSegments.last.split('.').first) return true;
  final uri = Uri.tryParse(id);
  return uri != null && id.isNotEmpty && page.resolveUri(uri) == page;
}

bool _sameDocument(
  _Element root,
  Uri page,
  String wanted, {
  required bool requirePageIdentity,
}) {
  var conflict = false;
  var matchesPageIdentity = false;
  final headings = <String>[], metadata = <String>[];
  void inspect(
    _Element node, {
    bool filmHeading = false,
    bool bodyChild = false,
  }) {
    if (conflict ||
        _foreignDetail(node, page) ||
        !_ownerMatches(node, page, wanted)) {
      return;
    }
    final tag = node.tag;
    final classes = node.attr('class').split(_space);
    // MacCMS 将当前影片的计数标记直接放在 body 下；列表卡片内的 data-id 不代表本片。
    if (bodyChild &&
        tag == 'span' &&
        node.attr('data-mid') == '1' &&
        (classes.contains('mac_ulog_set') || classes.contains('mac_hits'))) {
      final id = node.attr('data-id');
      final expectedId = page.pathSegments.last.split('.').first;
      if (requirePageIdentity && id != expectedId) {
        conflict = true;
      } else if (id == expectedId) {
        matchesPageIdentity = true;
      }
    }
    final heading =
        tag == 'h1' ||
        (_sectionHeading.hasMatch(tag) &&
            !classes.contains('video-subtitle') &&
            (filmHeading || _filmMark.hasMatch(node.marks)));
    if (heading) {
      if (node.children.whereType<_Element>().any(
        (el) => _foreignDetail(el, page),
      )) {
        conflict = true;
      }
      headings.add(_key(_caption(node)));
    }
    final property = (node.attrs['property'] ?? node.attr('name'))
        .toLowerCase();
    if (tag == 'title') metadata.add(_caption(node));
    if (tag == 'meta' && property == 'og:title') {
      metadata.add(node.attr('content'));
    }
    final canonical =
        tag == 'link' &&
        node.attr('rel').toLowerCase().split(_space).contains('canonical');
    if (canonical || (tag == 'meta' && property == 'og:url')) {
      final raw = node.attr(canonical ? 'href' : 'content').trim();
      final uri = Uri.tryParse(raw);
      if (raw.isEmpty || uri == null || page.resolveUri(uri) != page) {
        conflict = true;
      } else {
        matchesPageIdentity = true;
      }
    }
    if (tag == 'meta' &&
        node.attr('http-equiv').trim().toLowerCase() == 'refresh') {
      conflict = true;
    }
    for (final child in node.children.whereType<_Element>()) {
      inspect(
        child,
        filmHeading: _filmMark.hasMatch(node.marks),
        bodyChild: tag == 'body',
      );
    }
  }

  inspect(root);
  return !conflict &&
      (!requirePageIdentity || matchesPageIdentity) &&
      (headings.isNotEmpty || metadata.isNotEmpty) &&
      headings.every((t) => t == wanted) &&
      metadata.every(
        (t) => _metadataMatches(t, wanted, hasHeading: headings.isNotEmpty),
      );
}

// Only literal URL tokens in visible/copy text. Do not pass script, packed
// TVBox payloads, JSON, or opaque/reversibly encoded tokens to the sanitizer.
final _urlTokens = RegExp(
  r'''(?<![a-z0-9_./@?&=:%\\-])(?:[a-z][a-z0-9+.-]{0,31}://|//|(?:[a-z0-9-]{1,63}\.){1,10}[a-z]{2,63}/)[^\s"'<>，。；、！？：（）【】「」《》]+''',
  caseSensitive: false,
);
final _bareHost = RegExp(r'^(?:[a-z0-9-]+\.)+[a-z]{2,}/', caseSensitive: false);
final _unsafeLink = RegExp(r'''[\s<>"'\\\x00-\x1f\x7f]''');
final _codeText = RegExp(
  r'''javascript\s*:|\bfunction\s*\(|[<>{}`]|^\s*[\["']''',
  caseSensitive: false,
);
final _textEnd = RegExp(r'[.,;:!?)\]}]+$');
final _inertHref = RegExp(
  r'^(?:#|javascript:\s*(?:;|void\(0\);?)?)$',
  caseSensitive: false,
);

SiteDetailWebResult _parseMoviePage(
  String html,
  Uri page,
  String title, {
  bool requirePageIdentity = false,
}) {
  if (!html.trimLeft().startsWith('<')) {
    return _result(page, SiteDetailWebStatus.unavailable);
  }
  final root = _document(html);
  final wanted = _key(title);
  if (wanted.isEmpty ||
      !_sameDocument(
        root,
        page,
        wanted,
        requirePageIdentity: requirePageIdentity,
      )) {
    return _result(page, SiteDetailWebStatus.unavailable);
  }
  final found = <NetdiskShareLink>{};
  void literal(String value) {
    final raw = value.trim();
    if (raw.isEmpty || raw.length > 2048 || _unsafeLink.hasMatch(raw)) return;
    final address = raw.startsWith('//')
        ? 'https:$raw'
        : _bareHost.hasMatch(raw)
        ? 'https://$raw'
        : raw;
    final uri = Uri.tryParse(address);
    if (uri == null ||
        !uri.hasAuthority ||
        !(uri.isScheme('https') || uri.isScheme('http'))) {
      return;
    }
    for (final link in extractNetdiskShareLinksFromText(address)) {
      // A cleaned result must describe the actual target, not text inside a
      // redirect, a non-HTTP handler, or a second URL in an attribute.
      final clean = Uri.parse(link.url);
      if (clean.host == uri.host && clean.path == uri.path) found.add(link);
    }
  }

  void visible(String text) {
    if (text.length > 8192 ||
        _codeText.hasMatch(text) ||
        _otherCaption(text, wanted)) {
      return;
    }
    for (final match in _urlTokens.allMatches(text)) {
      literal(match[0]!.replaceFirst(_textEnd, ''));
      if (found.length >= 64) break;
    }
  }

  void collect(_Element node, bool resource) {
    if (found.length >= 64 ||
        node.tag == 'head' ||
        node.tag == 'title' ||
        _foreignDetail(node, page)) {
      return;
    }
    if (!_ownerMatches(node, page, wanted)) return;
    final children = node.children.whereType<_Element>();
    if (!const {'#document', 'html', 'body', 'main'}.contains(node.tag) &&
        children.any(
          (el) =>
              _foreignDetail(el, page) ||
              (_sectionHeading.hasMatch(el.tag) &&
                  el.children.whereType<_Element>().any(
                    (a) => _foreignDetail(a, page),
                  )),
        )) {
      return;
    }
    final ownBlock = _resourceMark.hasMatch(node.marks);
    final copyControl = _copyAttrs.any(node.attrs.containsKey);
    final caption =
        ownBlock || node.tag == 'a' || node.tag == 'button' || copyControl
        ? _caption(node)
        : '';
    final hint = '${node.attr('aria-label')} ${node.attr('title')}'.trim();
    if (_otherCaption(caption, wanted) || _otherCaption(hint, wanted)) return;
    final inBlock = resource || ownBlock;
    final labeled =
        _resourceLabel.hasMatch(caption) || _resourceLabel.hasMatch(hint);
    final href = node.attr('href').trim();
    if (node.tag == 'a' && href.isNotEmpty && !_inertHref.hasMatch(href)) {
      if ((inBlock || labeled) &&
          (href.startsWith('//') || Uri.tryParse(href)?.hasScheme == true)) {
        literal(href);
      }
      return; // Never substitute displayed/copied text for a different target.
    }
    if (inBlock || labeled) {
      for (final key in _copyAttrs) {
        final copy = node.attrs[key];
        if (copy != null) visible(copy);
      }
    }
    // A plain provider label may introduce sibling copy controls on a single
    // row; unlike a section heading it never establishes a document-wide scope.
    final row =
        const {'div', 'p', 'li', 'td', 'section'}.contains(node.tag) &&
        node.children.length <= 12;
    final rowLabel =
        row &&
        node.children.any(
          (child) => child is String
              ? _resourceLabel.hasMatch(child.trim())
              : child is _Element &&
                    const {
                      'b',
                      'strong',
                      'span',
                      'label',
                    }.contains(child.tag) &&
                    _resourceLabel.hasMatch(_caption(child)),
        );
    var inGroup = inBlock || rowLabel, skipGroup = false;
    for (final child in node.children) {
      if (found.length >= 64) break;
      if (child is String) {
        if (!skipGroup &&
            (inGroup || _resourcePrefix.hasMatch(child.trimLeft()))) {
          visible(child);
        }
      } else if (child is _Element) {
        if (_sectionHeading.hasMatch(child.tag) ||
            _headingMark.hasMatch(child.marks)) {
          final label = _caption(child);
          // 标题栏还可能含网盘切换按钮，栏目名取其中的直接标题节点。
          final headings = child.children.whereType<_Element>().where(
            (el) => _sectionHeading.hasMatch(el.tag),
          );
          final shareHeading =
              _resourceLabel.hasMatch(label) ||
              (headings.length == 1 &&
                  _resourceLabel.hasMatch(_caption(headings.single)));
          skipGroup =
              _otherCaption(label, wanted) ||
              (inBlock && !shareHeading && _key(label) != wanted);
          inGroup = !skipGroup && (shareHeading || inBlock);
        }
        if (!skipGroup) collect(child, inGroup);
      }
    }
  }

  collect(root, false);
  final links = uniqueNetdiskShareLinks(found);
  return SiteDetailWebResult(
    page: page,
    status: links.isEmpty
        ? SiteDetailWebStatus.noShares
        : SiteDetailWebStatus.shares,
    links: links,
  );
}
