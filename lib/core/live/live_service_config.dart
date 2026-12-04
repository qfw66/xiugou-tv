import 'dart:convert';

/// The origin is retained only after the user approves execution and updates.
enum LiveServiceCodeSource { remote, local, inline }

enum LiveServicePhpMode { cli, router }

class LiveServiceConfig {
  static const defaultPort = 9978;
  final LiveServiceCodeSource source;
  final String location;
  final int updateHours;
  final bool shareLan, restartOnExit;
  final String userAgent, proxy;
  final List<String> arguments;
  final Map<String, String> environment;
  final LiveServicePhpMode phpMode;

  LiveServiceConfig({
    required this.source,
    this.location = '',
    this.updateHours = 24,
    this.shareLan = false,
    this.restartOnExit = false,
    this.userAgent = '',
    this.proxy = '',
    List<String> arguments = const [],
    Map<String, String> environment = const {},
    this.phpMode = LiveServicePhpMode.cli,
  }) : arguments = List.unmodifiable(arguments),
       environment = Map.unmodifiable(environment) {
    validate();
  }

  bool get canUpdate =>
      source != LiveServiceCodeSource.inline && updateHours > 0;

  void validate() {
    if (updateHours < 0 || updateHours > 87600) {
      throw const FormatException('自动更新小时须为 0–87600，0 表示关闭');
    }
    if (source != LiveServiceCodeSource.inline && location.trim().isEmpty) {
      throw const FormatException('请填写代码来源');
    }
    if (userAgent.length > 2048 || RegExp(r'[\r\n\x00]').hasMatch(userAgent)) {
      throw const FormatException('拉取 UA 无效');
    }
    if (proxy.isNotEmpty) {
      final uri = Uri.tryParse(proxy);
      if (uri == null ||
          uri.scheme != 'http' ||
          uri.host.isEmpty ||
          !uri.hasPort ||
          uri.port < 1 ||
          uri.port > 65535 ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment ||
          (uri.path.isNotEmpty && uri.path != '/')) {
        throw const FormatException('拉取代理须为 http://主机:端口');
      }
    }
    if (arguments.length > 128 ||
        arguments.any((v) => v.contains('\u0000')) ||
        arguments.fold<int>(0, (n, v) => n + v.length) > 16384) {
      throw const FormatException('附加启动参数无效或过长');
    }
    if (environment.length > 128 ||
        environment.entries.any(
          (e) =>
              !RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$').hasMatch(e.key) ||
              e.value.contains('\u0000'),
        ) ||
        environment.entries.fold<int>(
              0,
              (n, e) => n + e.key.length + e.value.length,
            ) >
            32768) {
      throw const FormatException('环境变量无效或过长');
    }
    // Windows environment names are case insensitive. Keep the binding and
    // isolated working directories under the host's control.
    const reserved = {
      'HOST',
      'PORT',
      'LIVE_PLAYLIST_PATH',
      'HOME',
      'USERPROFILE',
      'TEMP',
      'TMP',
      'SYSTEMROOT',
      'WINDIR',
      'SYSTEMDRIVE',
      'NODE_OPTIONS',
      'PYTHONHOME',
      'PYTHONPATH',
      'PHPRC',
      'PHP_INI_SCAN_DIR',
    };
    if (environment.keys.any((key) => reserved.contains(key.toUpperCase()))) {
      throw const FormatException('环境变量不能覆盖宿主地址、端口或运行时隔离设置');
    }
    if (environment.keys.map((key) => key.toUpperCase()).toSet().length !=
        environment.length) {
      throw const FormatException('环境变量名称重复');
    }
  }

  /// Tokenizes quotes and escaped quotes/spaces without interpolation or a
  /// shell. JSON arrays remain supported for exact empty/complex arguments.
  static List<String> parseArguments(String text) {
    if (text.trim().isEmpty) return const [];
    if (text.trimLeft().startsWith('[')) {
      Object? value;
      try {
        value = jsonDecode(text);
      } catch (_) {
        throw const FormatException('启动参数 JSON 数组无效');
      }
      if (value is! List || value.any((v) => v is! String)) {
        throw const FormatException('启动参数必须是字符串数组');
      }
      return value.cast<String>();
    }
    final result = <String>[];
    var word = StringBuffer();
    String? quote;
    var started = false;
    for (var i = 0; i < text.length; i++) {
      final character = text[i];
      if (character == r'\' && i + 1 < text.length) {
        final next = text[i + 1];
        if (next == quote ||
            (quote == null &&
                (next == '"' || next == "'" || RegExp(r'\s').hasMatch(next))) ||
            (next == r'\' &&
                quote != null &&
                i + 2 < text.length &&
                text[i + 2] == quote)) {
          word.write(next);
          started = true;
          i++;
          continue;
        }
      }
      if (quote != null) {
        if (character == quote) {
          quote = null;
        } else {
          word.write(character);
        }
        started = true;
      } else if (character == '"' || character == "'") {
        quote = character;
        started = true;
      } else if (RegExp(r'\s').hasMatch(character)) {
        if (started) {
          result.add(word.toString());
          word = StringBuffer();
          started = false;
        }
      } else {
        word.write(character);
        started = true;
      }
    }
    if (quote != null) throw const FormatException('启动参数中的引号未闭合');
    if (started) result.add(word.toString());
    return result;
  }

  static Map<String, String> parseEnvironment(String text) {
    final result = <String, String>{};
    for (final line in const LineSplitter().convert(text)) {
      if (line.trim().isEmpty) continue;
      final separator = line.indexOf('=');
      if (separator < 1) throw const FormatException('环境变量请每行填写 k=v');
      final key = line.substring(0, separator).trim();
      if (result.containsKey(key)) throw const FormatException('环境变量名称重复');
      result[key] = line.substring(separator + 1);
    }
    return result;
  }

  Map<String, Object> toJson() => {
    'source': source.name,
    'location': location,
    'updateHours': updateHours,
    'shareLan': shareLan,
    'restartOnExit': restartOnExit,
    'userAgent': userAgent,
    'proxy': proxy,
    'arguments': arguments,
    'environment': environment,
    'phpMode': phpMode.name,
  };

  static LiveServiceConfig? read(Object? value) {
    if (value is! Map) return null;
    try {
      return LiveServiceConfig(
        source: LiveServiceCodeSource.values.byName(value['source'] as String),
        location: value['location'] as String,
        updateHours: value['updateHours'] as int,
        shareLan: value['shareLan'] as bool,
        restartOnExit: value['restartOnExit'] as bool,
        userAgent: value['userAgent'] as String,
        proxy: value['proxy'] as String,
        arguments: (value['arguments'] as List).cast<String>(),
        environment: (value['environment'] as Map).cast<String, String>(),
        phpMode: LiveServicePhpMode.values.byName(value['phpMode'] as String),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LiveServiceConfig &&
      jsonEncode(toJson()) == jsonEncode(other.toJson());
  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}
