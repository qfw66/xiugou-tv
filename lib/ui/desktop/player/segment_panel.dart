import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/player/hls_ad_analysis.dart';
import '../../../core/segments/segment_models.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import 'player_side_drawer.dart';

/// 播放页「片段」视图模型（§44；宿主装配，组件保持哑视图）。
///
/// 与「片头片尾」（本地、按影片记忆）是两个独立功能：这里是**按集共享**给所有用户的片段。
class PlayerSegmentsNav {
  const PlayerSegmentsNav({
    required this.state,
    required this.onSubmit,
    required this.autoApply,
    required this.onAutoApplyChanged,
    this.localOpeningMs = 0,
    this.onFeedback,
  });

  /// 自动执行后的反馈（§44 2026-10-27 拍板）：[disputed] = 用户在提醒期间点了「撤销」。
  /// [episodeKey] = 执行时那一集的键（提醒结束时可能已换集，不能读当前状态）。
  final Future<void> Function(SharedSegment segment, {required bool disputed, String? episodeKey})? onFeedback;

  final ValueListenable<SegmentsState> state;
  final Future<SegmentSubmitResult> Function(SegmentDraft draft) onSubmit;

  /// 是否按共享片段自动跳过 / 静音；关闭后只出提示胶囊，由用户自己点。
  final bool autoApply;
  final ValueChanged<bool> onAutoApplyChanged;

  /// 本地已设的片头点（> 0 时本地优先，共享「片头」不再自动跳）。
  final int localOpeningMs;
}

/// 片段在时间轴上的颜色（§44 用户口径：片头片尾绿色、广告黄色……）。
///
/// 固定色、不随主题：时间轴压在视频画面上，和播放器 chrome 同一套思路。
/// 「精彩时刻」是动作而非分类，单独用粉色，不论标在哪个分类上。
abstract final class SegmentColors {
  static const Color introOutro = Color(0xFF22C55E); // 绿：片头 / 片尾
  static const Color ad = Color(0xFFFACC15); // 黄：广告
  static const Color recapPreview = Color(0xFF38BDF8); // 蓝：前情回顾 / 下集预告
  static const Color other = Color(0xFFA78BFA); // 紫：其他
  static const Color highlight = Color(0xFFF472B6); // 粉：精彩时刻

  static Color of(SegmentCategory category, SegmentAction action) {
    if (action == SegmentAction.highlight) return highlight;
    return switch (category) {
      SegmentCategory.intro || SegmentCategory.outro => introOutro,
      SegmentCategory.ad => ad,
      SegmentCategory.recap || SegmentCategory.preview => recapPreview,
      SegmentCategory.other => other,
    };
  }

  /// 1 票（未确认）的片段在时间轴上画淡一些。
  static const double trustedAlpha = 0.9;
  static const double untrustedAlpha = 0.45;
}

/// 时间轴上的一个色块：起止为本集时长的比例（0–1）。
class SegmentMark {
  const SegmentMark({required this.id, required this.start, required this.end, required this.color});
  final String id;
  final double start;
  final double end;
  final Color color;

  @override
  bool operator ==(Object other) =>
      other is SegmentMark && other.id == id && other.start == start && other.end == end && other.color == color;

  @override
  int get hashCode => Object.hash(id, start, end, color);
}

/// 把本集共享片段换算成时间轴色块：只取与本地时长一致的剪辑版本（±15 秒），
/// 未加载完 / 无时长时为空。1 票的片段颜色变淡。
List<SegmentMark> segmentMarksFor(SegmentsState state, int durationMs) {
  if (state.phase != SegmentsPhase.ready || durationMs <= 0) return const [];
  final marks = <SegmentMark>[];
  for (final s in state.segments) {
    if (!s.matchesDuration(durationMs)) continue;
    final start = (s.startMs / durationMs).clamp(0.0, 1.0);
    final end = (s.endMs / durationMs).clamp(0.0, 1.0);
    if (end <= start) continue;
    marks.add(SegmentMark(
      id: s.id,
      start: start,
      end: end,
      color: SegmentColors.of(s.category, s.action)
          .withValues(alpha: s.trusted ? SegmentColors.trustedAlpha : SegmentColors.untrustedAlpha),
      // 1 票只是画淡一点（还没别人认可过），执行上与多票一致
    ));
  }
  return marks;
}

/// Clipped times and coordinates on the original media timeline. Only the
/// session's trusted intervals reach this mapper; hints never become marks.
typedef AdTimelineRange = ({double start, double end, Duration from, Duration to});

String? adTimelineLabel(List<AdTimelineRange> ranges, double? fraction) {
  if (fraction == null) return null;
  for (final range in ranges) {
    if (range.start <= fraction && fraction < range.end) {
      if (range.from == range.to) return '广告跳过点 ${formatSegmentTime(range.from.inMilliseconds)}';
      return '广告 ${formatSegmentTime(range.from.inMilliseconds)}–${formatSegmentTime(range.to.inMilliseconds)}';
    }
  }
  return null;
}

List<AdTimelineRange> adTimelineRanges(List<HlsAdInterval> intervals, Duration duration,
    {HlsAdSplice? splice}) {
  final us = duration.inMicroseconds;
  if (us <= 0 || intervals.isEmpty) return const [];
  final ranges = <AdTimelineRange>[];
  if (splice != null) {
    // A removed insert has no playable width. Keep a small cue on both tracks.
    for (final cut in splice.cuts) {
      final at = cut.at.inMicroseconds / us;
      ranges.add((start: (at - .0015).clamp(0.0, 1.0),
          end: (at + .0015).clamp(0.0, 1.0), from: cut.at, to: cut.at));
    }
    return ranges;
  }
  for (final interval in intervals) {
    final from = interval.start.inMicroseconds.clamp(0, us);
    final to = interval.end.inMicroseconds.clamp(0, us);
    if (from >= to) continue;
    ranges.add((start: from / us, end: to / us,
      from: Duration(microseconds: from), to: Duration(microseconds: to)));
  }
  return ranges;
}

/// 进度条轨道：默认圆角轨道之上叠画片段色块（滑点仍画在最上层）。
class SegmentTrackShape extends RoundedRectSliderTrackShape {
  const SegmentTrackShape(this.marks, {this.adRanges = const []});
  final List<AdTimelineRange> adRanges;
  final List<SegmentMark> marks;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox, offset: offset, sliderTheme: sliderTheme,
      isEnabled: isEnabled, isDiscrete: isDiscrete,
    );
    if (rect.isEmpty) return;
    final canvas = context.canvas;
    final rtl = textDirection == TextDirection.rtl;
    final radius = Radius.circular(rect.height / 2);
    Color color(Color? disabled, Color? enabled) =>
        Color.lerp(disabled, enabled, enableAnimation.value)!;
    double at(double fraction) => rect.left + rect.width * (rtl ? 1 - fraction : fraction);
    void layer(double edge, Color color) {
      final fill = rtl
          ? Rect.fromLTRB(edge, rect.top, rect.right, rect.bottom)
          : Rect.fromLTRB(rect.left, rect.top, edge, rect.bottom);
      if (!fill.isEmpty) {
        canvas.drawRRect(RRect.fromRectAndRadius(fill, radius), Paint()..color = color);
      }
    }

    canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), Paint()..color =
        color(sliderTheme.disabledInactiveTrackColor, sliderTheme.inactiveTrackColor));
    if (secondaryOffset != null &&
        (rtl ? secondaryOffset.dx < thumbCenter.dx : secondaryOffset.dx > thumbCenter.dx)) {
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(rect, radius));
      canvas.drawRect(
        Rect.fromLTRB(
          rtl ? secondaryOffset.dx : thumbCenter.dx,
          rect.top,
          rtl ? thumbCenter.dx : secondaryOffset.dx,
          rect.bottom,
        ),
        Paint()..color = color(sliderTheme.disabledSecondaryActiveTrackColor,
            sliderTheme.secondaryActiveTrackColor),
      );
      canvas.restore();
    }
    layer(thumbCenter.dx, color(sliderTheme.disabledActiveTrackColor, sliderTheme.activeTrackColor));
    // Ads remain visible on both the played and buffered sides. If a shared
    // segment overlaps, keep its upper half and reserve the lower half for ads.
    void paintAds({required bool lowerHalf}) {
      if (adRanges.isEmpty) return;
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(rect, radius));
      final paint = Paint()..color = SegmentColors.ad;
      for (final ad in adRanges) {
        canvas.drawRect(Rect.fromLTRB(
          at(rtl ? ad.end : ad.start), lowerHalf ? rect.center.dy : rect.top,
          at(rtl ? ad.start : ad.end), rect.bottom,
        ), paint);
      }
      canvas.restore();
    }
    paintAds(lowerHalf: false);
    if (marks.isEmpty) return;
    for (final m in marks) {
      if (m.start == m.end) continue;
      final left = at(rtl ? m.end : m.start);
      final right = at(rtl ? m.start : m.end);
      canvas.drawRRect(
        RRect.fromLTRBR(left, rect.top, right < left + 2 ? left + 2 : right, rect.bottom,
            Radius.circular(rect.height / 2)),
        Paint()..color = m.color,
      );
    }
    paintAds(lowerHalf: true);
    for (final m in marks) {
      if (m.start != m.end) continue;
      final tick = Rect.fromCenter(center: Offset(at(m.start), rect.center.dy),
        width: 2, height: rect.height + 6);
      canvas.drawRRect(RRect.fromRectAndRadius(tick, Radius.circular(tick.width / 2)),
        Paint()..color = m.color);
    }
  }

  @override
  bool operator ==(Object other) => other is SegmentTrackShape &&
      listEquals(other.marks, marks) && listEquals(other.adRanges, adRanges);

  @override
  int get hashCode => Object.hash(Object.hashAll(marks), Object.hashAll(adRanges));
}

String formatSegmentTime(int ms) {
  final d = Duration(milliseconds: ms < 0 ? 0 : ms);
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// `1:02:03` / `02:03` / `123`（秒）→ 毫秒；格式不对返回 null。
int? parseSegmentTime(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final parts = t.split(RegExp(r'[:：]'));
  if (parts.length > 3) return null;
  var total = 0;
  for (final part in parts) {
    final n = int.tryParse(part.trim());
    if (n == null || n < 0) return null;
    total = total * 60 + n;
  }
  if (parts.length > 1 && parts.skip(1).any((x) => (int.tryParse(x.trim()) ?? 0) >= 60)) return null;
  return total * 1000;
}

/// 「片段」抽屉：上半部分提交（开始 / 结束 / 分类 / 动作），下半部分本集已共享的片段。
class SegmentPanel extends StatefulWidget {
  const SegmentPanel({
    super.key,
    required this.nav,
    required this.position,
    required this.duration,
    required this.onSeek,
    this.inline = false,
  });

  final PlayerSegmentsNav nav;

  /// 当前播放位置（「取当前」按钮用；每次取最新值）
  final Duration Function() position;
  final Duration Function() duration;
  final ValueChanged<Duration> onSeek;
  final bool inline;

  @override
  State<SegmentPanel> createState() => _SegmentPanelState();
}

class _SegmentPanelState extends State<SegmentPanel> {
  final _start = TextEditingController();
  final _end = TextEditingController();
  SegmentCategory _category = SegmentCategory.intro;
  SegmentAction _action = SegmentAction.skip;
  bool _busy = false;
  late bool _autoApply = widget.nav.autoApply;
  (bool, String)? _result;

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  void _fill(TextEditingController c) {
    c.text = formatSegmentTime(widget.position().inMilliseconds);
    setState(() => _result = null);
  }

  Future<void> _submit() async {
    final st = parseSegmentTime(_start.text);
    final en = parseSegmentTime(_end.text);
    if (st == null || en == null) {
      setState(() => _result = (false, '请填写开始和结束时间（如 01:32）'));
      return;
    }
    final duration = widget.duration().inMilliseconds;
    setState(() {
      _busy = true;
      _result = null;
    });
    final r = await widget.nav.onSubmit(SegmentDraft(
      category: _category,
      action: _action,
      startMs: st,
      endMs: en,
      durationMs: duration,
    ));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = (r.ok, r.message);
      if (r.ok) {
        _start.clear();
        _end.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final content = ValueListenableBuilder<SegmentsState>(
        valueListenable: widget.nav.state,
        builder: (context, state, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _hint(state),
            if (state.episode != null) ...[
              _section('提交片段'),
              _submitForm(state),
            ],
            _section('本集共享片段'),
            _sharedList(state),
            const SizedBox(height: 8),
            _autoApplyRow(),
          ],
        ),
    );
    if (widget.inline) return content;
    return PlayerSideDrawerFrame(
      key: const ValueKey('segment-drawer'),
      icon: Icons.content_cut_rounded,
      title: '片段',
      closeTooltip: '关闭片段',
      child: content,
    );
  }

  Widget _hint(SegmentsState s) {
    final palette = context.palette;
    final text = switch (s.phase) {
      SegmentsPhase.unavailable => s.message ?? '识别不出集数，无法共享片段',
      SegmentsPhase.failed => '共享片段加载失败：${s.message ?? ''}',
      SegmentsPhase.loading => '正在加载共享片段…',
      _ => s.episode == null ? '' : '《${s.episode!.title}》第 ${s.episode!.episode} 集',
    };
    if (text.isEmpty) return const SizedBox.shrink();
    // 次行只在「已有本集身份」时出现：把列表位置与身份集号并列展示，
    // 两者绝不互相换算（2026-11-03 选集序号方案 §4.5）。
    final showPosition =
        s.phase == SegmentsPhase.idle || s.phase == SegmentsPhase.ready;
    final positionHint = showPosition ? _positionHint(s) : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            key: const ValueKey('segment-episode-hint'),
            style: TextStyle(color: palette.textSub, fontSize: AppType.body),
          ),
          if (positionHint != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                positionHint,
                key: const ValueKey('segment-episode-position-hint'),
                style:
                    TextStyle(color: palette.textDim, fontSize: AppType.caption),
              ),
            ),
        ],
      ),
    );
  }

  /// 次行文案：「选集第 M 项」+ 身份集号的来源标注。
  ///
  /// M 是**正在播放线路**里的位置（抽屉序号可能属于另一条浏览线路，不能拿来对号）；
  /// 标注规则：位置兜底 → 「集号按选集顺序推断」，解析号与位置不同 → 「集号取自集名」。
  String? _positionHint(SegmentsState s) {
    final ref = s.episodeRef;
    if (ref == null || s.episode == null) return null;
    final note = ref.inferred
        ? ' · 集号按选集顺序推断'
        : (ref.ordinal != ref.episode ? ' · 集号取自集名' : '');
    return '选集第 ${ref.ordinal} 项$note';
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Text(
          title,
          style: TextStyle(
            color: context.palette.textDim,
            fontSize: AppType.caption,
            letterSpacing: 0.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      );

  Widget _submitForm(SegmentsState state) {
    final palette = context.palette;
    final done = state.submitted.contains(_category);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _timeRow('开始', _start, 'segment-start'),
          const SizedBox(height: 6),
          _timeRow('结束', _end, 'segment-end'),
          const SizedBox(height: 10),
          // 2026-10-27 验收反馈：分类与动作改为下拉，并排一行
          Row(
            children: [
              Expanded(
                child: _dropdown<SegmentCategory>(
                  key: 'segment-category',
                  label: '分类',
                  values: SegmentCategory.values,
                  labelOf: (c) => state.submitted.contains(c) ? '${c.label}（已提交）' : c.label,
                  selected: _category,
                  onSelect: (c) => setState(() {
                    _category = c;
                    _result = null;
                  }),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _dropdown<SegmentAction>(
                  key: 'segment-action',
                  label: '动作',
                  values: SegmentAction.values,
                  labelOf: (a) => a.label,
                  selected: _action,
                  onSelect: (a) => setState(() => _action = a),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const ValueKey('segment-submit'),
            onPressed: _busy || done ? null : _submit,
            icon: _busy
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.cloud_upload_rounded, size: 18),
            label: Text(done ? '本集「${_category.label}」已提交过' : '共享给其他用户'),
          ),
          if (_result != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _result!.$2,
                key: const ValueKey('segment-result'),
                style: TextStyle(
                  color: _result!.$1 ? palette.accentInk : palette.danger,
                  fontSize: AppType.body,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '每集每种分类只能提交一次；时间明显不合理的不会被记录。',
              style: TextStyle(color: palette.textDim, fontSize: AppType.caption),
            ),
          ),
        ],
      ),
    );
  }

  Widget _timeRow(String label, TextEditingController c, String key) {
    final palette = context.palette;
    return Row(
      children: [
        SizedBox(
          width: 40,
          child: Text(label, style: TextStyle(color: palette.playerText, fontSize: AppType.label)),
        ),
        Expanded(
          child: SizedBox(
            height: 36,
            child: TextField(
              key: ValueKey(key),
              controller: c,
              style: TextStyle(color: palette.playerText, fontSize: AppType.label),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9:：]'))],
              decoration: InputDecoration(
                hintText: '00:00',
                hintStyle: TextStyle(color: palette.textDim),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                filled: true,
                fillColor: palette.playerText.withValues(alpha: 0.06),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  borderSide: BorderSide(color: palette.playerText.withValues(alpha: 0.16)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  borderSide: BorderSide(color: palette.playerText.withValues(alpha: 0.16)),
                ),
              ),
              onChanged: (_) => setState(() => _result = null),
            ),
          ),
        ),
        const SizedBox(width: 6),
        TextButton(
          key: ValueKey('$key-now'),
          onPressed: () => _fill(c),
          child: const Text('取当前'),
        ),
      ],
    );
  }

  /// 带标签的紧凑下拉：标签在左，下拉框外观与时间输入框一致（同一套描边 / 底色）。
  Widget _dropdown<T>({
    required String key,
    required String label,
    required List<T> values,
    required String Function(T) labelOf,
    required T selected,
    required ValueChanged<T> onSelect,
  }) {
    final palette = context.palette;
    return Row(
      children: [
        Text(label, style: TextStyle(color: palette.playerText, fontSize: AppType.label)),
        const SizedBox(width: 6),
        Expanded(
          child: Container(
            height: 36,
            padding: const EdgeInsets.only(left: 10, right: 4),
            decoration: BoxDecoration(
              color: palette.playerText.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(AppRadii.sm),
              border: Border.all(color: palette.playerText.withValues(alpha: 0.16)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<T>(
                key: ValueKey(key),
                value: selected,
                isExpanded: true,
                isDense: true,
                // 菜单底色跟随主题的「抬起」面，深 / 浅主题下都与抽屉协调
                dropdownColor: palette.raised,
                iconEnabledColor: palette.playerText.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(AppRadii.sm),
                style: TextStyle(color: palette.playerText, fontSize: AppType.label),
                items: [
                  for (final v in values)
                    DropdownMenuItem<T>(
                      key: ValueKey('$key-${v is SegmentCategory ? v.key : (v as SegmentAction).key}'),
                      value: v,
                      child: Text(labelOf(v), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) {
                  if (v != null && v != selected) onSelect(v);
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _sharedList(SegmentsState state) {
    final palette = context.palette;
    final localDuration = widget.duration().inMilliseconds;
    final list = state.segments.where((s) => s.matchesDuration(localDuration)).toList()
      ..sort((a, b) => a.startMs.compareTo(b.startMs));
    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text(
          state.phase == SegmentsPhase.ready ? '还没有人共享这一集的片段' : '—',
          style: TextStyle(color: palette.textDim, fontSize: AppType.body),
        ),
      );
    }
    return Column(
      children: [
        for (final s in list)
          InkWell(
            key: ValueKey('segment-shared-${s.id}'),
            onTap: () => widget.onSeek(Duration(milliseconds: s.startMs)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    switch (s.action) {
                      SegmentAction.skip => Icons.fast_forward_rounded,
                      SegmentAction.mute => Icons.volume_off_rounded,
                      SegmentAction.highlight => Icons.star_rounded,
                    },
                    size: 18,
                    // 与时间轴色块同色，一眼对得上
                    color: SegmentColors.of(s.category, s.action),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${s.category.label} · ${s.action.label}',
                      style: TextStyle(color: palette.playerText, fontSize: AppType.label),
                    ),
                  ),
                  Text(
                    '${formatSegmentTime(s.startMs)}–${formatSegmentTime(s.endMs)}',
                    style: TextStyle(color: palette.textSub, fontSize: AppType.body),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: '${s.votes} 人认可（提交者 + 播放时没有撤销的观众）',
                    child: Text(
                      '${s.votes}票',
                      style: TextStyle(
                        color: s.trusted ? palette.accentInk : palette.textDim,
                        fontSize: AppType.caption,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _autoApplyRow() {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 10, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '自动应用共享片段',
              style: TextStyle(color: palette.playerText, fontSize: AppType.body),
            ),
          ),
          Switch(
            key: const ValueKey('segment-auto-apply'),
            value: _autoApply,
            onChanged: (v) {
              setState(() => _autoApply = v);
              widget.nav.onAutoApplyChanged(v);
            },
          ),
        ],
      ),
    );
  }
}
