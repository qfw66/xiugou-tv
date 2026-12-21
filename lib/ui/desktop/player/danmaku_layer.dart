import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/danmaku/danmaku_font.dart';
import '../../../core/danmaku/danmaku_layout.dart';
import '../../../core/danmaku/danmaku_merge.dart';
import '../../../core/danmaku/danmaku_models.dart';
import '../../../core/danmaku/danmaku_settings.dart';
import 'danmaku_render_surface.dart';

/// 弹幕层（§43）：叠在视频之上、控制条之下，不接收指针事件。
///
/// 时间来源：播放引擎的位置流只有约 4–10 Hz，直接用会一顿一顿；
/// 这里用 [Ticker] 每帧按「上次位置 + 实际流逝 × 倍速」插值，收到新位置时校正。
/// 暂停时冻结（不插值），拖动 / 回退由 [DanmakuLayout] 自行检测并重排。
///
/// 外观与屏蔽来自 [settings]；[fontSize] / [area] 由宿主按「窗口 / 全屏 / 画中画」选好再传入。
class DanmakuLayer extends StatefulWidget {
  const DanmakuLayer({
    super.key,
    required this.track,
    required this.positionStream,
    required this.initialPosition,
    required this.playing,
    this.rate = 1.0,
    this.settings = DanmakuSettings.defaults,
    this.fontSize,
    this.area,
    this.maxPerSecond = 12,
  });

  final DanmakuTrack track;
  final Stream<Duration> positionStream;
  final Duration initialPosition;

  /// 是否在播放（暂停 / 缓冲时冻结弹幕）
  final bool playing;
  final double rate;
  final DanmakuSettings settings;

  /// 实际字号（null = settings.fontSize）
  final double? fontSize;

  /// 实际显示区域（null = settings.area）
  final double? area;
  final int maxPerSecond;

  @override
  State<DanmakuLayer> createState() => _DanmakuLayerState();
}

/// 画中画字号（§43 二期验收反馈：小窗拉大时字也要适度变大）。
///
/// 以默认小窗高 225 为基准取窗口字号 [base] 的 0.65 倍；小窗变高时按**高度的平方根**放大
/// （高 450 ≈ 0.92 倍），即「适度」跟随而非线性翻倍；上限为窗口字号，下限保证可读。
double pipDanmakuFontSize(double base, double height) {
  const baseHeight = 225.0, baseScale = 0.65;
  if (height <= 0) return base * baseScale;
  final scale = (baseScale * math.sqrt(height / baseHeight)).clamp(0.5, 1.0);
  return (base * scale).clamp(DanmakuSettings.minFontSize * 0.75, base).toDouble();
}

/// 按设置判断某条弹幕是否被屏蔽（纯函数，供排布器与测试复用）。
bool danmakuAccepted(DanmakuSettings s, DanmakuItem item) {
  switch (item.mode) {
    case DanmakuMode.scroll:
      if (s.blockScroll) return false;
    case DanmakuMode.top:
      if (s.blockTop) return false;
    case DanmakuMode.bottom:
      if (s.blockBottom) return false;
    case DanmakuMode.advanced:
      if (s.blockAdvanced) return false;
  }
  if (s.blockColorful && item.isColorful) return false;
  if (s.density > 1 && _sampleHash(item) % s.density != 0) return false;
  return true;
}

/// 按「文本 + 时间」算的稳定哈希：同一条弹幕每次抽样结果相同（拖动 / 重看显示同一批）。
int _sampleHash(DanmakuItem item) {
  var h = 0x811C9DC5;
  for (final unit in item.text.codeUnits) {
    h = ((h ^ unit) * 0x01000193) & 0xFFFFFFFF;
  }
  h = ((h ^ (item.time * 1000).round()) * 0x01000193) & 0xFFFFFFFF;
  h ^= h >> 16;
  h = (h * 0x7FEB352D) & 0xFFFFFFFF;
  h ^= h >> 15;
  return h;
}

class _DanmakuLayerState extends State<DanmakuLayer> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  StreamSubscription<Duration>? _sub;
  DanmakuLayout? _layout;
  Size _size = Size.zero;

  /// 最近一次引擎位置（秒）与收到它时的 ticker 时间
  double _anchorPos = 0;
  Duration _anchorTick = Duration.zero;
  Duration _lastTick = Duration.zero;
  final ValueNotifier<double> _time = ValueNotifier(0);
  /// 小于该阈值的短暂反向抖动（如暂停缓冲、切解码/音轨引起的 A/V 校正）保持当前时钟等待追上，不误判为 seek 清屏。
  static const double _backwardSeekThreshold = 0.5;

  /// 文本排版缓存（同一条弹幕只排版一次；离屏即释放）
  final Map<DanmakuItem, TextPainter> _painters = {};

  /// 自定义字体是否已注册。加载是异步的，加载完要丢弃旧的 TextPainter 重算。
  bool _fontReady = false;
  int _fontGeneration = 0;

  /// 把用户选的字体文件注册进引擎；失败就继续用默认字体（不抛、不遮挡弹幕）。
  void _loadFont(String path) {
    final generation = ++_fontGeneration;
    _fontReady = false;
    ensureDanmakuFontLoaded(path).then((ok) {
      if (!mounted || generation != _fontGeneration || !ok) return;
      setState(() {
        _fontReady = true;
        _disposePainters();
        _layout?.reset(_config(_size), _time.value);
      });
    });
  }

  DanmakuTrack? _filtered;
  DanmakuTrack get _track => _filtered ??= _displayTrack();

  DanmakuTrack _displayTrack() {
    var track = widget.track;
    final rules = widget.settings.blocklist;
    if (rules.words.isNotEmpty) {
      final visible = track.items.where((item) => !rules.blocks(item.text)).toList();
      if (visible.length != track.length) track = DanmakuTrack(visible);
    }
    return widget.settings.mergeDuplicates ? mergeDuplicateDanmaku(track) : track;
  }

  double get _fontSize => widget.fontSize ?? widget.settings.fontSize;
  double get _area => widget.area ?? widget.settings.area;
  double get _lineHeight => _fontSize * widget.settings.lineHeight;

  @override
  void initState() {
    super.initState();
    _loadFont(widget.settings.fontFamilyPath);
    _anchorPos = widget.initialPosition.inMilliseconds / 1000;
    _time.value = _anchorPos;
    _ticker = createTicker(_onTick);
    if (widget.playing) _ticker.start();
    _subscribe();
  }

  void _subscribe() {
    _sub?.cancel();
    _sub = widget.positionStream.listen((pos) {
      final seconds = pos.inMilliseconds / 1000;
      _anchorPos = seconds;
      _anchorTick = _lastTick;
      if (!widget.playing) {
        final diff = seconds - _time.value;
        if (diff >= 0 || diff <= -_backwardSeekThreshold) {
          _time.value = seconds;
        }
      }
    });
  }

  @override
  void didUpdateWidget(DanmakuLayer old) {
    super.didUpdateWidget(old);
    if (old.positionStream != widget.positionStream) _subscribe();
    final fontChanged =
        old.settings.fontFamilyPath != widget.settings.fontFamilyPath;
    if (fontChanged) _loadFont(widget.settings.fontFamilyPath);
    final styleChanged = fontChanged ||
        old.settings.fontWeight != widget.settings.fontWeight ||
        old.settings.strokeWidth != widget.settings.strokeWidth ||
        old.settings.opacity != widget.settings.opacity ||
        (old.fontSize ?? old.settings.fontSize) != _fontSize;
    final layoutChanged = styleChanged ||
        old.settings.blockScroll != widget.settings.blockScroll ||
        old.settings.blockTop != widget.settings.blockTop ||
        old.settings.blockBottom != widget.settings.blockBottom ||
        old.settings.blockColorful != widget.settings.blockColorful ||
        old.settings.blockAdvanced != widget.settings.blockAdvanced ||
        old.settings.density != widget.settings.density ||
        old.settings.maxLines != widget.settings.maxLines ||
        old.settings.scrollDuration != widget.settings.scrollDuration ||
        old.settings.fixedDuration != widget.settings.fixedDuration ||
        old.settings.lineHeight != widget.settings.lineHeight ||
        (old.area ?? old.settings.area) != _area ||
        old.maxPerSecond != widget.maxPerSecond;
    final rulesChanged = old.settings.blocklist != widget.settings.blocklist;
    if (rulesChanged || old.track != widget.track || old.settings.mergeDuplicates != widget.settings.mergeDuplicates) {
      _filtered = null;
    }
    // 换轨道或切换合并：排布器换一条轨道重建（重建时按当前时间 seek，拖动 / 重看结果不变）
    if (old.track != widget.track || old.settings.mergeDuplicates != widget.settings.mergeDuplicates) {
      _disposePainters();
      _layout = null;
    } else if (layoutChanged) {
      if (styleChanged) _disposePainters();
      _layout?.reset(_config(_size), _time.value);
      if (rulesChanged) _layout?.replaceFilteredTrack(_track);
    } else if (rulesChanged) {
      _layout?.replaceFilteredTrack(_track);
    }
    if (old.playing != widget.playing) {
      _anchorPos = _time.value;
      _anchorTick = Duration.zero;
      _lastTick = Duration.zero;
      if (widget.playing) {
        _ticker.start();
      } else {
        _ticker.stop();
      }
    } else if (old.rate != widget.rate) {
      _anchorPos = _time.value;
      _anchorTick = _lastTick;
    }
  }

  void _onTick(Duration elapsed) {
    _lastTick = elapsed;
    if (!widget.playing) return;
    final dt = (elapsed - _anchorTick).inMicroseconds / 1e6;
    // 引擎位置流偶尔停发（缓冲）时不要无限外推：最多外推 1.5 s
    final candidate = _anchorPos + (dt.clamp(0, 1.5)) * widget.rate;
    final current = _time.value;
    if (candidate < current && current - candidate < _backwardSeekThreshold) {
      return;
    }
    _time.value = candidate;
  }

  DanmakuLayoutConfig _config(Size size) {
    final s = widget.settings;
    return DanmakuLayoutConfig(
      width: size.width,
      height: size.height,
      lineHeight: _lineHeight,
      areaFraction: _area,
      maxLines: s.maxLines,
      scrollDuration: s.scrollDuration,
      fixedDuration: s.fixedDuration,
      maxPerSecond: widget.maxPerSecond,
      accept: (item) => danmakuAccepted(s, item),
    );
  }

  TextPainter _painterFor(DanmakuItem item) => _painters.putIfAbsent(item, () {
        final s = widget.settings;
        final color = DanmakuRenderSurface.withOpacity(
          Color(0xFF000000 | (item.color & 0xFFFFFF)),
          s.opacity,
        );
        final weight = FontWeight.values[((s.fontWeight ~/ 100) - 1).clamp(0, 8)];
        final stroke = s.strokeWidth;
        final shadows = DanmakuRenderSurface.outlineShadows(
          strokeWidth: stroke,
          opacity: s.opacity,
        );
        final style = TextStyle(
          color: color,
          fontSize: _fontSize,
          fontWeight: weight,
          height: 1.2,
          // 用户自选字体（§43 扩展）：没选 / 没加载成功时为 null，跟随系统默认
          fontFamily: _fontReady
              ? danmakuFontFamily(s.fontFamilyPath)
              : null,
          shadows: shadows,
        );
        final painter = TextPainter(
          text: TextSpan(text: item.text, style: style),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        if (item.colors.length >= 2 && painter.width > 0) {
          painter.text = TextSpan(
            text: item.text,
            style: style.copyWith(
              color: null,
              foreground: Paint()
                ..shader = LinearGradient(
                  colors: [
                    for (final c in item.colors)
                      DanmakuRenderSurface.withOpacity(
                        Color(0xFF000000 | (c & 0xFFFFFF)),
                        s.opacity,
                      ),
                  ],
                ).createShader(Rect.fromLTWH(0, 0, painter.width, painter.height)),
            ),
          );
          painter.layout();
        }
        return painter;
      });

  void _disposePainters() {
    for (final p in _painters.values) {
      p.dispose();
    }
    _painters.clear();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _sub?.cancel();
    _disposePainters();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: LayoutBuilder(builder: (context, constraints) {
        final size = constraints.biggest;
        if (size.width <= 0 || size.height <= 0) return const SizedBox.shrink();
        if (_layout == null) {
          _layout = DanmakuLayout(
            _track, _config(size),
            measure: (item) => _painterFor(item).width,
            onRetire: (item) => _painters.remove(item)?.dispose(),
          );
          _layout!.seek(_time.value);
        } else if (size != _size) {
          _layout!.reset(_config(size), _time.value);
        }
        _size = size;
        return RepaintBoundary(
          child: CustomPaint(
            size: size,
            painter: _DanmakuPainter(
              layout: _layout!,
              time: _time,
              painterFor: _painterFor,
              opacity: widget.settings.opacity,
              lineHeight: _lineHeight,
              track: _track,
            ),
          ),
        );
      }),
    );
  }
}

class _DanmakuPainter extends CustomPainter {
  _DanmakuPainter({
    required this.layout,
    required this.time,
    required this.painterFor,
    required this.opacity,
    required this.lineHeight,
    required this.track,
  }) : super(repaint: time);

  final DanmakuLayout layout;
  final ValueNotifier<double> time;
  final DanmakuTrack track;
  final TextPainter Function(DanmakuItem) painterFor;
  final double opacity;
  final double lineHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final visible = layout.advance(t);
    // 底部弹幕从显示区域的下沿往上排（区域 < 全屏时不贴到画面最底下）
    final areaBottom = size.height * layout.config.areaFraction;
    for (final d in visible) {
      final tp = painterFor(d.item);
      final double x;
      final double y;
      switch (d.item.mode) {
        case DanmakuMode.scroll:
        case DanmakuMode.advanced:
          x = layout.scrollX(d, t);
          y = d.lane * lineHeight;
        case DanmakuMode.top:
          x = (size.width - tp.width) / 2;
          y = d.lane * lineHeight;
        case DanmakuMode.bottom:
          x = (size.width - tp.width) / 2;
          y = areaBottom - (d.lane + 1) * lineHeight - (areaBottom >= size.height ? 8 : 0);
      }
      final dy = y + (lineHeight - tp.height) / 2;
      if (d.item.colors.length >= 2) {
        canvas.save();
        canvas.translate(x, dy);
        tp.paint(canvas, Offset.zero);
        canvas.restore();
      } else {
        tp.paint(canvas, Offset(x, dy));
      }
    }
  }

  @override
  bool shouldRepaint(_DanmakuPainter old) =>
      old.layout != layout || old.track != track || old.opacity != opacity || old.lineHeight != lineHeight;
}
