import 'dart:async';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/api/models/vod_models.dart';
import '../../../core/api/netdisk_public_share.dart';
import '../../../core/config/models/vod_config.dart';
import '../../../core/api/search_cancel_token.dart';
import '../../../core/push/push_share_catalog.dart';
import '../catalog/vod_detail_dialog.dart' show EpisodeSelection;
import '../../../core/player/models/player_state.dart';
import '../../../core/push/push_input_resolver.dart';
import '../../../core/push/webdav_profile_store.dart';
import '../../../core/push/webdav_repository.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/liquid_glass.dart';
import 'webdav_browser_dialog.dart';
import 'app_dialog.dart';

/// 所有输入共享解析与播放入口；系统剪贴板只在用户点击时读取。
class PushStreamDialog extends StatefulWidget {
  final FutureOr<void> Function(MediaPlaySpec spec) onPlayPush;
  final List<Site> Function()? shareSites;
  final Future<VodDetail?> Function(Site, String, bool Function())?
  fetchShareDetail;
  final Future<VodPageResult> Function(Site, String, int, SearchCancelToken)?
  fetchShareFolder;
  final void Function(Site, VodItem, EpisodeSelection)? onPlayShare;
  final bool Function() Function()? shareStaleGuard;
  final String initialShare;
  final PushInputResolver? resolver;
  final Future<String?> Function()? readClipboard;
  final Future<List<String>> Function()? pickMediaFiles;
  final WebDavRepository? webDavRepository;
  final WebDavProfileStore? webDavProfileStore;

  const PushStreamDialog({
    super.key,
    required this.onPlayPush,
    this.shareSites,
    this.fetchShareDetail,
    this.fetchShareFolder,
    this.onPlayShare,
    this.shareStaleGuard,
    this.initialShare = '',
    this.resolver,
    this.readClipboard,
    this.pickMediaFiles,
    this.webDavRepository,
    this.webDavProfileStore,
  });

  @override
  State<PushStreamDialog> createState() => _PushStreamDialogState();
}

class _PushStreamDialogState extends State<PushStreamDialog> {
  final _url = TextEditingController();
  final _title = TextEditingController();
  late final PushInputResolver _resolver;
  bool _busy = false;
  bool _dragging = false;
  bool _closing = false;
  SearchCancelToken? _folderRequest;
  MediaPlaySpec? _webDavSelection;
  Completer<MediaPlaySpec?>? _webDavCompleter;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _resolver = widget.resolver ?? PushInputResolver();
    _url.text = widget.initialShare;
  }

  @override
  void dispose() {
    _folderRequest?.cancel();
    _url.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!mounted || _busy || _closing) return;
    setState(() {
      _busy = true;
      _dragging = false;
      _error = null;
      _notice = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted && !_closing) {
        setState(() => _error = pushErrorMessage(error));
      }
    } finally {
      if (mounted && !_closing) setState(() => _busy = false);
    }
  }

  Future<void> _playInput(String input) async {
    final source = input == _webDavSelection?.url ? _webDavSelection : null;
    final title = _title.text.trim();
    final share = source == null ? _resolver.selectedShare(input) : null;
    if (share != null) {
      await _playShare(share, title);
      return;
    }
    final spec = await _resolver.resolve(
      input,
      title: title.isEmpty ? source?.title : title,
      headers: source?.headers ?? const {},
      webDav: source != null,
    );
    if (!mounted || _closing) return;
    await widget.onPlayPush(spec);
    if (!mounted || _closing) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  Future<(PushShareCatalog, PushFileLocation)?> _chooseShareFile(
    Site site,
    NetdiskShareLink share,
    String title,
    bool Function() cancelled,
    void Function() check,
  ) async {
    final folders = <String>[share.url];
    final cache = <String, List<VodItem>>{};
    final load = widget.fetchShareFolder;
    final browse = site.api == 'csp_QuarkShare' && load != null;
    var showFolder = false;
    while (true) {
      var id = share.url;
      if (browse) {
        final folder = folders.last;
        final cards = cache[folder] ??= await pgShareFolder(
          share,
          (page) => load(site, folder, page, _folderRequest!),
          check,
        );
        check();
        final ancestors = folders.map(pgFolderKey).toSet();
        final items = cards
            .where((c) => !c.isFolder || !ancestors.contains(pgFolderKey(c.id)))
            .toList();
        if (items.isEmpty && folders.length == 1) throw PushShareFailure.empty;
        final index = items.length == 1 && !showFolder
            ? 0
            : await _chooseIndex(
                items.isEmpty ? '当前目录没有可播文件' : '选择分享目录或文件',
                _cardLabels(items),
                up: folders.length > 1,
              );
        if (index == null) return null;
        check();
        if (index < 0) {
          folders.removeLast();
          showFolder = true;
          continue;
        }
        final selected = items[index];
        if (selected.isFolder) {
          folders.add(selected.id);
          showFolder = false;
          continue;
        }
        id = selected.id;
      }
      final detail = await widget.fetchShareDetail!(site, id, cancelled);
      check();
      final catalog = PushShareCatalog.fromDetail(
        site,
        share,
        detail,
        title: title,
        detailId: id,
      );
      final files = catalog.files;
      if (files.length == 1) return (catalog, files.single);
      final index = await _chooseIndex('选择分享文件', [
        for (final f in files)
          catalog.detail.sources[f.line].episodes[f.index].name,
      ], up: browse && (folders.length > 1 || cache[folders.last]!.length > 1));
      if (index == null) return null;
      check();
      if (index >= 0) return (catalog, files[index]);
      showFolder = true;
    }
  }

  List<String> _cardLabels(List<VodItem> cards) {
    final counts = <String, int>{}, suffix = <String, int>{};
    for (final card in cards) {
      counts.update(card.name, (n) => n + 1, ifAbsent: () => 1);
    }
    return [
      for (final c in cards)
        counts[c.name] == 1
            ? c.name
            : '${c.name}（${suffix.update(c.name, (n) => n + 1, ifAbsent: () => 1)}）',
    ];
  }

  Future<int?> _chooseIndex(
    String title,
    List<String> labels, {
    required bool up,
  }) => _select(
    title,
    List.generate(labels.length, (i) => i),
    (i) => labels[i],
    backValue: up ? -1 : null,
  );

  Future<void> _playShare(NetdiskShareLink share, String title) async {
    final sites = (widget.shareSites?.call() ?? const <Site>[])
        .where((site) => supportsPushShare(site, share))
        .toList();
    if (sites.isEmpty ||
        widget.fetchShareDetail == null ||
        widget.onPlayShare == null) {
      throw FormatException('当前配置没有支持${share.provider}分享的推送站');
    }
    final stale = widget.shareStaleGuard?.call();
    bool cancelled() => !mounted || _closing || (stale?.call() ?? false);
    void check() {
      if (cancelled()) throw const FormatException('配置或站源已切换，请重新解析分享');
    }

    final site = sites.length == 1
        ? sites.single
        : await _select('选择推送站', sites, (s) => s.name);
    if (site == null) return;
    check();
    final (PushShareCatalog, PushFileLocation)? selected;
    try {
      _folderRequest = SearchCancelToken();
      selected = await _chooseShareFile(site, share, title, cancelled, check);
    } catch (error) {
      check();
      if (error is PushShareFailure) rethrow;
      throw PushShareFailure.fromMessage('$error') ??
          const FormatException('无法获取分享文件列表，请重试或更换推送站');
    }
    check();
    if (selected == null) return;
    final (catalog, file) = selected;
    final sources = catalog.detail.sources;
    final line = sources[file.line];
    _close();
    widget.onPlayShare!(
      site,
      catalog.detail.item,
      EpisodeSelection(
        episode: line.episodes[file.index],
        sourceName: line.name,
        episodes: line.episodes,
        index: file.index,
        sources: sources,
        sourceIndex: file.line,
      ),
    );
  }

  void _close() {
    _folderRequest?.cancel();
    _closing = true;
    _completeWebDav(null);
    Navigator.of(context).pop();
  }

  Future<String?> _choose(List<String> rawCandidates) async {
    final candidates = rawCandidates
        .where((value) => value.trim().isNotEmpty)
        .toSet()
        .toList();
    if (candidates.isEmpty) return null;
    if (candidates.length > 200) {
      throw const FormatException('一次最多选择 200 个候选，请缩小选择范围');
    }
    if (candidates.length == 1) return candidates.single;
    return _select('选择要播放的媒体', candidates, _candidateLabel);
  }

  Future<T?> _select<T>(
    String title,
    List<T> candidates,
    String Function(T) label, {
    T? backValue,
  }) {
    return showAppDialog<T>(
      context: context,
      builder: (dialogContext) => CurtainDialog(
        title: title,
        width: 588,
        scroll: false,
        body: SizedBox(
          height: 330,
          child: ListView.separated(
            itemCount: candidates.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, index) => ListTile(
              leading: Text('${index + 1}'),
              title: Text(
                label(candidates[index]),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => Navigator.of(dialogContext).pop(candidates[index]),
            ),
          ),
        ),
        actions: [
          if (backValue != null)
            TextButton.icon(
              onPressed: () => Navigator.of(dialogContext).pop(backValue),
              icon: const Icon(Icons.arrow_upward),
              label: const Text('返回上一级'),
            ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  Future<void> _chooseAndPlay(List<String> candidates) async {
    final selected = await _choose(candidates);
    if (!mounted || _closing || selected == null) return;
    _webDavSelection = null;
    _url.text = selected;
    await _playInput(selected);
  }

  Future<void> _fromClipboard() => _run(() async {
    final text = await (widget.readClipboard ?? _readClipboard)();
    if (!mounted || _closing) return;
    final candidates = _resolver.extractCandidates(text ?? '');
    if (candidates.isEmpty) {
      throw const FormatException('剪贴板中未找到媒体地址或文件路径');
    }
    final selected = await _choose(candidates);
    if (!mounted || _closing || selected == null) return;
    _webDavSelection = null;
    _url.text = selected;
    setState(() => _notice = '已识别地址，请确认后点击立即播放');
  });

  Future<void> _fromFiles() => _run(() async {
    final files = await (widget.pickMediaFiles ?? _pickFiles)();
    if (!mounted || _closing) return;
    await _chooseAndPlay(files);
  });

  Future<void> _fromWebDav() => _run(() async {
    final result = Completer<MediaPlaySpec?>();
    setState(() => _webDavCompleter = result);
    final spec = await result.future;
    if (!mounted || _closing || spec == null) return;
    _webDavSelection = spec;
    _url.text = spec.url;
    await _playInput(spec.url);
  });

  void _completeWebDav(MediaPlaySpec? spec) {
    final result = _webDavCompleter;
    if (result == null || result.isCompleted) return;
    setState(() => _webDavCompleter = null);
    result.complete(spec);
  }

  static Future<String?> _readClipboard() async =>
      (await Clipboard.getData(Clipboard.kTextPlain))?.text;

  static Future<List<String>> _pickFiles() async {
    final files = await openFiles(
      acceptedTypeGroups: [
        XTypeGroup(
          label: '视频与音频',
          extensions: PushInputResolver.mediaExtensions.toList(),
        ),
      ],
    );
    return files.map((file) => file.path).toList();
  }

  static String _candidateLabel(String value) {
    final uri = Uri.tryParse(value.split('|').first);
    if (uri != null && uri.hasAuthority) {
      return uri.replace(userInfo: '').toString().split(RegExp(r'[?#]')).first;
    }
    return value;
  }

  @override
  Widget build(BuildContext context) {
    if (_webDavCompleter != null) {
      return WebDavBrowserDialog(
        repository: widget.webDavRepository,
        profileStore: widget.webDavProfileStore,
        embedded: true,
        onSelected: _completeWebDav,
        onClose: () => _completeWebDav(null),
      );
    }
    final palette = AppPalette.of(context);
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _closing = true;
          _folderRequest?.cancel();
          final result = _webDavCompleter;
          _webDavCompleter = null;
          if (result != null && !result.isCompleted) result.complete(null);
        }
      },
      child: CurtainDialogSurface(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: context.isGlass ? 540 : 680),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.send_rounded,
                      color: palette.accentInk,
                      size: 26,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '链接推送与直接播放',
                            style: TextStyle(
                              fontSize: context.isGlass ? 21 : AppType.h2,
                              fontWeight: FontWeight.bold,
                              color: palette.textTitle,
                            ),
                          ),
                          Text(
                            '媒体直链 · 网盘分享 · 本地文件 · WebDAV · SMB',
                            style: TextStyle(
                              fontSize: AppType.body,
                              color: palette.textSub,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭推送',
                      onPressed: _close,
                      icon: Icon(Icons.close_rounded, color: palette.textSub),
                    ),
                  ],
                ),
                SizedBox(height: context.isGlass ? 25 : 18),
                TextField(
                  controller: _title,
                  enabled: !_busy,
                  style: TextStyle(
                    color: palette.textMain,
                    fontSize: AppType.label,
                  ),
                  decoration: _decoration('视频标题 (可选)'),
                ),
                SizedBox(height: context.isGlass ? 24 : 12),
                TextField(
                  controller: _url,
                  enabled: !_busy,
                  minLines: context.isGlass ? 4 : 2,
                  maxLines: 4,
                  style: TextStyle(
                    color: palette.textMain,
                    fontSize: AppType.label,
                  ),
                  decoration: _decoration(
                    '媒体地址或文件路径',
                    hint: r'https://example.com/movie.mp4 或 C:\视频\电影.mkv',
                  ),
                  onChanged: (_) => setState(() {
                    _webDavSelection = null;
                    _error = null;
                    _notice = null;
                  }),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _fromClipboard,
                      icon: const Icon(Icons.content_paste_rounded, size: 17),
                      label: const Text('识别剪贴板'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _fromFiles,
                      icon: const Icon(Icons.folder_open_rounded, size: 17),
                      label: const Text('选择媒体文件'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _fromWebDav,
                      icon: const Icon(Icons.cloud_rounded, size: 17),
                      label: const Text('浏览 WebDAV'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                DropTarget(
                  enable:
                      !_busy &&
                      !_closing &&
                      (ModalRoute.of(context)?.isCurrent ?? true),
                  onDragEntered: (_) {
                    if (!_busy && !_dragging) {
                      setState(() => _dragging = true);
                    }
                  },
                  onDragExited: (_) {
                    if (_dragging && mounted) {
                      setState(() => _dragging = false);
                    }
                  },
                  onDragDone: (details) => _run(
                    () => _chooseAndPlay(
                      details.files.map((file) => file.path).toList(),
                    ),
                  ),
                  child: Container(
                    key: const ValueKey('push-drop-zone'),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 18,
                    ),
                    decoration: BoxDecoration(
                      color: _dragging
                          ? palette.accentInk.withValues(alpha: 0.18)
                          : palette.raised,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(
                        color: _dragging
                            ? palette.danger
                            : palette.borderStrong,
                      ),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          Icons.file_download_rounded,
                          color: _dragging ? palette.danger : palette.textSub,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '将媒体文件拖到这里即可播放',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: palette.textBody,
                            fontSize: AppType.label,
                          ),
                        ),
                        Text(
                          '多个文件会先选择，不会自动加入播放队列',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: palette.textDim,
                            fontSize: AppType.caption,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  r'SMB：先在 Windows 中登录共享，再选择映射盘文件或输入 \\服务器\共享\文件。',
                  style: TextStyle(
                    color: palette.textSub,
                    fontSize: AppType.body,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _error ?? _notice ?? '网盘分享通过配置中的推送站播放，进度保存在点播历史中。',
                  style: TextStyle(
                    color: _error != null
                        ? palette.danger
                        : _notice != null
                        ? palette.accentInk
                        : palette.textSub,
                    fontSize: AppType.body,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 2,
                  child: _busy ? const LinearProgressIndicator() : null,
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(onPressed: _close, child: const Text('取消')),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.accent,
                      ),
                      onPressed: _busy
                          ? null
                          : () => _run(() => _playInput(_url.text)),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('立即播放'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _decoration(String label, {String? hint}) {
    final palette = AppPalette.of(context);
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: TextStyle(color: palette.textSub, fontSize: AppType.body),
      hintStyle: TextStyle(color: palette.textDim, fontSize: AppType.body),
      filled: true,
      floatingLabelBehavior: context.isGlass ? FloatingLabelBehavior.always : null,
      fillColor: context.isGlass ? GlassTokens.wash(context) : palette.raised,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
    );
  }
}
