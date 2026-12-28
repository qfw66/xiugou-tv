import '../netdisk_public_share.dart';
import 'episode_size.dart';

/// Local dispatch only. Site JSON cannot select an authenticated provider.
enum VodSourceType { site, emby }

/// 影视点播摘要项（用于列表卡片展示与跨站聚合搜索）
class VodItem {
  final String id;
  final String name;
  final String pic;
  final String? remarks;
  final String? year;
  final String? area;
  final String? actor;
  final String? director;
  final String? content;
  final String? typeName;
  final String? score;
  final String? doubanId;
  final String? tag;
  final VodSourceType sourceType;
  final bool embyPlayed;
  final bool embyFavorite;
  final String? siteKey;
  final String? siteName;

  /// FongMi 的 `vod.action`：非空时点击条目不进详情，而是调用站源的 `action()`
  /// （配置中心的扫码登录 / 填写 cookie 等设置项就是这种条目）。
  final String? action;

  final Map<String, dynamic>? cate;

  /// Public share URLs supplied by this site's original catalog row.
  final List<String> siteShareUrls;

  bool get isFolder => tag == 'folder' || cate != null;

  ({String id, String? siteKey}) get favoriteIdentity =>
      (id: id, siteKey: siteKey == '' ? null : siteKey);

  const VodItem({
    required this.id,
    required this.name,
    required this.pic,
    this.remarks,
    this.year,
    this.area,
    this.actor,
    this.director,
    this.content,
    this.typeName,
    this.score,
    this.doubanId,
    this.tag,
    this.sourceType = VodSourceType.site,
    this.embyPlayed = false,
    this.embyFavorite = false,
    this.siteKey,
    this.siteName,
    this.action,
    this.cate,
    this.siteShareUrls = const [],
  });

  VodItem copyWith({
    String? id,
    String? name,
    String? pic,
    String? remarks,
    String? year,
    String? area,
    String? actor,
    String? director,
    String? content,
    String? typeName,
    String? score,
    String? doubanId,
    String? tag,
    String? siteKey,
    String? siteName,
    String? action,
    Map<String, dynamic>? cate,
    List<String>? siteShareUrls,
  }) {
    return VodItem(
      id: id ?? this.id,
      name: name ?? this.name,
      pic: pic ?? this.pic,
      remarks: remarks ?? this.remarks,
      year: year ?? this.year,
      area: area ?? this.area,
      actor: actor ?? this.actor,
      director: director ?? this.director,
      content: content ?? this.content,
      typeName: typeName ?? this.typeName,
      score: score ?? this.score,
      doubanId: doubanId ?? this.doubanId,
      tag: tag ?? this.tag,
      sourceType: sourceType,
      embyPlayed: embyPlayed,
      embyFavorite: embyFavorite,
      siteKey: siteKey ?? this.siteKey,
      siteName: siteName ?? this.siteName,
      action: action ?? this.action,
      cate: cate ?? this.cate,
      siteShareUrls: siteShareUrls ?? this.siteShareUrls,
    );
  }

  factory VodItem.fromJson(Map<String, dynamic> json) {
    final rawScore = json['vod_score']?.toString() ??
        json['vod_douban_score']?.toString() ??
        json['score']?.toString() ??
        json['rating']?.toString();

    final rawTag = json['vod_tag']?.toString() ??
        json['tag']?.toString() ??
        json['vod_class']?.toString();

    final rawAction = json['action']?.toString().trim();

    return VodItem(
      id: json['vod_id']?.toString() ?? json['id']?.toString() ?? '',
      name: json['vod_name']?.toString() ?? json['name']?.toString() ?? '',
      pic: json['vod_pic']?.toString() ?? json['pic']?.toString() ?? '',
      remarks: json['vod_remarks']?.toString() ?? json['remarks']?.toString() ?? json['note']?.toString(),
      year: json['vod_year']?.toString() ?? json['year']?.toString(),
      area: json['vod_area']?.toString() ?? json['area']?.toString(),
      actor: json['vod_actor']?.toString() ?? json['actor']?.toString(),
      director: json['vod_director']?.toString() ?? json['director']?.toString(),
      content: json['vod_content']?.toString() ?? json['content']?.toString() ?? json['des']?.toString(),
      typeName: json['type_name']?.toString() ?? json['type']?.toString(),
      score: (rawScore != null && rawScore.isNotEmpty && rawScore != '0' && rawScore != '0.0') ? rawScore : null,
      doubanId: validDoubanId(json['vod_douban_id']) ?? validDoubanId(json['douban_id']),
      tag: (rawTag != null && rawTag.isNotEmpty) ? rawTag : null,
      siteKey: json['site_key']?.toString(),
      siteName: json['site_name']?.toString(),
      action: (rawAction != null && rawAction.isNotEmpty) ? rawAction : null,
      cate: json['cate'] is Map
          ? Map<String, dynamic>.unmodifiable(json['cate'] as Map)
          : null,
      siteShareUrls: netdiskShareUrlsFromSiteFields(json),
    );
  }

  static String? validDoubanId(Object? value) {
    final id = value?.toString().trim() ?? '';
    return RegExp(r'^[1-9]\d{0,11}$').hasMatch(id) ? id : null;
  }

  Map<String, dynamic> toJson() => {
    'vod_id': id,
    'vod_name': name,
    'vod_pic': pic,
    if (remarks != null) 'vod_remarks': remarks,
    if (year != null) 'vod_year': year,
    if (area != null) 'vod_area': area,
    if (actor != null) 'vod_actor': actor,
    if (director != null) 'vod_director': director,
    if (content != null) 'vod_content': content,
    if (typeName != null) 'type_name': typeName,
    if (score != null) 'vod_score': score,
    if (doubanId != null) 'vod_douban_id': doubanId,
    if (tag != null) 'vod_tag': tag,
    if (siteKey != null) 'site_key': siteKey,
    if (siteName != null) 'site_name': siteName,
    if (action != null) 'action': action,
    if (cate != null) 'cate': cate,
    if (siteShareUrls.isNotEmpty) 'vod_share_urls': siteShareUrls,
  };
}

/// 单集选集数据
class VodEpisode {
  final String name;
  final String url;

  const VodEpisode({
    required this.name,
    required this.url,
  });

  /// 仅供站源选集卡片展示，不作为播放或换线的文件大小证据。
  String? get fileSizeLabel => siteEpisodeSizeLabel(url, name);
}

/// 播放来源专线（如：腾讯视频、爱奇艺）
class PlayFrom {
  final String name;
  /// 站源返回顺序；选集和播放都以此列表的下标为准。
  final List<VodEpisode> episodes;

  /// The share extractor already examined the playlist before it was split.
  final bool originalPlaylistScanned;

  const PlayFrom({
    required this.name,
    required this.episodes,
    this.originalPlaylistScanned = false,
  });
}

/// 影视点播详情（包含多播放源与各集选集列表）
class VodDetail {
  final VodItem item;
  final List<PlayFrom> sources;

  /// 原站片卡回落；不能改写详情接口实际返回的 [item] 海报。
  final String? siteCardPic;

  /// Additional public share evidence from the detail or the original card.
  final List<String> siteShareTexts;

  const VodDetail({
    required this.item,
    required this.sources,
    this.siteCardPic,
    this.siteShareTexts = const [],
  });

  /// 部分站源的详情只返回选集；同站同片的列表资料才能补入详情。
  VodDetail withCardFallbacks(VodItem card) {
    if (item.id.isEmpty || item.id != card.id ||
        (!((item.siteKey?.isEmpty ?? true) || (card.siteKey?.isEmpty ?? true)) &&
            item.siteKey != card.siteKey)) {
      return this;
    }
    String? missing(String? detail, String? fallback) =>
        (detail?.trim().isEmpty ?? true) ? fallback?.trim() : null;
    return VodDetail(
      item: item.copyWith(
        name: missing(item.name, card.name),
        year: missing(item.year, card.year),
        typeName: missing(item.typeName, card.typeName),
        actor: missing(item.actor, card.actor),
        director: missing(item.director, card.director),
        doubanId: VodItem.validDoubanId(item.doubanId) ??
            VodItem.validDoubanId(card.doubanId),
        remarks: missing(item.remarks, card.remarks),
        // CMS JSON can omit the origin present on the clicked card.
        siteKey: missing(item.siteKey, card.siteKey),
        siteName: missing(item.siteName, card.siteName),
      ),
      sources: sources,
      siteCardPic: card.pic.trim().isEmpty ? siteCardPic : card.pic,
      siteShareTexts: List.unmodifiable([
        ...siteShareTexts,
        ...card.siteShareUrls,
        for (final link in extractNetdiskShareLinksFromValue([card.content, card.remarks]))
          link.url,
      ]),
    );
  }

  factory VodDetail.fromJson(Map<String, dynamic> json) {
    final item = VodItem.fromJson(json);
    final sources = <PlayFrom>[];

    final rawFrom = json['vod_play_from']?.toString() ?? '';
    final rawUrl = json['vod_play_url']?.toString() ?? '';

    if (rawUrl.isNotEmpty) {
      final fromNames = rawFrom.isEmpty
          ? const <String>[]
          : rawFrom.split(r'$$$');
      final urlGroups = rawUrl.split(r'$$$');
      final groupCount = fromNames.length > urlGroups.length
          ? fromNames.length
          : urlGroups.length;

      for (int i = 0; i < groupCount; i++) {
        final sourceName = i < fromNames.length ? fromNames[i].trim() : '';
        final urlGroupStr = i < urlGroups.length ? urlGroups[i] : '';
        final episodes = <VodEpisode>[];

        final epList = urlGroupStr.split('#');
        for (final epStr in epList) {
          final trimmed = epStr.trim();
          if (trimmed.isEmpty) continue;

          if (trimmed.contains(r'$')) {
            final parts = trimmed.split(r'$');
            final epName = parts[0].trim();
            final epUrl = parts.sublist(1).join(r'$').trim();
            if (epUrl.isNotEmpty) {
              episodes.add(VodEpisode(name: epName, url: epUrl));
            }
          } else {
            episodes.add(VodEpisode(name: '正片', url: trimmed));
          }
        }

        if (episodes.isNotEmpty) {
          sources.add(PlayFrom(
            name: sourceName.isNotEmpty
                ? sourceName
                : (i == 0 ? '默认线路' : '线路${i + 1}'),
            originalPlaylistScanned: true,
            episodes: episodes,
          ));
        }
      }
    }

    return VodDetail(
      item: item,
      sources: sources,
    );
  }

  /// 从 XML 格式解析影片详情与播放源选集
  factory VodDetail.fromXml(String xmlString, {String? siteKey, String? siteName}) {
    String extractTag(String xml, String tagName) {
      final match = RegExp('<$tagName(?:[^>]*)>(?:<\\!\\[CDATA\\[)?([\\s\\S]*?)(?:\\]\\]>)?<\\/$tagName>', caseSensitive: false).firstMatch(xml);
      return match?.group(1)?.trim() ?? '';
    }

    final vMatch = RegExp(r'<video>([\s\S]*?)<\/video>', caseSensitive: false).firstMatch(xmlString);
    final vContent = vMatch?.group(1) ?? xmlString;

    final id = extractTag(vContent, 'id');
    final name = extractTag(vContent, 'name');
    final pic = extractTag(vContent, 'pic');
    final des = extractTag(vContent, 'des');
    final type = extractTag(vContent, 'type');
    final note = extractTag(vContent, 'note').isNotEmpty ? extractTag(vContent, 'note') : extractTag(vContent, 'state');
    final year = extractTag(vContent, 'year');
    final area = extractTag(vContent, 'area');
    final actor = extractTag(vContent, 'actor');
    final director = extractTag(vContent, 'director');
    final doubanId = extractTag(vContent, 'vod_douban_id');

    final item = VodItem(
      id: id,
      name: name,
      pic: pic,
      doubanId: VodItem.validDoubanId(doubanId) ??
          VodItem.validDoubanId(extractTag(vContent, 'douban_id')),
      remarks: note.isNotEmpty ? note : null,
      typeName: type.isNotEmpty ? type : null,
      content: des.isNotEmpty ? des : null,
      year: year.isNotEmpty ? year : null,
      area: area.isNotEmpty ? area : null,
      actor: actor.isNotEmpty ? actor : null,
      director: director.isNotEmpty ? director : null,
      siteKey: siteKey,
      siteName: siteName,
    );

    final sources = <PlayFrom>[];
    // 提取 <dd flag="线路名"><![CDATA[第01集$url#第02集$url]]></dd>
    final ddMatches = RegExp(r'<dd\s+flag="([^"]*)">(?:<!\[CDATA\[)?([\s\S]*?)(?:\]\]>)?<\/dd>', caseSensitive: false).allMatches(vContent);
    final shareTexts = netdiskShareUrlsFromSiteFields({
      'vod_id': id,
      for (final field in netdiskShareFields) field: extractTag(vContent, field),
      'play_urls': [for (final dm in ddMatches) dm.group(2)],
    });
    for (final dm in ddMatches) {
      final flag = dm.group(1)?.trim() ?? '默认线路';
      final urlsStr = dm.group(2)?.trim() ?? '';
      final episodes = <VodEpisode>[];
      final epList = urlsStr.split('#');
      for (final epStr in epList) {
        final trimmed = epStr.trim();
        if (trimmed.isEmpty) continue;
        if (trimmed.contains(r'$')) {
          final parts = trimmed.split(r'$');
          final epName = parts[0].trim();
          final epUrl = parts.sublist(1).join(r'$').trim();
          if (epUrl.isNotEmpty) {
            episodes.add(VodEpisode(name: epName, url: epUrl));
          }
        } else {
          episodes.add(VodEpisode(name: '正片', url: trimmed));
        }
      }
      if (episodes.isNotEmpty) {
        sources.add(PlayFrom(
          name: flag.isNotEmpty ? flag : '默认线路',
          originalPlaylistScanned: true,
          episodes: episodes,
        ));
      }
    }

    return VodDetail(
      item: item,
      sources: sources,
      siteShareTexts: shareTexts,
    );
  }
}

/// 分类定义模型
class VodCategory {
  final String id;
  final String name;

  const VodCategory({
    required this.id,
    required this.name,
  });

  factory VodCategory.fromJson(Map<String, dynamic> json) {
    return VodCategory(
      id: json['type_id']?.toString() ??
          json['id']?.toString() ??
          json['class_id']?.toString() ??
          json['tid']?.toString() ??
          '',
      name: json['type_name']?.toString() ??
          json['name']?.toString() ??
          json['class_name']?.toString() ??
          json['tname']?.toString() ??
          '',
    );
  }

  Map<String, dynamic> toJson() => {
    'type_id': id,
    'type_name': name,
  };
}

/// 分页查询结果模型
class VodPageResult {
  final int page;
  final int pageCount;
  /// 部分 HTTP 站源仅返回 list 和 hasNext，缺省时仍按页数或总数判断。
  final bool? hasNext;
  final int total;
  final int limit;
  final List<VodCategory> categories;
  final List<VodItem> list;

  /// 站源声明的分类筛选：分类 id → 筛选组。只有首页结果会带，分类页一般为空。
  final Map<String, List<VodFilter>> filters;

  /// 首页明确返回的 siteicon，已按响应基址还原；不从影片海报推断。
  final String? siteIcon;

  const VodPageResult({
    this.page = 1,
    this.pageCount = 1,
    this.hasNext,
    this.total = 0,
    this.limit = 20,
    this.categories = const [],
    this.list = const [],
    this.filters = const {},
    this.siteIcon,
  });

  const VodPageResult.empty()
      : page = 1,
        pageCount = 1,
        hasNext = null,
        total = 0,
        limit = 20,
        categories = const [],
        list = const [],
        filters = const {},
        siteIcon = null;

  VodPageResult copyWith({
    String? siteIcon,
  }) =>
      VodPageResult(
        page: page,
        pageCount: pageCount,
        hasNext: hasNext,
        total: total,
        limit: limit,
        categories: categories,
        list: list,
        filters: filters,
        siteIcon: siteIcon ?? this.siteIcon,
      );
}

/// 筛选组里的一个选项（TVBox 协议的 `n` / `v`）。
///
/// [value] 是回传给站源的原值，可能是路径片段或百分号编码串，必须原样保留。
class VodFilterOption {
  final String name;
  final String value;

  const VodFilterOption({required this.name, required this.value});
}

/// 一组筛选条件（TVBox 协议的 `key` / `name` / `value`），单选。
class VodFilter {
  final String key;
  final String name;
  final List<VodFilterOption> options;

  const VodFilter({required this.key, required this.name, required this.options});
}

/// 解析 `homeContent` / CMS 首页返回的 `filters` 字段，Spider 与 CMS 两条链共用。
///
/// 容错口径对齐 FongMi：分类 id 的值可以是数组或单个对象；无 `key` 或无有效选项的
/// 组被跳过；`v` 一律转字符串且不解码；`n` 缺失时用 `v` 作名称。非 Map 返回空表。
Map<String, List<VodFilter>> parseVodFilters(Object? raw) {
  if (raw is! Map) return const {};
  final result = <String, List<VodFilter>>{};
  for (final entry in raw.entries) {
    final tid = entry.key?.toString() ?? '';
    if (tid.isEmpty) continue;
    final groups = entry.value is List ? entry.value as List : [entry.value];
    final filters = <VodFilter>[];
    for (final group in groups) {
      final filter = _parseVodFilter(group);
      if (filter != null) filters.add(filter);
    }
    if (filters.isNotEmpty) result[tid] = List.unmodifiable(filters);
  }
  return Map.unmodifiable(result);
}

VodFilter? _parseVodFilter(Object? group) {
  if (group is! Map) return null;
  final key = group['key']?.toString().trim() ?? '';
  if (key.isEmpty) return null;
  final rawOptions = group['value'];
  if (rawOptions is! List) return null;
  final options = <VodFilterOption>[];
  for (final option in rawOptions) {
    if (option is! Map) continue;
    final value = option['v']?.toString() ?? '';
    final name = option['n']?.toString() ?? '';
    final label = name.trim().isEmpty ? value : name;
    if (label.trim().isEmpty) continue;
    options.add(VodFilterOption(name: label, value: value));
  }
  if (options.isEmpty) return null;
  final name = group['name']?.toString().trim() ?? '';
  return VodFilter(key: key, name: name.isEmpty ? key : name, options: List.unmodifiable(options));
}
