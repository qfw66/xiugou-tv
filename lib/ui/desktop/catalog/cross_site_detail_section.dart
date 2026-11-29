part of 'vod_detail_dialog.dart';

class _CrossSiteDetailSection extends StatefulWidget {
  const _CrossSiteDetailSection({
    super.key,
    required this.target,
    required this.search,
    required this.load,
    required this.open,
    required this.onCountChanged,
  });

  final VodItem target;
  final Future<CrossSiteDetailSearchResult> Function(VodItem, SearchCancelToken)
  search;
  final Future<VodDetail?> Function(
    VodItem,
    CrossSiteDetailCandidate,
    SearchCancelToken,
  )
  load;
  final void Function(VodDetail, Site) open;
  final ValueChanged<int> onCountChanged;

  @override
  State<_CrossSiteDetailSection> createState() =>
      _CrossSiteDetailSectionState();
}

class _CrossSiteDetailSectionState extends State<_CrossSiteDetailSection> {
  SearchCancelToken? _request;
  CrossSiteDetailSearchResult? _result;
  AppDialogRoute<CrossSiteDetailCandidate>? _chooser;
  String? _opening;
  String? _openError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isActive != false) {
        unawaited(_search());
      }
    });
  }

  @override
  void dispose() {
    _request?.cancel();
    final chooser = _chooser;
    if (chooser != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (chooser.isActive) chooser.navigator?.removeRoute(chooser);
      });
    }
    super.dispose();
  }

  Future<void> _search() async {
    if (_request != null) return;
    final request = SearchCancelToken();
    setState(() {
      _request = request;
      _result = null;
      _openError = null;
    });
    CrossSiteDetailSearchResult result;
    try {
      result = await widget.search(widget.target, request);
    } catch (_) {
      result = CrossSiteDetailSearchResult(
        status: CrossSiteSearchStatus.failed,
      );
    }
    if (!mounted || request.isCancelled) return;
    widget.onCountChanged(result.candidates.map((item) => item.site.key).toSet().length);
    setState(() {
      _request = null;
      _result = result;
    });
  }

  List<CrossSiteDetailCandidate> _inlineCandidates(CrossSiteDetailSearchResult result) {
    final sites = <String>{};
    return result.candidates.where((item) => sites.add(item.site.key)).take(3).toList();
  }

  bool Function() _activeDetail() {
    final route = ModalRoute.of(context);
    final hadLocalHistory = route?.willHandlePopInternally ?? false;
    return () => mounted &&
        (route?.isCurrent ?? true) &&
        (!hadLocalHistory || route!.willHandlePopInternally);
  }

  Future<void> _choose(
    CrossSiteDetailSearchResult result,
    List<CrossSiteDetailCandidate> remaining,
  ) async {
    if (_chooser != null || _request != null) return;
    final navigator = Navigator.of(context);
    final stillOpen = _activeDetail();
    if (!stillOpen()) return;
    final chooser = AppDialogRoute<CrossSiteDetailCandidate>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierColor: DialogTheme.of(context).barrierColor ?? Colors.black54,
      builder: (_) => _candidateDialog(result, remaining),
    );
    _chooser = chooser;
    final selected = await navigator.push(chooser);
    _chooser = null;
    if (selected != null && stillOpen()) await _openCandidate(selected);
  }

  Future<void> _openCandidate(CrossSiteDetailCandidate selected) async {
    if (_chooser != null || _request != null) return;
    final stillOpen = _activeDetail();
    if (!stillOpen()) return;
    final navigator = Navigator.of(context);
    final request = SearchCancelToken();
    setState(() {
      _request = request;
      _opening = selected.site.name.trim().isEmpty
          ? selected.site.key
          : selected.site.name;
      _openError = null;
    });
    VodDetail? verified;
    String? error;
    try {
      verified = await widget.load(widget.target, selected, request);
      if (verified == null) error = '未找到匹配的站点详情';
    } on TimeoutException {
      error = '加载站点详情超时';
    } catch (_) {
      error = '加载站点详情失败';
    }
    // Give a same-frame change of title or site a chance to unmount this request
    // before it can pop the replacement page's local history entry.
    if (verified != null && mounted && !request.isCancelled) {
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted || request.isCancelled) return;
    setState(() {
      _request = null;
      _opening = null;
      _openError = error;
    });
    if (verified == null || !stillOpen()) return;
    final open = widget.open;
    navigator.pop();
    open(verified, selected.site);
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    if (result != null &&
        (result.status == CrossSiteSearchStatus.cancelled ||
            (result.status == CrossSiteSearchStatus.completed &&
                result.searchedSiteCount == 0 &&
                result.candidates.isEmpty))) {
      return const SizedBox.shrink();
    }

    String? status;
    VoidCallback? action;
    String? buttonLabel;
    if (_opening case final site?) {
      status = '正在打开 $site 的详情…';
    } else if (result == null) {
      status = '正在查找其他站点…';
    } else if (result.candidates.isNotEmpty) {
      final inline = _inlineCandidates(result).toSet();
      final remaining = result.candidates.where((item) => !inline.contains(item)).toList();
      status = _openError ??
          (result.status == CrossSiteSearchStatus.timedOut || result.searchErrorCount > 0
              ? '部分站点未返回结果'
              : null);
      if (remaining.isNotEmpty) {
        buttonLabel = '其他站点（${remaining.length}）';
        action = () => _choose(result, remaining);
      }
    } else {
      switch (result.status) {
        case CrossSiteSearchStatus.timedOut:
          status = '其他站点查找超时';
        case CrossSiteSearchStatus.failed:
          status = '其他站点查找失败';
        case CrossSiteSearchStatus.completed:
          status = '未找到同片候选';
        case CrossSiteSearchStatus.cancelled:
          break;
      }
      if (result.status == CrossSiteSearchStatus.failed ||
          result.status == CrossSiteSearchStatus.timedOut) {
        buttonLabel = '重试';
        action = _search;
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.sm,
      children: [
        const _DetailSectionHeading(
          title: '其他站点',
          caption: '同一部影片在其他站源的候选',
        ),
        Wrap(
          spacing: AppSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (status != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    status,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppType.body,
                      color: _openError == null
                          ? context.palette.textSub
                          : context.palette.danger,
                    ),
                  ),
                ),
              ),
            if (buttonLabel != null)
              FocusOutline(
                child: TextButton(
                  key: const ValueKey('detail-cross-site-open'),
                  onPressed: action,
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(buttonLabel),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

Widget _candidateDialog(
  CrossSiteDetailSearchResult result,
  List<CrossSiteDetailCandidate> remaining,
) => CurtainDialog(
  title: '其他站点',
  body: Builder(
    builder: (context) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.sm,
      children: [
        if (result.status == CrossSiteSearchStatus.timedOut ||
            result.searchErrorCount > 0)
          Text('部分站点未返回结果', style: TextStyle(color: context.palette.textSub)),
        for (final candidate in remaining)
          _candidateButton(context, candidate, result.candidates),
      ],
    ),
  ),
  actions: [
    Builder(
      builder: (context) => FocusOutline(
        child: TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ),
    ),
  ],
);

Widget _candidateButton(
  BuildContext context,
  CrossSiteDetailCandidate candidate,
  List<CrossSiteDetailCandidate> candidates,
) {
  final palette = context.palette;
  final item = candidate.item;
  final identity = parseCrossSiteTitle(item.name);
  final year = parseCrossSiteYear(item.year);
  final source = candidate.site.name.trim();
  final subtitle = [
    source.isEmpty ? candidate.site.key : source,
    year?.toString() ?? '年份未知',
    if (identity.season case final season?) '第 $season 季',
    if (identity.special case final special?) special.label,
    if (item.remarks?.trim() case final remarks? when remarks.isNotEmpty)
      remarks,
    if (item.director?.trim() case final director? when director.isNotEmpty) director,
    if (item.actor?.trim() case final actor? when actor.isNotEmpty) actor,
    if (candidates.any(
      (other) =>
          !identical(other, candidate) && other.site.key == candidate.site.key,
    ))
      '条目 ${item.id}',
  ].join(' · ');
  return FocusOutline(
    radius: AppRadii.md,
    child: OutlinedButton(
      key: ValueKey(('cross-site-candidate', candidate.site.key, item.id)),
      onPressed: () => Navigator.of(context).pop(candidate),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.all(AppSpacing.sm),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        side: BorderSide(color: palette.borderStrong),
      ),
      child: Tooltip(
        message: '${item.name}\n$subtitle',
        excludeFromSemantics: true,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.textTitle),
                  ),
                  Text(
                    subtitle,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.textSub,
                      fontSize: AppType.body,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    ),
  );
}
