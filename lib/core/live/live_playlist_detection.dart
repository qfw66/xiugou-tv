import 'live_playlist_parser.dart';
import 'live_text_loader.dart';

class LivePlaylistHandoff implements Exception {
  const LivePlaylistHandoff.input(this.input, {this.remoteDocument})
      : filePath = null;
  const LivePlaylistHandoff.file(this.filePath)
      : input = null,
        remoteDocument = null;

  final String? input;
  final String? filePath;
  final LiveTextDocument? remoteDocument;

  @override
  String toString() => '检测到直播频道清单';
}

enum LivePlaylistFormat { m3u, txt }

final _nonText = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]');
final _structuredStart = RegExp(r'^[<{\["]');
final _lineBreak = RegExp(r'\r?\n');
final _m3uStart = RegExp(
  r'^(?:#EXTM3U(?:\s|$)|#EXTINF:)',
  caseSensitive: false,
);
// #EXT-X-APP is IPTV vendor metadata, not an HLS playback tag.
final _hlsTag = RegExp(r'^#EXT-X-(?!APP(?:[:\s]|$))', caseSensitive: false);
final _iptvInfo = RegExp(
  r'^#EXTINF:\s*(?:-\d+(?:\.\d+)?|0(?:\.0+)?)(?=[\s,])'
  r'|^#EXTINF:[^,]*\s(?:tvg-id|tvg-name|tvg-logo|group-title)\s*=',
  caseSensitive: false,
);
final _txtAddressEnd = RegExp(
  r'[|$]|#(?=[a-z][a-z0-9+.-]*://)',
  caseSensitive: false,
);
final _mediaSuffix = RegExp(r'\.(?:m3u8?|ts|flv|mpd)$', caseSensitive: false);
const _streamSchemes = {'rtmp', 'rtmps', 'rtsp', 'rtsps', 'udp', 'rtp'};

/// Recognizes playlist bodies, never the name or suffix of the source itself.
/// For a file or HTTP response, pass its file URI or final response URI as
/// [baseUri]; for pasted text, omit it. Ambiguous input stays on the config path.
LivePlaylistFormat? detectLivePlaylist(String content, {Uri? baseUri}) {
  final text = content.trim();
  if (text.isEmpty ||
      _structuredStart.hasMatch(text) ||
      _nonText.hasMatch(text)) {
    return null;
  }
  final lines = text.split(_lineBreak).map((line) => line.trim());
  if (lines.any(_hlsTag.hasMatch)) return null;
  if (_m3uStart.hasMatch(lines.first)) {
    return _hasM3uChannel(lines, baseUri) ? LivePlaylistFormat.m3u : null;
  }
  return _hasTxtChannels(text, lines, baseUri) ? LivePlaylistFormat.txt : null;
}

bool _hasM3uChannel(Iterable<String> lines, Uri? baseUri) {
  String? info;
  for (final line in lines) {
    if (line.isEmpty) continue;
    if (line.toUpperCase().startsWith('#EXTINF:')) {
      info = _iptvInfo.hasMatch(line) ? line : null;
    } else if (!line.startsWith('#') && info != null) {
      if (!_structuredStart.hasMatch(line) &&
          _parsesM3uEntry(info, line, baseUri)) {
        return true;
      }
      info = null;
    }
  }
  return false;
}

bool _parsesM3uEntry(String info, String address, Uri? baseUri) {
  try {
    return const LivePlaylistParser()
        .parse('$info\n$address', baseUri: baseUri)
        .isNotEmpty;
  } on FormatException {
    return false;
  }
}

bool _hasTxtChannels(String text, Iterable<String> lines, Uri? baseUri) {
  var hasGenre = false;
  for (final line in lines) {
    if (_m3uStart.hasMatch(line)) return false;
    if (line.isEmpty || line.startsWith('#')) continue;
    final comma = line.indexOf(',');
    if (comma <= 0 || _structuredStart.hasMatch(line)) return false;
    final name = line.substring(0, comma).trim();
    if (name.isEmpty || name.contains('://')) return false;
    final address = line.substring(comma + 1).trim();
    if (address.toLowerCase() == '#genre#') {
      hasGenre = true;
    } else if (!_hasTxtAddress(address, baseUri)) {
      return false;
    }
  }
  try {
    final channels = const LivePlaylistParser().parse(text, baseUri: baseUri);
    return hasGenre ||
        (channels.map((channel) => channel.name).toSet().length > 1 &&
            channels.any((channel) => _isMedia(Uri.parse(channel.url))));
  } on FormatException {
    return false;
  }
}

bool _hasTxtAddress(String address, Uri? baseUri) {
  final end = _txtAddressEnd.firstMatch(address)?.start;
  final raw = address.substring(0, end).trim();
  if (raw.isEmpty || _structuredStart.hasMatch(raw)) return false;
  if (LivePlaylistParser.isStreamUrl(raw)) return true;
  final relative = Uri.tryParse(raw);
  if (baseUri == null || relative == null || relative.hasScheme) return false;
  // A base URI can turn arbitrary CSV values into HTTP or file URLs.
  return relative.hasAuthority ||
      relative.path.contains('/') ||
      _mediaSuffix.hasMatch(relative.path);
}

bool _isMedia(Uri uri) =>
    _streamSchemes.contains(uri.scheme) || _mediaSuffix.hasMatch(uri.path);
