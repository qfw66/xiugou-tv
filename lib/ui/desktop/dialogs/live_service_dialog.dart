import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/live/live_repository.dart';
import '../../../core/live/live_source.dart';
import '../../../core/live/live_text_loader.dart';
import '../../../core/live/local_live_services.dart';
import '../../theme/app_palette.dart';
import '../components/curtain_button.dart';
import 'app_dialog.dart';
import 'escape_closable.dart';

Future<LiveSource?> showLiveServiceDialog({
  required BuildContext context,
  required LiveRepository repository,
  String? initialPath,
  String? sourceName,
}) => showAppDialog<LiveSource>(
  context: context,
  barrierDismissible: false,
  builder: (_) => LiveServiceDialog(
    repository: repository,
    initialPath: initialPath,
    sourceName: sourceName,
  ),
);

class LiveServiceDialog extends StatefulWidget {
  final LiveRepository repository;
  final String? initialPath, sourceName;
  const LiveServiceDialog({
    super.key,
    required this.repository,
    this.initialPath,
    this.sourceName,
  });

  @override
  State<LiveServiceDialog> createState() => _LiveServiceDialogState();
}

class _LiveServiceDialogState extends State<LiveServiceDialog> {
  late final _location = TextEditingController(text: widget.initialPath);
  final _route = TextEditingController(text: '/live.m3u');
  late final _name = TextEditingController(text: widget.sourceName);
  final _port = TextEditingController(text: '${LiveServiceConfig.defaultPort}');
  final _hours = TextEditingController(text: '24');
  final _code = TextEditingController();
  final _ua = TextEditingController();
  final _proxy = TextEditingController();
  final _arguments = TextEditingController();
  final _environment = TextEditingController();
  LiveServiceCodeSource _source = LiveServiceCodeSource.remote;
  String _language = 'js';
  bool _enabled = false, _shareLan = false, _restart = false;
  PreparedLiveService? _preview;
  LiveSource? _deployed;
  String? _error, _notice;
  bool _busy = false;
  bool _trusted = false;
  bool _serveOutput = false;
  bool _showCode = false;
  late final StreamSubscription<void> _changes;

  @override
  void initState() {
    super.initState();
    if (widget.initialPath case final path?) {
      _source = PreparedLiveService.isLocalScriptPath(path)
          ? LiveServiceCodeSource.local
          : LiveServiceCodeSource.remote;
    }
    for (final controller in [
      _name,
      _port,
      _hours,
      _route,
      _ua,
      _proxy,
      _arguments,
      _environment,
    ]) {
      controller.addListener(_untrust);
    }
    _changes = widget.repository.sourceChanges.listen((_) {
      if (mounted) setState(() {});
    });
    unawaited(
      _run(() async {
        await widget.repository.loadLocalServices();
        final path = widget.initialPath;
        if (mounted && path != null) await _read(path, inferLanguage: true);
      }),
    );
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    _location.dispose();
    _route.dispose();
    for (final controller in [
      _name,
      _port,
      _hours,
      _code,
      _ua,
      _proxy,
      _arguments,
      _environment,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _untrust() {
    if (mounted && _trusted) setState(() => _trusted = false);
  }

  LiveServiceConfig _configuration() {
    final hours = int.tryParse(_hours.text.trim());
    if (hours == null) throw const FormatException('自动更新小时须为整数，0 表示关闭');
    return LiveServiceConfig(
      source: _source,
      location: _source == LiveServiceCodeSource.inline
          ? ''
          : _location.text.trim(),
      updateHours: hours,
      shareLan: _shareLan,
      restartOnExit: _restart,
      userAgent: _ua.text.trim(),
      proxy: _proxy.text.trim(),
      arguments: LiveServiceConfig.parseArguments(_arguments.text),
      environment: LiveServiceConfig.parseEnvironment(_environment.text),
      phpMode: _serveOutput
          ? LiveServicePhpMode.cli
          : LiveServicePhpMode.router,
    );
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await work();
    } catch (e) {
      if (mounted) setState(() => _error = liveErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _read(String path, {bool inferLanguage = false}) async {
    final config = _configuration();
    final prepared = _source == LiveServiceCodeSource.inline
        ? PreparedLiveService.inline(_code.text, extension: _language)
        : await PreparedLiveService.read(
            path,
            extension: inferLanguage
                ? null
                : (_language == 'js'
                      ? (path.toLowerCase().endsWith('.mjs')
                            ? 'mjs'
                            : path.toLowerCase().endsWith('.cjs')
                            ? 'cjs'
                            : 'js')
                      : _language),
            userAgent: config.userAgent,
            proxy: config.proxy,
          );
    if (!mounted) return;
    final existing = widget.repository.sources
        .where((source) => source.service?.digest == prepared.digest)
        .firstOrNull
        ?.service;
    setState(() {
      _preview = prepared;
      _language = const {'py', 'php'}.contains(prepared.extension)
          ? prepared.extension
          : 'js';
      if (_name.text.trim().isEmpty) _name.text = prepared.name;
      if (existing != null) _port.text = '${existing.port}';
      _route.text = existing?.route ?? '/live.m3u';
      _serveOutput =
          prepared.canServeOutput && (existing?.servesOutput ?? true);
      _trusted = false;
      _showCode = false;
      _notice = '已读取脚本，请核对配置并授权部署；默认保存后保持停用。';
    });
  }

  Future<void> _selectFile() => _run(() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: '直播脚本',
          extensions: ['js', 'mjs', 'cjs', 'py', 'php'],
        ),
      ],
    );
    if (!mounted || file == null) return;
    _location.text = file.path;
    _source = LiveServiceCodeSource.local;
    await _read(file.path, inferLanguage: true);
  });

  Widget _serviceRow(LiveSource source) {
    final repository = widget.repository;
    final spec = source.service!;
    final enabled = repository.isServiceEnabled(source);
    final running = repository.isServiceRunning(source);
    final endpoint = spec.endpoint.toString();
    final kind = switch (spec.mode) {
      LiveServiceMode.nano => 'nanoTV · BK 线路',
      LiveServiceMode.stdout => '输出清单',
      LiveServiceMode.standalone => '自带 HTTP 服务',
    };
    final status = running ? '运行中' : (enabled ? '已启用 · 未运行' : '已停用或未授权');
    return Padding(
      key: ValueKey(source.id),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(source.name, style: Theme.of(context).textTheme.titleSmall),
          Text('$kind · $status'),
          Text('端口 ${spec.port} · ${spec.shareLan ? '局域网共享' : '仅本机'}'),
          if (repository.serviceError(source) case final message?)
            Text(
              message,
              style: TextStyle(color: AppPalette.of(context).danger),
            ),
          if (running) SelectableText(endpoint),
          Wrap(
            spacing: 6,
            children: [
              if (!running)
                TextButton.icon(
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(enabled ? '重试启动' : '启动服务'),
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          await repository.setServiceEnabled(source, true);
                          if (mounted) {
                            setState(() => _notice = '已启动：${source.name}');
                          }
                        }),
                ),
              if (enabled)
                TextButton.icon(
                  icon: const Icon(Icons.stop_rounded),
                  label: const Text('停止并停用'),
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          await repository.setServiceEnabled(source, false);
                          if (mounted) {
                            setState(() => _notice = '已停用：${source.name}');
                          }
                        }),
                ),
              if (enabled &&
                  spec.config != null &&
                  spec.config!.source != LiveServiceCodeSource.inline)
                TextButton.icon(
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('更新代码'),
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          await repository.updateService(source);
                          if (mounted) setState(() => _notice = '代码已检查');
                        }),
                ),
              if (running && spec.shareLan)
                TextButton.icon(
                  icon: const Icon(Icons.lan_outlined),
                  label: const Text('复制局域网订阅'),
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          final networks = await NetworkInterface.list(
                            type: InternetAddressType.IPv4,
                          );
                          final addresses = networks
                              .expand((n) => n.addresses)
                              .where((a) => !a.isLoopback);
                          if (addresses.isEmpty) {
                            throw const FormatException('未找到局域网 IPv4 地址');
                          }
                          await Clipboard.setData(
                            ClipboardData(
                              text: spec.endpoint
                                  .replace(host: addresses.first.address)
                                  .toString(),
                            ),
                          );
                          if (mounted) setState(() => _notice = '已复制局域网订阅地址');
                        }),
                ),
              if (running)
                TextButton.icon(
                  icon: const Icon(Icons.link_rounded),
                  label: const Text('复制订阅'),
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          await Clipboard.setData(
                            ClipboardData(text: endpoint),
                          );
                          if (mounted) setState(() => _notice = '已复制本机订阅地址');
                        }),
                ),
              TextButton.icon(
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('移除'),
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        final confirmed = await confirmCurtainAction(
                          context: context,
                          title: '移除脚本服务',
                          message: '将停止此服务并撤销本机授权：${source.name}',
                          confirmLabel: '移除',
                          destructive: true,
                        );
                        if (confirmed && mounted) {
                          await repository.removeSource(
                            source.id,
                            expected: source,
                          );
                        }
                      }),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _contract(PreparedLiveService preview) => Text(switch (preview.mode) {
    LiveServiceMode.nano =>
      'nanoTV API 3 / SDK 2.2。当前仅开放 BK 线路；'
          'auto、device 和账号登录尚未接入。',
    _ when _serveOutput =>
      '10 秒内输出 UTF-8 M3U / TXT 频道清单并正常退出。'
          '使用绝对网络媒体地址；订阅按共享开关在本机或局域网提供。',
    _ when preview.extension == 'php' =>
      'PHP 内置 HTTP 路由模式：每次请求执行脚本并返回频道清单。'
          'T3 BaseSpider、T4 远端接口和 CMS 请从影视配置导入。',
    _ =>
      '在 HOST:PORT 的 LIVE_PLAYLIST_PATH 路径返回 UTF-8 M3U / TXT。'
          '关闭共享时必须监听 127.0.0.1，开启时必须监听 0.0.0.0。',
  });

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final services = widget.repository.sources.where((s) => s.service != null);
    return EscapeClosable(
      child: PopScope(
        canPop: !_busy,
        child: CurtainDialog(
          title: '直播脚本服务',
          width: 680,
          onClose: _busy ? null : () => Navigator.of(context).pop(_deployed),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CurtainDialogField(
                label: '服务名称',
                controller: _name,
                enabled: !_busy,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: CurtainDialogField(
                      label: '自定义端口',
                      controller: _port,
                      enabled: !_busy,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: CurtainDialogField(
                      label: '自动更新（小时，0 关闭）',
                      controller: _hours,
                      enabled: !_busy,
                      helper: _source == LiveServiceCodeSource.inline
                          ? '直接填写的代码不自动更新'
                          : '默认每 24 小时检查代码',
                    ),
                  ),
                ],
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('启用服务'),
                subtitle: const Text('默认关闭；先保存到直播服务，显式启用后才执行脚本并加载频道'),
                value: _enabled,
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                        _enabled = v ?? false;
                        _trusted = false;
                      }),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('局域网共享'),
                subtitle: const Text('默认关闭；开启后同一网络的设备可访问服务'),
                value: _shareLan,
                onChanged: _busy
                    ? null
                    : (v) => setState(() {
                        _shareLan = v ?? false;
                        _trusted = false;
                      }),
              ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('高级选项'),
                children: [
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('进程退出自动重启'),
                    subtitle: const Text('停止并停用后不会重启；输出清单正常退出不重复运行'),
                    value: _restart,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() {
                            _restart = v ?? false;
                            _trusted = false;
                          }),
                  ),
                  CurtainDialogField(
                    label: '拉取 UA',
                    controller: _ua,
                    enabled: !_busy && preview == null,
                  ),
                  const SizedBox(height: 12),
                  CurtainDialogField(
                    label: '拉取代理',
                    controller: _proxy,
                    enabled: !_busy && preview == null,
                    hint: 'http://127.0.0.1:7890',
                    helper: '留空直连；仅用于下载代码',
                  ),
                  const SizedBox(height: 12),
                  CurtainDialogField(
                    label: '附加启动参数',
                    controller: _arguments,
                    enabled: !_busy,
                    hint: '--name "a b"',
                    helper: '空格分隔参数，引号保留空格；也支持 JSON 数组',
                    minLines: 1,
                    maxLines: 3,
                  ),
                  const SizedBox(height: 12),
                  CurtainDialogField(
                    label: '环境变量（每行 k=v）',
                    controller: _environment,
                    enabled: !_busy,
                    minLines: 3,
                    maxLines: 6,
                    helper: '仅注入子进程；Python 使用 os.environ["变量名"] 读取。值保存在本机配置中。',
                  ),
                ],
              ),
              if (preview == null) ...[
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'js', label: Text('JavaScript')),
                    ButtonSegment(value: 'py', label: Text('Python')),
                    ButtonSegment(value: 'php', label: Text('PHP')),
                  ],
                  selected: {_language},
                  onSelectionChanged: _busy
                      ? null
                      : (v) => setState(() => _language = v.single),
                ),
                const SizedBox(height: 12),
                SegmentedButton<LiveServiceCodeSource>(
                  segments: const [
                    ButtonSegment(
                      value: LiveServiceCodeSource.remote,
                      label: Text('远程'),
                    ),
                    ButtonSegment(
                      value: LiveServiceCodeSource.local,
                      label: Text('本地'),
                    ),
                    ButtonSegment(
                      value: LiveServiceCodeSource.inline,
                      label: Text('直接填写'),
                    ),
                  ],
                  selected: {_source},
                  onSelectionChanged: _busy
                      ? null
                      : (v) => setState(() => _source = v.single),
                ),
                const SizedBox(height: 12),
                if (_source == LiveServiceCodeSource.local)
                  CurtainButton(
                    label: '选择本地 JS / Python / PHP 文件',
                    icon: Icons.folder_open_rounded,
                    variant: CurtainButtonVariant.secondary,
                    onPressed: _busy ? null : _selectFile,
                  ),
                if (_source == LiveServiceCodeSource.inline)
                  CurtainDialogField(
                    label: '脚本代码',
                    controller: _code,
                    enabled: !_busy,
                    minLines: 6,
                    maxLines: 12,
                  )
                else
                  CurtainDialogField(
                    label: _source == LiveServiceCodeSource.remote
                        ? '脚本 URL（HTTP / HTTPS）'
                        : '本地脚本文件',
                    controller: _location,
                    enabled: !_busy,
                  ),
                const SizedBox(height: 12),
                for (final source in services) ...[
                  const Divider(height: 1),
                  _serviceRow(source),
                ],
              ] else ...[
                SelectableText(preview.origin),
                SelectableText('SHA-256  ${preview.digest}'),
                const SizedBox(height: 12),
                if (preview.canServeOutput) ...[
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: true, label: Text('输出清单')),
                      ButtonSegment(value: false, label: Text('自带 HTTP 服务')),
                    ],
                    selected: {_serveOutput},
                    onSelectionChanged: _busy
                        ? null
                        : (value) => setState(() {
                            if (_serveOutput == value.single) return;
                            _serveOutput = value.single;
                            _trusted = false;
                          }),
                  ),
                  const SizedBox(height: 12),
                ],
                CurtainDialogField(
                  label: '本机频道清单路径',
                  controller: _route,
                  enabled: !_busy,
                  hint: '/live.m3u',
                ),
                const SizedBox(height: 8),
                _contract(preview),
                const SizedBox(height: 8),
                Text(
                  _enabled
                      ? '部署后立即运行并加载频道。启用期间按配置自动更新代码。'
                      : '部署后写入直播服务，保持停用；不执行脚本、不加载频道、不自动更新。',
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.description_outlined),
                    label: Text(_showCode ? '收起脚本' : '查看待执行脚本'),
                    onPressed: _busy
                        ? null
                        : () => setState(() => _showCode = !_showCode),
                  ),
                ),
                if (_showCode)
                  SizedBox(
                    height: 160,
                    child: SingleChildScrollView(
                      primary: false,
                      child: SelectableText(
                        preview.text,
                        style: const TextStyle(fontFamily: 'monospace'),
                      ),
                    ),
                  ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('我信任此来源，并授权上述执行与自动更新配置'),
                  value: _trusted,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _trusted = value ?? false),
                ),
              ],
              if (_error case final message?)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: TextStyle(color: AppPalette.of(context).danger),
                  ),
                ),
              if (_notice case final message?)
                Semantics(liveRegion: true, child: Text(message)),
            ],
          ),
          actions: [
            CurtainButton(
              label: preview == null ? '关闭' : '返回',
              variant: CurtainButtonVariant.secondary,
              onPressed: _busy
                  ? null
                  : () {
                      if (preview == null) {
                        Navigator.of(context).pop(_deployed);
                      } else {
                        setState(() {
                          _preview = null;
                          _error = null;
                        });
                      }
                    },
            ),
            CurtainButton(
              label: preview == null
                  ? (_busy ? '正在读取脚本' : '读取脚本')
                  : (_enabled ? '授权部署并启用' : '授权并部署'),
              loading: _busy,
              onPressed: _busy || (preview != null && !_trusted)
                  ? null
                  : () => _run(() async {
                      if (preview == null) {
                        await _read(_location.text.trim());
                        return;
                      }
                      final port = int.tryParse(_port.text.trim());
                      if (port == null || port < 1024 || port > 65535) {
                        throw const FormatException('端口须为 1024–65535');
                      }
                      if (_name.text.trim().isEmpty) {
                        throw const FormatException('请填写服务名称');
                      }
                      final source = await widget.repository.deployService(
                        preview,
                        route: _route.text.trim(),
                        name: _name.text.trim(),
                        serveOutput: _serveOutput,
                        port: port,
                        config: _configuration(),
                        enabled: _enabled,
                      );
                      if (context.mounted) {
                        setState(() {
                          _preview = null;
                          _deployed = source;
                          _trusted = false;
                          _enabled = false;
                          _notice = widget.repository.isServiceEnabled(source)
                              ? '已部署并启用：${source.name}，本地订阅链接已加入直播源管理。'
                              : '已保存到直播服务：${source.name}。本地订阅链接已加入直播源管理，当前停用，可点击“启动服务”启用。';
                        });
                      }
                    }),
            ),
          ],
        ),
      ),
    );
  }
}
