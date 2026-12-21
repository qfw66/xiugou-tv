import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

/// 纯 Dart ISO/IEC 18004 二维码矩阵生成器（Byte 模式，ECC-L，支持 Version 1–20，最大 858 UTF-8 字节）。
class QrMatrix {
  QrMatrix._(this.size, this.modules);

  final int size;
  final Uint8List modules;

  bool isDark(int x, int y) => modules[y * size + x] == 1;

  // Version 1..20 ECC Level L: [totalCodewords, ecPerBlock, g1Blocks, g1Data, g2Blocks, g2Data]
  static const _versionSpecs = <List<int>>[
    [], // 0 unused
    [26, 7, 1, 19, 0, 0], // v1  (cap 17)
    [44, 10, 1, 34, 0, 0], // v2  (cap 32)
    [70, 15, 1, 55, 0, 0], // v3  (cap 53)
    [100, 20, 1, 80, 0, 0], // v4  (cap 78)
    [134, 26, 1, 108, 0, 0], // v5  (cap 106)
    [172, 18, 2, 68, 0, 0], // v6  (cap 134)
    [196, 20, 2, 78, 0, 0], // v7  (cap 154)
    [242, 24, 2, 97, 0, 0], // v8  (cap 192)
    [292, 30, 2, 116, 0, 0], // v9  (cap 230)
    [346, 18, 2, 68, 2, 69], // v10 (cap 271)
    [404, 20, 4, 81, 0, 0], // v11 (cap 321)
    [466, 24, 2, 92, 2, 93], // v12 (cap 367)
    [532, 26, 4, 107, 0, 0], // v13 (cap 425)
    [581, 30, 3, 115, 1, 116], // v14 (cap 458)
    [655, 22, 5, 87, 1, 88], // v15 (cap 520)
    [733, 24, 5, 98, 1, 99], // v16 (cap 586)
    [815, 28, 1, 107, 5, 108], // v17 (cap 644)
    [901, 30, 5, 120, 1, 121], // v18 (cap 718)
    [991, 28, 3, 113, 4, 114], // v19 (cap 792)
    [1085, 28, 3, 107, 5, 108], // v20 (cap 858)
  ];

  // Format info bits (15-bit) for ECC Level L (01) and Mask 0..7, pre-XORed with 0x5412.
  static const _formatBitsL = <int>[
    0x77C4,
    0x72F3,
    0x7DAA,
    0x789D,
    0x662F,
    0x6318,
    0x6C41,
    0x6976,
  ];

  static List<int> _alignmentPositions(int version) {
    if (version == 1) return const [];
    final numAlign = version ~/ 7 + 2;
    final step = version == 32
        ? 26
        : ((version * 4 + numAlign * 2 + 1) ~/ (numAlign * 2 - 2)) * 2;
    final result = <int>[6];
    for (var pos = version * 4 + 10; result.length < numAlign; pos -= step) {
      result.insert(1, pos);
    }
    return result;
  }

  static int _versionInfoBits(int version) {
    var rem = version;
    for (var i = 0; i < 12; i++) {
      rem = (rem << 1) ^ ((rem >> 11) * 0x1F25);
    }
    return (version << 12) | rem;
  }
  static QrMatrix encode(String text) {
    final payload = utf8.encode(text);
    int? version;
    for (var v = 1; v < _versionSpecs.length; v++) {
      final spec = _versionSpecs[v];
      final dataBytes = spec[2] * spec[3] + spec[4] * spec[5];
      final countBits = v <= 9 ? 8 : 16;
      final neededBits = 4 + countBits + payload.length * 8;
      if (neededBits <= dataBytes * 8) {
        version = v;
        break;
      }
    }
    if (version == null) {
      throw ArgumentError('QR payload too long (${payload.length} bytes)');
    }

    final spec = _versionSpecs[version];
    final ecPerBlock = spec[1];
    final g1Blocks = spec[2];
    final g1Data = spec[3];
    final g2Blocks = spec[4];
    final g2Data = spec[5];
    final totalDataBytes = g1Blocks * g1Data + g2Blocks * g2Data;

    final bits = _BitBuffer();
    bits.append(0x4, 4); // Byte mode
    bits.append(payload.length, version <= 9 ? 8 : 16);
    for (final b in payload) {
      bits.append(b, 8);
    }
    final remainingBits = totalDataBytes * 8 - bits.length;
    if (remainingBits > 0) {
      bits.append(0, remainingBits < 4 ? remainingBits : 4);
    }
    while (bits.length % 8 != 0) {
      bits.append(0, 1);
    }
    var padToggle = true;
    while (bits.length < totalDataBytes * 8) {
      bits.append(padToggle ? 0xEC : 0x11, 8);
      padToggle = !padToggle;
    }

    final dataCodewords = bits.toBytes();
    final dataBlocks = <Uint8List>[];
    final ecBlocks = <Uint8List>[];
    final rsGen = _rsGenerator(ecPerBlock);
    var offset = 0;
    for (var i = 0; i < g1Blocks; i++) {
      final block = Uint8List.sublistView(dataCodewords, offset, offset + g1Data);
      offset += g1Data;
      dataBlocks.add(block);
      ecBlocks.add(_rsRemainder(block, rsGen));
    }
    for (var i = 0; i < g2Blocks; i++) {
      final block = Uint8List.sublistView(dataCodewords, offset, offset + g2Data);
      offset += g2Data;
      dataBlocks.add(block);
      ecBlocks.add(_rsRemainder(block, rsGen));
    }

    final interleaved = <int>[];
    final maxDataLen = g2Data > g1Data ? g2Data : g1Data;
    for (var i = 0; i < maxDataLen; i++) {
      for (final block in dataBlocks) {
        if (i < block.length) interleaved.add(block[i]);
      }
    }
    for (var i = 0; i < ecPerBlock; i++) {
      for (final ec in ecBlocks) {
        interleaved.add(ec[i]);
      }
    }

    final size = version * 4 + 17;
    final baseModules = Uint8List(size * size);
    final isFunction = Uint8List(size * size);

    void setFunc(int x, int y, bool dark) {
      baseModules[y * size + x] = dark ? 1 : 0;
      isFunction[y * size + x] = 1;
    }

    void drawFinder(int ox, int oy) {
      for (var dy = -1; dy <= 7; dy++) {
        for (var dx = -1; dx <= 7; dx++) {
          final x = ox + dx;
          final y = oy + dy;
          if (x < 0 || x >= size || y < 0 || y >= size) continue;
          final inOuter = dx >= 0 && dx <= 6 && dy >= 0 && dy <= 6;
          final onBorder = dx == 0 || dx == 6 || dy == 0 || dy == 6;
          final inCenter = dx >= 2 && dx <= 4 && dy >= 2 && dy <= 4;
          setFunc(x, y, inOuter && (onBorder || inCenter));
        }
      }
    }

    drawFinder(0, 0);
    drawFinder(size - 7, 0);
    drawFinder(0, size - 7);

    // Alignment patterns（必须在 Timing pattern 之前绘制，避免第 6 行/列上的校正图案在 Version >= 7 时被误跳过）
    final coords = _alignmentPositions(version);
    final lastCoordIndex = coords.length - 1;
    for (var yi = 0; yi < coords.length; yi++) {
      for (var xi = 0; xi < coords.length; xi++) {
        final overlapsFinder =
            (xi == 0 && yi == 0) ||
            (xi == lastCoordIndex && yi == 0) ||
            (xi == 0 && yi == lastCoordIndex);
        if (overlapsFinder) continue;
        final cx = coords[xi];
        final cy = coords[yi];
        for (var dy = -2; dy <= 2; dy++) {
          for (var dx = -2; dx <= 2; dx++) {
            final dist = dx.abs() > dy.abs() ? dx.abs() : dy.abs();
            setFunc(cx + dx, cy + dy, dist != 1);
          }
        }
      }
    }

    // Timing patterns
    for (var i = 8; i < size - 8; i++) {
      final dark = i.isEven;
      setFunc(i, 6, dark);
      setFunc(6, i, dark);
    }

    // Reserve format info & dark module
    for (var i = 0; i <= 8; i++) {
      if (i != 6) {
        setFunc(8, i, false);
        setFunc(i, 8, false);
      }
    }
    for (var i = size - 8; i < size; i++) {
      setFunc(8, i, false);
      setFunc(i, 8, false);
    }
    setFunc(8, size - 8, true);

    // Version info for v >= 7
    if (version >= 7) {
      final vBits = _versionInfoBits(version);
      for (var i = 0; i < 18; i++) {
        final dark = ((vBits >> i) & 1) == 1;
        final a = size - 11 + (i % 3);
        final b = i ~/ 3;
        setFunc(a, b, dark);
        setFunc(b, a, dark);
      }
    }

    // Place data bits in zigzag columns
    var bitIndex = 0;
    final totalBits = interleaved.length * 8;
    var upward = true;
    for (var right = size - 1; right >= 1; right -= 2) {
      if (right == 6) right = 5;
      for (var step = 0; step < size; step++) {
        final y = upward ? size - 1 - step : step;
        for (var col = 0; col < 2; col++) {
          final x = right - col;
          if (isFunction[y * size + x] == 1) continue;
          var dark = false;
          if (bitIndex < totalBits) {
            dark = ((interleaved[bitIndex >> 3] >> (7 - (bitIndex & 7))) & 1) == 1;
            bitIndex++;
          }
          baseModules[y * size + x] = dark ? 1 : 0;
        }
      }
      upward = !upward;
    }

    // Evaluate all 8 masks and select lowest penalty
    Uint8List? best;
    var bestPenalty = 1 << 30;
    for (var mask = 0; mask < 8; mask++) {
      final candidate = Uint8List.fromList(baseModules);
      for (var y = 0; y < size; y++) {
        for (var x = 0; x < size; x++) {
          if (isFunction[y * size + x] == 1) continue;
          if (_maskCondition(mask, x, y)) {
            candidate[y * size + x] ^= 1;
          }
        }
      }
      _applyFormatBits(candidate, size, _formatBitsL[mask]);
      final penalty = _penaltyScore(candidate, size);
      if (penalty < bestPenalty) {
        bestPenalty = penalty;
        best = candidate;
      }
    }
    return QrMatrix._(size, best!);
  }

  static bool _maskCondition(int mask, int x, int y) => switch (mask) {
    0 => (x + y) % 2 == 0,
    1 => y % 2 == 0,
    2 => x % 3 == 0,
    3 => (x + y) % 3 == 0,
    4 => ((y ~/ 2) + (x ~/ 3)) % 2 == 0,
    5 => ((x * y) % 2) + ((x * y) % 3) == 0,
    6 => (((x * y) % 2) + ((x * y) % 3)) % 2 == 0,
    _ => (((x + y) % 2) + ((x * y) % 3)) % 2 == 0,
  };

  static void _applyFormatBits(Uint8List grid, int size, int bits) {
    // Bit 0 is LSB, Bit 14 is MSB.
    int bitAt(int i) => (bits >> i) & 1;
    // Top-left around finder
    for (var i = 0; i <= 5; i++) {
      grid[i * size + 8] = bitAt(i);
    }
    grid[7 * size + 8] = bitAt(6);
    grid[8 * size + 8] = bitAt(7);
    grid[8 * size + 7] = bitAt(8);
    for (var i = 9; i < 15; i++) {
      grid[8 * size + (14 - i)] = bitAt(i);
    }
    // Second copy along top-right & bottom-left
    for (var i = 0; i < 8; i++) {
      grid[8 * size + (size - 1 - i)] = bitAt(i);
    }
    for (var i = 8; i < 15; i++) {
      grid[(size - 15 + i) * size + 8] = bitAt(i);
    }
    grid[(size - 8) * size + 8] = 1;
  }

  static int _penaltyScore(Uint8List grid, int size) {
    var score = 0;
    // Rule 1: adjacent runs >= 5
    for (var y = 0; y < size; y++) {
      var runColor = grid[y * size];
      var runLen = 1;
      for (var x = 1; x < size; x++) {
        final v = grid[y * size + x];
        if (v == runColor) {
          runLen++;
          if (runLen == 5) {
            score += 3;
          } else if (runLen > 5) {
            score += 1;
          }
        } else {
          runColor = v;
          runLen = 1;
        }
      }
    }
    for (var x = 0; x < size; x++) {
      var runColor = grid[x];
      var runLen = 1;
      for (var y = 1; y < size; y++) {
        final v = grid[y * size + x];
        if (v == runColor) {
          runLen++;
          if (runLen == 5) {
            score += 3;
          } else if (runLen > 5) {
            score += 1;
          }
        } else {
          runColor = v;
          runLen = 1;
        }
      }
    }
    // Rule 2: 2x2 blocks
    for (var y = 0; y < size - 1; y++) {
      for (var x = 0; x < size - 1; x++) {
        final c = grid[y * size + x];
        if (c == grid[y * size + x + 1] &&
            c == grid[(y + 1) * size + x] &&
            c == grid[(y + 1) * size + x + 1]) {
          score += 3;
        }
      }
    }
    return score;
  }

  static int _gfMul(int a, int b) {
    var result = 0;
    var x = a;
    var y = b;
    while (y > 0) {
      if ((y & 1) != 0) result ^= x;
      x <<= 1;
      if ((x & 0x100) != 0) x ^= 0x11D;
      y >>= 1;
    }
    return result;
  }

  static Uint8List _rsGenerator(int degree) {
    var poly = Uint8List.fromList([1]);
    var root = 1;
    for (var i = 0; i < degree; i++) {
      final next = Uint8List(poly.length + 1);
      for (var j = 0; j < poly.length; j++) {
        next[j] ^= poly[j];
        next[j + 1] ^= _gfMul(poly[j], root);
      }
      poly = next;
      root = _gfMul(root, 2);
    }
    return poly;
  }

  static Uint8List _rsRemainder(Uint8List data, Uint8List gen) {
    final degree = gen.length - 1;
    final rem = Uint8List(degree);
    for (final byte in data) {
      final factor = byte ^ rem[0];
      for (var i = 0; i < degree - 1; i++) {
        rem[i] = rem[i + 1];
      }
      rem[degree - 1] = 0;
      for (var i = 0; i < degree; i++) {
        rem[i] ^= _gfMul(gen[i + 1], factor);
      }
    }
    return rem;
  }
}

class _BitBuffer {
  final _bytes = <int>[];
  int _bitLength = 0;

  int get length => _bitLength;

  void append(int value, int bitCount) {
    for (var i = bitCount - 1; i >= 0; i--) {
      final bit = (value >> i) & 1;
      if (_bitLength % 8 == 0) _bytes.add(0);
      if (bit == 1) {
        _bytes[_bitLength >> 3] |= 1 << (7 - (_bitLength & 7));
      }
      _bitLength++;
    }
  }

  Uint8List toBytes() => Uint8List.fromList(_bytes);
}

/// 展示二维码的通用组件：优先绘制本地编码的 [data]，否则展示服务商返回的 [imageUrl]。
class QrCodeView extends StatelessWidget {
  const QrCodeView({
    super.key,
    this.data,
    this.imageUrl,
    this.imageHeaders,
    this.size = 232,
  });

  final String? data;
  final String? imageUrl;
  final Map<String, String>? imageHeaders;
  final double size;

  @override
  Widget build(BuildContext context) {
    Widget content;
    if (data != null && data!.trim().isNotEmpty) {
      QrMatrix? matrix;
      try {
        matrix = QrMatrix.encode(data!.trim());
      } catch (_) {
        matrix = null;
      }
      content = matrix == null
          ? const Center(
              child: Text(
                '二维码内容过长，请改用手动 Cookie',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black87, fontSize: 12),
              ),
            )
          : CustomPaint(
              size: Size.square(size - 20),
              painter: _QrMatrixPainter(matrix),
            );
    } else if (imageUrl != null && imageUrl!.trim().isNotEmpty) {
      content = Image.network(
        imageUrl!.trim(),
        headers: imageHeaders,
        width: size - 20,
        height: size - 20,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => const Center(
          child: Text(
            '二维码图片加载失败，请刷新或改用手动 Cookie',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.black87, fontSize: 12),
          ),
        ),
      );
    } else {
      content = const SizedBox.shrink();
    }
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x22000000)),
      ),
      child: Center(child: content),
    );
  }
}

class _QrMatrixPainter extends CustomPainter {
  const _QrMatrixPainter(this.matrix);

  final QrMatrix matrix;

  @override
  void paint(Canvas canvas, Size size) {
    const quietZone = 4;
    final total = matrix.size + quietZone * 2;
    final cell = size.shortestSide / total;
    final offsetX = (size.width - total * cell) / 2;
    final offsetY = (size.height - total * cell) / 2;
    final paint = Paint()
      ..color = const Color(0xFF000000)
      ..isAntiAlias = false;
    for (var y = 0; y < matrix.size; y++) {
      final top = offsetY + (y + quietZone) * cell;
      final bottom = offsetY + (y + quietZone + 1) * cell;
      for (var x = 0; x < matrix.size; x++) {
        if (!matrix.isDark(x, y)) continue;
        final left = offsetX + (x + quietZone) * cell;
        final right = offsetX + (x + quietZone + 1) * cell;
        canvas.drawRect(Rect.fromLTRB(left, top, right, bottom), paint);
      }
    }
  }
  @override
  bool shouldRepaint(covariant _QrMatrixPainter oldDelegate) =>
      oldDelegate.matrix != matrix;
}
