import 'dart:convert';

/// 弹幕显示位置（对应 B 站 / dandanplay 的 mode：1/2/3 滚动、4 底部、5 顶部；
/// 6 逆向滚动、7 定位、8 代码等特殊类型统称 [advanced]，桌面端按滚动画、默认屏蔽）。
enum DanmakuMode { scroll, top, bottom, advanced }

/// 解析弹幕颜色为 24 位 RGB (`0x000000..0xFFFFFF`)。
///
/// 兼容常见服务端写法：
/// - 非负十进制整数（如 `16777215`、`15448691`）；
/// - 无符号 / 有符号 32 位 ARGB 整数（如 `0xFFFF6699`、`-65536`）；
/// - `#RGB`、`#RRGGBB`、`#AARRGGBB`、`0xRRGGBB`、`0xAARRGGBB`；
/// - 无前缀 6/8 位十六进制（含 `a-f`/`A-F`）；
/// - `rgb(r, g, b)` / `rgba(r, g, b, a)`。
///
/// [zeroAsNull] 为 true 时把 `0`（部分服务端用 0 表示「未设颜色」）视为无效，由调用方回落纯白。
int? parseDanmakuColor(
  Object? raw, {
  bool zeroAsNull = true,
  bool allowArgb = true,
}) {
  if (raw == null) return null;
  int? fromInt(int value) {
    if (value == 0) return zeroAsNull ? null : 0;
    if (value > 0 && value <= 0xFFFFFF) return value;
    if (!allowArgb) return null;
    // 32 位有符号或无符号 ARGB（例如 Java/Android Color.RED == -65536 == 0xFFFF0000）
    final unsigned = value & 0xFFFFFFFF;
    if (value < 0) {
      if (value < -0x80000000) return null;
      final alpha = (unsigned >> 24) & 0xFF;
      if (alpha == 0 && zeroAsNull) return null;
      final rgb = unsigned & 0xFFFFFF;
      return rgb == 0 && zeroAsNull ? null : rgb;
    }
    if (value <= 0xFFFFFFFF) {
      final alpha = (unsigned >> 24) & 0xFF;
      if (alpha == 0 && zeroAsNull) return null;
      final rgb = unsigned & 0xFFFFFF;
      return rgb == 0 && zeroAsNull ? null : rgb;
    }
    return null;
  }

  if (raw is int) return fromInt(raw);
  if (raw is num) return raw.isFinite ? fromInt(raw.round()) : null;
  if (raw is! String) return null;
  final text = raw.trim();
  if (text.isEmpty || text.length > 48) return null;

  if (text.startsWith('#')) {
    final hex = text.substring(1);
    if (hex.length == 3 && RegExp(r'^[0-9a-fA-F]{3}$').hasMatch(hex)) {
      final r = int.parse(hex[0] * 2, radix: 16);
      final g = int.parse(hex[1] * 2, radix: 16);
      final b = int.parse(hex[2] * 2, radix: 16);
      return fromInt((r << 16) | (g << 8) | b);
    }
    if ((hex.length == 6 || hex.length == 8) &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) {
      final v = int.tryParse(hex, radix: 16);
      return v == null ? null : fromInt(v);
    }
    return null;
  }

  if (text.startsWith('0x') || text.startsWith('0X')) {
    final hex = text.substring(2);
    if (hex.isNotEmpty &&
        hex.length <= 8 &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) {
      final v = int.tryParse(hex, radix: 16);
      return v == null ? null : fromInt(v);
    }
    return null;
  }

  final rgbMatch = _rgbColorPattern.firstMatch(text);
  if (rgbMatch != null) {
    final r = int.tryParse(rgbMatch.group(1)!);
    final g = int.tryParse(rgbMatch.group(2)!);
    final b = int.tryParse(rgbMatch.group(3)!);
    if (r != null && g != null && b != null) {
      final rgb = ((r.clamp(0, 255)) << 16) |
          ((g.clamp(0, 255)) << 8) |
          (b.clamp(0, 255));
      return fromInt(rgb);
    }
    return null;
  }

  final decimal = int.tryParse(text);
  if (decimal != null) return fromInt(decimal);

  if ((text.length == 6 || text.length == 8) &&
      RegExp(r'^[0-9a-fA-F]+$').hasMatch(text)) {
    final v = int.tryParse(text, radix: 16);
    return v == null ? null : fromInt(v);
  }
  return null;
}

final RegExp _rgbColorPattern = RegExp(
  r'^rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})(?:\s*,\s*[\d.]+)?\s*\)$',
  caseSensitive: false,
);

/// 解析渐变多色列表（支持 `List` 或逗号/斜杠分隔的颜色字符串）。
List<int> parseDanmakuColors(Object? raw) {
  final tokens = <Object?>[];
  if (raw is List) {
    tokens.addAll(raw.take(8));
  } else if (raw is String && raw.contains(RegExp(r'[,/|]'))) {
    tokens.addAll(raw.split(RegExp(r'[,/|]')).take(8));
  } else {
    return const [];
  }
  final out = <int>[];
  for (final token in tokens) {
    final c = parseDanmakuColor(token);
    if (c != null) out.add(c);
  }
  return out.length >= 2 ? List<int>.unmodifiable(out) : const [];
}

/// 单条弹幕。时间单位秒，颜色为 0xRRGGBB；[colors] 为可选多色渐变。
class DanmakuItem implements Comparable<DanmakuItem> {
  const DanmakuItem({
    required this.time,
    required this.text,
    this.mode = DanmakuMode.scroll,
    this.color = 0xFFFFFF,
    this.colors = const [],
    this.mergeOrigin,
  });

  final double time;
  final String text;
  final DanmakuMode mode;
  final int color;
  final List<int> colors;
  /// 合并后的首条原文，用于规则变化时在原轨道更新计数。
  final DanmakuItem? mergeOrigin;

  bool get isColorful =>
      (color & 0xFFFFFF) != 0xFFFFFF ||
      colors.any((c) => (c & 0xFFFFFF) != 0xFFFFFF);

  @override
  int compareTo(DanmakuItem other) => time.compareTo(other.time);

  @override
  String toString() => 'DanmakuItem($time, $mode, #${color.toRadixString(16)}, $text)';
}

/// 弹幕服务给出的一个匹配候选（`/danmaku` 接口的一项）。
class DanmakuCandidate {
  const DanmakuCandidate({required this.name, required this.url});

  /// 形如「醉梦(2026)【国产剧】from tencent - 【qq】 醉梦 第1集 …」
  final String name;

  /// 取弹幕地址（服务端给的是 `?format=xml`，客户端统一换成 json）
  final String url;

  /// 统一请求 JSON：体积比 XML 小、解析快。
  String get jsonUrl {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    final query = Map<String, String>.of(uri.queryParameters)..['format'] = 'json';
    return uri.replace(queryParameters: query).toString();
  }

  static List<DanmakuCandidate> listFromJson(Object? decoded, {bool strict = false}) {
    if (decoded is! List) {
      if (strict) throw const FormatException('Expected a danmaku candidate list');
      return const [];
    }
    final out = <DanmakuCandidate>[];
    for (final e in decoded) {
      if (e is! Map) continue;
      final name = e['name']?.toString() ?? '';
      final url = e['url']?.toString() ?? '';
      if (url.isEmpty) continue;
      if (strict) {
        final uri = Uri.tryParse(url);
        if (e['name'] is! String || name.trim().isEmpty || e['url'] is! String ||
            uri == null || !(uri.isScheme('http') || uri.isScheme('https')) ||
            uri.host.isEmpty) {
          continue;
        }
      }
      out.add(DanmakuCandidate(name: name, url: url));
    }
    if (strict && decoded.isNotEmpty && out.isEmpty) {
      throw const FormatException('No valid danmaku candidates');
    }
    return out;
  }
}

/// 一集的弹幕数据（按时间升序）。
class DanmakuTrack {
  DanmakuTrack(List<DanmakuItem> items) : items = List.unmodifiable(items..sort());

  final List<DanmakuItem> items;

  int get length => items.length;
  bool get isEmpty => items.isEmpty;

  /// 第一条 `time >= t` 的下标（二分）；全部早于 t 时返回 [length]。
  int lowerBound(double t) {
    var lo = 0;
    var hi = items.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (items[mid].time < t) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// 解析弹幕服务（LogVar Danmu API / dandanplay 兼容）的 JSON：
  /// `{"count":N,"comments":[{"cid":1,"p":"秒,模式,颜色[,来源]","m":"文本"}]}`。
  ///
  /// `p` 有两种段数，颜色位置不同：
  /// - B 站 / LogVar（FongMi）：`秒,模式,颜色[,用户]`，颜色在第 3 段；
  /// - 弹弹play V2：`秒,模式,字号,颜色,时间戳,池,用户hash,cid`（8 段），颜色在第 4 段。
  ///   按 FongMi 读会把字号（如 `25`）当成颜色，白字变成近黑字。
  ///
  /// 容错：`p` 字段缺失 / 非法的条目跳过；模式只认 1/4/5（2、3 等滚动变体按滚动）；
  /// 文本去掉零宽字符与首尾空白，空文本跳过。
  static DanmakuTrack fromJson(Object? decoded, {bool strict = false}) {
    final comments = decoded is Map ? decoded['comments'] : decoded;
    if (strict && decoded is Map) {
      final code = decoded['errorCode'];
      if (decoded['success'] == false || (code != null && code != 0 && code != '0')) {
        throw const FormatException('Danmaku service reported failure');
      }
    }
    if (comments is! List) {
      if (strict) throw const FormatException('Expected a danmaku comment list');
      return DanmakuTrack(<DanmakuItem>[]);
    }
    final out = <DanmakuItem>[];
    var hasCommentRecord = false;
    for (final c in comments) {
      if (c is! Map || (strict && (c['p'] is! String || c['m'] is! String))) continue;
      hasCommentRecord = true;
      final item = _parse(
        c['p']?.toString(),
        c['m']?.toString(),
        extraColor: c['color'] ?? c['c'] ?? c['rgb'],
        extraColors: c['colors'] ?? c['gradient'],
      );
      if (item != null) out.add(item);
    }
    if (strict && comments.isNotEmpty && !hasCommentRecord) {
      throw const FormatException('No valid danmaku comment records');
    }
    return DanmakuTrack(out);
  }

  static DanmakuTrack fromJsonString(String body) {
    final trimmed = body.trimLeft();
    if (trimmed.startsWith('<')) return fromXml(trimmed);
    return fromJson(jsonDecode(body));
  }

  /// 网络响应不得把错误对象当作无弹幕；兼容部分服务端忽略 `format=json` 返回 B 站 XML。
  static DanmakuTrack fromResponse(String body) {
    final trimmed = body.trimLeft();
    if (trimmed.startsWith('<')) {
      if (!trimmed.contains('<d ') && !trimmed.contains('<i>')) {
        throw const FormatException('Unexpected XML danmaku payload');
      }
      return fromXml(trimmed);
    }
    return fromJson(jsonDecode(body), strict: true);
  }

  static final RegExp _xmlDanmaku = RegExp(
    r'''<d\b[^>]*\bp=(?:"([^"]*)"|'([^']*)')[^>]*>([\s\S]*?)</d>''',
    caseSensitive: false,
  );

  static DanmakuTrack fromXml(String xml) {
    final out = <DanmakuItem>[];
    for (final match in _xmlDanmaku.allMatches(xml)) {
      final p = match.group(1) ?? match.group(2);
      final m = _decodeXmlEntities(match.group(3) ?? '');
      final item = _parse(p, m);
      if (item != null) out.add(item);
    }
    return DanmakuTrack(out);
  }

  static String _decodeXmlEntities(String text) {
    if (!text.contains('&')) return text;
    return text.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos);'), (m) {
      final token = m.group(1)!;
      if (token == 'amp') return '&';
      if (token == 'lt') return '<';
      if (token == 'gt') return '>';
      if (token == 'quot') return '"';
      if (token == 'apos') return "'";
      if (token.startsWith('#x') || token.startsWith('#X')) {
        final code = int.tryParse(token.substring(2), radix: 16);
        return code != null && code > 0 && code <= 0x10FFFF ? String.fromCharCode(code) : '';
      }
      final code = int.tryParse(token.substring(1));
      return code != null && code > 0 && code <= 0x10FFFF ? String.fromCharCode(code) : '';
    });
  }

  static final RegExp _invisible = RegExp('[\u200b-\u200f\u2060\ufeff]');

  static DanmakuItem? _parse(
    String? p,
    String? m, {
    Object? extraColor,
    Object? extraColors,
  }) {
    if (p == null || m == null) return null;
    final parts = p.split(',');
    if (parts.isEmpty) return null;
    final time = double.tryParse(parts[0].trim());
    if (time == null || !time.isFinite || time < 0) return null;
    final text = m.replaceAll(_invisible, '').trim();
    if (text.isEmpty) return null;
    final modeCode = parts.length > 1 ? int.tryParse(parts[1].trim()) : null;
    final mode = switch (modeCode) {
      4 => DanmakuMode.bottom,
      5 => DanmakuMode.top,
      6 || 7 || 8 || 9 => DanmakuMode.advanced,
      _ => DanmakuMode.scroll,
    };

    int? parsedColor = _parseColorFromParts(parts);
    final extra = parseDanmakuColor(extraColor);
    if (extra != null && (parsedColor == null || parsedColor == 0xFFFFFF)) {
      parsedColor = extra;
    }
    final colors = parseDanmakuColors(extraColors);
    final color = parsedColor ?? (colors.isNotEmpty ? colors.first : 0xFFFFFF);
    return DanmakuItem(
      time: time,
      text: text,
      mode: mode,
      color: color,
      colors: colors,
    );
  }

  /// 识别 B 站 / 弹弹play V2（`时间,模式,字号,颜色,...`）与 FongMi / LogVar（`时间,模式,颜色[,来源]`）。
  static int? _parseColorFromParts(List<String> parts) {
    if (parts.length <= 2) return null;
    final p2 = parts[2].trim();
    final p3 = parts.length > 3 ? parts[3].trim() : null;
    final p2Int = int.tryParse(p2);
    final p2LooksLikeFontSize = p2Int != null && p2Int >= 10 && p2Int <= 64;

    // 5 段及以上且第 3 段是典型字号（如 25），优先读第 4 段颜色（弹弹play V2 / B站 XML 风格）
    if (parts.length >= 5 && p2LooksLikeFontSize && p3 != null) {
      final c3 = parseDanmakuColor(p3);
      if (c3 != null) return c3;
      if (p3 == '0') return null;
    }
    // 8 段标准弹弹play/B站格式优先第 4 段；若来源名带逗号把 4 段撑成了 ≥8 段，则回落第 3 段
    if (parts.length >= 8 && p3 != null) {
      final c3 = parseDanmakuColor(p3);
      if (c3 != null) return c3;
      if (p3 == '0' && p2LooksLikeFontSize) return null;
    }
    final c2 = parseDanmakuColor(p2);
    if (c2 != null) return c2;
    if (p2 == '0') return null;
    if (p3 != null) return parseDanmakuColor(p3);
    return null;
  }
}
