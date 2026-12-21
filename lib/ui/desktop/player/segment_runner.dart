import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/player/models/player_state.dart';
import '../../../core/player/mpv_player_engine.dart';
import '../../../core/segments/intro_db.dart';
import '../../../core/segments/intro_playback.dart';
import '../../theme/app_tokens.dart';
import '../widgets/focus_ring.dart';
import 'segment_panel.dart';

/// TheIntroDB 在线片段执行器：自动跳过与手动提示胶囊、5 秒撤销窗口。
class SegmentPlaybackRunner extends StatefulWidget {
  const SegmentPlaybackRunner({
    super.key,
    required this.intro,
    this.opening = 0,
    this.ending = 0,
    this.suspendIntro = false,
    required this.engine,
    required this.onNotice,
    this.showPrompt = true,
    this.onUndoChanged,
  });

  final IntroPlayback? intro;
  final int opening, ending;
  final bool suspendIntro;
  final MpvPlayerEngine engine;
  final bool showPrompt;
  final ValueChanged<bool>? onUndoChanged;

  /// OSD 提示（图标 + 文案）
  final void Function(IconData icon, String text) onNotice;

  /// 撤销提醒停留时长（指针停在提醒上时暂停计时）。
  static const Duration undoWindow = Duration(seconds: 5);

  @override
  State<SegmentPlaybackRunner> createState() => _SegmentPlaybackRunnerState();
}

class _SegmentPlaybackRunnerState extends State<SegmentPlaybackRunner> {
  StreamSubscription<Duration>? _sub;
  final Set<String> _handledIntro = {};
  MediaPlaySpec? _spec;
  bool _pendingEnd = false;

  List<IntroSegment> get _external {
    if (widget.suspendIntro || !identical(widget.engine.currentSpec, _spec)) return const [];
    return widget.intro?.visible(opening: widget.opening, ending: widget.ending) ?? const [];
  }

  /// 未启用自动跳过时的手动提示胶囊
  IntroSegment? _prompt;

  /// 刚自动执行、等待「撤销」的片段
  IntroSegment? _undoable;
  Timer? _undoTimer;

  @override
  void initState() {
    super.initState();
    _sub = widget.engine.positionStream.listen(_onPosition);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _settleUndo(closing: true);
    super.dispose();
  }

  void _onPosition(Duration position) {
    if (!mounted) return;
    if (!identical(_spec, widget.engine.currentSpec)) {
      _spec = widget.engine.currentSpec;
      _handledIntro.clear();
      _settleUndo();
    }
    final pos = position.inMilliseconds;
    final external = _undoable != null
        ? null
        : _external
            .where((s) => !_handledIntro.contains(s.id) && pos >= s.startMs && pos < s.endMs - 500)
            .firstOrNull;
    if (external != null && widget.intro!.canAutoSkip(external)) {
      _apply(external, auto: true);
      return;
    }
    if (external != _prompt) setState(() => _prompt = external);
  }

  void _apply(IntroSegment s, {required bool auto}) {
    if (!_external.contains(s)) return;
    // A seek to EOF advances the queue immediately. Offer cancellation before
    // that seek instead of promising an undo on a different episode.
    final deferEnd =
        auto && widget.engine.duration.inMilliseconds - s.endMs < 5000 * widget.engine.rate;
    _handledIntro.add(s.id);
    if (!deferEnd) unawaited(widget.engine.seek(Duration(milliseconds: s.endMs)));
    if (!auto) widget.onNotice(Icons.fast_forward_rounded, '已跳过${s.category.label}');
    _prompt = null;
    if (auto) {
      _settleUndo();
      _undoable = s;
      _pendingEnd = deferEnd;
      _undoTimer = Timer(SegmentPlaybackRunner.undoWindow, _expire);
      widget.onUndoChanged?.call(true);
    }
    setState(() {});
  }

  void _expire() {
    final s = _undoable;
    if (_pendingEnd && s != null && _external.contains(s) && widget.intro!.canAutoSkip(s)) {
      final pos = widget.engine.position.inMilliseconds;
      if (pos >= s.startMs && pos < s.endMs - 500) {
        unawaited(widget.engine.seek(Duration(milliseconds: s.endMs)));
      }
    }
    _settleUndo();
  }

  /// 「撤销」：回到片段开头或取消即将执行的片尾跳转。
  void _undo() {
    final s = _undoable;
    if (s == null) return;
    if (!_external.contains(s) || _pendingEnd) {
      _settleUndo();
      return;
    }
    unawaited(widget.engine.seek(Duration(milliseconds: s.startMs)));
    widget.onNotice(Icons.undo_rounded, '已撤销跳过');
    _settleUndo();
  }

  void _settleUndo({bool closing = false}) {
    _undoTimer?.cancel();
    _undoTimer = null;
    if (_undoable == null) return;
    _undoable = null;
    _pendingEnd = false;
    if (!closing) {
      widget.onUndoChanged?.call(false);
      setState(() {});
    }
  }

  // 与「跳过片头」胶囊同一套固定浅底深字：压在任意画面上都醒目，与主题无关
  static const Color _ink = Color(0xFF101014);
  static const Color _action = Color(0xFF1D4ED8);
  static const TextStyle _strong = TextStyle(color: _ink, fontSize: AppType.body, fontWeight: FontWeight.w600);
  static const TextStyle _weak = TextStyle(
    color: Color(0xFF55555F),
    fontSize: AppType.caption,
    fontFeatures: AppType.numbers,
  );

  @override
  Widget build(BuildContext context) {
    final active = _undoable ?? _prompt;
    if (active == null || !_external.contains(active)) return const SizedBox.shrink();
    final undoable = _undoable;
    if (undoable != null) {
      final done = _pendingEnd ? '即将跳过' : '已跳过';
      return _pill(
        key: const ValueKey('segment-undo'),
        onTap: _undo,
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.lg, AppSpacing.sm),
        children: [
          const Icon(Icons.fast_forward_rounded, size: 16, color: _ink),
          const SizedBox(width: 6),
          Text('$done${undoable.category.label}', style: _strong),
          const SizedBox(width: 6),
          const Text('· TheIntroDB', style: _weak),
          const SizedBox(width: 10),
          Container(width: 1, height: 14, color: const Color(0x29101014)),
          const SizedBox(width: 10),
          Text(
            _pendingEnd ? '取消' : '撤销',
            style: const TextStyle(color: _action, fontSize: AppType.body, fontWeight: FontWeight.w700),
          ),
        ],
      );
    }
    final s = _prompt;
    if (s == null) return const SizedBox.shrink();
    return _pill(
      key: const ValueKey('segment-prompt'),
      onTap: () => _apply(s, auto: false),
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
      children: [
        Text('跳过${s.category.label}', style: _strong),
        const SizedBox(width: 8),
        Text('${formatSegmentTime(s.startMs)}–${formatSegmentTime(s.endMs)}', style: _weak),
        const SizedBox(width: 6),
        const Text('· TheIntroDB', style: _weak),
        const SizedBox(width: 6),
        const Icon(Icons.fast_forward_rounded, size: 16, color: _ink),
      ],
    );
  }

  /// 指针进入撤销提醒：暂停倒计时；离开后重新给满一个窗口。
  void _holdUndo(bool hovering) {
    if (_undoable == null) return;
    _undoTimer?.cancel();
    _undoTimer = hovering ? null : Timer(SegmentPlaybackRunner.undoWindow, _expire);
  }

  Widget _pill({
    required Key key,
    required VoidCallback onTap,
    required EdgeInsetsGeometry padding,
    required List<Widget> children,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MouseRegion(
        onEnter: (_) => _holdUndo(true),
        onExit: (_) => _holdUndo(false),
        child: FocusOutline(
          radius: AppRadii.pill,
          color: _ink,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: key,
              borderRadius: BorderRadius.circular(AppRadii.pill),
              onTap: onTap,
              child: Container(
                padding: padding,
                decoration: BoxDecoration(
                  color: const Color(0xEBFFFFFF),
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  border: Border.all(color: const Color(0x1F000000)),
                  boxShadow: const [
                    BoxShadow(color: Color(0x24000000), offset: Offset(0, 1), blurRadius: 4),
                    BoxShadow(color: Color(0x33000000), offset: Offset(0, 6), blurRadius: 16),
                  ],
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: children),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
