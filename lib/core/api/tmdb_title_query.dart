/// 搜索可逐步省略括号，但识别影片时始终保留完整片名。
class TmdbTitleQuery {
  const TmdbTitleQuery._(
    this.title,
    this.base,
    this.titleWithoutFormat,
    this.year,
    this.keywords,
    this._parts,
  );

  final String title;
  final String base;
  final String? titleWithoutFormat;
  final String year;
  final List<String> keywords;
  final List<(String, bool)> _parts;

  static TmdbTitleQuery? parse(String raw, String fieldYear) {
    final source = _unwrap(raw);
    if (source.isEmpty || source.length > 160) return null;
    final openings = <(int, int)>[];
    final full = StringBuffer();
    final spaced = StringBuffer();
    final base = StringBuffer();
    final parts = <(String, bool)>[];
    var start = 0;
    int? trailingFormatAt;
    var year = fieldYear;
    for (final bracket in _brackets.allMatches(source)) {
      final kind = _bracketKind[bracket[0]]!;
      if (kind > 0) {
        openings.add((kind, bracket.start));
        continue;
      }
      if (openings.isEmpty || openings.last.$1 != -kind) {
        openings.clear();
        continue;
      }
      final (_, opening) = openings.removeLast();
      if (openings.isNotEmpty) continue;
      final prefix = source.substring(start, opening);
      if (prefix.trim().isNotEmpty) trailingFormatAt = null;
      full.write(prefix);
      spaced.write(prefix);
      base.write(prefix);
      parts.add((tmdbTitleKey(prefix), false));
      final content = source.substring(opening + 1, bracket.start);
      final possibleYear = _halfWidth(content).trim();
      if (_year.hasMatch(possibleYear)) {
        if (year.isNotEmpty && year != possibleYear) return null;
        year = possibleYear;
      } else {
        if (_formatLabels.contains(possibleYear.toLowerCase())) {
          trailingFormatAt ??= full.length;
        } else {
          trailingFormatAt = null;
        }
        full.write(source.substring(opening, bracket.end));
        spaced.write(' ${content.replaceAll(_brackets, ' ')} ');
        parts.add((tmdbTitleKey(content), !_partNumber.hasMatch(possibleYear)));
      }
      start = bracket.end;
    }
    final rest = source.substring(start);
    parts.add((tmdbTitleKey(rest), false));
    final title = _unwrap('$full$rest');
    final broad = _unwrap('$base$rest');
    if (title.isEmpty || broad.isEmpty) return null;
    final withoutFormat = trailingFormatAt != null && rest.trim().isEmpty
        ? _unwrap(full.toString().substring(0, trailingFormatAt))
        : '';
    return TmdbTitleQuery._(
      title,
      broad,
      withoutFormat.isEmpty ? null : withoutFormat,
      year,
      [...{title, _unwrap('$spaced$rest'), broad}],
      parts,
    );
  }

  /// 仅允许省略完整括号组，括号外正文和剩余组的顺序均不可改变。
  bool canDescribe(String name) {
    final target = tmdbTitleKey(name);
    if (target.isEmpty) return false;
    var offsets = <int>{0};
    for (final (text, optional) in _parts) {
      offsets = {
        for (final offset in offsets) ...[
          if (optional) offset,
          if (target.startsWith(text, offset)) offset + text.length,
        ],
      };
      if (offsets.isEmpty) return false;
    }
    return offsets.contains(target.length);
  }

  /// 短名别名不能掩盖同一基础片名下明确不同的正式副标题。
  bool conflictsWith(Iterable<String> names) {
    final original = tmdbTitleKey(title);
    final short = tmdbTitleKey(base);
    if (original == short) return false;
    return names.any((name) {
      final key = tmdbTitleKey(name);
      return key.startsWith(short) && !canDescribe(name);
    });
  }
}

String tmdbTitleKey(String value) => _halfWidth(value).toLowerCase().replaceAll(
  RegExp(r'''[\s·：:.,，。!！?？'"“”《》〈〉「」『』\-()\[\]【】]'''),
  '',
);

const _titleQuotes = {'《': '》', '〈': '〉', '「': '」', '『': '』'};
const _bracketKind = {
  '(': 1,
  '（': 1,
  ')': -1,
  '）': -1,
  '[': 2,
  '［': 2,
  '【': 2,
  ']': -2,
  '］': -2,
  '】': -2,
};
final _brackets = RegExp(r'[（()）\[\]［］【】]');
final _year = RegExp(r'^(?:18|19|20)\d{2}$');
final _partNumber = RegExp(
  r'^(?:[上中下](?:集|部|篇|卷)?|第[\d零〇一二两三四五六七八九十百]+[季集部篇卷]|(?:s|season|part)\s*\d+)$',
  caseSensitive: false,
);
// 仅整组位于片尾才视为画质，不删除片名中的同词、季号或正式副标题。
const _formatLabels = {
  '臻彩', '至臻', '4k', '8k', '1080p', '2160p', 'hdr', 'hdr10', 'hdr10+', '杜比视界',
};
final _leadingDecoration = RegExp(r'^[★☆✦✧*＊~～]+\s*');
final _trailingDecoration = RegExp(r'[\s★☆✦✧*＊~～!！?？.。…、,，·•・_-]+$');

String _halfWidth(String value) => String.fromCharCodes(
  value.runes.map((rune) {
    if (rune == 0x3000) return 0x20;
    return rune >= 0xff01 && rune <= 0xff5e ? rune - 0xfee0 : rune;
  }),
);

String _unwrap(String raw) {
  String trim(String value) => value
      .trim()
      .replaceFirst(_leadingDecoration, '')
      .replaceFirst(_trailingDecoration, '')
      .trim();
  var value = trim(raw);
  while (value.length >= 2) {
    final opening = value[0];
    final closing = _titleQuotes[opening];
    if (closing == null || !value.endsWith(closing)) break;
    var depth = 1;
    var end = -1;
    for (var i = 1; i < value.length; i++) {
      if (value[i] == opening) {
        depth++;
      } else if (value[i] == closing && --depth == 0) {
        end = i;
        break;
      }
    }
    if (end != value.length - 1) break;
    value = trim(value.substring(1, end));
  }
  return value.replaceAll(RegExp(r'\s+'), ' ');
}
