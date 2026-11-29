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
final _leadingDecoration = RegExp(r'^[★☆✦✧*＊~～]+\s*');
final _trailingDecoration = RegExp(r'[\s★☆✦✧*＊~～!！?？.。…、,，·•・_-]+$');
final _space = RegExp(r'\s+');
final _year = RegExp(r'^(?:18|19|20)\d{2}$');
final _season = RegExp(
  r'^(?:第\s*[零〇一二两三四五六七八九十\d]{1,4}\s*季|s(?:eason)?\s*\d{1,3})$',
  caseSensitive: false,
);

typedef DetailLookupTitle = ({String title, String keyword, String year});

/// [keyword] omits all balanced bracket groups. [title] retains explicit season
/// numbers so a detail lookup cannot silently fall back to a different season.
DetailLookupTitle? detailLookupTitle(String sourceTitle, String fieldYear) {
  final source = _unwrap(sourceTitle.trim());
  if (source.isEmpty || source.length > 160) return null;
  final openings = <(int, int)>[];
  final title = StringBuffer();
  final keyword = StringBuffer();
  var start = 0;
  var year = fieldYear;
  // A stack avoids treating an inner close as the end of an outer group.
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
    title.write(prefix);
    keyword.write(prefix);
    final content = _halfWidth(
      source.substring(opening + 1, bracket.start),
    ).trim();
    if (_year.hasMatch(content)) {
      if (year.isNotEmpty && year != content) return null;
      year = content;
    } else if (_season.hasMatch(content)) {
      title.write(' $content ');
    }
    start = bracket.end;
  }
  final rest = source.substring(start);
  final query = _unwrap('${keyword.toString()}$rest').replaceAll(_space, ' ');
  final qualified = _unwrap('${title.toString()}$rest').replaceAll(_space, ' ');
  if (query.isEmpty || qualified.isEmpty) return null;
  return (title: qualified, keyword: query, year: year);
}

String _halfWidth(String value) => String.fromCharCodes(
  value.runes.map((rune) {
    if (rune == 0x3000) return 0x20;
    return rune >= 0xff01 && rune <= 0xff5e ? rune - 0xfee0 : rune;
  }),
);

String _unwrap(String title) {
  var value = title
      .trim()
      .replaceFirst(_leadingDecoration, '')
      .replaceFirst(_trailingDecoration, '');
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
    value = value
        .substring(1, end)
        .trim()
        .replaceFirst(_leadingDecoration, '')
        .replaceFirst(_trailingDecoration, '');
  }
  return value.trim();
}
