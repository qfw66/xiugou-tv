part of 'cat_local_package.dart';

/// The two JS payloads must match the same local version accepted by Companion.
class _LocalCatNodePackage {
  static const _pins = {
    'index.js': '3124add9a6644eef15d13e7ecd73e53c0e1dde21ab71fb60b1b8050dd030deb8',
    'index.config.js': 'd8c89bfbf0940e6f0cb0384ab43a0848fddb15a88ac3e25ee62bf6747ba969e1',
  };
  static const _names = {
    'index.js',
    'index.js.md5',
    'index.config.js',
    'index.config.js.md5',
  };
  static const _invalidZip = CatLocalPackageException('本地 CatNode 包的 ZIP 记录无效');

  static Future<Map<String, Uint8List>?> read(
    Uint8List archive, List<_ZipEntry> entries,
  ) async {
    final names = entries.map((entry) {
      final path = entry.name.replaceAll('\\', '/');
      return p.posix.basename(path).toLowerCase();
    }).toSet();
    final members = entries.where((e) => !e.isDirectory).toList();
    final scriptsOnly = members.length == 2 && names.containsAll(_pins.keys);
    if (!scriptsOnly && names.intersection(_names).length < 3) return null;
    final expected = scriptsOnly ? _pins.keys.toSet() : _names;
    final parent = p.posix.dirname(members.first.name);
    final prefix = parent == '.' ? '' : '$parent/';
    if (members.length != expected.length ||
        !members.map((e) => e.name).toSet().containsAll(expected.map((n) => '$prefix$n')) ||
        entries.any((e) => e.isDirectory && e.name != prefix) ||
        entries.length > members.length + 1) {
      throw const CatLocalPackageException('本地 CatNode 包的脚本和校验文件必须位于同一目录');
    }
    // Large bundles must not block the Flutter thread while inflating and hashing.
    return Isolate.run(() => _verifiedContents(archive, entries, scriptsOnly));
  }

  static Map<String, Uint8List> _verifiedContents(
    Uint8List archive, List<_ZipEntry> entries, bool scriptsOnly,
  ) {
    final contents = _readMembers(archive, entries);
    for (final MapEntry(key: name, value: pin) in _pins.entries) {
      final script = contents[name]!;
      if (sha256.convert(script).toString() != pin) {
        throw const CatLocalPackageException('本地 CatNode 脚本与支持的版本不匹配，未导入');
      }
      final actual = md5.convert(script).toString();
      final String declared;
      try {
        declared = scriptsOnly ? actual : ascii.decode(contents['$name.md5']!).trim().toLowerCase();
      } on FormatException {
        throw CatLocalPackageException('本地 CatNode 包的 $name MD5 文件无效');
      }
      if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(declared)) {
        throw CatLocalPackageException('本地 CatNode 包的 $name MD5 文件无效');
      }
      if (actual != declared) {
        throw CatLocalPackageException('本地 CatNode 包的 $name MD5 校验失败');
      }
      contents['$name.md5'] = Uint8List.fromList(ascii.encode('$actual\n'));
    }
    return contents;
  }

  /// Read only the four bounded payloads; never let ZIP paths reach an extractor.
  static Map<String, Uint8List> _readMembers(
    Uint8List archive,
    List<_ZipEntry> entries,
  ) {
    final data = ByteData.sublistView(archive);
    int u16(int index) => data.getUint16(index, Endian.little);
    int u32(int index) => data.getUint32(index, Endian.little);
    final end = _ZipDirectory._findEnd(data);
    final centralStart = u32(end + 16);
    if (u32(end + 4) != 0 ||
        u16(end + 8) != entries.length ||
        centralStart + u32(end + 12) != end ||
        end + 22 + u16(end + 20) != archive.length) {
      throw _invalidZip;
    }

    var central = centralStart;
    final offsets = <String, int>{};
    for (final entry in entries) {
      if (entry.centralOffset != central ||
          central + 46 > end ||
          u16(central + 34) != 0 ||
          (!entry.isDirectory && (u32(central + 38) & 0x10) != 0)) {
        throw _invalidZip;
      }
      final mode = u32(central + 38) >>> 28;
      if (archive[central + 5] == 3 && mode != 0 && mode != (entry.isDirectory ? 4 : 8)) {
        throw _invalidZip;
      }
      offsets[entry.name] = u32(central + 42);
      central += 46 + u16(central + 28) + u16(central + 30) + u16(central + 32);
    }
    if (central != end) throw _invalidZip;

    final ordered = [...entries]
      ..sort((a, b) => offsets[a.name]!.compareTo(offsets[b.name]!));
    if (offsets[ordered.first.name] != 0) throw _invalidZip;
    final contents = <String, Uint8List>{};
    for (final (index, entry) in ordered.indexed) {
      final local = offsets[entry.name]!;
      final next = index + 1 == ordered.length
          ? centralStart
          : offsets[ordered[index + 1].name]!;
      final record = entry.centralOffset;
      final flags = u16(record + 8);
      final method = u16(record + 10);
      final crc = u32(record + 16);
      final compressed = u32(record + 20);
      final length = entry.uncompressedSize;
      final sidecar = entry.name.endsWith('.md5');
      if (local + 30 > next ||
          next > centralStart ||
          u32(local) != 0x04034b50 ||
          u16(local + 6) != flags ||
          (flags & ~0x080e) != 0 ||
          (method != 0 && method != 8) ||
          u16(local + 8) != method ||
          (entry.isDirectory ? length != 0 : length == 0) ||
          length > (sidecar ? 96 : 24 * 1024 * 1024)) {
        throw _invalidZip;
      }
      final label = utf8.encode(entry.name);
      final start = local + 30 + u16(local + 26) + u16(local + 28);
      final finish = start + compressed;
      if (u16(local + 26) != label.length || finish > next) throw _invalidZip;
      for (var i = 0; i < label.length; i++) {
        if (archive[local + 30 + i] != label[i]) throw _invalidZip;
      }
      if ((flags & 8) == 0) {
        if (finish != next ||
            u32(local + 14) != crc ||
            u32(local + 18) != compressed ||
            u32(local + 22) != length) {
          throw _invalidZip;
        }
      } else {
        final descriptor = next - finish == 16 && u32(finish) == 0x08074b50
            ? finish + 4
            : finish;
        if (descriptor + 12 != next ||
            u32(descriptor) != crc ||
            u32(descriptor + 4) != compressed ||
            u32(descriptor + 8) != length) {
          throw _invalidZip;
        }
      }
      if (entry.isDirectory) continue;
      final name = p.posix.basename(entry.name);
      if (method == 0) {
        if (compressed != length) throw _invalidZip;
        contents[name] = Uint8List.sublistView(archive, start, finish);
      } else {
        final sink = _BoundedZipPayload(length);
        try {
          ZLibDecoder(raw: true).startChunkedConversion(sink)
            ..add(Uint8List.sublistView(archive, start, finish))
            ..close();
        } on FormatException {
          throw _invalidZip;
        }
        contents[name] = sink.bytes.takeBytes();
      }
    }
    return contents;
  }
}

class _BoundedZipPayload implements Sink<List<int>> {
  _BoundedZipPayload(this.length);

  final int length;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (chunk.length + bytes.length > length) {
      throw _LocalCatNodePackage._invalidZip;
    }
    bytes.add(chunk);
  }

  @override
  void close() {
    if (bytes.length != length) throw _LocalCatNodePackage._invalidZip;
  }
}
