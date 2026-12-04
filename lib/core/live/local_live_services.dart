import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../net/http_client_factory.dart';
import 'live_service_job.dart';
import 'live_service_listener.dart';
import 'live_service_runtime.dart';
import 'live_text_loader.dart';
import 'live_service_config.dart';
import 'live_service_lan_proxy.dart';
export 'live_service_config.dart';

const _scriptLimit = 2 * 1024 * 1024;
const _playlistLimit = 5 * 1024 * 1024;
const _scriptExtensions = {'.js', '.cjs', '.mjs', '.py', '.php'};
final _digestPattern = RegExp(r'^[a-f0-9]{64}$');

enum LiveServiceMode { standalone, nano, stdout }

/// 用户确认的内容摘要、宿主和取源策略。旧记录保持固定版本语义。
class LiveServiceSpec {
  final String digest, extension, route;
  final int port;
  final LiveServiceMode mode;
  final LiveServiceConfig? config;
  final String? identity;
  const LiveServiceSpec._(
    this.digest,
    this.extension,
    this.route,
    this.port, {
    this.mode = LiveServiceMode.standalone,
    this.config,
    this.identity,
  });

  String get sourceId => 'service-${identity ?? digest}';
  bool get shareLan => config?.shareLan ?? false;
  String get bindHost => shareLan ? '0.0.0.0' : '127.0.0.1';
  bool get isNano => mode == LiveServiceMode.nano;
  bool get servesOutput => mode == LiveServiceMode.stdout;
  Map<String, String> get query => isNano ? const {'source': 'bk'} : const {};

  static bool ownsSourceId(String? id) =>
      id != null &&
      id.startsWith('service-') &&
      _digestPattern.hasMatch(id.substring('service-'.length));

  Uri get endpoint =>
      Uri(scheme: 'http', host: '127.0.0.1', port: port, path: route);

  static String validateRoute(String route) {
    if (!RegExp(r'^/(?!/)[a-zA-Z0-9_./-]{0,190}$').hasMatch(route) ||
        route.split('/').contains('..')) {
      throw const FormatException('请输入以 / 开头的本机订阅路径');
    }
    return route;
  }

  static LiveServiceSpec? read(Object? json) {
    if (json is! Map) return null;
    final hash = json['sha256'],
        ext = json['ext'],
        route = json['route'],
        port = json['port'];
    final version = json['version'] ?? 1;
    final mode = switch (json['mode'] ?? 'standalone') {
      'standalone' => LiveServiceMode.standalone,
      'nano' => LiveServiceMode.nano,
      'stdout' => LiveServiceMode.stdout,
      _ => null,
    };
    final query = json['query'];
    final config = LiveServiceConfig.read(json['config']);
    final identity = json['identity'];
    if (version is! int ||
        (version < 1 || version > 4) ||
        mode == null ||
        (version < 4 && (version == 3) != (mode == LiveServiceMode.stdout)) ||
        (version == 4 &&
            (config == null ||
                identity is! String ||
                !_digestPattern.hasMatch(identity))) ||
        (version == 1 &&
            (mode != LiveServiceMode.standalone || query != null)) ||
        hash is! String ||
        !_digestPattern.hasMatch(hash) ||
        (ext is! String ||
            !const {'js', 'cjs', 'mjs', 'py', 'php'}.contains(ext)) ||
        (ext == 'php' && version != 4) ||
        route is! String ||
        port is! int ||
        port < 1024 ||
        port > 65535) {
      return null;
    }
    if (mode == LiveServiceMode.nano) {
      if (!const {'js', 'cjs', 'mjs'}.contains(ext) ||
          query is! Map ||
          query.length != 1 ||
          query['source'] != 'bk' ||
          route.startsWith('/_nano_')) {
        return null;
      }
    } else if (query != null && (query is! Map || query.isNotEmpty)) {
      return null;
    }
    try {
      return LiveServiceSpec._(
        hash,
        ext,
        validateRoute(route),
        port,
        mode: mode,
        config: version == 4 ? config : null,
        identity: version == 4 ? identity as String : null,
      );
    } on FormatException {
      return null;
    }
  }

  Map<String, Object> toJson() => {
    'version': config != null ? 4 : (servesOutput ? 3 : 2),
    if (config != null) 'config': config!.toJson(),
    if (config != null) 'identity': identity ?? digest,
    'sha256': digest,
    'ext': extension,
    'route': route,
    'port': port,
    'mode': mode.name,
    if (isNano) 'query': query,
  };

  @override
  bool operator ==(Object other) =>
      other is LiveServiceSpec &&
      digest == other.digest &&
      extension == other.extension &&
      route == other.route &&
      port == other.port &&
      mode == other.mode &&
      config == other.config &&
      identity == other.identity;

  @override
  int get hashCode =>
      Object.hash(digest, extension, route, port, mode, config, identity);
}

LiveServiceMode _scriptMode(String text, String extension) {
  final markers = RegExp(
    r'/\*\s*nanoTV-declaration\b',
    caseSensitive: false,
  ).allMatches(text).toList();
  if (markers.isEmpty) return LiveServiceMode.standalone;
  if (!const {'js', 'cjs', 'mjs'}.contains(extension) || markers.length != 1) {
    throw const FormatException('nanoTV 声明必须属于单个 JavaScript 服务');
  }
  final header = RegExp(r'^\s*/\*\s*nanoTV-declaration\s+').firstMatch(text);
  if (header == null) {
    throw const FormatException('nanoTV 声明必须位于脚本开头');
  }
  final start = header.end;
  final end = text.indexOf('*/', start);
  if (end < 0 || end - start > 32768) {
    throw const FormatException('nanoTV 声明无效');
  }
  Object? value;
  try {
    value = jsonDecode(text.substring(start, end).trim());
  } on FormatException {
    throw const FormatException('nanoTV 声明不是有效 JSON');
  }
  if (value is! Map ||
      value['declarationVersion'] != 1 ||
      value['manifest'] is! Map ||
      value['requires'] is! Map ||
      value['manifest']['apiVersion'] is! int ||
      value['manifest']['apiVersion'] != 3 ||
      value['requires']['hostSDK'] != '2.2') {
    throw const FormatException(
      '当前支持 nanoTV API 3、hostSDK 2.2 的 JavaScript 服务',
    );
  }
  return LiveServiceMode.nano;
}

class PreparedLiveService {
  final String name, origin, extension, digest;
  final Uint8List _bytes;
  final LiveServiceMode mode;
  final bool isLocal;
  final String location;
  PreparedLiveService._(
    this.name,
    this.origin,
    this.extension,
    this._bytes,
    this.mode, {
    required this.isLocal,
    this.location = '',
  }) : digest = sha256.convert(_bytes).toString();

  String get text => utf8.decode(_bytes);

  bool get canServeOutput => mode == LiveServiceMode.standalone;

  static bool isLocalScriptPath(String path) =>
      p.isAbsolute(path) &&
      _scriptExtensions.contains(p.extension(path).toLowerCase());

  static bool isScriptLocation(String location) {
    if (isLocalScriptPath(location)) return true;
    final uri = Uri.tryParse(location);
    return uri != null &&
        const {'http', 'https'}.contains(uri.scheme) &&
        uri.host.isNotEmpty &&
        _scriptExtensions.contains(p.extension(uri.path).toLowerCase());
  }

  static Future<PreparedLiveService> read(
    String location, {
    String? extension,
    String userAgent = '',
    String proxy = '',
  }) async {
    final Uri uri;
    final isLocal = p.isAbsolute(location);
    if (isLocal) {
      if (Platform.isWindows &&
          (location.startsWith(r'\\') || location.startsWith('//'))) {
        throw const FormatException('请选择本机磁盘上的脚本，不支持网络共享路径');
      }
      uri = File(location).absolute.uri;
    } else {
      final remote = Uri.tryParse(location);
      if (remote == null ||
          !const {'https', 'http'}.contains(remote.scheme) ||
          remote.host.isEmpty ||
          remote.userInfo.isNotEmpty ||
          remote.hasFragment) {
        throw const FormatException('请选择本地脚本或输入 HTTP / HTTPS 脚本地址');
      }
      uri = remote;
    }
    final name = uri.pathSegments.lastOrNull ?? '';
    final ext = extension == null
        ? p.extension(name).toLowerCase()
        : '.$extension';
    if (!_scriptExtensions.contains(ext)) {
      throw const FormatException('支持单文件 JS、MJS、CJS、Python 和 PHP 服务');
    }
    Uint8List bytes;
    if (isLocal) {
      final file = File.fromUri(uri);
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const FormatException('请选择可读取的本地脚本文件');
      }
      bytes = await _bounded(file.openRead(), _scriptLimit);
    } else {
      final client = HttpClientFactory.createHttpClient(
        connectionTimeout: const Duration(seconds: 7),
        userAgent: userAgent.isEmpty ? null : userAgent,
        directOnly: proxy.isEmpty,
      );
      if (proxy.isNotEmpty) {
        final address = Uri.tryParse(proxy);
        if (address == null ||
            address.scheme != 'http' ||
            address.host.isEmpty ||
            !address.hasPort ||
            address.userInfo.isNotEmpty) {
          client.close(force: true);
          throw const FormatException('拉取代理须为 http://主机:端口');
        }
        client.findProxy = (_) => 'PROXY ${address.authority}';
      }
      try {
        bytes = await (() async {
          // GitHub's /raw/ links name files served by its dedicated raw host.
          // Keep the original location for authorization and future updates.
          final segments = uri.pathSegments;
          var target =
              uri.host.toLowerCase() == 'github.com' &&
                  !uri.hasPort &&
                  segments.length >= 5 &&
                  segments[2] == 'raw'
              ? uri.replace(
                  scheme: 'https',
                  host: 'raw.githubusercontent.com',
                  pathSegments: [...segments.take(2), ...segments.skip(3)],
                )
              : uri;
          for (var redirects = 0; ; redirects++) {
            final request = await client.getUrl(target);
            request.followRedirects = false;
            final response = await request.close();
            if (response.statusCode == 200) {
              return _bounded(response, _scriptLimit);
            }
            if (!const {
              301,
              302,
              303,
              307,
              308,
            }.contains(response.statusCode)) {
              throw FormatException('脚本下载返回 HTTP ${response.statusCode}');
            }
            if (redirects >= 5) {
              throw const FormatException('脚本下载跳转次数过多');
            }
            final location = response.headers.value(HttpHeaders.locationHeader);
            final next = location == null ? null : target.resolve(location);
            if (next == null ||
                !const {'http', 'https'}.contains(next.scheme) ||
                next.host.isEmpty ||
                next.userInfo.isNotEmpty ||
                next.hasFragment ||
                (target.scheme == 'https' && next.scheme != 'https')) {
              throw const FormatException('脚本下载跳转地址无效或不安全');
            }
            await _bounded(response, _scriptLimit);
            target = next;
          }
        })().timeout(const Duration(seconds: 15));
      } on TimeoutException {
        throw const FormatException('脚本下载超时');
      } on IOException {
        throw const FormatException('脚本下载失败，请检查地址与网络');
      } finally {
        client.close(force: true);
      }
    }
    return _prepare(
      name,
      isLocal ? uri.toFilePath() : '${uri.host}${uri.path}',
      ext.substring(1),
      bytes,
      isLocal: isLocal,
      location: location,
    );
  }

  static PreparedLiveService inline(String code, {required String extension}) =>
      _prepare(
        '自定义脚本.$extension',
        '直接填写',
        extension,
        Uint8List.fromList(utf8.encode(code)),
        isLocal: true,
      );

  static PreparedLiveService _prepare(
    String name,
    String origin,
    String extension,
    Uint8List bytes, {
    required bool isLocal,
    String location = '',
  }) {
    if (!_scriptExtensions.contains('.$extension') ||
        bytes.length > _scriptLimit) {
      throw const FormatException('脚本格式无效或超过 2 MiB');
    }
    final text = utf8.decode(bytes);
    if (text.trim().isEmpty ||
        text.contains('\u0000') ||
        (text.trimLeft().startsWith('<') &&
            !(extension == 'php' && text.trimLeft().startsWith('<?php')))) {
      throw const FormatException('该文件没有返回有效脚本正文');
    }
    if (extension == 'php' &&
        RegExp(r'extends\s+\\?BaseSpider\b').hasMatch(text)) {
      throw const FormatException(
        '这是 T3 BaseSpider 脚本，请从影视配置导入；直播服务需要 CLI 清单或 HTTP 路由脚本',
      );
    }
    return PreparedLiveService._(
      name,
      origin,
      extension,
      bytes,
      _scriptMode(text, extension),
      isLocal: isLocal,
      location: location,
    );
  }
}

Future<Uint8List> _bounded(
  Stream<List<int>> stream,
  int maximum, {
  String limitMessage = '内容超过大小限制',
}) async {
  final out = BytesBuilder(copy: false);
  await for (final block in stream) {
    if (out.length + block.length > maximum) {
      throw FormatException(limitMessage);
    }
    out.add(block);
  }
  return out.takeBytes();
}

class _Instance {
  final Process process;
  final LiveServiceSpec spec;
  final LiveServiceJob job;
  final int listenPort;
  LiveServiceLanProxy? proxy;
  bool get listenOnLan => spec.shareLan && !spec.isNano;
  _Instance(this.process, this.spec, this.job, this.listenPort);
}

class _HostedPlaylist {
  final LiveServiceSpec spec;
  final HttpServer server;
  final LiveTextDocument document;
  _HostedPlaylist(this.spec, this.server, this.document);
}

/// 只运行交互导入时保存、且仍匹配 SHA-256 的脚本快照。端口对应持久化频道地址。
class LocalLiveServices {
  static bool get isSupported =>
      LiveServiceRuntime.supports(Platform.operatingSystem);

  final String runtimeRoot;
  final Future<Directory> Function() directory;
  final Future<Uint8List> Function(String) _readAsset;
  final _owned = <String, _Instance>{};
  final _hosted = <String, _HostedPlaylist>{};
  final _ready = <String>{};
  final _starting = <LiveServiceSpec, Future<LiveTextDocument>>{};
  final _stopping = <String, Future<void>>{};
  final _exitEvents = StreamController<LiveServiceSpec>.broadcast();
  Stream<LiveServiceSpec> get unexpectedExits => _exitEvents.stream;
  bool _closed = false;
  LocalLiveServices(
    this.directory, {
    String? runtimeRoot,
    Future<Uint8List> Function(String)? readAsset,
  }) : _readAsset = readAsset ?? _bundledAsset,
       runtimeRoot = runtimeRoot ?? LiveServiceRuntime.defaultRoot();

  static Future<Uint8List> _bundledAsset(String key) async {
    final data = await rootBundle.load(key);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  bool running(String hash) =>
      _ready.contains(hash) || _hosted.containsKey(hash);

  Future<File> _stored(
    LiveServiceSpec spec,
    String name, {
    bool create = false,
  }) async {
    final root = await directory();
    final services = Directory(p.join(root.path, 'live_services'));
    final authorization = name == 'approved.json' || name == 'update-check.txt';
    final service = Directory(
      p.join(
        services.path,
        authorization ? (spec.identity ?? spec.digest) : spec.digest,
      ),
    );
    for (final folder in [services, service]) {
      final kind = await FileSystemEntity.type(folder.path, followLinks: false);
      if (kind == FileSystemEntityType.notFound) {
        if (create) await folder.create();
      } else if (kind != FileSystemEntityType.directory) {
        throw const FormatException('脚本服务目录不是普通目录');
      }
    }
    final file = File(p.join(service.path, name));
    final kind = await FileSystemEntity.type(file.path, followLinks: false);
    if (kind != FileSystemEntityType.file &&
        kind != FileSystemEntityType.notFound) {
      throw const FormatException('脚本服务文件不是普通文件');
    }
    return file;
  }

  /// 授权文件不属于链接导入或配置备份；恢复 JSON 不能批准一个新的字节和端口组合。
  Future<bool> isApproved(LiveServiceSpec spec, {bool forStart = false}) async {
    final file = await _stored(spec, 'approved.json');
    if (!await file.exists()) return false;
    try {
      final bytes = await _bounded(file.openRead(), 128 * 1024);
      final json = jsonDecode(utf8.decode(bytes));
      return LiveServiceSpec.read(json) == spec &&
          (!forStart || (json is Map && json['enabled'] == true));
    } on FormatException {
      return false;
    }
  }

  Future<void> approve(LiveServiceSpec spec, {required bool enabled}) async {
    final file = await _stored(spec, 'approved.json', create: true);
    await _write(
      file,
      utf8.encode(jsonEncode({...spec.toJson(), 'enabled': enabled})),
    );
  }

  Future<DateTime?> lastUpdateCheck(LiveServiceSpec spec) async {
    final file = await _stored(spec, 'update-check.txt');
    if (!await file.exists()) return null;
    return DateTime.tryParse(await file.readAsString());
  }

  Future<void> recordUpdateCheck(LiveServiceSpec spec, DateTime time) async =>
      _write(
        await _stored(spec, 'update-check.txt', create: true),
        utf8.encode(time.toUtc().toIso8601String()),
      );

  Future<void> revoke(LiveServiceSpec spec) async {
    final file = await _stored(spec, 'approved.json');
    if (await file.exists()) await file.delete();
  }

  Future<void> _write(File file, List<int> bytes) async {
    final temp = await file.parent.createTemp('install-');
    final copy = File(p.join(temp.path, 'part'));
    try {
      await copy.writeAsBytes(bytes, flush: true);
      await copy.rename(file.path);
    } finally {
      if (await copy.exists()) await copy.delete();
      await temp.delete();
    }
  }

  Future<LiveServiceSpec> install(
    PreparedLiveService prepared,
    String path, {
    LiveServiceSpec? existing,
    bool serveOutput = false,
    LiveServiceConfig? config,
    int? port,
    bool replace = false,
  }) async {
    if (!isSupported) {
      throw const FormatException('本机脚本服务目前支持 Windows 和 macOS');
    }
    final route = LiveServiceSpec.validateRoute(path);
    if (config != null) {
      final actualSource = prepared.location.isEmpty
          ? LiveServiceCodeSource.inline
          : prepared.isLocal
          ? LiveServiceCodeSource.local
          : LiveServiceCodeSource.remote;
      if (config.source != actualSource ||
          config.location != prepared.location) {
        throw const FormatException('代码来源与已读取脚本不一致，请重新读取');
      }
    }
    if (port != null && (port < 1024 || port > 65535)) {
      throw const FormatException('端口须为 1024–65535');
    }
    if (prepared.extension == 'php') {
      if (config == null ||
          serveOutput != (config.phpMode == LiveServicePhpMode.cli)) {
        throw const FormatException('PHP 请明确选择 CLI 输出清单或内置 HTTP 路由模式');
      }
    }
    if (serveOutput && !prepared.canServeOutput) {
      throw const FormatException('仅普通脚本支持输出清单模式');
    }
    final mode = serveOutput ? LiveServiceMode.stdout : prepared.mode;
    if (mode == LiveServiceMode.nano && route.startsWith('/_nano_')) {
      throw const FormatException('此路径由 nanoTV 宿主保留，请使用 /live.m3u 等订阅路径');
    }
    final LiveServiceSpec spec;
    if (existing != null && !replace) {
      if (existing.route != route ||
          existing.digest != prepared.digest ||
          existing.extension != prepared.extension ||
          existing.mode != mode ||
          existing.config != config ||
          (port != null && existing.port != port)) {
        throw const FormatException('请先移除旧服务，再更改部署模式、订阅路径或格式');
      }
      spec = existing;
    } else {
      spec = LiveServiceSpec._(
        prepared.digest,
        prepared.extension,
        route,
        port ?? existing?.port ?? await _availablePort(0),
        mode: mode,
        config: config,
        identity: config == null
            ? null
            : (existing?.identity ?? existing?.digest ?? prepared.digest),
      );
    }
    if (existing == null ||
        existing.port != spec.port ||
        !running(existing.digest)) {
      try {
        await _availablePort(spec.port, shareLan: spec.shareLan);
      } on SocketException {
        throw FormatException('本机端口 ${spec.port} 已占用，请更换端口');
      }
    }
    final file = await _stored(spec, 'service.${spec.extension}', create: true);
    await _write(file, prepared._bytes);
    return spec;
  }

  Future<int> _availablePort(int port, {bool shareLan = false}) async {
    final reservation = await ServerSocket.bind(
      shareLan ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4,
      port,
    );
    // 先消费关闭事件；等待未订阅 ServerSocket 的关闭会挂起。
    reservation.listen((socket) => socket.destroy());
    try {
      return reservation.port;
    } finally {
      await reservation.close();
    }
  }

  Future<LiveTextDocument> start(
    LiveServiceSpec spec, {
    bool confirmed = false,
  }) async {
    _requireStartable(spec);
    if (!isSupported) {
      throw const FormatException('本机脚本服务目前支持 Windows 和 macOS');
    }
    if (!confirmed && !await isApproved(spec, forStart: true)) {
      throw const FormatException('此脚本未在本机授权，请重新导入确认');
    }
    _requireStartable(spec);
    return _starting[spec] ??= _start(spec).whenComplete(() {
      _starting.remove(spec);
    });
  }

  bool _canStart(LiveServiceSpec spec) =>
      !_closed && !_stopping.containsKey(spec.digest);

  void _requireStartable(LiveServiceSpec spec) {
    if (!_canStart(spec)) throw const FormatException('脚本服务已停止或关闭');
  }

  Future<LiveTextDocument> _start(LiveServiceSpec spec) async {
    final generated = _hosted[spec.digest];
    if (generated != null) {
      if (generated.spec != spec) {
        throw const FormatException('脚本与正在运行的服务不一致');
      }
      return generated.document;
    }
    final current = _owned[spec.digest];
    if (current != null) {
      if (current.spec != spec) {
        throw const FormatException('脚本与正在运行的服务不一致');
      }
      if (!await _ownsLoopback(
        current.process.pid,
        current.listenPort,
        shareLan: current.listenOnLan,
      )) {
        throw const FormatException('脚本已退出或本机监听地址已变更');
      }
      return _readOwnedPlaylist(current);
    }
    final file = await _stored(spec, 'service.${spec.extension}');
    if (!await file.exists()) {
      throw const FormatException('已授权的脚本版本已丢失，请重新导入确认');
    }
    final bytes = await _bounded(file.openRead(), _scriptLimit);
    if (sha256.convert(bytes).toString() != spec.digest) {
      throw const FormatException('已授权的脚本版本已更改或丢失，请重新导入确认');
    }
    final declared = _scriptMode(utf8.decode(bytes), spec.extension);
    if (declared !=
        (spec.servesOutput ? LiveServiceMode.standalone : spec.mode)) {
      throw const FormatException('脚本声明与已授权的运行模式不符，请重新导入确认');
    }
    final isPy = spec.extension == 'py';
    final isPhp = spec.extension == 'php';
    final runtime = File(
      LiveServiceRuntime.executable(runtimeRoot, spec.extension),
    );
    if (!await runtime.exists()) {
      throw FormatException(
        '未找到随包 ${isPy ? "Python" : (isPhp ? "PHP" : "Node.js")} 运行时',
      );
    }
    final supervisor = File(LiveServiceRuntime.supervisor(runtimeRoot));
    if (Platform.isMacOS && !await supervisor.exists()) {
      throw const FormatException('未找到随包脚本进程管理器，请重新安装应用');
    }
    try {
      await _availablePort(spec.port, shareLan: spec.shareLan);
    } on SocketException {
      throw FormatException('本机端口 ${spec.port} 已占用，请停止冲突服务后重试');
    }
    _requireStartable(spec);
    // JS/Python/CLI 在接管进程后接收代码；PHP 路由在首次 HTTP 请求时执行。
    List<String> args;
    List<int> payload = bytes;
    final listenPort = spec.isNano && spec.shareLan
        ? await _availablePort(0)
        : spec.port;
    if (spec.isNano) {
      final modules = <String>[];
      for (final name in const ['nano_host.cjs', 'nano_hls.cjs']) {
        final asset = await _readAsset('assets/live_service/$name');
        if (asset.isEmpty || asset.length > _scriptLimit) {
          throw const FormatException('随包 nanoTV 服务模块无效，请重新安装应用');
        }
        final module = await _stored(spec, name, create: true);
        await _write(module, asset);
        modules.add(Platform.isMacOS
            ? await module.resolveSymbolicLinks()
            : module.path);
      }
      final storage = Directory(p.join(file.parent.path, 'storage'));
      final kind = await FileSystemEntity.type(
        storage.path,
        followLinks: false,
      );
      if (kind == FileSystemEntityType.notFound) {
        await storage.create();
      } else if (kind != FileSystemEntityType.directory) {
        throw const FormatException('服务存储目录不是普通目录');
      }
      final storagePath = Platform.isMacOS
          ? await storage.resolveSymbolicLinks()
          : storage.path;
      args = [
        '--permission',
        for (final module in modules) '--allow-fs-read=$module',
        '--allow-fs-read=$storagePath',
        '--allow-fs-write=$storagePath',
        modules.first,
      ];
      payload = utf8.encode(
        jsonEncode({
          'script': utf8.decode(bytes),
          'mode': 'nano',
          'storageDir': storagePath,
          'port': listenPort,
          'route': spec.route,
          'query': spec.query,
        }),
      );
    } else if (isPhp) {
      args = spec.servesOutput
          ? ['-n', '-r', 'eval("?>".stream_get_contents(STDIN));', '--']
          : ['-n', '-S', '${spec.bindHost}:${spec.port}', file.path, '--'];
      if (!spec.servesOutput) payload = const [];
    } else {
      args = isPy
          ? ['-I', '-B', '-u', '-X', 'utf8', '-']
          : [
              '--permission',
              if (spec.extension == 'mjs') '--input-type=module',
              if (spec.extension == 'cjs') '--input-type=commonjs',
              '-',
            ];
    }
    args.addAll(spec.config?.arguments ?? const []);
    _requireStartable(spec);
    final Process child;
    try {
      child = await Process.start(
        Platform.isMacOS ? supervisor.absolute.path : runtime.path,
        Platform.isMacOS ? ['$pid', runtime.absolute.path, ...args] : args,
        workingDirectory: file.parent.path,
        includeParentEnvironment: false,
        runInShell: false,
        environment: {
          ...?spec.config?.environment,
          for (final key in ['SystemRoot', 'WINDIR', 'SystemDrive'])
            if (Platform.environment[key] case final value?) key: value,
          if (!spec.servesOutput) ...{
            'HOST': spec.bindHost,
            'PORT': '${spec.port}',
            'LIVE_PLAYLIST_PATH': spec.route,
          },
          'HOME': file.parent.path,
          'USERPROFILE': file.parent.path,
          'TEMP': file.parent.path,
          'TMP': file.parent.path,
        },
      );
    } on ProcessException {
      throw const FormatException('无法启动随包脚本运行时');
    }
    if (!spec.servesOutput) unawaited(child.stdout.drain<void>());
    unawaited(child.stderr.drain<void>());
    var exited = false;
    LiveServiceJob? job;
    _Instance? instance;
    try {
      _requireStartable(spec);
      job = await LiveServiceJob.adopt(child.pid);
      _requireStartable(spec);
      instance = _Instance(child, spec, job, listenPort);
      _owned[spec.digest] = instance;
      unawaited(
        child.exitCode.then((_) async {
          exited = true;
          job?.close();
          if (identical(_owned[spec.digest], instance)) {
            await instance?.proxy?.close();
            _owned.remove(spec.digest);
            final wasReady = _ready.remove(spec.digest);
            if (wasReady && _canStart(spec)) _exitEvents.add(spec);
          }
        }),
      );
      if (spec.servesOutput) return await _publishOutput(instance, payload);
      child.stdin.add(payload);
      await child.stdin.close().timeout(const Duration(seconds: 3));
      final deadline = Stopwatch()..start();
      while (!exited &&
          _canStart(spec) &&
          deadline.elapsed < const Duration(seconds: 10)) {
        if (await _ownsLoopback(
          child.pid,
          listenPort,
          shareLan: instance.listenOnLan,
        )) {
          final document = await _readOwnedPlaylist(instance);
          if (exited || !_canStart(spec)) break;
          if (spec.isNano && spec.shareLan) {
            instance.proxy = await LiveServiceLanProxy.bind(
              spec.port,
              listenPort,
            );
            if (!_canStart(spec) || exited) {
              await instance.proxy!.close();
              break;
            }
          }
          _ready.add(spec.digest);
          return document;
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      throw FormatException(
        exited
            ? '脚本提前退出，请核对运行时依赖'
            : '脚本未在 ${spec.bindHost}:${spec.port} 启动，请检查 HOST、PORT 和订阅路径',
      );
    } catch (_) {
      await instance?.proxy?.close();
      if (job == null) {
        child.kill(
          Platform.isMacOS ? ProcessSignal.sigkill : ProcessSignal.sigterm,
        );
      } else {
        job.close();
      }
      await child.exitCode;
      rethrow;
    }
  }

  Future<LiveTextDocument> _publishOutput(
    _Instance instance,
    List<int> script,
  ) async {
    final child = instance.process;
    final spec = instance.spec;
    Future<void> send() async {
      child.stdin.add(script);
      await child.stdin.close();
    }

    final parts =
        await Future.wait<Object?>([
          _bounded(child.stdout, _playlistLimit, limitMessage: '标准输出超过 5 MiB'),
          child.exitCode.then((code) {
            if (code != 0) throw FormatException('脚本退出码 $code，未生成订阅');
            return code;
          }),
          send().then((_) => null),
        ], eagerError: true).timeout(
          const Duration(seconds: 10),
          onTimeout: () => throw const FormatException('脚本未在 10 秒内输出清单并退出'),
        );
    final bytes = parts.first as Uint8List;
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw const FormatException('脚本标准输出必须是 UTF-8 频道清单');
    }
    if (text.trim().isEmpty) throw const FormatException('脚本没有向标准输出写出频道清单');
    _requireStartable(spec);
    final HttpServer server;
    try {
      server = await HttpServer.bind(
        spec.shareLan ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4,
        spec.port,
      );
    } on SocketException {
      throw FormatException('无法监听本机端口 ${spec.port}，请检查是否被占用');
    }
    if (!_canStart(spec)) {
      await server.close(force: true);
      _requireStartable(spec);
    }
    server.idleTimeout = const Duration(seconds: 5);
    server.listen((request) {
      final response = request.response;
      final method = request.method;
      if ((!spec.shareLan &&
              request.headers.value(HttpHeaders.hostHeader) !=
                  spec.endpoint.authority) ||
          request.uri.path != spec.route ||
          request.uri.hasQuery) {
        response.statusCode = HttpStatus.notFound;
      } else if (method != 'GET' && method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
      } else {
        response.headers.contentType = ContentType(
          'text',
          'plain',
          charset: 'utf-8',
        );
        response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        response.contentLength = bytes.length;
        if (method == 'GET') response.add(bytes);
      }
      unawaited(response.close().then<void>((_) {}, onError: (Object _) {}));
    });
    final document = LiveTextDocument(text, spec.endpoint);
    _hosted[spec.digest] = _HostedPlaylist(spec, server, document);
    return document;
  }

  static Future<bool> _ownsLoopback(
    int pid,
    int port, {
    bool shareLan = false,
  }) async {
    if (Platform.isMacOS) {
      return LiveServiceListener.ownsMacListener(pid, port, shareLan: shareLan);
    }
    final tool = p.join(
      Platform.environment['SystemRoot'] ?? r'C:\Windows',
      'System32',
      'netstat.exe',
    );
    final result = await Process.run(
      tool,
      ['-ano'],
      stdoutEncoding: latin1,
      stderrEncoding: latin1,
    ).timeout(const Duration(seconds: 3));
    if (result.exitCode != 0) throw const FormatException('无法核对本机监听端口');
    var owned = false;
    for (final line in const LineSplitter().convert(result.stdout as String)) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.last != '$pid') continue;
      if (parts.length >= 4 && parts.first == 'UDP') {
        throw const FormatException('脚本服务应只打开一个本机 HTTP 监听端口');
      }
      if (parts.length < 5 ||
          parts.first != 'TCP' ||
          !const {'0.0.0.0:0', '[::]:0'}.contains(parts[2])) {
        continue;
      }
      if (parts[1] != '${shareLan ? '0.0.0.0' : '127.0.0.1'}:$port') {
        throw FormatException(
          shareLan ? '共享服务必须监听指定的 0.0.0.0 端口' : '脚本服务必须只监听指定的本机回环端口',
        );
      }
      owned = true;
    }
    return owned;
  }

  Future<LiveTextDocument> _readOwnedPlaylist(_Instance child) async {
    final document = await _fetch(child.spec, port: child.listenPort);
    if (!_canStart(child.spec) ||
        !await _ownsLoopback(
          child.process.pid,
          child.listenPort,
          shareLan: child.listenOnLan,
        )) {
      throw const FormatException('读取清单期间脚本服务已关闭');
    }
    return LiveTextDocument(
      document.content.replaceAll(
        child.spec.endpoint.replace(port: child.listenPort).origin,
        child.spec.endpoint.origin,
      ),
      child.spec.endpoint,
    );
  }

  static Future<LiveTextDocument> _fetch(
    LiveServiceSpec spec, {
    int? port,
  }) async {
    final client = HttpClientFactory.createHttpClient(
      connectionTimeout: const Duration(seconds: 3),
      directOnly: true,
    );
    try {
      return await (() async {
        final request = await client.getUrl(
          spec.endpoint.replace(port: port ?? spec.port),
        );
        request.followRedirects = false;
        final res = await request.close();
        if (res.statusCode != 200) {
          throw FormatException('订阅路径返回 HTTP ${res.statusCode}');
        }
        final bytes = await _bounded(res, _playlistLimit);
        return LiveTextDocument(utf8.decode(bytes), spec.endpoint);
      })().timeout(const Duration(seconds: 8));
    } on TimeoutException {
      throw const FormatException('本机订阅读取超时');
    } on IOException {
      throw const FormatException('无法连接已启动的本机订阅服务');
    } finally {
      client.close(force: true);
    }
  }

  Future<void> stop(String digest) =>
      _stopping[digest] ??= _stop(digest).whenComplete(() {
        _stopping.remove(digest);
      });

  Future<void> _stop(String digest) async {
    await _owned[digest]?.proxy?.close();
    _owned[digest]?.job.close();
    final hosted = _hosted.remove(digest);
    if (hosted != null) await hosted.server.close(force: true);
    try {
      final pending = _starting.entries
          .where((entry) => entry.key.digest == digest)
          .map((entry) => entry.value)
          .toList();
      await Future.wait(pending);
    } catch (_) {
      // An interrupted start already closes its child and listener.
    }
    final instance = _owned.remove(digest);
    _ready.remove(digest);
    if (instance != null) {
      instance.job.close();
      await instance.process.exitCode;
    }
  }

  void dispose() {
    _closed = true;
    unawaited(_exitEvents.close());
    for (final instance in _owned.values) {
      instance.job.close();
      unawaited(instance.proxy?.close());
    }
    for (final hosted in _hosted.values) {
      unawaited(hosted.server.close(force: true));
    }
    _hosted.clear();
    _owned.clear();
    _ready.clear();
  }
}
