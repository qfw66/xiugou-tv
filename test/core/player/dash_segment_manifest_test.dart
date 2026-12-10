import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiugou_tv/core/player/dash_segment_manifest.dart';

Uint8List index({int version = 0, int firstOffset = 7}) {
  final data = ByteData(version == 0 ? 56 : 64);
  data.setUint32(0, data.lengthInBytes);
  for (var i = 0; i < 4; i++) {
    data.setUint8(4 + i, 'sidx'.codeUnitAt(i));
  }
  data.setUint8(8, version);
  data.setUint32(12, 1);
  data.setUint32(16, 1000);
  var p = 20;
  if (version == 0) {
    data.setUint32(p, 0);
    data.setUint32(p + 4, firstOffset);
    p += 8;
  } else {
    data.setUint64(p, 0);
    data.setUint64(p + 8, firstOffset);
    p += 16;
  }
  data.setUint16(p + 2, 2);
  p += 4;
  data.setUint32(p, 100);
  data.setUint32(p + 4, 5000);
  data.setUint32(p + 12, 200);
  data.setUint32(p + 16, 4000);
  return data.buffer.asUint8List();
}

void main() {
  for (final version in [0, 1]) {
    test('SIDX v$version maps offsets from end of box', () {
      final bytes = index(version: version);
      final sidx = DashSegmentIndex.parse(bytes, absoluteOffset: 900);
      expect(sidx.timescale, 1000);
      expect(sidx.segments.first.offset, 900 + bytes.length + 7);
      expect(sidx.segments.last.time, 5000);
      expect(sidx.segments.last.size, 200);
    });
  }
  test('rejects truncated and indirect SIDX', () {
    expect(
      () => DashSegmentIndex.parse(index().sublist(0, 40), absoluteOffset: 0),
      throwsFormatException,
    );
    final bytes = index();
    ByteData.sublistView(bytes).setUint32(32, 0x80000064);
    expect(
      () => DashSegmentIndex.parse(bytes, absoluteOffset: 0),
      throwsFormatException,
    );
  });
  test(
    'converts SegmentBase and places inherited timeline before Representation',
    () async {
      const mpd =
          '<MPD type="static"><Period><AdaptationSet mimeType="video/mp4"><Representation id="v"><BaseURL>v.mp4?a=1&amp;b=2</BaseURL><SegmentBase indexRange="900-955"><Initialization range="0-899"/></SegmentBase></Representation></AdaptationSet></Period></MPD>';
      final output = await convertDashSegmentBase(
        mpd,
        Uri.parse('https://example.test/a/stream.mpd'),
        (uri, start, end) async {
          expect(uri.toString(), 'https://example.test/a/v.mp4?a=1&b=2');
          expect((start, end), (900, 955));
          return index();
        },
      );
      expect(output, isNotNull);
      expect(output, contains('mediaRange="963-1062"'));
      expect(
        output!.indexOf('SegmentTimeline'),
        lessThan(output.indexOf('<Representation')),
      );
      expect(output, isNot(contains('SegmentBase')));
      expect(
        output,
        contains('<BaseURL>https://example.test/a/v.mp4?a=1&amp;b=2</BaseURL>'),
      );
    },
  );
  test('unrelated and dynamic manifests remain unchanged', () async {
    for (final text in [
      '<MPD type="dynamic"><Period/></MPD>',
      '<MPD><Period/></MPD>',
    ]) {
      expect(
        await convertDashSegmentBase(
          text,
          Uri.parse('https://x.test/a'),
          (_, __, ___) async => throw StateError('unexpected request'),
        ),
        isNull,
      );
    }
  });
}
