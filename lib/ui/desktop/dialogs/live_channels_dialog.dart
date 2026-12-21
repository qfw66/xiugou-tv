import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../../core/config/models/vod_config.dart';
import '../../../core/live/epg_program.dart';
import '../../../core/live/epg_repository.dart';
import '../../../core/live/live_playlist_parser.dart';
import '../../../core/live/live_repository.dart';
import '../../../core/live/live_switch_reconcile.dart';
import '../../../core/live/live_source.dart';
import '../../../core/live/live_text_loader.dart';
import '../../../core/live/local_live_services.dart';
import '../../../core/player/hls_playlist_probe.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import '../components/curtain_components.dart';
import '../widgets/focus_ring.dart';
import '../widgets/horizontal_scroll_area.dart';
import '../widgets/live_indicator.dart';
import 'live_channel_columns.dart';
import 'live_channel_logo.dart';
import 'live_import_dialog.dart';
import 'live_service_dialog.dart';
import 'live_source_filter.dart';
import 'app_dialog.dart';
import 'escape_closable.dart';

part '../live/curtain_live_workspace.dart';
part '../live/live_epg_panel.dart';
part '../live/live_manual_input_dialog.dart';

/// 直播页的频道区布局。
enum LiveChannelsLayout {
  /// 幕布：来源、搜索、分组胶囊和单列频道行。
  prototype,

  /// 两栏（TVBox 样式，试用）：左分组、右频道列表，见 [LiveChannelColumns]。
  columns,

  /// 标签：顶部分组胶囊条 + 频道卡片网格（原布局）。
  tabs,
}

/// 频道浏览与直播源管理；仓库由应用注入，播放沿用主窗口入口。
class LiveChannelsDialog extends StatefulWidget {
  /// 频道区的默认布局；可在浏览时切换。
  static const defaultLayout = LiveChannelsLayout.prototype;

  final List<Live> lives;
  final ValueChanged<Live> onPlayLive;
  final LiveRepository? repository;
  final EpgRepository? epgRepository;
  final Uri? baseUri;
  final Future<String?> Function()? pickPlaylistFile;

  /// 已收藏的频道键集合（§33）；为 null 时卡片不展示收藏入口。
  final Set<String>? favoritedKeys;

  /// 切换收藏；失败时应抛错，页面据此回退星标。
  final Future<void> Function(Live channel)? onToggleFavorite;

  /// 「播放直链」弹窗：设置项「直链自动识别播放方式」（默认开）。
  final bool autoDetectDirectMode;

  /// 「播放直链」弹窗：探测是否补浏览器 UA / Referer（与起播同一设置）。
  final bool browserHeaderFallbacks;

  /// 「播放直链」弹窗的探针（测试注入；null 用共享实例）。
  final HlsPlaylistProbe? directProbe;

  /// 打开时的布局；可从直播操作菜单切换（只在本次打开内有效）。
  final LiveChannelsLayout initialLayout;

  /// 跳往设置的「直播源」分区。
  final VoidCallback? onManage;

  final bool autoPreview;
  final int previewRequest;

  /// 目录就绪后可自动预览一次；用户选台时立即切换预览。
  final ValueChanged<Live>? onPreview;

  /// 用户明确点击「全屏观看」时传递当前选台；宿主决定如何全屏。
  final ValueChanged<Live>? onFullscreen;

  /// 由宿主提供的真实预览画面；页面不会自行创建播放器会话。
  final Widget? preview;

  /// 可选：宿主画面所属的频道，与用户浏览的频道可以不同。
  final Live? previewChannel;

  /// 由宿主提供、作用于同一真实播放会话的预览控制。
  final LiveWorkspacePreviewControls? previewControls;

  /// 节目单显示时钟；缺省为系统时间，以北京时间分日。
  final DateTime Function()? epgClock;

  /// 全页直播工作区。双击、「观看直播」和播放直链沿用 [onPlayLive]，
  /// 并且不会关闭页面；导航、播放与全屏始终由宿主负责。
  const LiveChannelsDialog.page({
    super.key,
    required this.lives,
    required this.onPlayLive,
    this.repository,
    this.epgRepository,
    this.baseUri,
    this.pickPlaylistFile,
    this.favoritedKeys,
    this.onToggleFavorite,
    this.autoDetectDirectMode = true,
    this.browserHeaderFallbacks = true,
    this.directProbe,
    this.initialLayout = defaultLayout,
    this.onManage,
    this.onPreview,
    this.autoPreview = true,
    this.previewRequest = 0,
    this.onFullscreen,
    this.preview,
    this.previewChannel,
    this.previewControls,
    this.epgClock,
  });

  @override
  State<LiveChannelsDialog> createState() => _LiveChannelsDialogState();
}

class _LiveChannelsDialogState extends State<LiveChannelsDialog> {
  final _search = TextEditingController();
  late LiveCatalog _catalog;
  String? _sourceId;
  List<String> _warnings = const [];
  String? _group;
  String _keyword = '';
  bool _busy = false;
  int _generation = 0;
  StreamSubscription<void>? _sourceChanges;
  late LiveChannelsLayout _layout = widget.initialLayout;
  final _detailsAnchor = GlobalKey(debugLabel: 'live-workspace-details');
  final _detailsFocus = FocusNode(debugLabel: '直播预览与节目单', skipTraversal: true);
  final _previewSurfaceKey = GlobalKey(debugLabel: 'live-preview-surface');
  String? _selectedChannelKey;
  bool _restoreBookmark = true;
  bool _autoPreviewPending = true;
  final _onAir = <Object, EpgSchedule>{};
  String? _onAirDate;
  String? _actionError;

  String? _actionNotice;

  /// 分组胶囊条支持鼠标拖动和滚轮横滚。
  final _groupTabs = ScrollController();

  /// 收藏态的本地视图（§33）：点星标立刻反馈，落盘失败再回退。
  late final Set<String> _favorited = {...?widget.favoritedKeys};
  final _pendingFavorites = <Live>{};

  /// 置顶「收藏频道」分类的哨兵值（§34）。真实分组来自数据，不会等于它。
  static const String _favoriteGroup = '\u0000favorites';

  LiveCatalogSource? get _selectedSource => _sourceId == null
      ? null
      : _catalog.sources.where((source) => source.id == _sourceId).firstOrNull;

  List<Live> get _channels => _selectedSource?.channels ?? _catalog.channels;
  bool get _canFilterSources => _catalog.sources.isNotEmpty;

  void _selectSource(String? id) {
    if (id != null &&
        (!_canFilterSources ||
            !_catalog.sources.any((source) => source.id == id))) {
      return;
    }
    if (id == _sourceId) return;
    _sourceId = id;
    _selectedChannelKey = null;
    if (_group != _favoriteGroup) _group = null;
    if (_groupTabs.hasClients) _groupTabs.jumpTo(0);
  }

  void _showCatalog(LiveCatalog catalog) {
    _catalog = catalog;
    if (!_canFilterSources || _selectedSource == null) {
      _selectSource(null);
    }
    if (_group != null &&
        _group != _favoriteGroup &&
        !_groups.contains(_group)) {
      _group = null;
    }
    _warnings = catalog.warnings;
  }

  LiveCatalog _initialCatalog() => LiveCatalog(
    channels: widget.repository != null
        ? const []
        : widget.lives.where((channel) => !channel.isPlaylist).toList(),
  );

  bool _isFavorited(Live channel) => _favorited.any(channel.matchesKey);

  bool _matchesGroup(Live channel) {
    if (_group == null) return true;
    if (_group == _favoriteGroup) return _isFavorited(channel);
    return channel.groupName == _group;
  }

  Future<void> _toggleFavorite(Live channel) async {
    final toggle = widget.onToggleFavorite;
    if (toggle == null ||
        _pendingFavorites.any((c) => c.matchesKey(channel.key))) {
      return;
    }
    final previousKeys = _favorited.where(channel.matchesKey).toSet();
    final wasFavorited = previousKeys.isNotEmpty;
    setState(() {
      _pendingFavorites.add(channel);
      _actionError = null;
      if (wasFavorited) {
        _favorited.removeAll(previousKeys);
      } else {
        _favorited.add(channel.key);
      }
    });
    try {
      await toggle(channel);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _actionError = '收藏保存失败，请稍后重试';
        if (wasFavorited) {
          _favorited.addAll(previousKeys);
        } else {
          _favorited.remove(channel.key);
        }
      });
    } finally {
      _pendingFavorites.remove(channel);
    }
  }

  List<String> get _groups =>
      _channels.map((channel) => channel.groupName).toSet().toList();

  bool _matchesKeyword(Live channel, String keyword, int number) =>
      keyword.isEmpty ||
      channel.name.toLowerCase().contains(keyword) ||
      (channel.epgName ?? '').toLowerCase().contains(keyword) ||
      channel.groupName.toLowerCase().contains(keyword) ||
      (RegExp(r'^\d+$').hasMatch(keyword) && int.tryParse(keyword) == number);

  /// 数量随搜索词变化；台号在各分组内按未搜索的原始顺序排列。
  List<LiveGroupItem> _groupItems(List<String> groups, String keyword) {
    final positions = <String, int>{};
    final counts = <String, int>{};
    var total = 0;
    var favorites = 0;
    var favoritePosition = 0;
    for (final (index, channel) in _channels.indexed) {
      final group = channel.groupName;
      final position = positions.update(group, (n) => n + 1, ifAbsent: () => 1);
      if (_matchesKeyword(channel, keyword, index + 1)) total++;
      if (_matchesKeyword(channel, keyword, position)) {
        counts.update(group, (n) => n + 1, ifAbsent: () => 1);
      }
      if (_isFavorited(channel) &&
          _matchesKeyword(channel, keyword, ++favoritePosition)) {
        favorites++;
      }
    }
    return [
      if (widget.onToggleFavorite != null)
        LiveGroupItem(
          value: _favoriteGroup,
          label: '收藏频道',
          count: favorites,
          keyName: 'favorites',
        ),
      LiveGroupItem(value: null, label: '全部', count: total, keyName: 'all'),
      for (final group in groups)
        LiveGroupItem(
          value: group,
          label: group,
          count: counts[group] ?? 0,
          keyName: group,
        ),
    ];
  }

  @override
  void initState() {
    super.initState();
    _catalog = _initialCatalog();
    _listenSourceChanges();
    if (widget.repository == null) {
      _selectInitialChannel();
      _scheduleInitialPreview();
    } else {
      unawaited(_reload());
    }
  }

  @override
  void didUpdateWidget(covariant LiveChannelsDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.previewRequest != widget.previewRequest) {
      _restoreBookmark = true;
      _autoPreviewPending = true;
      if (widget.repository == null) {
        _selectInitialChannel();
        _scheduleInitialPreview();
      } else {
        unawaited(_reload());
      }
    } else if (!oldWidget.autoPreview && widget.autoPreview) {
      _selectInitialChannel();
      _scheduleInitialPreview();
    }
    if (!setEquals(oldWidget.favoritedKeys, widget.favoritedKeys)) {
      final keys = {...?widget.favoritedKeys};
      for (final channel in _pendingFavorites) {
        keys.removeWhere(channel.matchesKey);
        keys.addAll(_favorited.where(channel.matchesKey));
      }
      _favorited
        ..clear()
        ..addAll(keys);
    }
    if (oldWidget.repository != widget.repository) {
      _selectSource(null);
      _listenSourceChanges();
    }
    if (!identical(oldWidget.lives, widget.lives) ||
        oldWidget.baseUri != widget.baseUri ||
        oldWidget.repository != widget.repository) {
      _reload();
    }
  }

  @override
  void dispose() {
    unawaited(_sourceChanges?.cancel());
    _search.dispose();
    _groupTabs.dispose();
    _detailsFocus.dispose();
    super.dispose();
  }

  /// 设置页切换 / 删除独立直播源后立即重新加载频道。
  void _listenSourceChanges() {
    unawaited(_sourceChanges?.cancel());
    _sourceChanges = widget.repository?.sourceChanges.listen((_) {
      if (mounted) _reload();
    });
  }

  Future<void> _reload({bool refresh = false}) async {
    final generation = ++_generation;
    final repository = widget.repository;
    if (repository == null) {
      setState(() {
        _showCatalog(_initialCatalog());
        _selectInitialChannel();
        _busy = false;
      });
      _scheduleInitialPreview();
      return;
    }
    final source = _selectedSource;
    setState(() => _busy = true);
    try {
      final catalog = refresh && source != null
          ? await repository.refreshCatalogSource(_catalog, source.id)
          : await repository.load(
              widget.lives,
              baseUri: widget.baseUri,
              refresh: refresh,
            );
      if (!mounted || generation != _generation) return;
      final restore = _choosingInitialChannel && catalog.channels.isNotEmpty;
      String? lastKey;
      if (restore) {
        try {
          lastKey = await repository.loadLastChannelKey();
        } catch (_) {
          // A damaged or unavailable bookmark must not hide the directory.
        }
        if (!mounted || generation != _generation) return;
      }
      setState(() {
        _showCatalog(catalog);
        _selectInitialChannel(bookmark: lastKey);
      });
      _scheduleInitialPreview();
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _warnings = [liveErrorMessage(error)]);
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  bool get _canAutoPreview =>
      widget.autoPreview && _autoPreviewPending && widget.onPreview != null;

  bool get _choosingInitialChannel => _restoreBookmark || _canAutoPreview;

  void _selectInitialChannel({String? bookmark}) {
    if (!_choosingInitialChannel || _channels.isEmpty) return;
    final playable = _channels.where(_isPlayable).toList(growable: false);
    if (_canAutoPreview && playable.isEmpty) {
      return;
    }
    final candidates = playable.isEmpty ? _channels : playable;
    final currentKey = widget.previewChannel?.key;
    final current = candidates
        .where((item) => item.key == currentKey)
        .firstOrNull;
    _selectedChannelKey =
        (current ?? candidates[resolveLiveBookmark(candidates, bookmark)]).key;
    _restoreBookmark = false;
  }

  void _scheduleInitialPreview() {
    if (!_canAutoPreview) return;
    final generation = _generation;
    // invariant: 宿主会更新播放状态，只能在本帧目录完成布局后请求。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_canAutoPreview || generation != _generation) return;
      final preview = widget.onPreview;
      if (preview == null) return;
      if (widget.previewChannel != null || widget.preview != null) {
        _autoPreviewPending = false;
        return;
      }
      final playable = _channels.where(_isPlayable);
      final channel = playable
          .where((item) => item.key == _selectedChannelKey)
          .firstOrNull;
      if (channel == null) return;
      _autoPreviewPending = false;
      preview(channel);
    });
  }

  static bool _isPlayable(Live channel) =>
      !channel.isPlaylist && LivePlaylistParser.isStreamUrl(channel.url);

  void _requestPlayback(Live channel, ValueChanged<Live> request) {
    if (!_isPlayable(channel)) {
      setState(() => _actionError = '请选择有效频道，清单地址应先导入而不是直接播放');
      return;
    }
    _autoPreviewPending = false;
    request(channel);
  }

  void _play(Live channel) => _requestPlayback(channel, widget.onPlayLive);

  void _selectChannel(Live channel, {bool preview = true}) {
    setState(() {
      _restoreBookmark = false;
      _autoPreviewPending = false;
      _selectedChannelKey = channel.key;
      _actionError = null;
    });
    final request = widget.onPreview;
    if (preview && request != null && widget.previewChannel?.key != channel.key) {
      _requestPlayback(channel, request);
    }
  }

  void _playFromBrowser(Live channel) {
    _selectChannel(channel, preview: false);
    _play(channel);
  }

  void _jumpToDetails(Live channel) {
    _selectChannel(channel);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _detailsAnchor.currentContext;
      if (!mounted || target == null) return;
      _detailsFocus.requestFocus();
      unawaited(
        Scrollable.ensureVisible(
          target,
          duration: AppMotion.durationOf(target, AppMotion.enter),
          curve: AppMotion.ease,
        ),
      );
    });
  }

  void _reportOnAir(Object identity, EpgSchedule? schedule, DateTime now) {
    if (!mounted) return;
    final date = _liveEpgDateKey(now);
    setState(() {
      if (_onAirDate != date) {
        _onAirDate = date;
        _onAir.clear();
      }
      _onAir.remove(identity);
      if (schedule != null) {
        // Keep titles for recently browsed channels without scanning their feeds.
        if (_onAir.length >= 24) _onAir.remove(_onAir.keys.first);
        _onAir[identity] = schedule;
      }
    });
  }

  EpgProgram? _currentProgram(Live channel, DateTime now) =>
      _onAirDate == _liveEpgDateKey(now)
      ? _onAir[_epgIdentity(channel)]?.currentAt(now)
      : null;

  void _changeLayout(LiveChannelsLayout layout) =>
      setState(() => _layout = layout);

  Future<void> _import() async {
    final repository = widget.repository;
    if (repository == null) return;
    final imported = await showAppDialog<LiveSource>(
      context: context,
      barrierDismissible: false,
      builder: (_) => LiveImportDialog(
        repository: repository,
        pickPlaylistFile: widget.pickPlaylistFile,
      ),
    );
    if (!mounted || imported == null || repository != widget.repository) return;
    await _showImported(imported);
  }

  Future<void> _localScripts() async {
    final repository = widget.repository;
    if (repository == null) return;
    final imported = await showLiveServiceDialog(
      context: context,
      repository: repository,
    );
    if (!mounted || imported == null || repository != widget.repository) return;
    await _showImported(imported);
  }

  Future<void> _showImported(LiveSource imported) async {
    if (imported.service != null) _autoPreviewPending = false;
    _resetBrowser();
    if (imported.service != null) {
      setState(() => _actionNotice = '已部署：${imported.name}');
    }
    await _reload();
    if (mounted && imported.service != null) {
      final origin = _catalog.sources
          .where((item) => item.importedSourceId == imported.id)
          .firstOrNull;
      if (origin != null) setState(() => _selectSource(origin.id));
    }
  }

  void _resetBrowser({Live? manualChannel}) {
    setState(() {
      _selectSource(null);
      _group = manualChannel?.groupName;
      _selectedChannelKey = manualChannel?.key;
      _keyword = '';
      _search.clear();
      _actionError = null;
      _actionNotice = null;
    });
  }

  Future<void> _manual() async {
    final repository = widget.repository;
    if (repository == null) return;
    final result = await showAppDialog<({Live? channel, String notice})>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _LiveManualInputDialog(repository: repository),
    );
    if (!mounted || result == null || repository != widget.repository) return;
    _resetBrowser(manualChannel: result.channel);
    setState(() => _actionNotice = result.notice);
    await _reload();
    if (!mounted || repository != widget.repository || result.channel == null) {
      return;
    }
    // A source listener may have reloaded the catalog before the dialog returned.
    final channel = result.channel!;
    if (_channels.any((item) => item.key == channel.key)) {
      setState(() {
        _group = channel.groupName;
        _selectedChannelKey = channel.key;
      });
    }
  }

  Future<void> _direct() async {
    _autoPreviewPending = false;
    final channel = await showAppDialog<Live>(
      context: context,
      builder: (_) => LiveDirectDialog(
        repository: widget.repository,
        autoDetect: widget.autoDetectDirectMode,
        browserHeaderFallbacks: widget.browserHeaderFallbacks,
        probe: widget.directProbe,
      ),
    );
    if (mounted && channel != null) _play(channel);
  }

  Future<void> _removeSource(LiveSource source) async {
    final repository = widget.repository;
    if (repository == null) return;
    final confirmed = await confirmCurtainAction(
      context: context,
      title: '移除「${source.name}」？',
      message: '仅移除此自定义直播源；不删除原文件，也不影响影视配置。',
      confirmLabel: '移除',
    );
    if (!mounted || !confirmed || repository != widget.repository) {
      return;
    }
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _actionNotice = null;
      _actionError = null;
    });
    try {
      await repository.removeSource(source.id, expected: source);
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(
          () => _actionError = error is StateError
              ? error.message
              : liveErrorMessage(error),
        );
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Iterable<LiveSource> get _customSources {
    final stored = widget.repository?.sources ?? const <LiveSource>[];
    final selected = _selectedSource;
    return stored.where(
      (source) =>
          source.id != LiveRepository.manualSourceId &&
          source.service == null &&
          (selected == null || selected.importedSourceId == source.id),
    );
  }

  bool get _canRefresh =>
      !_busy &&
      widget.repository != null &&
      _selectedSource?.canRefresh != false;

  String _emptyTitle() {
    if (_selectedSource?.serviceEnabled == false) return '此直播服务已停用';
    if (_channels.isEmpty) return '暂无直播频道';
    if (_group == _favoriteGroup) return '收藏频道还是空的';
    return '未找到匹配的直播频道';
  }

  String _emptyHint() {
    if (_selectedSource?.serviceEnabled == false) return '服务已加入直播来源；启用后自动加载频道，停用时释放监听端口。';
    if (_channels.isEmpty) return '可导入 M3U / TXT 清单，或直接播放直播流';
    if (_group == _favoriteGroup) {
      return _layout == LiveChannelsLayout.tabs
          ? '在频道卡片上点右下角星标即可收藏'
          : '在频道行右侧点星标即可收藏';
    }
    return '换个分组或清空搜索词试试';
  }

  Widget _emptyState(AppPalette palette) => Center(
    key: const ValueKey('live-workspace-empty'),
    child: SingleChildScrollView(
      primary: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.tv_off_outlined, size: 42, color: palette.textDim),
          const SizedBox(height: 12),
          Text(
            _busy && _channels.isEmpty ? '正在加载直播频道' : _emptyTitle(),
            textAlign: TextAlign.center,
            style: TextStyle(color: palette.textBody),
          ),
          const SizedBox(height: 6),
          if (!_busy || _channels.isNotEmpty)
            Text(
              _emptyHint(),
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.textSub, fontSize: AppType.body),
            ),
          if (!_busy && _channels.isEmpty && widget.repository != null) ...[
            const SizedBox(height: 14),
            FocusOutline(
              radius: AppRadii.pill,
              child: FilledButton.icon(
                key: const ValueKey('live-empty-import'),
                onPressed: _selectedSource?.serviceEnabled == false ? _localScripts : _import,
                icon: Icon(_selectedSource?.serviceEnabled == false ? Icons.code_rounded : Icons.playlist_add_rounded, size: 18),
                label: Text(_selectedSource?.serviceEnabled == false ? '管理本地服务' : '导入直播源'),
              ),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _sourcePicker() => SizedBox(
    height: 36,
    child: LiveSourceFilter(
      sources: _catalog.sources,
      selectedId: _sourceId,
      channelCount: _channels.length,
      onChanged: (id) => setState(() {
        _autoPreviewPending = false;
        _selectSource(id);
      }),
      enabled: !_busy,
    ),
  );

  Widget _channelSearch(AppPalette p) {
    final glass = context.isGlass;
    OutlineInputBorder border(Color color, {bool focused = false}) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(glass ? AppRadii.pill : AppRadii.sm),
      borderSide: BorderSide(color: color, width: glass && focused ? 2 : 1),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: glass ? 40 : 36),
      child: TextField(
        key: const ValueKey('live-workspace-search'),
        controller: _search,
        style: TextStyle(color: p.t1, fontSize: AppType.label, height: 1.35),
        onChanged: (value) => setState(() => _keyword = value.trim()),
        decoration: InputDecoration(
          hintText: '搜索频道或台号',
          hintStyle: TextStyle(color: p.t3),
          prefixIcon: Icon(Icons.search_rounded, color: p.t3, size: 17),
          prefixIconConstraints: const BoxConstraints(minWidth: 36),
          suffixIconConstraints: const BoxConstraints(minWidth: 28),
          suffixIcon: _keyword.isEmpty
              ? null
              : _LiveIconButton(
                  tooltip: '清除搜索',
                  icon: Icons.close_rounded,
                  size: 32,
                  onPressed: () {
                    _search.clear();
                    setState(() => _keyword = '');
                  },
                ),
          contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
          isDense: true,
          filled: true,
          fillColor: glass ? GlassTokens.wash(context) : p.s2,
          enabledBorder: border(glass ? p.line : p.ctl),
          focusedBorder: border(p.focus, focused: true),
        ),
      ),
    );
  }

  List<String> get _messages => [
    if (_actionError != null) _actionError!,
    ..._warnings,
    if (_actionNotice != null) _actionNotice!,
  ];

  Widget _messageBar(AppPalette palette) => Semantics(
    liveRegion: true,
    child: Tooltip(
      message: _messages.join('\n'),
      child: Text(
        _messages.take(2).join('\n'),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: _actionError != null
              ? palette.danger
              : (_warnings.isNotEmpty ? palette.warning : palette.success),
          fontSize: AppType.body,
        ),
      ),
    ),
  );

  Widget _groupTabsBar(AppPalette p, List<LiveGroupItem> groups) => SizedBox(
    key: const ValueKey('live-group-tabs'),
    height: 32,
    child: HorizontalScrollArea(
      controller: _groupTabs,
      child: SingleChildScrollView(
        controller: _groupTabs,
        primary: false,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        child: Row(
          children: [
            for (final (i, group) in groups.indexed) ...[
              if (i > 0) const SizedBox(width: AppSpacing.sm),
              FocusOutline(
                radius: AppRadii.pill,
                child: ChoiceChip(
                  key: ValueKey('live-group-${group.keyName}'),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (group.value == _favoriteGroup) ...[
                        Icon(
                          Icons.star_rounded,
                          size: 14,
                          color: _group == group.value ? p.ink : p.t2,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Text(group.label),
                      const SizedBox(width: 6),
                      Text(
                        '${group.count}',
                        style: TextStyle(
                          color: _group == group.value ? p.ink : p.t3,
                          fontSize: AppType.caption,
                          fontFeatures: AppType.numbers,
                        ),
                      ),
                    ],
                  ),
                  labelStyle: TextStyle(
                    color: _group == group.value ? p.ink : p.t2,
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w500,
                  ),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 0),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: const StadiumBorder(),
                  side: BorderSide(
                    color: _group == group.value
                        ? Color.lerp(p.wash, p.ink, .55)!
                        : p.lineStrong,
                  ),
                  backgroundColor: Colors.transparent,
                  selectedColor: p.wash,
                  selected: _group == group.value,
                  onSelected: (_) => setState(() => _group = group.value),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );

  Object _epgIdentity(Live channel) => (
    widget.epgRepository,
    _sourceId,
    channel.key,
    channel.epg,
    channel.epgName,
    channel.epgId,
  );

  Live? _channelInView(List<Live> filtered) =>
      filtered
          .where((channel) => channel.key == _selectedChannelKey)
          .firstOrNull ??
      filtered.firstOrNull;

  Widget _browser(
    AppPalette palette,
    List<LiveGroupItem> groups,
    List<Live> filtered,
    Map<Live, int> numbers, {
    required Live? selected,
    required bool stacked,
  }) {
    final previewKey = widget.preview == null ? null : widget.previewChannel?.key;
    final now = (widget.epgClock ?? DateTime.now)();
    final current = selected == null ? null : _currentProgram(selected, now)?.title;
    final toggle = widget.onToggleFavorite == null
        ? null
        : (Live channel) => unawaited(_toggleFavorite(channel));
    VoidCallback details(Live channel) => () => _jumpToDetails(channel);
    final empty = _emptyState(palette);
    final list = _layout == LiveChannelsLayout.prototype
        ? LivePrototypeChannelList(
            key: const ValueKey('live-channel-columns'),
            channels: filtered,
            selectedGroup: _group,
            selectedChannelKey: selected?.key,
            emptyState: empty,
            numberOf: (channel) => numbers[channel]!,
            currentProgramOf: (channel) => _currentProgram(channel, now)?.title,
            isFavorited: _isFavorited,
            onToggleFavorite: toggle,
            onPlay: _playFromBrowser,
            onSelect: _selectChannel,
            onDetails: stacked ? _jumpToDetails : null,
          )
        : _layout == LiveChannelsLayout.columns
        ? LiveChannelColumns(
            key: const ValueKey('live-channel-columns'),
            groups: groups,
            selectedGroup: _group,
            onSelectGroup: (group) => setState(() => _group = group),
            channels: filtered,
            emptyState: empty,
            onPlay: _playFromBrowser,
            isFavorited: _isFavorited,
            onToggleFavorite: toggle,
            numberOf: (channel) => numbers[channel]!,
            epgAction: details,
            workspace: true,
            selectedChannelKey: selected?.key,
            previewChannelKey: previewKey,
            currentProgram: current,
            onSelectChannel: _selectChannel,
          )
        : filtered.isEmpty
        ? empty
        : GridView.builder(
            primary: false,
            key: ValueKey('live-channel-grid:${_group ?? ''}'),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 340,
              mainAxisExtent: 132,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            itemCount: filtered.length,
            itemBuilder: (_, index) {
              final channel = filtered[index];
              final chosen = selected?.key == channel.key;
              return _LiveChannelCard(
                key: ValueKey(channel.key),
                channel: channel,
                onPlay: () => _playFromBrowser(channel),
                onSelect: () => _selectChannel(channel),
                selected: chosen,
                previewing: previewKey == channel.key,
                currentProgram: chosen ? current : null,
                favorited: _isFavorited(channel),
                onToggleFavorite: toggle == null ? null : () => toggle(channel),
                onDetails: details(channel),
              );
            },
          );
    return KeyedSubtree(
      key: const ValueKey('live-workspace-channels'),
      child: KeyedSubtree(key: ValueKey(_sourceId), child: list),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final groups = _groups;
    final keyword = _keyword.toLowerCase();
    final numbers = <Live, int>{
      for (final (i, channel) in _channels.where(_matchesGroup).indexed)
        if (_matchesKeyword(channel, keyword, i + 1)) channel: i + 1,
    };
    final groupItems = _groupItems(groups, keyword);
    return _buildWorkspace(palette, groupItems, numbers);
  }
}

class _LiveChannelCard extends StatefulWidget {
  final Live channel;
  final VoidCallback onPlay;
  final VoidCallback onDetails;
  final VoidCallback onSelect;
  final bool selected;
  final bool previewing;
  final String? currentProgram;

  /// 已收藏态（§33）。收藏键用 [Live.key]。
  final bool favorited;

  /// 为 null 时不展示收藏入口（例如收藏夹内部复用该卡片时不需要再收藏）。
  final VoidCallback? onToggleFavorite;

  const _LiveChannelCard({
    super.key,
    required this.channel,
    required this.onPlay,
    required this.onDetails,
    required this.onSelect,
    required this.selected,
    required this.previewing,
    required this.favorited,
    this.onToggleFavorite,
    this.currentProgram,
  });

  @override
  State<_LiveChannelCard> createState() => _LiveChannelCardState();
}

class _LiveChannelCardState extends State<_LiveChannelCard> {
  bool _isHovered = false;

  /// hover 节奏（D2：进 200 / 出 140）。
  Duration get _hoverMotion => _isHovered ? AppMotion.enter : AppMotion.exit;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final channel = widget.channel;
    return Semantics(
      selected: widget.selected,
      child: FocusRing(
        onTap: widget.onSelect,
        borderRadius: const BorderRadius.all(Radius.circular(AppRadii.md)),
        child: MouseRegion(
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() => _isHovered = false),
          cursor: SystemMouseCursors.click,
          child: AnimatedScale(
            // 与海报卡同一「轻放大」范式；频道卡更宽（340 + 10 格距），
            // 取 1.02（1.035 时相邻卡会侵出约 1.9px 造成重叠）。
            scale: _isHovered ? 1.02 : 1.0,
            duration: _hoverMotion,
            curve: AppMotion.ease,
            child: AnimatedContainer(
              duration: _hoverMotion,
              curve: AppMotion.ease,
              decoration: BoxDecoration(
                color: widget.selected
                    ? palette.wash
                    : (_isHovered ? palette.s3 : palette.card),
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: _isHovered || widget.selected
                      ? palette.ink
                      : palette.line,
                  width: _isHovered ? 1.5 : 1.0,
                ),
                boxShadow: _isHovered
                    ? [
                        BoxShadow(
                          color: palette.accentInk.withValues(alpha: 0.16),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              clipBehavior: Clip.antiAlias,
              child: Material(
                color: Colors.transparent,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: widget.onSelect,
                          onDoubleTap: widget.onPlay,
                          canRequestFocus: false,
                          hoverColor: Colors.transparent,
                          child: Row(
                            children: [
                              SizedBox(
                                width: 42,
                                height: 42,
                                child: LiveChannelLogo(channel: channel),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      channel.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: palette.textTitle,
                                        fontSize: AppType.title,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      widget.currentProgram == null
                                          ? channel.groupName
                                          : '正在播出 · ${widget.currentProgram}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: widget.currentProgram == null
                                            ? palette.t3
                                            : palette.danger,
                                        fontSize: AppType.body,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          // 热标与 EPG「正在播出」共用同一组件（B6）。
                          if (widget.previewing)
                            const LiveIndicator(label: 'LIVE'),
                          const Spacer(),
                          if (widget.onToggleFavorite != null)
                            FocusOutline(
                              radius: AppRadii.pill,
                              child: IconButton(
                                tooltip: widget.favorited ? '取消收藏' : '收藏频道',
                                key: ValueKey('live-fav-${channel.key}'),
                                onPressed: widget.onToggleFavorite,
                                icon: Icon(
                                  widget.favorited
                                      ? Icons.star_rounded
                                      : Icons.star_border_rounded,
                                  size: 20,
                                ),
                                color: widget.favorited
                                    ? palette.warning
                                    : palette.textSub,
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                ),
                                padding: EdgeInsets.zero,
                              ),
                            ),
                          FocusOutline(
                            radius: AppRadii.pill,
                            child: IconButton(
                              tooltip: '查看 ${channel.name} 的预览与节目单',
                              key: ValueKey(
                                'live-channel-details-${channel.key}',
                              ),
                              onPressed: widget.onDetails,
                              icon: Icon(
                                Icons.event_note_rounded,
                                size: 18,
                                color: palette.t2,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
