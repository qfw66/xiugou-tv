import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../net/http_client_factory.dart';
import '../storage/data_directory_manager.dart';
import 'companion_log.dart';
import 'companion_recovery.dart';
import 'companion_stderr_filter.dart';
import 'java_firewall_service.dart';
import 'process_job.dart';

/// 伴随服务运行状态枚举
enum CompanionStatus {
  stopped,
  starting,
  stopping,
  running,
  failed,
  unsupported,
}

/// 本地 Java 伴随进程管理器
/// 负责 Java 伴随进程的生命周期管理、多级 Java 运行时探测与就绪验证
class CompanionProcessManager implements CompanionRecoveryHost {
  static final CompanionProcessManager _instance =
      CompanionProcessManager.scoped(log: CompanionLog.shared());
  factory CompanionProcessManager() => _instance;

  /// companion 进程的 JVM 调优参数（⑥ 内存批定案，对照数据见
  /// .do-it/tmp-mem/jvm-matrix.txt：空闲 PrivateBytes 628.9MB → 66.5MB）。
  static const List<String> companionJvmTuningArgs = [
    '-Xms16m',
    '-Xmx768m',
    '-XX:MaxMetaspaceSize=128m',
    '-XX:+UseSerialGC',
    // JDK 17+ 只有显式 allow 才允许 setSecurityManager；ExitGuard 靠它拦截
    // 载荷发起的 System.exit(1)（否则一次站源动作就能把整个服务打死）。
    '-Djava.security.manager=allow',
  ];

  /// 调试开关：
  /// - 编译期：`flutter run --dart-define=XIUGOU_DEBUG=true`
  /// - 运行期：启动前设置环境变量 `XIUGOU_DEBUG=1`（已打包的 exe 也能用）
  ///
  /// 打开后 companion 会输出 [DBG] 明细（RPC 参数、HTTP 请求/响应），
  /// 并且把 companion 的 stdout/stderr 转发到 Flutter 控制台。
  static const bool _debugFromDefine =
      bool.fromEnvironment('XIUGOU_DEBUG', defaultValue: false);

  static bool get debugCompanion =>
      _debugFromDefine ||
      (Platform.environment['XIUGOU_DEBUG'] ?? '') == '1';

  /// 独立生命周期的实例；默认构造仍共享应用级实例。
  /// applicationDirectory 默认取应用可执行文件目录，测试可注入隔离安装布局。
  CompanionProcessManager.scoped({
    Dio? dio,
    String? applicationDirectory,
    String? systemUserHome,
    Future<String?> Function()? javaResolver,
    Future<Process> Function(String, List<String>)? processStarter,
    // 关闭过慢优化：实测 JVM 正常关机 ≈1.05s；该值同时封顶 HTTP 通知、
    // 优雅等待与 kill 后确认三段等待，收紧默认值以缩短最坏关闭路径。
    this.exitTimeout = const Duration(milliseconds: 1500),
    // ⑥ 空闲停用：运行中的 companion 连续 idleTimeout 没有真实使用（spider RPC）
    // 就自动停用，下次使用经懒启动链路重新拉起；检测粒度 idleCheckInterval。
    this.idleTimeout = const Duration(minutes: 30),
    this.idleCheckInterval = const Duration(minutes: 1),
    CompanionLog? log,
  }) : _dio =
           dio ??
           HttpClientFactory.createDirectDio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 3),
               receiveTimeout: const Duration(seconds: 3),
             ),
           ),
       _applicationDirectory = applicationDirectory == null
           ? _bundledRuntimeDirectory()
           : p.normalize(p.absolute(applicationDirectory)),
       _systemUserHome =
           systemUserHome ??
           Platform.environment['USERPROFILE'] ??
           Platform.environment['HOME'],
       _javaResolver = javaResolver,
       _processStarter = processStarter ?? _startAdopted,
       _log = log ?? CompanionLog.shared();

  static String _bundledRuntimeDirectory() {
    final directory = File(Platform.resolvedExecutable).parent.path;
    final contents = p.dirname(directory);
    if (Platform.isMacOS && p.basename(directory) == 'MacOS' &&
        p.basename(contents) == 'Contents' &&
        p.extension(p.dirname(contents)) == '.app') {
      return p.join(contents, 'Resources', 'xiugou-runtime');
    }
    return directory;
  }

  /// 默认启动方式：拉起后立即交给 Job Object，主程序崩溃 / 被强杀时整棵 companion 进程树随之终止。
  /// companion 的孙进程（密码服务、python）都是首次用到站点时才派生，晚于这里的收养，因此全部在 Job 内。
  static Future<Process> _startAdopted(
      String executable, List<String> arguments) async {
    final process = await Process.start(executable, arguments, environment: {
      // Keep inherited legacy child settings even after libmpv isolates CRT variables.
      for (final entry in Platform.environment.entries)
        if (const {'http_proxy', 'https_proxy', 'all_proxy', 'no_proxy'}
            .contains(entry.key.toLowerCase())) entry.key: entry.value,
    });
    final adopted = await ProcessJob.adopt(process.pid);
    if (!adopted) {
      debugPrint('[companion] 未能加入进程 Job（pid=${process.pid}），退出兜底仅依赖看门狗');
    }
    return process;
  }

  /// Legacy fallback endpoint. Explicit routing never calls this reader.
  String? Function()? fallbackProxy;

  Map<String, String> _desiredProxyPolicy() {
    String? fallback;
    if (!HttpClientFactory.hasExplicitOutboundProxy) {
      try {
        fallback = fallbackProxy?.call();
      } catch (_) {
        // Legacy Windows settings are best-effort.
      }
    }
    return HttpClientFactory.companionProxyPolicy(legacyProxy: fallback);
  }

  Map<String, String>? _acknowledgedProxy;
  Future<bool>? _synchronizingProxy;
  int _proxyRequestRevision = 0;

  /// Apply policy in place; never restart a healthy JVM or interrupt a stream.
  Future<bool> synchronizeOutboundProxy() => !isRunning
      ? Future.value(false)
      : _synchronizeOutboundProxy(_process!, _port!);

  Future<bool> _synchronizeOutboundProxy(Process process, int port) =>
      _synchronizingProxy ??= _sendProxyPolicy(process, port).whenComplete(() {
        _synchronizingProxy = null;
      });

  Future<bool> _sendProxyPolicy(Process process, int port) async {
    try {
      while (!_stopRequested && identical(_process, process) && _port == port) {
        final policy = _desiredProxyPolicy();
        if (mapEquals(policy, _acknowledgedProxy)) return true;
        final revision = ++_proxyRequestRevision;
        // A lost ACK could mean the remote already changed. Do not trust the
        // previous policy even if the user toggles back to it during retry.
        _acknowledgedProxy = null;
        final response = await _dio.post<dynamic>(
          'http://127.0.0.1:$port/config/proxy',
          data: {...policy, 'revision': revision},
          options: Options(followRedirects: false),
        );
        if (!identical(_process, process) || _port != port) return false;
        final body = response.data;
        if (body is! Map || body['generation'] is! int ||
            body['revision'] != revision ||
            policy.entries.any((entry) => body[entry.key] != entry.value)) {
          throw const FormatException('Invalid outbound proxy acknowledgement');
        }
        _acknowledgedProxy = policy;
        // A setting change while waiting for the ACK must win before RPCs run.
      }
    } catch (_) {
      _log.write('[proxy] 未收到代理策略确认');
    }
    return false;
  }

  /// 提供当前统一网盘凭据快照（含 `accounts` 键或直接为 provider -> config 映射），
  /// 用于伴随服务启动就绪时和登录态变更时自动同步给 Java 侧。
  FutureOr<Map<String, dynamic>> Function()? cloudAccountsProvider;

  String? _acknowledgedCloudAccountsJson;
  Future<bool>? _synchronizingCloudAccounts;
  int _cloudAccountsRevision = 0;

  /// 将当前统一网盘凭据同步到运行中的伴随服务；未运行时返回 false（下次启动时自动同步）。
  Future<bool> synchronizeCloudAccounts() => !isRunning
      ? Future.value(false)
      : _synchronizeCloudAccounts(_process!, _port!);

  Future<bool> _synchronizeCloudAccounts(Process process, int port) =>
      _synchronizingCloudAccounts ??= _sendCloudAccounts(process, port)
          .whenComplete(() {
            _synchronizingCloudAccounts = null;
          });

  Future<bool> _sendCloudAccounts(Process process, int port) async {
    final reader = cloudAccountsProvider;
    if (reader == null) return true;
    try {
      while (!_stopRequested && identical(_process, process) && _port == port) {
        final currentReader = cloudAccountsProvider;
        if (currentReader == null) return true;
        final raw = await currentReader();
        if (_stopRequested || !identical(_process, process) || _port != port) {
          return false;
        }
        final dynamic accountsNode =
            raw.containsKey('accounts') && raw['accounts'] is Map
                ? raw['accounts']
                : raw;
        final accounts = accountsNode is Map
            ? Map<String, dynamic>.from(accountsNode)
            : <String, dynamic>{};
        final encoded = jsonEncode(accounts);
        if (_acknowledgedCloudAccountsJson == encoded) return true;
        final revision = ++_cloudAccountsRevision;
        _acknowledgedCloudAccountsJson = null;
        final response = await _dio.post<dynamic>(
          'http://127.0.0.1:$port/config/cloud-accounts',
          data: {'revision': revision, 'accounts': accounts},
          options: Options(followRedirects: false),
        );
        if (!identical(_process, process) || _port != port) return false;
        final body = response.data is String
            ? jsonDecode(response.data as String)
            : response.data;
        if (body is! Map ||
            body['generation'] is! int ||
            body['revision'] != revision) {
          throw const FormatException(
            'Invalid cloud accounts acknowledgement',
          );
        }
        _acknowledgedCloudAccountsJson = encoded;
      }
    } catch (_) {
      _log.write('[cloud] 未收到网盘登录态同步确认');
    }
    return false;
  }

  final String _applicationDirectory;
  final String? _systemUserHome;
  Directory? get stateDirectory =>
      DataDirectoryManager.companionDirectory(_systemUserHome);
  final Future<String?> Function()? _javaResolver;
  final Future<Process> Function(String, List<String>) _processStarter;
  final Duration exitTimeout;
  final Duration idleTimeout;
  final Duration idleCheckInterval;

  final Dio _dio;

  /// 诊断日志：进程生命周期、stderr 关键行与自愈结果（见 [CompanionLog]）。
  final CompanionLog _log;

  Process? _process;
  Future<bool>? _starting;
  Future<void>? _stopping;
  Completer<void>? _cancelStartup;
  StreamSubscription<String>? _stdoutSubscription;
  StreamSubscription<String>? _stderrSubscription;
  CompanionStderrFilter _stderrFilter = CompanionStderrFilter();
  bool _closed = false;
  Timer? _idleWatch;
  DateTime _lastActivity = DateTime.now();

  /// 播放会话租约计数：网盘直链由 companion 的本地代理持续传流，期间没有 RPC，
  /// 因此不能只看 [notifyActivity]。持有租约时永不因空闲停用（见 [_onIdleTick]）。
  int _activeLeases = 0;

  bool get _stopRequested => _closed || _stopping != null;
  int? _port;
  CompanionStatus _status = CompanionStatus.stopped;
  String _lastError = '';
  String? _resolvedJavaPath;
  String? _launchedJavaPath;
  int _javaLaunchRevision = 0;
  bool _lastStartHadConnectionFailure = false;
  bool _lastHealthConnectionFailure = false;

  int get javaLaunchRevision => _javaLaunchRevision;
  bool get lastStartHadConnectionFailure => _lastStartHadConnectionFailure;

  /// The executable of this launch, not a later availability probe or PATH name.
  /// Keep the failed launch's path after cleanup so a foreground retry can repair
  /// its confirmed rules; a new launch or shutdown invalidates old consent.
  JavaFirewallTarget? get firewallTarget {
    final path = _launchedJavaPath;
    if (_closed || path == null || normalizedJavaFirewallPath(path) == null) {
      return null;
    }
    return JavaFirewallTarget(javaPath: path,
        launchRevision: _javaLaunchRevision, processId: _process?.pid);
  }

  CompanionStatus get status => _status;
  int? get port => _port;

  @override
  bool get isRunning => _status == CompanionStatus.running && _port != null;

  /// 应用正在退出（[shutdown] 之后）：任何自愈都不该再拉起新进程。
  @override
  bool get isClosed => _closed;

  /// 诊断日志（自愈失败时提示里会带上它的路径）。
  @override
  CompanionLog get companionLog => _log;

  @override
  String get lastError => _lastError;
  String? get resolvedJavaPath => _resolvedJavaPath;
  String get baseUrl => isRunning ? 'http://127.0.0.1:$_port' : '';

  /// JVM 致命错误文件（`hs_err_pid<pid>.log`）的落点：与 `companion.log` 同目录。
  ///
  /// 站源载荷偶发「无任何输出就退出」时，这是唯一能说明是否原生崩溃的证据。
  String _hsErrorFile() {
    try {
      final dir = File(_log.path).parent.path;
      return '$dir/hs_err_pid%p.log';
    } catch (_) {
      return 'hs_err_pid%p.log';
    }
  }

  /// 就绪端口：服务进入 running 时为端口号，停止 / 退出 / 启动失败时为 null。
  /// 载荷弹窗通道据此启停长轮询（见 CompanionUiChannel）。
  ValueListenable<int?> get readyPort => _readyPort;
  final ValueNotifier<int?> _readyPort = ValueNotifier<int?>(null);

  /// companion-service.jar 由 companion/build.ps1 用构建机 JDK 直接编译（未加 --release），
  /// 当前基线 JDK 21 → class 文件主版本 65；低于该版本的 JRE 启动即抛
  /// UnsupportedClassVersionError。回退链路必须过版本闸门，否则会选中本机 JDK 8。
  static const int minimumJavaMajorVersion = 21;

  /// 候选 Java 可执行文件路径（按优先级）。
  /// 绝对路径来源（%APPDATA%、JAVA_HOME）显式独立成项：不把"p.join 遇到绝对路径会重置"
  /// 这种库实现细节当成契约，也便于单测直接断言候选顺序。
  static List<String> javaCandidates({
    required String applicationDirectory,
    required String workingDirectory,
    required String javaExe,
    String? appData,
    String? javaHome,
  }) {
    return [
      p.join(applicationDirectory, 'runtime/jre/bin/$javaExe'),
      p.join(applicationDirectory, 'jre/bin/$javaExe'),
      p.join(applicationDirectory, 'data/jre/bin/$javaExe'),
      p.join(workingDirectory, 'runtime/jre/bin/$javaExe'),
      p.join(workingDirectory, 'jre/bin/$javaExe'),
      p.join(workingDirectory, 'companion/runtime/jre/bin/$javaExe'),
      if (appData != null && appData.isNotEmpty)
        p.join(appData, 'XiugouTV/runtime/jre/bin/$javaExe'),
      if (javaHome != null && javaHome.isNotEmpty)
        p.join(javaHome, 'bin/$javaExe'),
    ];
  }

  /// 解析 `java -version` 输出里的主版本号，识别不出返回 null。
  /// 兼容旧命名 `java version "1.8.0_281"`（主版本在第二段）与现代 `"21.0.6"`。
  static int? parseJavaMajorVersion(String output) {
    final match = RegExp(r'version\s+"(\d+)(?:\.(\d+))?').firstMatch(output);
    if (match == null) return null;
    final first = int.tryParse(match.group(1) ?? '');
    if (first == null) return null;
    if (first != 1) return first;
    return int.tryParse(match.group(2) ?? '') ?? first;
  }

  /// 关掉调试也要落盘的 stdout 行：退出原因比性能日志重要得多。
  static bool _isDiagnosticStdout(String line) {
    return line.startsWith('[ExitGuard]') ||
        line.startsWith('[COMPANION_ERROR]') ||
        line.startsWith('[COMPANION_STOPPING]') ||
        line.startsWith('[COMPANION_HALT_TIMEOUT]') ||
        line.startsWith('[recovery]') ||
        line.startsWith('[SpiderServer]');
  }

  /// 探测 Java 可执行文件的主版本；不可执行或输出无法识别时返回 null。
  Future<int?> _probeJavaMajorVersion(String executable) async {
    try {
      final result = await Process.run(executable, ['-version']);
      // `java -version` 把版本信息写到 stderr（stdout 为空），两路都看。
      final output = '${result.stdout}\n${result.stderr}';
      return parseJavaMajorVersion(output);
    } catch (_) {
      return null;
    }
  }

  /// 多级探测可用的 Java 可执行文件路径
  /// 优先级:
  /// 1. 可执行文件目录: runtime/jre、jre、data/jre
  /// 2. 工作目录的开发回退: runtime/jre、jre、companion/runtime/jre
  /// 3. AppData 持久化目录: %APPDATA%/XiugouTV/runtime/jre/bin/java.exe
  /// 4. 环境变量: JAVA_HOME/bin/java.exe
  /// 5. 系统 PATH: java
  /// 所有候选都要过 [minimumJavaMajorVersion] 版本闸门。
  Future<String?> resolveJavaExecutable() async {
    if (_javaResolver != null) {
      return _resolvedJavaPath = await _javaResolver();
    }
    final isWindows = Platform.isWindows;
    final javaExe = isWindows ? 'java.exe' : 'java';

    final candidates = javaCandidates(
      applicationDirectory: _applicationDirectory,
      workingDirectory: Directory.current.path,
      javaExe: javaExe,
      appData: isWindows ? Platform.environment['APPDATA'] : null,
      javaHome: Platform.environment['JAVA_HOME'],
    );
    final probed = <String>{};
    for (final candidate in candidates) {
      final absolutePath = p.normalize(p.absolute(candidate));
      if (!probed.add(absolutePath)) continue;
      if (!File(absolutePath).existsSync()) continue;
      final major = await _probeJavaMajorVersion(absolutePath);
      if (major == null || major < minimumJavaMajorVersion) continue;
      _resolvedJavaPath = await _canonicalExecutable(absolutePath);
      return _resolvedJavaPath;
    }

    if (isWindows) {
      // Resolve PATH to the actual file before launching or querying firewall
      // rules. A bare "java" is never an acceptable firewall repair target.
      try {
        final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
        final result = await Process.run(p.join(root, 'System32', 'where.exe'),
            ['java.exe']);
        if (result.exitCode == 0) {
          for (final line in const LineSplitter().convert('${result.stdout}')) {
            final candidate = line.trim();
            if (!p.isAbsolute(candidate) || !File(candidate).existsSync()) continue;
            final major = await _probeJavaMajorVersion(candidate);
            if (major == null || major < minimumJavaMajorVersion) continue;
            return _resolvedJavaPath = await _canonicalExecutable(candidate);
          }
        }
      } catch (_) {
        // Keep the ordinary missing-JRE failure; do not offer firewall repair.
      }
    } else {
      final pathMajor = await _probeJavaMajorVersion('java');
      if (pathMajor != null && pathMajor >= minimumJavaMajorVersion) {
        return _resolvedJavaPath = 'java';
      }
    }

    _resolvedJavaPath = null;
    return null;
  }

  Future<String> _canonicalExecutable(String path) async {
    try {
      return await File(path).resolveSymbolicLinks();
    } catch (_) {
      return p.normalize(p.absolute(path));
    }
  }

  /// 检查系统或内嵌环境是否安装 Java 运行时
  Future<bool> checkJavaAvailable() async {
    final javaCmd = await resolveJavaExecutable();
    return javaCmd != null;
  }

  /// 同一生命周期内的预热与按需请求共享一次启动。
  @override
  Future<bool> start({String? jarPath, int targetPort = 0}) async {
    if (_closed) return false;
    // 空闲停用（或普通 stop）进行中：等待停止收尾后按需重启，避免恰逢停用
    // 窗口的请求直接失败；应用退出已被上面的 _closed 拦截。
    final stopping = _stopping;
    if (stopping != null) {
      try {
        await stopping;
      } catch (_) {
        // 停止失败会保留进程所有权，下面按既有规则返回 false。
      }
    }
    if (_closed) return false;
    if (isRunning) return synchronizeOutboundProxy();
    if (_starting != null) return _starting!;
    // 清理失败仍保留进程所有权，不允许新进程覆盖旧引用。
    if (_process != null) return false;
    _cancelStartup = Completer<void>();
    return _starting = _start(jarPath, targetPort).whenComplete(() {
      _starting = null;
      _cancelStartup = null;
    });
  }

  /// 自愈专用：进程还在但 HTTP 已不可达（卡死 / 半死）时，先停再起一次。
  ///
  /// 直接调 [start] 会因为 `isRunning` 仍为 true 而立即返回 true，等于没重启；
  /// 停不下来时 [_terminateProcess] 会升级成 taskkill 进程树。全程复用
  /// [_starting] / [_stopping] 的 singleflight，并发自愈也只会有一个新进程。
  @override
  Future<bool> restart() async {
    _log.write('[restart] 请求重启（status=$_status lastError=$_lastError）');
    try {
      await stop();
    } catch (error) {
      _log.write('[restart] 停止阶段失败：$error');
    }
    return start();
  }

  Future<bool> _start(String? jarPath, int targetPort) async {
    _status = CompanionStatus.starting;
    _lastError = '';
    _javaLaunchRevision++;
    _launchedJavaPath = null;
    _lastStartHadConnectionFailure = false;
    try {
      final workingDirectory = Directory.current.path;
      final resolvedJar = jarPath == null
          ? _findDefaultJarPath(workingDirectory)
          : p.normalize(p.join(workingDirectory, jarPath));
      final javaCmd = await resolveJavaExecutable();
      if (_stopRequested) return false;
      if (javaCmd == null) {
        _status = CompanionStatus.unsupported;
        _lastError =
            'Java Runtime Environment (JRE) >= $minimumJavaMajorVersion '
            'not found in runtime/jre, APPDATA, JAVA_HOME or PATH.';
        _log.write('[start] 失败：$_lastError');
        return false;
      }
      if (!File(resolvedJar).existsSync()) {
        throw StateError('Companion service jar not found at $resolvedJar');
      }
      _log.write('[start] java=$javaCmd jar=$resolvedJar port=$targetPort');
      if (debugCompanion) {
        debugPrint('[companion] runtime java=$javaCmd jar=$resolvedJar');
      }
      final ready = Completer<int?>();
      final policyAtLaunch = _desiredProxyPolicy();
      final legacy = policyAtLaunch['mode'] == 'legacy';
      final fallback = policyAtLaunch['http']!;
      final state = stateDirectory;
      final active = DataDirectoryManager.status?.activePath;
      final local =
          state != null &&
          active != null &&
          p.equals(state.parent.path, active);
      final privateTemp = local ? p.join(state.path, 'tmp') : null;
      if (privateTemp != null) {
        await Directory(privateTemp).create(recursive: true);
      }
      if (_stopRequested) return false;
      // ⑥ 内存收紧与孤儿回收：收紧 JVM 参数（对照实验见静态常量注释）；
      // --stdin-watch=on 让 Java 侧在主进程异常退出（stdin 管道关闭）时自杀，
      // 避免留下无人回收的孤儿进程（见 companion/src/.../Main.java）。
      final process = await _processStarter(javaCmd, [
        // 非法转换字节码必须在加载时拒绝，否则 GC 扫描栈可能使 JVM 致命退出。
        '-Xverify:all',
        ...companionJvmTuningArgs,
        if (local) '-Duser.home=$active',
        if (privateTemp != null) '-Djava.io.tmpdir=$privateTemp',
        // 原生崩溃（hs_err）与 JVM 致命错误落到用户数据目录，便于用户直接回传。
        '-XX:ErrorFile=${_hsErrorFile()}',
        if (debugCompanion) '-Dxiugou.debug=true',
        // 只改控制台输出编码，不动 file.encoding：后者会影响载荷里 new String(bytes) 的语义。
        if (debugCompanion) '-Dsun.stdout.encoding=UTF-8',
        if (debugCompanion) '-Dsun.stderr.encoding=UTF-8',
        '-jar',
        resolvedJar,
        '--port=$targetPort',
        '--stdin-watch=on',
        // pid 看门狗：父进程（本应用）消失即自行退出。比 stdin EOF 更可靠——
        // PATH 上的 java 可能是「再 exec 一个真 JVM」的包装器，或有进程继承了管道句柄，
        // 那些情况下 EOF 可能永远不来。
        '--parent-pid=$pid',
        if (legacy && fallback.isNotEmpty) '--fallback-proxy=$fallback',
        if (!legacy) ...[
          '--proxy-mode=${policyAtLaunch['mode']}',
          '--http-proxy=${policyAtLaunch['http']}',
          '--https-proxy=${policyAtLaunch['https']}',
        ],
      ]);
      _process = process;
      _launchedJavaPath = javaCmd;
      if (Platform.isWindows) {
        final actual = await MethodChannelJavaFirewallPlatform()
            .resolveProcessJava(process.pid);
        if (identical(_process, process) && actual != null) {
          _launchedJavaPath = actual;
          _resolvedJavaPath = actual;
        }
      }
      _acknowledgedProxy = legacy ? policyAtLaunch : null;
      _acknowledgedCloudAccountsJson = null;
      _log.write('[start] pid=${process.pid}');
      _stdoutSubscription = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) {
        if (debugCompanion) debugPrint('[companion] $line');
        final trimmed = line.trim();
        if (trimmed.isEmpty) return;
        final match = RegExp(r'^\[COMPANION_READY\] PORT=(\d+)$').firstMatch(trimmed);
        final port = int.tryParse(match?.group(1) ?? '');
        if (port != null && port > 0 && port <= 65535 && !ready.isCompleted) {
          _log.write('[ready] port=$port');
          ready.complete(port);
        } else if (debugCompanion) {
          _log.write('[stdout] $trimmed');
        } else if (_isDiagnosticStdout(trimmed)) {
          // 关掉调试时也要留下「为什么退出」的证据：ExitGuard 的拦截行、致命异常、
          // 停机握手，这些都在 stdout 上，用户日志里缺了就只剩「无法连接」。
          _log.write('[stdout] $trimmed');
        }
      }, onError: (Object error) {
        if (!ready.isCompleted) ready.complete(null);
      }, onDone: () {
        if (!ready.isCompleted) ready.complete(null);
      });
      _stderrFilter = CompanionStderrFilter();
      _stderrSubscription = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) {
        // 载荷（加固壳）大量 `catch { printStackTrace() }`，一条异常十几行；
        // 这里折叠成一行再转发，避免 debug 控制台被「看起来像崩了」的堆栈刷满。
        for (final folded in _stderrFilter.feed(line)) {
          _log.write('[stderr] $folded');
          if (debugCompanion) debugPrint('[companion:err] $folded');
        }
        final meaningful = _stderrFilter.lastMeaningfulLine;
        if (meaningful != null) _lastError = meaningful;
      }, onError: (Object error) {
        _lastError = '$error';
        _log.write('[stderr] 读取失败：$error');
        if (debugCompanion) debugPrint('[companion:err] $error');
      }, onDone: () {
        for (final folded in _stderrFilter.flush()) {
          _log.write('[stderr] $folded');
          if (debugCompanion) debugPrint('[companion:err] $folded');
        }
      });
      unawaited(process.exitCode.then((code) {
        _log.write('[exit] code=$code pid=${process.pid}');
        if (!ready.isCompleted) ready.complete(null);
        if (identical(_process, process)) {
          _disarmIdleWatch();
          _process = null;
          _port = null;
          _readyPort.value = null;
          if (!_stopRequested) _status = CompanionStatus.stopped;
        }
      }));
      if (_stopRequested) return false;
      final port = await Future.any<int?>([
        ready.future,
        _cancelStartup!.future.then((_) => null),
      // 冷启动要读 ~38 MB 的 jar 并加载类；虚拟机 / Defender 实时扫描下实测可到 10~20 秒，
      // 原来只等 5 秒会把「正在正常启动」判成失败（表现为「站点服务启动失败」且永远不再重试）。
      ]).timeout(const Duration(seconds: 30));
      if (_stopRequested) return false;
      if (port == null || !identical(_process, process)) {
        throw StateError('Companion exited before ready');
      }
      _port = port;
      final healthy = await Future.any<bool>([
        checkHealth(),
        _cancelStartup!.future.then((_) => false),
      ]);
      if (_stopRequested) return false;
      if (!healthy || !identical(_process, process)) {
        _lastStartHadConnectionFailure = !healthy &&
            identical(_process, process) && _lastHealthConnectionFailure;
        throw StateError('Health check failed after start');
      }
      final policyReady = await _synchronizeOutboundProxy(process, port);
      if (_stopRequested) return false;
      if (!policyReady || !identical(_process, process)) {
        throw StateError('Companion outbound proxy acknowledgement failed');
      }
      if (cloudAccountsProvider != null) {
        await _synchronizeCloudAccounts(process, port);
        if (_stopRequested || !identical(_process, process)) return false;
      }
      _status = CompanionStatus.running;
      _readyPort.value = port;
      _lastActivity = DateTime.now();
      _armIdleWatch();
      _log.write('[start] 就绪 port=$port');
      return true;
    } catch (error) {
      _lastError = '$error';
      _log.write('[start] 失败：$error');
      if (!_stopRequested) {
        try {
          await _terminateProcess();
        } catch (cleanupError) {
          _lastError = '$error; cleanup: $cleanupError';
        }
        _status = CompanionStatus.failed;
      }
      _readyPort.value = null;
      return false;
    }
  }

  /// 发送健康检查
  @override
  Future<bool> checkHealth() async {
    _lastHealthConnectionFailure = false;
    if (_port == null) return false;
    try {
      final res = await _dio.get<dynamic>('http://127.0.0.1:$_port/health');
      if (res.statusCode == 200) {
        final dynamic data =
            res.data is String ? jsonDecode(res.data as String) : res.data;
        if (data is Map) {
          return data['status'] == 'ok';
        }
      }
      return false;
    } catch (error) {
      _lastHealthConnectionFailure = error is DioException &&
          const {DioExceptionType.connectionError, DioExceptionType.connectionTimeout}
              .contains(error.type);
      return false;
    }
  }

  /// 真实使用上报：每次 spider RPC（加载/调用/自检）调用，推迟空闲停用。
  void notifyActivity() {
    _lastActivity = DateTime.now();
  }

  /// 当前持有的播放租约数（诊断与单测用）。
  int get activeLeases => _activeLeases;

  /// 申请一份“正在使用 companion”的租约：播放会话在关闭 / 换集 / 换源 / 出错前
  /// 都应持有它，避免本地网盘代理正在传流时被空闲停用掐断（REPORT：
  /// .do-it/verification/netdisk-idle-20261114/REPORT.md）。
  ///
  /// 租约只阻止**空闲**停用；显式 [stop] / [shutdown] 仍然生效。
  /// 持有者必须 [CompanionLease.release]（可重复调用，只有首次生效）。
  CompanionLease acquireLease(String reason) {
    _activeLeases++;
    _lastActivity = DateTime.now();
    if (_debugFromDefine) {
      debugPrint('[companion] 租约申请（$reason），当前 $_activeLeases');
    }
    return CompanionLease._(this, reason);
  }

  void _releaseLease(String reason) {
    if (_activeLeases <= 0) return;
    _activeLeases--;
    // 释放时重置计时：释放后仍要完整等满 idleTimeout 才允许回收。
    _lastActivity = DateTime.now();
    if (_debugFromDefine) {
      debugPrint('[companion] 租约释放（$reason），剩余 $_activeLeases');
    }
  }

  /// 停止完成后可重新启动；完成意味着已确认子进程退出。
  Future<void> stop() {
    if (_stopping != null) return _stopping!;
    final cancel = _cancelStartup;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
    return _stopping = _stop().whenComplete(() => _stopping = null);
  }

  /// 应用退出后不再接收迟到的按需启动请求。
  Future<void> shutdown() {
    _closed = true;
    return stop();
  }

  Future<void> _stop() async {
    _status = CompanionStatus.stopping;
    _readyPort.value = null;
    try {
      // Process.start 不能撤销；等待所有权交接后再终止迟到的子进程。
      await _starting;
      await _terminateProcess();
      _port = null;
      _status = CompanionStatus.stopped;
    } catch (error) {
      _lastError = 'Companion shutdown failed: $error';
      _status = CompanionStatus.failed;
      rethrow;
    }
  }

  Future<void> _terminateProcess() async {
    _disarmIdleWatch();
    final process = _process;
    if (process == null) return;
    final port = _port;
    _log.write('[stop] pid=${process.pid} port=$port');
    if (port != null) {
      try {
        await _dio
            .post<dynamic>('http://127.0.0.1:$port/shutdown')
            .timeout(exitTimeout);
      } catch (_) {
        // HTTP 失败不代表进程消失；仍须等待或终止已持有的进程。
        _log.write('[stop] /shutdown 通知失败（继续等待退出）');
      }
      try {
        await process.exitCode.timeout(exitTimeout);
      } on TimeoutException {
        _log.write('[stop] ${exitTimeout.inMilliseconds}ms 未退出，终止进程树');
        await _killProcessTree(process);
        await _awaitExitOrWarn(process);
      }
    } else {
      await _killProcessTree(process);
      await _awaitExitOrWarn(process);
    }
    await _stdoutSubscription?.cancel();
    await _stderrSubscription?.cancel();
    _stdoutSubscription = null;
    _stderrSubscription = null;
    if (identical(_process, process)) _process = null;
    _port = null;
  }

  /// 结束整棵子进程树。
  ///
  /// 只 kill 直接子进程是不够的：PATH 上的 `java` 可能是「再 exec 一个真 JVM」的包装器，
  /// companion 还会派生 `GuardCryptoService`（-Xmx1g）长驻子进程。Windows 上用
  /// `taskkill /F /T` 才能一次收干净，否则就会留下「关掉软件还有 java 在跑」。
  /// taskkill 之后仍无条件 `kill()` 一次：非零退出码不会抛异常，不能靠它判断成败。
  Future<void> _killProcessTree(Process process) async {
    if (Platform.isWindows) {
      try {
        // taskkill 本身也可能卡住（系统繁忙 / 杀软拦截），不能让它拖住退出链
        await Process.run(
          'taskkill',
          ['/F', '/T', '/PID', '${process.pid}'],
          runInShell: true,
        ).timeout(const Duration(seconds: 3));
      } catch (_) {
        // taskkill 不可用时下面的 kill 仍然生效。
      }
    }
    try {
      process.kill();
    } catch (_) {
      // 进程已消失时 kill 可能抛错，忽略即可。
    }
  }

  /// 等待退出；仍未退出则记录告警（不再抛异常，避免把「已尽力清理」升级成关闭失败）。
  Future<void> _awaitExitOrWarn(Process process) async {
    try {
      await process.exitCode.timeout(exitTimeout);
    } on TimeoutException {
      _lastError = 'companion 进程在 ${exitTimeout.inMilliseconds}ms 内未退出'
          '（pid=${process.pid}），已尝试终止进程树';
      _log.write('[stop] $_lastError');
      debugPrint('[companion] $_lastError');
    }
  }

  /// 进入 running 后启动空闲监视；重挂时取消旧计时器，避免重复。
  void _armIdleWatch() {
    _idleWatch?.cancel();
    _idleWatch = Timer.periodic(idleCheckInterval, (_) => _onIdleTick());
  }

  void _disarmIdleWatch() {
    _idleWatch?.cancel();
    _idleWatch = null;
  }

  void _onIdleTick() {
    if (!isRunning || _stopping != null || _starting != null) return;
    // 播放租约存活即视为“正在使用”：本地代理可能正持续传流，RPC 计时不可信。
    if (_activeLeases > 0) {
      _lastActivity = DateTime.now();
      return;
    }
    if (DateTime.now().difference(_lastActivity) < idleTimeout) return;
    // 空闲停用走普通 stop 链路（HTTP /shutdown → 兜底 kill）；失败静默，留待下轮。
    _log.write('[idle] 空闲停用 companion');
    unawaited(stop().catchError((Object _) {}));
  }

  String _findDefaultJarPath(String workingDirectory) {
    final candidates = [
      p.join(_applicationDirectory, 'companion/dist/companion-service.jar'),
      p.join(workingDirectory, 'companion/dist/companion-service.jar'),
      p.join(
          workingDirectory, 'xiugou-tv/companion/dist/companion-service.jar'),
      p.join(workingDirectory, '../companion/dist/companion-service.jar'),
    ];
    for (final c in candidates) {
      if (File(c).existsSync()) {
        return p.normalize(c);
      }
    }
    return p.normalize(candidates.first);
  }
}

/// 一份“播放会话正在使用 companion”的租约。
///
/// 语义：持有期间 [CompanionProcessManager] 不会因空闲而停用 companion
/// （网盘直链播放只有本地代理传流、没有 RPC，空闲计时看不到）；释放后恢复
/// 完整空闲计时。租约不阻止用户显式停用（设置页 / 退出应用）。
class CompanionLease {
  CompanionLease._(this._manager, this.reason);

  final CompanionProcessManager _manager;

  /// 谁持有（日志与单测定位用，如 `vod:playing`）。
  final String reason;

  bool _released = false;

  bool get isReleased => _released;

  /// 可重复调用；只有首次释放生效。
  void release() {
    if (_released) return;
    _released = true;
    _manager._releaseLease(reason);
  }
}
