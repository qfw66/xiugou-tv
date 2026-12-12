import 'dart:async';

import 'package:flutter/foundation.dart';

import 'hls_ad_analysis.dart';
import 'hls_playlist_probe.dart';
import 'models/player_settings.dart';
import 'models/player_state.dart';
import 'playback_http_headers.dart';

bool canAnalyzeHlsAds(MediaPlaySpec? spec) {
  if (spec == null || spec.isLive) return false;
  final uri = Uri.tryParse(spec.url);
  if (uri == null ||
      !{'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty) {
    return false;
  }
  return isHlsProbeCandidate(spec.url) || containerHintForUrl(spec.url) == null;
}

class HlsAdSession extends ChangeNotifier {
  HlsAdSession({
    required this.position,
    required this.duration,
    required this.ready,
    required this.canReturn,
    required this.playing,
    required this.isHls,
    required this.seekable,
    required this.seek,
    this.analyzer = const HlsAdAnalyzer(),
  });

  final Duration Function() position, duration;
  final bool Function() ready, canReturn, playing;
  final Future<bool> Function() isHls, seekable;
  final Future<void> Function(Duration) seek;
  final HlsAdAnalyzer analyzer;
  MediaPlaySpec? _spec;
  HlsAdMode _mode = HlsAdMode.off;
  bool _browserHeaders = true, _loading = false, _checking = false;
  bool _directOnly = false;
  int _generation = 0, _seekRevision = 0;
  HlsAdReport? _report;
  Duration? _undo, _userTarget;
  Future<void>? _analysis;
  HlsAdSplice? _active;
  Duration? _previous;
  int? _undoCut;
  final _notices = StreamController<Duration>.broadcast(sync: true);
  Stream<Duration> get skipped => _notices.stream;
  HlsAdSplice? get activeSplice => _active;
  int? get undoCut => _undoCut;
  final _reviewed = <(Duration, Duration)>{};

  HlsAdReport? get report => _report;
  bool get loading => _loading;
  bool get canUndo => _undo != null || _undoCut != null;
  bool get timelineMatches =>
      _report != null &&
      duration() > Duration.zero &&
      (duration() - (_active?.duration ?? _report!.duration)).abs() <=
          const Duration(milliseconds: 500);
  HlsAdInterval? get current => _active == null
      ? _report?.intervals.where((i) => i.contains(position())).firstOrNull
      : null;

  Future<HlsAdSplice?> prepareSplice() async {
    _analyzeIfEnabled();
    if (_mode != HlsAdMode.autoSkip || _spec == null ||
        !isHlsProbeCandidate(_spec!.url)) {
      return null;
    }
    final generation = _generation;
    await _analysis;
    if (_mode != HlsAdMode.autoSkip || generation != _generation) return null;
    return _report?.splice;
  }

  void useSplice(HlsAdSplice? plan) {
    if (plan == null && _active == null) return;
    _active = plan;
    _previous = null;
    _undoCut = null;
    _undo = null;
    notifyListeners();
  }

  void adoptReport(HlsAdReport report, {required bool directOnly}) {
    _generation++;
    _directOnly = directOnly;
    _loading = _checking = false;
    _report = report;
    _analysis = null;
    notifyListeners();
  }

  void open(MediaPlaySpec? spec, PlayerSettings settings,
      {bool directOnly = false, bool deferAnalysis = false}) {
    _generation++;
    _spec = canAnalyzeHlsAds(spec) ? spec : null;
    _mode = settings.hlsAdMode;
    _browserHeaders = settings.browserHeaders;
    _directOnly = directOnly;
    _report = null;
    _analysis = null;
    _active = null;
    _previous = null;
    _undoCut = null;
    _undo = _userTarget = null;
    _checking = _loading = false;
    _reviewed.clear();
    notifyListeners();
    if (!deferAnalysis) _analyzeIfEnabled();
  }

  void configure(PlayerSettings settings) {
    if (_mode == settings.hlsAdMode &&
        _browserHeaders == settings.browserHeaders) {
      return;
    }
    if (_browserHeaders != settings.browserHeaders ||
        settings.hlsAdMode == HlsAdMode.off) {
      open(_spec, settings, directOnly: _directOnly);
      return;
    }
    _mode = settings.hlsAdMode;
    _previous = null;
    _seekRevision++;
    _analyzeIfEnabled();
  }

  void setDirectRoute(bool directOnly) {
    if (_directOnly == directOnly) return;
    _generation++;
    _directOnly = directOnly;
    _report = null;
    _active = null;
    _previous = null;
    _undoCut = null;
    _checking = _loading = false;
    _undo = null;
    notifyListeners();
    _analyzeIfEnabled();
  }

  void _analyzeIfEnabled() {
    if (_spec != null &&
        _mode != HlsAdMode.off &&
        !_loading &&
        _report == null &&
        (isHlsProbeCandidate(_spec!.url) || ready())) {
      _analysis = analyze();
    }
  }

  Future<void> analyze() async {
    final spec = _spec;
    if (spec == null || _loading || _active != null) return;
    final generation = ++_generation;
    _checking = false;
    _loading = true;
    _report = null;
    notifyListeners();
    final known = isHlsProbeCandidate(spec.url) || await isHls();
    if (generation != _generation) return;
    final result = known
        ? await analyzer.analyze(
            Uri.parse(spec.url),
            withBrowserHeaderFallbacks(
                  spec.headers,
                  spec.url,
                  enabled: _browserHeaders,
                ) ??
                const {},
            adDomains: spec.adDomains,
            directOnly: _directOnly,
            cancelled: () => generation != _generation,
          )
        : const HlsAdReport.unavailable('当前媒体未识别为 HLS');
    if (generation != _generation) return;
    _report = result;
    _loading = false;
    if (_userTarget case final target?) _reviewAt(target);
    notifyListeners();
  }

  void _reviewAt(Duration target) {
    for (final i in _report?.intervals ?? const <HlsAdInterval>[]) {
      if (i.contains(target)) _reviewed.add((i.start, i.end));
    }
  }

  void userSeek(Duration target) {
    if (_spec == null) return;
    _seekRevision++;
    _previous = null;
    _userTarget = target;
    if (_active == null) _reviewAt(target);
    if (canUndo) {
      _undoCut = null;
      _undo = null;
      notifyListeners();
    }
  }

  void onPosition() {
    if (_spec == null || _mode == HlsAdMode.off) return;
    if (_report == null) {
      _analyzeIfEnabled();
      return;
    }
    if (_mode != HlsAdMode.autoSkip ||
        !ready() ||
        !timelineMatches ||
        _checking) {
      return;
    }
    final plan = _active;
    if (plan != null) {
      if (!playing()) return;
      final previous = _previous;
      final now = position();
      _previous = now;
      if (previous == null || now <= previous ||
          now - previous > const Duration(seconds: 2)) {
        return;
      }
      for (var n = 0; n < plan.cuts.length; n++) {
        final cut = plan.cuts[n];
        if (previous < cut.at && now >= cut.at) {
          _undoCut = n;
          _notices.add(cut.length);
          notifyListeners();
          break;
        }
      }
      return;
    }
    final i = current;
    // A repeated insert can reset PTS. Its cumulative EXTINF range may now
    // contain programme frames if the original manifest was opened.
    if (i != null && !i.inserted && !_reviewed.contains((i.start, i.end))) {
      unawaited(_skip(i, automatic: true));
    }
  }

  Future<void> skipCurrent() async {
    final i = current;
    if (i != null) await _skip(i, automatic: false);
  }

  Future<void> _skip(HlsAdInterval interval, {required bool automatic}) async {
    if (_checking || !ready() || !timelineMatches) return;
    final generation = _generation, revision = _seekRevision;
    _checking = true;
    try {
      final allowed = await seekable();
      if (_generation != generation ||
          revision != _seekRevision ||
          !ready() ||
          !timelineMatches ||
          automatic && !playing() ||
          !interval.contains(position())) {
        return;
      }
      if (!allowed) {
        _report = const HlsAdReport.unavailable('当前播放器无法确认媒体可拖动');
        notifyListeners();
        return;
      }
      final before = position();
      await seek(interval.end);
      if (_generation != generation || revision != _seekRevision ||
          !ready() || !timelineMatches || position() < interval.end) {
        return;
      }
      _reviewed.add((interval.start, interval.end));
      if (automatic) _undo = before;
      _notices.add(interval.end - before);
      notifyListeners();
    } catch (_) {
      // The seek recovery UI owns errors. Do not consume a failed interval.
    } finally {
      if (_generation == generation) _checking = false;
    }
  }

  Future<void> undo({Future<bool> Function(String playlist)? replay}) async {
    final index = _undoCut;
    final plan = _active;
    if (index != null && plan != null) {
      if (replay == null || !canReturn() || !timelineMatches || _checking) return;
      final generation = _generation, revision = _seekRevision;
      _checking = true;
      try {
        final played = await replay(plan.replay(index));
        if (played && generation == _generation && revision == _seekRevision &&
            _undoCut == index) {
          _undoCut = null;
          notifyListeners();
        }
      } finally {
        if (generation == _generation) _checking = false;
      }
      return;
    }
    final target = _undo;
    if (target == null || !canReturn() || !timelineMatches) return;
    _undo = null;
    _seekRevision++;
    notifyListeners();
    try {
      await seek(target);
    } catch (_) {
      // A superseded undo must not replace a later seek or playback error.
    }
  }

  @override
  void dispose() {
    _generation++;
    unawaited(_notices.close());
    super.dispose();
  }
}
