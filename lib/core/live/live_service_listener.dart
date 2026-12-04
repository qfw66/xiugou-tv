import 'dart:io';

/// lsof's field output distinguishes listeners from ordinary outbound TCP.
abstract final class LiveServiceListener {
  static Future<bool> ownsMacListener(
    int pid,
    int port, {
    bool shareLan = false,
  }) async {
    final result = await Process.run('/usr/sbin/lsof', [
      '-nP',
      '-a',
      '-p',
      '$pid',
      '-i',
      '-Ts',
      '-F0pftPnT',
    ], includeParentEnvironment: false).timeout(const Duration(seconds: 3));
    // lsof returns 1 when this PID currently has no Internet sockets.
    if (result.exitCode == 1 &&
        (result.stdout as String).isEmpty &&
        (result.stderr as String).isEmpty) {
      return false;
    }
    if (result.exitCode != 0) {
      throw const FormatException('无法核对本机监听端口');
    }
    return parseMacListeners(
      result.stdout as String,
      pid,
      port,
      shareLan: shareLan,
    );
  }

  static bool parseMacListeners(
    String fields,
    int pid,
    int port, {
    bool shareLan = false,
  }) {
    int? owner;
    String? descriptor, family, protocol, name, state;
    var owned = false;
    void finish() {
      if (owner != pid || descriptor == null) return;
      if (protocol == 'UDP') {
        throw const FormatException('脚本服务应只打开一个本机 HTTP 监听端口');
      }
      if (protocol != 'TCP' || state != 'LISTEN') return;
      final allowed = shareLan
          ? {'*:$port', '0.0.0.0:$port'}
          : {'127.0.0.1:$port'};
      if (family != 'IPv4' || !allowed.contains(name)) {
        throw FormatException(
          shareLan ? '共享服务必须监听指定的 0.0.0.0 端口' : '脚本服务必须只监听指定的本机回环端口',
        );
      }
      owned = true;
    }

    for (final raw in fields.split('\u0000')) {
      // lsof separates process/file records with a newline even with -F0.
      final field = raw.replaceFirst(RegExp(r'^[\r\n]+'), '');
      if (field.isEmpty) continue;
      final value = field.substring(1);
      switch (field[0]) {
        case 'p':
          finish();
          owner = int.tryParse(value);
          descriptor = family = protocol = name = state = null;
        case 'f':
          finish();
          descriptor = value;
          family = protocol = name = state = null;
        case 't':
          family = value;
        case 'P':
          protocol = value;
        case 'n':
          name = value;
        case 'T':
          if (value.startsWith('ST=')) state = value.substring(3);
      }
    }
    finish();
    return owned;
  }
}
