part of '../dialogs/live_channels_dialog.dart';

const _liveBeijingOffset = Duration(hours: 8);

String _liveEpgDateKey(DateTime time) =>
    time.toUtc().add(_liveBeijingOffset).toIso8601String().substring(0, 10);

String _liveEpgTime(DateTime time) {
  final local = time.toUtc().add(_liveBeijingOffset);
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

String _liveTimeRange(EpgProgram program) =>
    '${_liveEpgTime(program.start)} – ${_liveEpgTime(program.end)}';

/// The selected guide date and today's on-air information load independently.
class _LiveEpgPanel extends StatefulWidget {
  const _LiveEpgPanel({
    required this.channel,
    required this.identity,
    required this.repository,
    required this.clock,
    required this.onTodayChanged,
    required this.stage,
  });

  final Live? channel;
  final Object? identity;
  final EpgRepository? repository;
  final DateTime Function()? clock;
  final void Function(EpgSchedule?, DateTime) onTodayChanged;
  final Widget Function(DateTime, EpgProgram?, Iterable<EpgProgram>) stage;

  @override
  State<_LiveEpgPanel> createState() => _LiveEpgPanelState();
}

class _LiveEpgPanelState extends State<_LiveEpgPanel> {
  static const _days = {-1: '昨天', 0: '今天', 1: '明天'};

  EpgSchedule? _schedule;
  EpgSchedule? _today;
  bool _busy = false;
  int _day = 0;
  int _guideRequest = 0;
  int _todayRequest = 0;
  Timer? _timer;
  late String _calendarDay;

  bool get _available =>
      widget.repository != null && widget.channel?.epg?.trim().isNotEmpty == true;
  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _calendarDay = _liveEpgDateKey(_now);
    _watchTime();
    if (_available) unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _LiveEpgPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.identity != widget.identity) {
      _day = 0;
      _calendarDay = _liveEpgDateKey(_now);
      _today = null;
      _todayRequest++;
      _watchTime();
      unawaited(_load());
    } else if (_calendarDay != _liveEpgDateKey(_now)) {
      _updateTime();
    }
  }

  void _watchTime() {
    _timer?.cancel();
    _timer = _available
        ? Timer.periodic(const Duration(minutes: 1), (_) => _updateTime())
        : null;
  }

  void _updateTime() {
    if (!mounted || !_available) return;
    final day = _liveEpgDateKey(_now);
    if (day != _calendarDay) {
      _calendarDay = day;
      _today = null;
      _reportToday();
      unawaited(_load());
      if (_day != 0) unawaited(_load(onAirOnly: true));
    } else {
      setState(() {});
      _reportToday();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _reportToday() {
    final identity = widget.identity;
    if (identity == null) return;
    final today = _today;
    final date = _calendarDay;
    // Publishing to the channel rail must not rebuild its parent during layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identity == widget.identity && date == _calendarDay && identical(today, _today)) {
        widget.onTodayChanged(today, _now);
      }
    });
  }

  Future<void> _load({bool forceRefresh = false, bool onAirOnly = false}) async {
    final now = _now;
    final date = _calendarDay;
    final target = onAirOnly ? 0 : _day;
    final guideRequest = onAirOnly ? null : ++_guideRequest;
    final todayRequest = target == 0 ? ++_todayRequest : null;
    if (!onAirOnly) {
      setState(() {
        _busy = _available;
        if (!_available) _schedule = null;
      });
    }
    if (!_available) return;

    EpgSchedule? schedule;
    try {
      schedule = await widget.repository!.load(
        widget.channel!,
        date: now.toUtc().add(Duration(days: target)),
        forceRefresh: forceRefresh,
      );
    } catch (_) {
      // 失败原因保留在仓库诊断；频道播放不依赖节目单。
    }
    if (!mounted || date != _calendarDay) return;
    final updateGuide = guideRequest == _guideRequest;
    final updateToday = todayRequest == _todayRequest;
    if (!updateGuide && !updateToday) return;
    setState(() {
      if (updateGuide) {
        _schedule = schedule;
        _busy = false;
      }
      if (updateToday) _today = schedule;
    });
    if (updateToday) _reportToday();
  }

  Widget _dayControl(AppPalette p) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.isGlass ? GlassTokens.wash(context) : p.s2,
      border: Border.all(color: p.line),
      borderRadius: BorderRadius.circular(AppRadii.pill),
    ),
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: Wrap(
        key: const ValueKey('live-epg-days'),
        spacing: 2,
        children: [
          for (final day in _days.entries)
            Semantics(
              selected: day.key == _day,
              child: FocusOutline(
                radius: AppRadii.pill,
                child: TextButton(
                  key: ValueKey('live-epg-day-${day.key}'),
                  onPressed: !_available ? null : () {
                    if (_day == day.key) return;
                    _day = day.key;
                    unawaited(_load());
                  },
                  style: TextButton.styleFrom(
                    minimumSize: const Size(32, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.standard,
                    shape: const StadiumBorder(),
                    foregroundColor: day.key == _day ? (context.isGlass ? p.ink : p.t1) : p.t2,
                    disabledForegroundColor: p.t3,
                    backgroundColor: day.key == _day ? (context.isGlass ? p.wash : p.raise) : Colors.transparent,
                    textStyle: context.isGlass ? Theme.of(context).textTheme.labelSmall : const TextStyle(fontSize: AppType.caption, fontWeight: FontWeight.w500),
                    animationDuration: Duration.zero,
                  ),
                  child: Text(day.value),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _guideHeader(AppPalette p, Live channel) {
    final actions = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      children: [
        if (_available)
          _LiveIconButton(
            tooltip: '刷新节目单',
            icon: Icons.refresh_rounded,
            size: 32,
            onPressed: _busy ? null : () => _load(forceRefresh: true),
          ),
        _dayControl(p),
      ],
    );
    final heading = Row(
      children: [
        Semantics(header: true, child: Text('节目单', style: TextStyle(color: p.t1, fontSize: AppType.title, fontWeight: FontWeight.w600))),
        const SizedBox(width: 12),
        Flexible(
          child: Tooltip(
            message: '北京时间 UTC+8',
            child: Text('${_days[_day]} · ${channel.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.t3, fontSize: AppType.caption)),
          ),
        ),
      ],
    );
    return LayoutBuilder(
      key: const ValueKey('live-epg-header'),
      builder: (context, bounds) {
        final scaled = MediaQuery.textScalerOf(context).scale(12) / 12;
        return bounds.maxWidth < (context.isGlass ? 390 : 310) * scaled
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [heading, const SizedBox(height: 4), actions])
            : Row(children: [Expanded(child: heading), const SizedBox(width: 12), actions]);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final now = _now;
    final channel = widget.channel;
    final current = _today?.currentAt(now);
    final upcoming = _today?.programs.where((program) => program.start.isAfter(now)).take(3) ?? const <EpgProgram>[];
    final programs = _schedule?.programs ?? const <EpgProgram>[];
    final glass = context.isGlass;
    final guide = <Widget>[
      if (channel != null) ...[
          _guideHeader(p, channel),
          const SizedBox(height: 12),
          if (_busy) ...[
            LinearProgressIndicator(
              color: p.ink,
              minHeight: 2,
              semanticsLabel: '正在加载节目单',
            ),
            if (programs.isNotEmpty) const SizedBox(height: AppSpacing.xs),
          ],
          if (programs.isEmpty && !_busy)
            Semantics(
              liveRegion: true,
              child: Text('暂无节目单', style: TextStyle(color: p.t3, fontSize: AppType.caption)),
            )
          else if (programs.isNotEmpty)
            Opacity(
              opacity: _busy ? 0.6 : 1.0,
              child: _LiveTimeline(
                key: ObjectKey(_schedule),
                programs: programs,
                now: now,
                today: _day == 0,
              ),
            ),
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.stage(now, current, upcoming),
        if (channel != null) ...[
          const SizedBox(height: 16),
          if (glass)
            Container(
              decoration: GlassTokens.decoration(context, radius: 26),
              padding: EdgeInsets.all(MediaQuery.sizeOf(context).width <= 850 ? 14 : 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: guide),
            )
          else
            ...guide,
        ],
      ],
    );
  }
}

class _LiveTimeline extends StatefulWidget {
  const _LiveTimeline({super.key, required this.programs, required this.now, required this.today});

  final List<EpgProgram> programs;
  final DateTime now;
  final bool today;

  @override
  State<_LiveTimeline> createState() => _LiveTimelineState();
}

class _LiveTimelineState extends State<_LiveTimeline> {
  ScrollController? _controller;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      const gap = 8.0;
      final width = ((bounds.maxWidth - gap * 6) / 7).clamp(126.0, double.infinity);
      final programs = widget.programs;
      final leading = widget.today ? programs.indexWhere((p) => p.end.isAfter(widget.now)) : 0;
      if (context.isGlass) {
        // Keep the current show in view and build only visible guide rows.
        final height = 22 + MediaQuery.textScalerOf(context).scale(14) * 1.5;
        final visibleRows = programs.length.clamp(1, 8);
        final start = (leading - 2).clamp(0, programs.length - visibleRows);
        final controller = _controller ??= ScrollController(initialScrollOffset: height * start);
        return SizedBox(
          key: const ValueKey('live-epg-timeline'),
          height: height * visibleRows,
          child: ListView.builder(
            primary: false,
            controller: controller,
            itemCount: programs.length,
            itemExtent: height,
            itemBuilder: (_, i) => _LiveTimelineCard(
              key: ValueKey('live-epg-card-$i'),
              program: programs[i],
              now: widget.now,
            ),
          ),
        );
      }
      final maxOffset = ((width + gap) * programs.length - gap - bounds.maxWidth).clamp(0.0, double.infinity);
      final initial = ((leading - 2) * (width + gap)).clamp(0.0, maxOffset);
      final controller = _controller ??= ScrollController(initialScrollOffset: initial);
      final fontExtra = (MediaQuery.textScalerOf(context).scale(13) - 13).clamp(0.0, double.infinity);
      return SizedBox(
        key: const ValueKey('live-epg-timeline'),
        height: 106 + fontExtra * 6,
        child: HorizontalScrollArea(
          controller: controller,
          child: ListView.separated(
            primary: false,
            scrollDirection: Axis.horizontal,
            controller: controller,
            itemCount: programs.length,
            separatorBuilder: (_, _) => const SizedBox(width: gap),
            itemBuilder: (_, i) => SizedBox(
              width: width,
              child: _LiveTimelineCard(key: ValueKey('live-epg-card-$i'), program: programs[i], now: widget.now),
            ),
          ),
        ),
      );
    },
  );
}

class _LiveTimelineCard extends StatelessWidget {
  const _LiveTimelineCard({super.key, required this.program, required this.now});

  final EpgProgram program;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final current = program.isCurrent(now);
    final past = !program.end.isAfter(now);
    final status = current ? '正在播出' : past ? '已播完' : '未开始';
    final time = _liveEpgTime(program.start);
    final glass = context.isGlass;
    return Tooltip(
      message: '${program.title}\n${_liveTimeRange(program)} · $status${program.description?.isNotEmpty == true ? '\n${program.description}' : ''}',
      child: DecoratedBox(
        key: ValueKey('live-epg-card-surface-${program.start.toIso8601String()}'),
        decoration: glass
            ? BoxDecoration(
                color: current ? p.wash : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                border: current ? Border.all(color: p.ink.withValues(alpha: .32)) : null,
              )
            : BoxDecoration(
          color: current ? p.wash : past ? Colors.transparent : p.s1,
          borderRadius: BorderRadius.circular(AppRadii.sm),
          border: Border.all(color: current ? Color.lerp(p.wash, p.ink, .55)! : p.line),
        ),
        child: glass
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: LayoutBuilder(builder: (context, bounds) {
                  final compact = bounds.maxWidth < 390;
                  return Row(
                    spacing: compact ? 10 : 18,
                    children: [
                      Text(time, style: TextStyle(color: p.t2, fontFeatures: AppType.numbers, fontSize: 13)),
                      Expanded(
                        child: Text(
                          program.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: current ? p.ink : past ? p.t3 : p.t1, fontSize: 14),
                        ),
                      ),
                      if (current && !compact && MediaQuery.sizeOf(context).width > 720)
                        SizedBox(
                          width: bounds.maxWidth * .23,
                          child: _LiveProgramProgress(
                            progressKey: const ValueKey('live-epg-timeline-progress'),
                            program: program,
                            now: now,
                            highlighted: true,
                          ),
                        ),
                      Text(status, style: TextStyle(color: current ? p.ink : p.t3, fontSize: AppType.caption)),
                    ],
                  );
                }),
              )
            : Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                current ? '$time · $status' : time,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: current ? p.ink : p.t3, fontSize: AppType.caption, fontWeight: current ? FontWeight.w600 : FontWeight.w400, fontFeatures: AppType.numbers, height: 1.25),
              ),
              const SizedBox(height: 4),
              Expanded(child: Text(program.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: past ? p.t3 : p.t1, fontSize: AppType.label, fontWeight: FontWeight.w500, height: 1.4))),
              const SizedBox(height: 4),
              if (current)
                _LiveProgramProgress(progressKey: const ValueKey('live-epg-timeline-progress'), program: program, now: now, highlighted: true)
              else
                Text(status, style: TextStyle(color: p.t3, fontSize: AppType.caption, height: 1.25)),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveProgramProgress extends StatelessWidget {
  const _LiveProgramProgress({this.progressKey, required this.program, required this.now, this.overlay = false, this.highlighted = false});

  final Key? progressKey;
  final EpgProgram program;
  final DateTime now;
  final bool overlay, highlighted;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final length = program.end.difference(program.start).inMilliseconds;
    final elapsed = now.difference(program.start).inMilliseconds;
    final progress = length <= 0 ? 0.0 : (elapsed / length).clamp(0.0, 1.0);
    return LinearProgressIndicator(
      key: progressKey,
      value: progress,
      minHeight: highlighted && context.isGlass ? 6 : 4,
      borderRadius: BorderRadius.circular(AppRadii.pill),
      stopIndicatorRadius: 0,
      trackGap: 0,
      color: overlay ? (context.isGlass ? const Color(0xFF93EDDF) : AppPalette.dark.ink) : p.ink,
      backgroundColor: overlay ? AppOverlay.track : highlighted ? Color.lerp(p.wash, p.ink, .24) : p.s3,
      semanticsLabel: '当前节目进度',
      semanticsValue: '${(progress * 100).round()}%',
    );
  }
}
