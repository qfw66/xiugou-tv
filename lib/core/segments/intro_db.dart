import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'intro_media.dart';
import 'segment_models.dart';

final class IntroSegment implements PlaybackSegment {
  const IntroSegment(this.category, this.startMs, this.endMs, {required this.reliable});

  @override
  final SegmentCategory category;
  @override
  final int startMs, endMs;
  final bool reliable;
  @override
  SegmentAction get action => SegmentAction.skip;
  @override
  String get id => 'theintrodb:${category.key}:$startMs-$endMs';
}

const _categories = {
  'intro': SegmentCategory.intro,
  'recap': SegmentCategory.recap,
  'credits': SegmentCategory.outro,
  'preview': SegmentCategory.preview,
};

/// v4 resolves alternate IDs server-side. A successful response can still
/// describe a different cut, or contain a list of versions instead of ranges.
List<IntroSegment> parseIntroSegments(IntroMedia media, int durationMs, Object? body) {
  if (body is! Map || durationMs <= 0) return const [];
  final tvdb = body['tvdb_id'];
  final cut = body['group_duration_ms'];
  if (tvdb is! int || tvdb <= 0 || cut is! int || cut <= 0 ||
      body['type'] != (media.season == null ? 'movie' : 'tv') ||
      body['season'] != media.season || body['episode'] != media.episode ||
      (body['mapping'] != null && body['mapping'] != 'default')) {
    return const [];
  }
  for (final entry in media.toJson().entries) {
    if (body.containsKey(entry.key) && body[entry.key] != entry.value) return const [];
  }
  final delta = (cut - durationMs).abs();
  if (delta > 15000 || delta > durationMs * .01) return const [];
  final result = <String, IntroSegment>{};
  for (final entry in _categories.entries) {
    final rows = body[entry.key];
    if (rows is! List || rows.length > 32) continue;
    final category = entry.value;
    final opening = category == SegmentCategory.intro || category == SegmentCategory.recap;
    for (final row in rows) {
      if (row is! Map || !row.containsKey('start_ms') || !row.containsKey('end_ms')) continue;
      final start = row['start_ms'] ?? (opening ? 0 : null);
      final end = row['end_ms'] ?? (opening ? null : durationMs);
      if (start is! int || end is! int || start < 0 || end > durationMs ||
          end - start < 1000 || end - start > durationMs ~/ 3 ||
          end - start > (category == SegmentCategory.outro ? 1200000 : 600000)) {
        continue;
      }
      final confidence = row['confidence'];
      final count = row['submission_count'];
      final segment = IntroSegment(category, start, end,
        reliable: delta <= 2000 && confidence is num && confidence >= .7 && confidence <= 1 &&
            count is int && count >= 2);
      result[segment.id] = segment;
    }
  }
  return result.values.toList()..sort((a, b) => a.startMs.compareTo(b.startMs));
}

/// One anonymous GET per lookup, with its own cancellation and time budget.
/// No media headers, cookies, redirects, disk cache or submission API.
class IntroDbClient {
  IntroDbClient({HttpClient Function()? createClient, this.timeout = const Duration(seconds: 6)})
      : _createClient = createClient ?? HttpClient.new;

  final HttpClient Function() _createClient;
  final Duration timeout;
  HttpClient? _active;
  static DateTime? _retryAfter;

  void cancel() {
    _active?.close(force: true);
    _active = null;
  }

  Future<List<IntroSegment>> lookup(IntroMedia media, int durationMs) async {
    cancel();
    if (durationMs <= 0 || durationMs > 86400000 || (_retryAfter?.isAfter(DateTime.now()) ?? false)) return const [];
    HttpClient? client;
    try {
      client = _active = _createClient();
      final body = await _read(client, media.uri(durationMs)).timeout(timeout);
      return identical(client, _active) ? parseIntroSegments(media, durationMs, body) : const [];
    } catch (_) {
      return const [];
    } finally {
      if (identical(client, _active)) cancel();
    }
  }

  Future<Object?> _read(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri);
    if (!identical(client, _active)) return null;
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close();
    if (response.statusCode == 429) {
      final value = response.headers.value('retry-after') ?? '';
      final now = DateTime.now();
      _retryAfter = now.add(const Duration(minutes: 1));
      final seconds = int.tryParse(value);
      final date = seconds == null ? HttpDate.parse(value) : now.add(Duration(seconds: seconds));
      if (date.isAfter(now)) _retryAfter = date;
      return null;
    }
    if (response.statusCode != 200 || response.contentLength > 65536) return null;
    final bytes = <int>[];
    await for (final part in response) {
      if (bytes.length + part.length > 65536) return null;
      bytes.addAll(part);
    }
    return jsonDecode(utf8.decode(bytes));
  }
}
