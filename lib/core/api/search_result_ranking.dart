import 'models/vod_models.dart';

/// Stable, local ordering of the results that have arrived for one query.
class SearchResultRanking {
  SearchResultRanking(String query) : _query = _titleKey(_fold(query));

  final String _query;
  final _matches = Expando<_Match>();

  List<VodItem> order(List<VodItem> items) {
    if (_query.isEmpty || items.length < 2) return items;
    final buckets = [for (final _ in _Match.values) <VodItem>[]];
    for (final item in items) {
      final match = _matches[item] ??= _match(item);
      buckets[match.index].add(item);
    }
    return [for (final bucket in buckets) ...bucket];
  }

  _Match _match(VodItem item) {
    final title = _fold(item.name);
    final full = _titleKey(title);
    if (full == _query) return _Match.exact;

    final clean = _titleKey(_withoutEdgeLabels(title));
    if (clean == _query) return _Match.decorated;
    if (full.startsWith(_query) || clean.startsWith(_query)) {
      return _Match.prefix;
    }
    if (full.contains(_query)) return _Match.contains;
    return _Match.other;
  }
}

enum _Match { exact, decorated, prefix, contains, other }

final _separators = RegExp(
  r'''[\s\u200B\uFEFF·•・:：.,，。!！?？…'"“”‘’《》〈〉「」『』()\[\]【】_\-–—]+''',
);

String _titleKey(String text) => text.replaceAll(_separators, '');

String _fold(String text) => String.fromCharCodes(
  text.runes.map((rune) {
    if (rune == 0x3000) return 0x20;
    return rune >= 0xff01 && rune <= 0xff5e ? rune - 0xfee0 : rune;
  }),
).toLowerCase();

// Only known edge labels are optional; a bracketed subtitle is still a title.
const _quality =
    r'(?:4k|8k|(?:2160|1080|720)p|hdr10\+?|hdr|uhd|超清|高清|蓝光|臻彩|杜比视界)';
const _label =
    r'(?:(?:18|19|20)\d{2}年?|'
    '$_quality(?:[ /]+$_quality)*)';
const _bracketedLabel =
    '(?:\\(\\s*$_label\\s*\\)|\\[\\s*$_label\\s*\\]|【\\s*$_label\\s*】)';
final _leadingLabel = RegExp('^$_bracketedLabel');
final _trailingLabel = RegExp('$_bracketedLabel\$');

String _withoutEdgeLabels(String title) {
  var value = title.trim();
  while (true) {
    final next = value
        .replaceFirst(_leadingLabel, '')
        .replaceFirst(_trailingLabel, '')
        .trim();
    if (next == value) return value;
    value = next;
  }
}
