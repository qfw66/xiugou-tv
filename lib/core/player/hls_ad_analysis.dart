import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpException, SocketException;

import 'hls_playlist_probe.dart';

part 'hls_ad_splice.dart';

class HlsAdInterval {
  const HlsAdInterval(
    this.start,
    this.end,
    this.reason, {
    this.inserted = false,
    this.spliceable = false,
  });
  final bool inserted, spliceable;
  final Duration start, end;
  final String reason;

  bool contains(Duration position) => start <= position && position < end;
}

class HlsAdReport {
  const HlsAdReport(
    this.duration,
    this.intervals,
    this.notes, {
    this.splice,
    this.thumbnails,
  }) : failure = null;
  final HlsThumbnailIndex? thumbnails;
  final HlsAdSplice? splice;
  const HlsAdReport.unavailable(String this.failure)
    : splice = null,
      thumbnails = null,
      duration = Duration.zero,
      intervals = const [],
      notes = const [];

  final Duration duration;
  final List<HlsAdInterval> intervals;
  final List<String> notes;
  final String? failure;
  Duration get adDuration =>
      intervals.fold(Duration.zero, (d, i) => d + (i.end - i.start));
}

Duration? _seconds(String? value, {bool allowZero = false}) {
  if (value == null || !RegExp(r'^\d+(?:\.\d+)?$').hasMatch(value)) return null;
  final seconds = double.tryParse(value);
  if (seconds == null ||
      (allowZero ? seconds < 0 : seconds <= 0) ||
      seconds > 31536000) {
    return null;
  }
  return Duration(
    microseconds: (seconds * Duration.microsecondsPerSecond).round(),
  );
}

final _attribute = RegExp(r'([A-Za-z0-9-]+)=(?:"([^"\r\n]*)"|([^,\s"]+))(,|$)');
Map<String, String>? _attributes(String text) {
  final attributes = <String, String>{};
  var offset = 0;
  while (offset < text.length) {
    final match = _attribute.matchAsPrefix(text, offset);
    if (match == null || attributes.containsKey(match[1])) return null;
    attributes[match[1]!] = match[2] ?? match[3]!;
    offset = match.end;
  }
  return attributes;
}

Map<String, String>? _cueAttributes(String text) {
  final parsed = _attributes(text);
  if (parsed == null) return null;
  final normalized = <String, String>{};
  for (final entry in parsed.entries) {
    final key = entry.key.toUpperCase();
    if (normalized.containsKey(key)) return null;
    normalized[key] = entry.value;
  }
  return normalized;
}

DateTime? _date(String? value) {
  if (value == null ||
      !RegExp(
        r'T\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)$',
      ).hasMatch(value)) {
    return null;
  }
  return DateTime.tryParse(value)?.toUtc();
}

/// Both the segment run and its wall clock stop at a discontinuity.
class _PlaylistBlock {
  _PlaylistBlock(this.start);
  final List<Uri> segments = [];
  final List<Duration> segmentDurations = [];
  int adHostCount = 0;
  final Duration start;
  Duration end = Duration.zero;
  DateTime? origin;
  bool consistent = true;
  void anchor(Duration time, String value) {
    final stamp = _date(value)?.subtract(time);
    if (stamp == null ||
        origin != null &&
            stamp.difference(origin!).abs() > const Duration(milliseconds: 1)) {
      consistent = false;
    }
    origin = stamp;
  }
}

typedef _Series = ({String origin, String prefix, String extension});
typedef _Run = ({_Series series, BigInt first, BigInt last});

// A terminal filename number is the only sequence we infer. In particular,
// query tokens, timestamps in directories and byte offsets are not ordinals.
final _numberedFile = RegExp(r'(?:^|[^0-9])([0-9]{1,32})\.(ts|m4s)$');
_Run? _numberedRun(_PlaylistBlock block) {
  if (block.segments.isEmpty) return null;
  _Series? series;
  var first = BigInt.zero, last = BigInt.zero;
  for (final uri in block.segments) {
    if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    final path = uri.path;
    final match = _numberedFile.firstMatch(path);
    if (match == null) return null;
    final digits = match[1]!;
    final extension = match[2]!;
    final key = (
      origin: uri.origin,
      prefix: path.substring(
        0,
        path.length - extension.length - 1 - digits.length,
      ),
      extension: extension,
    );
    final number = BigInt.parse(digits);
    if (series == null) {
      series = key;
      first = number;
    } else if (series != key || number != last + BigInt.one) {
      return null;
    }
    last = number;
  }
  return (series: series!, first: first, last: last);
}

bool _adHost(String host, Set<String> hosts) {
  while (hosts.isNotEmpty && host.isNotEmpty) {
    if (hosts.contains(host)) return true;
    final dot = host.indexOf('.');
    if (dot < 0) break;
    host = host.substring(dot + 1);
  }
  return false;
}

final _adPath = RegExp(
  r'(?:^|[/_.-])(?:ads?|advert(?:isement|ising)?s?|commercials?|pre[-_]?roll|mid[-_]?roll|post[-_]?roll|ad[-_]?break|ad[-_]?jump|promo(?:tion(?:al)?s?|s)?|sponsor(?:ed|ship)?|interstitial|bumper|spot)(?:[/_.-]|$)',
  caseSensitive: false,
);

List<HlsAdInterval> _closedBreaks(
  List<_PlaylistBlock> blocks,
  Duration total,
  Set<Uri> repeated,
) {
  if (blocks.length < 3) return const [];
  final runs = blocks.map(_numberedRun).toList();
  final hits = <HlsAdInterval>[];
  final repeatedBlocks = <String, List<_PlaylistBlock>>{};
  final occurrences = <Uri, int>{};
  for (final block in blocks) {
    for (final uri in block.segments) {
      occurrences.update(uri, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  for (var i = 1; i < blocks.length - 1; i++) {
    final before = blocks[i - 1], block = blocks[i], after = blocks[i + 1];
    final length = block.end - block.start;
    if (block.segments.isEmpty ||
        before.segments.length < 2 ||
        after.segments.length < 2 ||
        length > const Duration(seconds: 90) ||
        length * 5 > total) {
      continue;
    }
    final left = runs[i - 1], middle = runs[i], right = runs[i + 1];
    final resumes =
        left != null &&
        right != null &&
        left.series == right.series &&
        left.last + BigInt.one == right.first;
    final pathAd = block.segments.every((uri) => _adPath.hasMatch(uri.path));
    final unique = block.segments.toSet().length == block.segments.length;
    final independent =
        block.segments.length == 1 && pathAd ||
        middle != null &&
            middle.series.prefix != left?.series.prefix &&
            (pathAd ||
                middle.first <= BigInt.one && block.segments.length >= 2);
    if (resumes && independent && !block.segments.any(repeated.contains)) {
      hits.add(
        HlsAdInterval(
          block.start,
          block.end,
          '结构判定 · 正片序号衔接、插段独立起号',
          spliceable: pathAd && unique,
        ),
      );
    }
    if (left != null &&
        right != null &&
        resumes &&
        unique &&
        block.segments.every(
          (uri) =>
              {'http', 'https'}.contains(uri.scheme) &&
              uri.origin == block.segments.first.origin &&
              uri.resolve('.').path == block.segments.first.resolve('.').path &&
              _adPath.hasMatch(uri.path),
        ) &&
        !before.segments.any((uri) => _adPath.hasMatch(uri.path)) &&
        !after.segments.any((uri) => _adPath.hasMatch(uri.path))) {
      final fingerprint = jsonEncode([
        for (var n = 0; n < block.segments.length; n++)
          [
            block.segments[n].toString(),
            block.segmentDurations[n].inMicroseconds,
          ],
      ]);
      repeatedBlocks.putIfAbsent(fingerprint, () => []).add(block);
    }
    if (block.adHostCount == block.segments.length &&
        before.adHostCount == 0 &&
        after.adHostCount == 0 &&
        unique &&
        !block.segments.any(repeated.contains)) {
      hits.add(
        HlsAdInterval(block.start, block.end, '闭合插段匹配站源广告域名', spliceable: true),
      );
    }
  }
  for (final group in repeatedBlocks.values) {
    if (group.length < 2 ||
        group.first.segments.any((uri) => occurrences[uri] != group.length)) {
      continue;
    }
    for (final block in group) {
      hits.add(
        HlsAdInterval(
          block.start,
          block.end,
          '结构判定 · 完整重复插段、独立广告路径与正片序号衔接',
          inserted: true,
          spliceable: true,
        ),
      );
    }
  }
  return hits;
}

const _adClasses = {
  'ad',
  'ads',
  'advert',
  'advertisement',
  'commercial',
  'ad-break',
  'adbreak',
};

HlsAdReport parseHlsAdPlaylist(
  String text,
  Uri base, {
  List<String> adDomains = const [],
}) {
  final hosts = <String>{};
  for (final entry in adDomains) {
    final value = entry.trim().toLowerCase().replaceFirst(RegExp(r'^\*\.'), '');
    final host = Uri.tryParse(
      value.contains('://') ? value : 'https://$value',
    )?.host;
    if (host != null && host.isNotEmpty) hosts.add(host);
  }
  const malformed = HlsAdReport.unavailable('清单不完整或缺少可靠的分片时间轴');
  final lines = const LineSplitter().convert(text.trim());
  if (lines.isEmpty || lines.first.trim() != '#EXTM3U') return malformed;
  final results = <HlsAdInterval>[];
  final hints = <String>{};
  final ranges = <String, Map<String, String>>{};
  final invalidIds = <String>{};
  final spans = [_PlaylistBlock(Duration.zero)];
  final seen = <Uri>{}, repeated = <Uri>{};
  var simpleSegments = true;
  Duration time = Duration.zero;
  Duration? segment, cueStart, cueDuration;
  var invalidCue = false, ended = false;
  String? lastHost;
  void closeCue(String reason) {
    final from = cueStart;
    final duration = cueDuration;
    if (!invalidCue &&
        from != null &&
        from < time &&
        (duration == null ||
            (duration - (time - from)).abs() <=
                const Duration(milliseconds: 100))) {
      results.add(HlsAdInterval(from, time, reason, spliceable: true));
    } else {
      hints.add('广告提示边界不一致');
    }
    cueStart = null;
    cueDuration = null;
    invalidCue = false;
  }

  for (final raw in lines.skip(1)) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (!line.startsWith('#')) {
      if (segment == null || ended) return malformed;
      final ref = Uri.tryParse(line);
      if (ref == null) return malformed;
      final uri = base.resolveUri(ref);
      spans.last.segments.add(uri);
      spans.last.segmentDurations.add(segment);
      if (!seen.add(uri)) {
        repeated.add(uri);
        hints.add('分片 URI 重复');
      }
      if (_adHost(uri.host, hosts)) {
        spans.last.adHostCount++;
        hints.add('分片匹配站源广告域名');
      }
      if (lastHost != null && lastHost != uri.host) hints.add('分片主机切换');
      if (_adPath.hasMatch(uri.path)) {
        hints.add('分片名疑似广告');
      }
      lastHost = uri.host;
      time += segment;
      segment = null;
      spans.last.end = time;
      continue;
    }
    final separator = line.indexOf(':');
    final tag = separator < 0 ? line : line.substring(0, separator);
    final value = separator < 0 ? '' : line.substring(separator + 1);
    switch (tag) {
      case '#EXTINF':
        if (segment != null || ended) return malformed;
        segment = _seconds(value.split(',').first.trim());
        if (segment == null || segment <= Duration.zero) return malformed;
        if (segment < const Duration(seconds: 1)) hints.add('短分片');
      case '#EXT-X-ENDLIST':
        if (value.isNotEmpty || segment != null) return malformed;
        ended = true;
      case '#EXT-X-STREAM-INF' ||
          '#EXT-X-SKIP' ||
          '#EXT-X-I-FRAMES-ONLY' ||
          '#EXT-X-GAP':
        return malformed;
      case '#EXT-X-DISCONTINUITY':
        hints.add('时间轴转场');
        if (segment != null || ended || value.isNotEmpty) return malformed;
        spans.add(_PlaylistBlock(time));
      case '#EXT-X-BYTERANGE' || '#EXT-X-DEFINE':
        simpleSegments = false;
      case '#EXT-X-PROGRAM-DATE-TIME':
        spans.last.anchor(time, value);
      case '#EXT-X-CUE-OUT' || '#EXT-CUE-OUT':
        final attrs = value.contains('=') ? _cueAttributes(value) : null;
        final literalDuration = _seconds(value);
        final taggedDuration = _seconds(attrs?['DURATION']);
        final declaresDuration =
            literalDuration != null ||
            attrs?.containsKey('DURATION') == true ||
            value.isNotEmpty && attrs == null;
        invalidCue =
            invalidCue ||
            cueStart != null ||
            declaresDuration &&
                literalDuration == null &&
                taggedDuration == null;
        cueStart = time;
        cueDuration = literalDuration ?? taggedDuration;
      case '#EXT-X-CUE-OUT-CONT' || '#EXT-CUE-OUT-CONT':
        final attrs = _cueAttributes(value);
        final elapsed = _seconds(attrs?['ELAPSEDTIME'], allowZero: true);
        final duration = _seconds(attrs?['DURATION']);
        if (attrs == null ||
            elapsed == null ||
            attrs.containsKey('DURATION') && duration == null) {
          invalidCue = true;
          continue;
        }
        if (elapsed > time) {
          invalidCue = true;
          continue;
        }
        final inferredStart = time - elapsed;
        if (cueStart == null) {
          cueStart = inferredStart;
          cueDuration = duration;
        } else {
          if ((cueStart! - inferredStart).abs() >
              const Duration(milliseconds: 100)) {
            invalidCue = true;
          }
          if (duration != null &&
              cueDuration != null &&
              (duration - cueDuration!).abs() >
                  const Duration(milliseconds: 100)) {
            invalidCue = true;
          }
          cueDuration ??= duration;
        }
        if (cueDuration != null &&
            elapsed > cueDuration! + const Duration(milliseconds: 100)) {
          invalidCue = true;
        }
      case '#EXT-X-CUE-IN' || '#EXT-CUE-IN':
        closeCue('CUE-OUT / CUE-IN');
      case '#EXT-X-DATERANGE':
        final attrs = _attributes(value);
        final id = attrs?['ID'];
        if (attrs == null || id == null || id.isEmpty) {
          hints.add('日期区间属性不完整');
          continue;
        }
        final merged = ranges.putIfAbsent(id, () => {});
        for (final entry in attrs.entries) {
          if (merged.containsKey(entry.key) &&
              merged[entry.key] != entry.value) {
            invalidIds.add(id);
          }
          merged[entry.key] = entry.value;
        }
    }
  }
  if (!ended) return const HlsAdReport.unavailable('清单尚未结束，可能是直播滑窗');
  if (time <= Duration.zero || segment != null) return malformed;
  if (cueStart != null) hints.add('缺少 CUE-IN');
  // Bound work for adversarially dense metadata and keep the drawer manageable.
  if (ranges.length > 256 || spans.length > 2048 || results.length > 512) {
    return const HlsAdReport.unavailable('清单标记数量超出分析预算');
  }
  for (final entry in ranges.entries) {
    final attrs = entry.value;
    final kind = attrs['CLASS']?.toLowerCase();
    final scteValue = attrs['SCTE35-OUT'];
    final scteOut =
        scteValue != null &&
        RegExp(r'^0[xX](?:[0-9A-Fa-f]{2})+$').hasMatch(scteValue);
    if (!_adClasses.contains(kind) &&
        (kind == null || !_adPath.hasMatch('/$kind/')) &&
        !scteOut) {
      continue;
    }
    final marker = scteOut ? 'SCTE-35' : '${attrs['CLASS']}';
    final start = _date(attrs['START-DATE']);
    var end = _date(attrs['END-DATE']);
    final length = _seconds(attrs['DURATION']);
    if (invalidIds.contains(entry.key) ||
        start == null ||
        attrs.containsKey('END-DATE') && end == null ||
        attrs.containsKey('DURATION') && length == null ||
        end != null && length != null && end.difference(start) != length) {
      hints.add('日期区间属性不一致');
      continue;
    }
    if (attrs['END-ON-NEXT'] == 'YES') {
      if (end != null || length != null) continue;
      for (final other in ranges.entries) {
        if (invalidIds.contains(other.key) ||
            other.value['CLASS'] != attrs['CLASS']) {
          continue;
        }
        final next = _date(other.value['START-DATE']);
        if (next != null &&
            next.isAfter(start) &&
            (end == null || next.isBefore(end))) {
          end = next;
        }
      }
    } else if (length != null) {
      end ??= start.add(length);
    }
    HlsAdInterval? match;
    if (end != null && end.isAfter(start)) {
      for (final span in spans) {
        final origin = span.origin;
        if (span.end <= span.start) continue;
        if (!span.consistent || origin == null) {
          match = null;
          break;
        }
        final from = start.difference(origin), to = end.difference(origin);
        if (to <= span.start || from >= span.end) continue;
        if (match != null || from < span.start || to > span.end) {
          match = null;
          break;
        }
        match = HlsAdInterval(from, to, 'DATERANGE · $marker');
      }
    }
    if (match != null) {
      results.add(match);
    } else {
      hints.add('日期区间无法映射到唯一的播放时间');
    }
  }
  if (simpleSegments) results.addAll(_closedBreaks(spans, time, repeated));
  if (results.length > 512) {
    return const HlsAdReport.unavailable('清单标记数量超出分析预算');
  }
  results.sort((a, b) => a.start.compareTo(b.start));
  final confirmed = <HlsAdInterval>[];
  for (var i = 0; i < results.length;) {
    final first = results[i++];
    var maxEnd = first.end, conflict = false;
    final reasons = {first.reason};
    var inserted = first.inserted, spliceable = first.spliceable;
    while (i < results.length && results[i].start < maxEnd) {
      final other = results[i++];
      if (other.start != first.start || other.end != first.end) conflict = true;
      if (other.end > maxEnd) maxEnd = other.end;
      reasons.add(other.reason);
      inserted = inserted || other.inserted;
      spliceable = spliceable || other.spliceable;
    }
    if (conflict) {
      hints.add('重叠标记的边界不同');
    } else {
      confirmed.add(
        HlsAdInterval(
          first.start,
          first.end,
          reasons.join('、'),
          inserted: inserted,
          spliceable: spliceable,
        ),
      );
    }
  }
  final plain =
      (spans.length == 1 || confirmed.any((i) => i.spliceable)) &&
      _plainTransportStream(base, lines, spans);
  final splice = plain ? _splicePlaylist(spans, confirmed, time) : null;
  return HlsAdReport(
    time,
    List.unmodifiable(confirmed),
    List.unmodifiable(hints),
    splice: splice,
    thumbnails: plain && (spans.length == 1 || splice != null)
        ? HlsThumbnailIndex._(spans)
        : null,
  );
}

class HlsAdAnalyzer {
  const HlsAdAnalyzer({
    this.fetch = fetchHlsPlaylist,
    this.timeout = const Duration(seconds: 4),
  });
  final HlsPlaylistFetch fetch;
  final Duration timeout;

  Future<HlsAdReport> analyze(
    Uri origin,
    Map<String, String> headers, {
    List<String> adDomains = const [],
    bool directOnly = false,
    bool Function()? cancelled,
  }) async {
    final watch = Stopwatch()..start();
    Future<HlsFetchResponse> read(Uri uri) async {
      final remaining = timeout - watch.elapsed;
      if (remaining <= Duration.zero || cancelled?.call() == true) {
        throw TimeoutException('预算已用尽');
      }
      if (!{'http', 'https'}.contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        throw const FormatException();
      }
      final budget = HlsFetchBudget(
        maxBytes: 512 * 1024,
        directOnly: directOnly,
        timeout: remaining < const Duration(seconds: 3)
            ? remaining
            : const Duration(seconds: 3),
      );
      final data = await fetch(
        uri,
        hlsManifestHeaders(origin, uri, headers),
        budget,
      ).timeout(budget.timeout);
      if (data.statusCode != 200 || data.truncated) {
        throw const FormatException();
      }
      return data;
    }

    try {
      HlsFetchResponse root;
      try {
        root = await read(origin);
      } catch (error) {
        // One transient manifest read can fail even when the TS stream is
        // healthy. Share the existing deadline and never retry bad metadata.
        if (error is! SocketException &&
            error is! HttpException &&
            error is! TimeoutException &&
            !(error is HlsProbeHttpException && error.statusCode >= 500)) {
          rethrow;
        }
        root = await read(origin);
      }
      if (!root.content.contains('#EXT-X-STREAM-INF:')) {
        final report = parseHlsAdPlaylist(
          root.content,
          root.uri,
          adDomains: adDomains,
        );
        if (report.thumbnails != null && origin.origin != root.uri.origin) {
          return HlsAdReport(report.duration, report.intervals, report.notes);
        }
        return report;
      }
      final variants = _videoPlaylists(root);
      if (variants == null || variants.isEmpty || variants.length > 4) {
        return const HlsAdReport.unavailable('无法在预算内确认全部清晰度');
      }
      HlsAdReport? baseline;
      final notes = <String>{};
      for (final variant in variants) {
        final child = await read(variant);
        final result = parseHlsAdPlaylist(
          child.content,
          child.uri,
          adDomains: adDomains,
        );
        if (result.failure != null) return result;
        if (baseline != null && !_sameBoundaries(baseline, result)) {
          return const HlsAdReport.unavailable('各清晰度时间边界不同');
        }
        notes.addAll(result.notes);
        baseline ??= result;
      }
      return HlsAdReport(
        baseline!.duration,
        baseline.intervals,
        List.unmodifiable(notes),
      );
    } on TimeoutException {
      return const HlsAdReport.unavailable('分析超时');
    } catch (_) {
      return const HlsAdReport.unavailable('无法读取完整 HLS 清单');
    }
  }

  // A player can switch to any declared video rendition. A dangling variant,
  // variable URI or content-steering server leaves that set indeterminate.
  Set<Uri>? _videoPlaylists(HlsFetchResponse root) {
    final lines = const LineSplitter().convert(root.content.trim());
    if (lines.isEmpty || lines.first.trim() != '#EXTM3U') return null;
    final variants = <Uri>{};
    var pending = false;
    for (final raw in lines.skip(1)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-STREAM-INF:')) {
        if (pending) return null;
        pending = true;
      } else if (!line.startsWith('#')) {
        if (!pending) return null;
        variants.add(root.uri.resolve(line));
        pending = false;
      } else if (line.startsWith('#EXT-X-MEDIA:')) {
        final attrs = _attributes(line.substring('#EXT-X-MEDIA:'.length));
        if (attrs == null) return null;
        final alternate = attrs['URI'];
        if (attrs['TYPE'] == 'VIDEO' && alternate != null) {
          variants.add(root.uri.resolve(alternate));
        }
      } else if (line.startsWith('#EXT-X-CONTENT-STEERING:') ||
          line.startsWith('#EXT-X-DEFINE:') ||
          line.startsWith('#EXTINF:')) {
        return null;
      }
    }
    return pending ? null : variants;
  }

  bool _sameBoundaries(HlsAdReport a, HlsAdReport b) {
    if (a.duration != b.duration || a.intervals.length != b.intervals.length) {
      return false;
    }
    for (var i = 0; i < a.intervals.length; i++) {
      if (a.intervals[i].start != b.intervals[i].start ||
          a.intervals[i].end != b.intervals[i].end) {
        return false;
      }
    }
    return true;
  }
}
