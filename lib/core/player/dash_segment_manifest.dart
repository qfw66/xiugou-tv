import 'dart:typed_data';
import 'package:xml/xml.dart';

typedef DashRangeReader =
    Future<Uint8List> Function(Uri uri, int start, int end);
const _maxOffset = 0x7fffffffffffffff;

class DashSegment {
  const DashSegment(this.offset, this.size, this.time, this.duration);
  final int offset, size, time, duration;
}

/// ISO BMFF SIDX offsets are relative to the end of the SIDX box, not the file.
class DashSegmentIndex {
  const DashSegmentIndex(this.timescale, this.segments);
  final int timescale;
  final List<DashSegment> segments;

  static DashSegmentIndex parse(
    Uint8List bytes, {
    required int absoluteOffset,
  }) {
    Never invalid() =>
        throw const FormatException('Invalid DASH segment index');
    if (bytes.length < 32 || absoluteOffset < 0) invalid();
    final d = ByteData.sublistView(bytes);
    if (String.fromCharCodes(bytes.sublist(4, 8)) != 'sidx' ||
        d.getUint32(0) != bytes.length)
      invalid();
    final version = d.getUint8(8), scale = d.getUint32(16);
    if (version > 1 || scale == 0) invalid();
    var p = 20;
    int number(int width) {
      if (p + width > bytes.length) invalid();
      // Dart VM represents int as signed 64 bits. Reject unsupported uint64s.
      if (width == 8 && d.getUint32(p) >= 0x80000000) invalid();
      final n = width == 8 ? d.getUint64(p) : d.getUint32(p);
      p += width;
      return n;
    }

    final width = version == 1 ? 8 : 4;
    var time = number(width);
    final relative = number(width);
    if (p + 4 > bytes.length) invalid();
    final count = d.getUint16(p + 2);
    p += 4;
    if (count == 0 ||
        count > 20000 ||
        p + count * 12 != bytes.length ||
        absoluteOffset > _maxOffset - bytes.length - relative)
      invalid();
    var offset = absoluteOffset + bytes.length + relative;
    final entries = <DashSegment>[];
    for (var i = 0; i < count; i++, p += 12) {
      final size = d.getUint32(p), duration = d.getUint32(p + 4);
      if (size == 0 ||
          size >= 0x80000000 ||
          duration == 0 ||
          offset > _maxOffset - size ||
          time > _maxOffset - duration)
        invalid();
      entries.add(DashSegment(offset, size, time, duration));
      offset += size;
      time += duration;
    }
    return DashSegmentIndex(scale, List.unmodifiable(entries));
  }
}

/// Unsupported manifests deliberately retain native playback. Conversion is
/// atomic: an incomplete set of indexes must never become a playable manifest.
Future<String?> convertDashSegmentBase(
  String text,
  Uri origin,
  DashRangeReader read,
) async {
  final doc = XmlDocument.parse(text);
  final root = doc.rootElement;
  List<XmlElement> children(XmlElement e, String name) =>
      e.childElements.where((n) => n.name.local == name).toList();
  XmlElement? child(XmlElement e, String name) => children(e, name).firstOrNull;
  final periods = children(root, 'Period');
  if (root.name.local != 'MPD' ||
      root.getAttribute('type') != 'static' ||
      periods.length != 1 ||
      root.descendants.whereType<XmlElement>().any(
        (e) => const [
          'ContentProtection',
          'SegmentTemplate',
          'SegmentList',
        ].contains(e.name.local),
      ))
    return null;
  final period = periods.single;
  final adaptations = children(period, 'AdaptationSet');
  final reps = adaptations
      .expand((a) => children(a, 'Representation'))
      .toList();
  if (reps.isEmpty ||
      reps.length > 32 ||
      reps.any((r) => child(r, 'SegmentBase') == null))
    return null;
  (int, int) range(String? raw) {
    final m = RegExp(r'^(\d+)-(\d+)$').firstMatch(raw ?? '');
    if (m == null) throw const FormatException('Missing DASH byte range');
    final a = int.tryParse(m[1]!), b = int.tryParse(m[2]!);
    if (a == null ||
        b == null ||
        a < 0 ||
        b < a ||
        b > _maxOffset ||
        b - a >= 2 * 1024 * 1024) {
      throw const FormatException('DASH byte range exceeds limit');
    }
    return (a, b);
  }

  Uri baseAt(Uri parent, XmlElement element) {
    final bases = children(element, 'BaseURL');
    if (bases.length > 1)
      throw const FormatException('Multiple DASH base URLs');
    final uri = bases.isEmpty
        ? parent
        : parent.resolve(bases.single.innerText.trim());
    if (!const ['http', 'https'].contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      throw const FormatException('Unsupported DASH media URL');
    }
    return uri;
  }

  final periodBase = baseAt(baseAt(origin, root), period);
  XmlElement element(String name, [Map<String, String> attrs = const {}]) =>
      XmlElement(
        XmlName(name, root.name.prefix),
        attrs.entries
            .map((a) => XmlAttribute(XmlName(a.key), a.value))
            .toList(),
      );
  final converted = <XmlElement>[];
  for (final adaptation in adaptations) {
    final adaptationBase = baseAt(periodBase, adaptation);
    for (final rep in children(adaptation, 'Representation')) {
      final media = baseAt(adaptationBase, rep);
      final sb = child(rep, 'SegmentBase')!;
      if (sb.getAttribute('presentationTimeOffset') != null ||
          sb.getAttribute('timescale') != null)
        return null;
      final (start, end) = range(sb.getAttribute('indexRange'));
      final init = child(sb, 'Initialization');
      if (init == null || init.getAttribute('sourceURL') != null) return null;
      range(init.getAttribute('range'));
      final bytes = await read(media, start, end);
      if (bytes.length != end - start + 1)
        throw const FormatException('Incomplete DASH index response');
      final index = DashSegmentIndex.parse(bytes, absoluteOffset: start);
      // FFmpeg only reads an inherited SegmentTimeline if it occurs BEFORE
      // Representation, and indexes SegmentList fragments starting at zero.
      final group = element('AdaptationSet');
      group.attributes.addAll(adaptation.attributes.map((a) => a.copy()));
      group.removeAttribute('id');
      group.children.addAll(
        adaptation.children
            .where(
              (n) =>
                  n is! XmlElement ||
                  !const [
                    'Representation',
                    'BaseURL',
                    'SegmentBase',
                  ].contains(n.name.local),
            )
            .map((n) => n.copy()),
      );
      final timelineList = element('SegmentList', {
        'timescale': '${index.timescale}',
        'startNumber': '0',
      });
      final timeline = element('SegmentTimeline');
      for (final s in index.segments) {
        timeline.children.add(
          element('S', {'t': '${s.time}', 'd': '${s.duration}'}),
        );
      }
      timelineList.children.add(timeline);
      group.children.add(timelineList);
      final copy = rep.copy();
      copy.children.removeWhere(
        (n) =>
            n is XmlElement &&
            const ['BaseURL', 'SegmentBase'].contains(n.name.local),
      );
      // FFmpeg sizes its URL buffer from BaseURL nodes, even when SegmentURL
      // and Initialization contain absolute URLs. Retain the media BaseURL so
      // long CDN URLs are not truncated when the manifest is served locally.
      copy.children.add(element('BaseURL')..innerText = media.toString());
      final list = element('SegmentList', {
        'timescale': '${index.timescale}',
        'startNumber': '0',
      });
      list.children.add(
        element('Initialization', {
          'sourceURL': media.toString(),
          'range': init.getAttribute('range')!,
        }),
      );
      for (final s in index.segments) {
        list.children.add(
          element('SegmentURL', {
            'media': media.toString(),
            'mediaRange': '${s.offset}-${s.offset + s.size - 1}',
          }),
        );
      }
      copy.children.add(list);
      group.children.add(copy);
      converted.add(group);
    }
  }
  for (final a in adaptations) {
    a.parent?.children.remove(a);
  }
  period.children.addAll(converted);
  // Every media URL above is now absolute; the origin BaseURL must not affect
  // resolution of the loopback manifest URL.
  root.children.removeWhere(
    (n) => n is XmlElement && n.name.local == 'BaseURL',
  );
  period.children.removeWhere(
    (n) => n is XmlElement && n.name.local == 'BaseURL',
  );
  return doc.toXmlString();
}
