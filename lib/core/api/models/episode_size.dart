import 'dart:convert';

// Sizes describe the source file, not the bytes delivered by a player.
// Reject implausible per-episode values and keep conversions exactly integral.
const _limit = 1 << 50; // 1 PiB
const _units = ['B', 'KB', 'MB', 'GB', 'TB'];
final _explicitSize = RegExp(
  r'(?:^|[^\da-z.+,\-−])(\d{1,13}(?:\.\d{1,6})?)\s*([kmgt])i?b'
  r'(?![a-z0-9])',
  caseSensitive: false,
);
final _rateSuffix = RegExp(r'\s*(?:[/／]|每秒)');
final _trailingZeros = RegExp(r'\.?0+$');

int? episodeSizeBytes(Object? value) {
  if (value is String) value = int.tryParse(value, radix: 10);
  if (value is! num || !(value > 0 && value < _limit)) return null;
  return value == value.toInt() ? value.toInt() : null;
}

String? episodeSizeLabel(int? bytes) {
  if (bytes == null || bytes <= 0 || bytes >= _limit) return null;
  var unit = 0;
  var size = bytes.toDouble();
  while (unit < _units.length - 1 && size >= 1024) {
    size /= 1024;
    unit++;
  }
  final text = size.toStringAsFixed(2).replaceFirst(_trailingZeros, '');
  return '$text ${_units[unit]}';
}

/// Only inspect the local file descriptor, never a media URL or query string.
String? siteEpisodeSizeLabel(String handle, String name) {
  if (handle.length <= 16384 && handle.trimLeft().startsWith('{')) {
    try {
      final file = jsonDecode(handle);
      if (file is Map &&
          file['file_name'] is String &&
          (file['file_name'] as String).trim().isNotEmpty) {
        final bytes = episodeSizeBytes(file['size']);
        if (bytes != null) return episodeSizeLabel(bytes);
      }
    } on FormatException {
      // A malformed handle can still have a usable display name.
    }
  }
  final match = _explicitSize.allMatches(name).singleOrNull;
  if (match == null || name.startsWith(_rateSuffix, match.end)) return null;
  final unit = _units.indexOf('${match[2]!.toUpperCase()}B');
  final bytes = double.parse(match[1]!) * (1 << (10 * unit));
  return bytes >= _limit ? null : episodeSizeLabel(bytes.round());
}
