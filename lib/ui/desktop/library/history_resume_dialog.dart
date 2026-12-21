import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/api/models/vod_models.dart';
import '../../../core/api/search_cancel_token.dart';
import '../../../core/config/config_repository.dart';
import '../../../core/config/models/history_record.dart';
import '../../../core/config/models/vod_config.dart';
import '../../../core/history/history_resume.dart';
import '../../../core/player/cross_site_search_service.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../catalog/vod_detail_dialog.dart' show EpisodeSelection;
import '../components/curtain_button.dart';
import '../dialogs/app_dialog.dart';
import '../dialogs/history_sections.dart';
import '../widgets/focus_ring.dart';

typedef HistoryResumeChoice = ({
  Site site,
  VodDetail detail,
  EpisodeSelection selection,
});

typedef _Search =
    Future<CrossSiteDetailSearchResult> Function(SearchCancelToken);
typedef _Load =
    Future<VodDetail?> Function(CrossSiteDetailCandidate, SearchCancelToken);

/// Returns a confirmed selection only. The host owns playback and history writes.
Future<HistoryResumeChoice?> showHistoryResumeDialog({
  required BuildContext context,
  required HistoryRecord record,
  required ConfigRepository repository,
  required Future<CrossSiteDetailSearchResult> Function(SearchCancelToken)
  search,
  required Future<VodDetail?> Function(
    CrossSiteDetailCandidate,
    SearchCancelToken,
  )
  load,
}) async {
  final config = repository.currentVodConfig;
  final result = await showAppDialog<HistoryResumeChoice>(
    context: context,
    builder: (_) => _HistoryResumeDialog(
      record: record,
      repository: repository,
      config: config,
      search: search,
      load: load,
    ),
  );
  return identical(config, repository.currentVodConfig) ? result : null;
}

class _HistoryResumeDialog extends StatefulWidget {
  const _HistoryResumeDialog({
    required this.record,
    required this.repository,
    required this.config,
    required this.search,
    required this.load,
  });

  final HistoryRecord record;
  final ConfigRepository repository;
  final VodConfig config;
  final _Search search;
  final _Load load;

  @override
  State<_HistoryResumeDialog> createState() => _HistoryResumeDialogState();
}

class _HistoryResumeDialogState extends State<_HistoryResumeDialog> {
  late final StreamSubscription<VodConfig> _configs;
  SearchCancelToken? _token;
  CrossSiteDetailSearchResult? _result;
  CrossSiteDetailCandidate? _selected;
  VodDetail? _detail;
  List<HistoryEpisodeLocation> _locations = const [];
  String? _error;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    _configs = widget.repository.vodConfigStream.listen((config) {
      if (!identical(config, widget.config)) _expire();
    });
    _search();
  }

  void _cancel() {
    final token = _token;
    _token = null;
    token?.cancel();
  }

  SearchCancelToken _beginRequest() {
    final token = SearchCancelToken();
    _token = token;
    token.onCancel(() {
      if (!mounted || _token != token) return;
      setState(() {
        _token = null;
        _error = _selected == null ? '查找已取消' : '核对已取消';
      });
    });
    return token;
  }

  @override
  void dispose() {
    _cancel();
    _configs.cancel();
    super.dispose();
  }

  void _expire() {
    if (!mounted || _expired) return;
    _cancel();
    setState(() => _expired = true);
  }

  bool _current() {
    if (!mounted) return false;
    if (!identical(widget.config, widget.repository.currentVodConfig)) {
      _expire();
    }
    return !_expired;
  }

  Future<void> _search() async {
    if (_token != null || !_current()) return;
    final token = _beginRequest();
    setState(() {
      _error = null;
      _result = null;
    });
    CrossSiteDetailSearchResult result;
    try {
      result = await widget.search(token);
    } on TimeoutException {
      result = CrossSiteDetailSearchResult(
        status: CrossSiteSearchStatus.timedOut,
      );
    } catch (_) {
      result = CrossSiteDetailSearchResult(
        status: CrossSiteSearchStatus.failed,
      );
    }
    if (token.isCancelled || !_current()) return;
    setState(() {
      _token = null;
      _error = switch (result.status) {
        CrossSiteSearchStatus.cancelled => '查找已取消',
        CrossSiteSearchStatus.failed => '查找失败，请重试',
        CrossSiteSearchStatus.timedOut when result.candidates.isEmpty =>
          '查找超时，请重试',
        _ when result.candidates.isNotEmpty => null,
        _ when result.searchedSiteCount == 0 => '当前源没有可搜索的站点',
        _ => '当前源未找到匹配的影片',
      };
      if (_error == null) _result = result;
    });
  }

  Future<void> _load(CrossSiteDetailCandidate candidate) async {
    if (_token != null || !_current()) return;
    final token = _beginRequest();
    setState(() {
      _selected = candidate;
      _error = null;
    });
    VodDetail? detail;
    String? error;
    try {
      detail = await widget.load(candidate, token);
      if (detail == null) error = '该版本已不可用，请选择其他站点或版本';
    } on TimeoutException {
      error = '读取详情超时，请重试或更换站点';
    } catch (_) {
      error = '读取详情失败，请重试或更换站点';
    }
    if (token.isCancelled || !_current()) return;
    final locations = detail == null
        ? const <HistoryEpisodeLocation>[]
        : historyEpisodeLocations(widget.record, detail);
    setState(() {
      _token = null;
      _detail = detail;
      _locations = locations;
      _error = error ?? (locations.isEmpty ? '未找到能确认的对应剧集，请选择其他站点或版本' : null);
    });
  }

  void _back() {
    _cancel();
    setState(() {
      _selected = null;
      _detail = null;
      _locations = const [];
      _error = null;
    });
  }

  void _confirm(VodDetail detail, HistoryEpisodeLocation location) {
    if (!_current() || ModalRoute.of(context)?.isCurrent != true) return;
    final line = detail.sources[location.sourceIndex];
    Navigator.of(context).pop<HistoryResumeChoice>((
      site: _selected!.site,
      detail: detail,
      selection: EpisodeSelection(
        episode: line.episodes[location.episodeIndex],
        sourceName: line.name,
        episodes: line.episodes,
        index: location.episodeIndex,
        sources: detail.sources,
        sourceIndex: location.sourceIndex,
        resumeRecord: widget.record,
      ),
    ));
  }

  String _version(VodItem item) => [
    if (item.year?.trim() case final year? when year.isNotEmpty)
      year
    else
      '年份未知',
    for (final text in [item.area, item.remarks, item.director, item.actor])
      if (text != null && text.trim().isNotEmpty) text.trim(),
  ].join(' · ');

  Widget _option(
    String title,
    String subtitle,
    IconData icon,
    VoidCallback onTap,
  ) {
    final palette = context.palette;
    return FocusOutline(
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.all(AppSpacing.md),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.sm),
          ),
          side: BorderSide(color: palette.borderStrong),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(color: palette.textTitle)),
                  Text(subtitle, style: TextStyle(color: palette.textSub)),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Icon(icon),
          ],
        ),
      ),
    );
  }

  Widget _line(VodDetail detail, HistoryEpisodeLocation location) {
    final line = detail.sources[location.sourceIndex];
    final episode = line.episodes[location.episodeIndex];
    return _option(
      '${line.name} · ${episode.name}',
      widget.record.resumePosition == null ? '从头播放' : '继续播放',
      Icons.play_arrow_rounded,
      () => _confirm(detail, location),
    );
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final selected = _selected;
    final detail = _detail;
    final result = _result;
    final position = record.resumePosition;
    final progress = position == null
        ? '从头播放'
        : '从 ${formatPlaybackTime(position.inMilliseconds)} 续播';
    final status = _expired ? '播放源已切换，请从历史记录重新查找' : _error;
    return PopScope<HistoryResumeChoice>(
      onPopInvokedWithResult: (popped, _) {
        if (popped) _cancel();
      },
      child: CurtainDialog(
        title: selected == null || _expired ? '在当前源查找' : '确认续播线路',
        width: 540,
        body: Column(
          key: ValueKey(selected),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.sm,
          children: [
            Text(
              '${record.vodName} · ${record.episodeName} · $progress',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (selected != null && !_expired)
              Text(
                '${selected.site.name} · ${(detail?.item ?? selected.item).name}\n${_version(detail?.item ?? selected.item)}',
              ),
            if (status != null)
              Semantics(liveRegion: true, child: Text(status))
            else if (_token != null) ...[
              Semantics(
                liveRegion: true,
                child: Text(selected == null ? '正在查找当前源的站点…' : '正在核对影片和剧集…'),
              ),
              const LinearProgressIndicator(),
            ] else if (detail != null) ...[
              for (final location in _locations) _line(detail, location),
            ] else if (result != null) ...[
              if (result.status == CrossSiteSearchStatus.timedOut ||
                  result.searchErrorCount > 0)
                const Text('部分站点未返回结果'),
              const Text('选择站点和版本，核对剧集后再播放。'),
              for (final (index, hit) in result.candidates.indexed)
                _option(
                  '${index + 1}. ${hit.site.name} · ${hit.item.name}',
                  _version(hit.item),
                  Icons.chevron_right_rounded,
                  () => _load(hit),
                ),
            ],
          ],
        ),
        actions: [
          if (!_expired && selected != null)
            CurtainButton(
              variant: CurtainButtonVariant.text,
              onPressed: _back,
              label: '重选站点',
            ),
          CurtainButton(
            variant: CurtainButtonVariant.secondary,
            onPressed: () => Navigator.of(context).maybePop(),
            label: _expired ? '关闭' : '取消',
          ),
          if (!_expired && _error != null)
            CurtainButton(
              onPressed: selected == null ? _search : () => _load(selected),
              label: '重试',
            ),
        ],
      ),
    );
  }
}
