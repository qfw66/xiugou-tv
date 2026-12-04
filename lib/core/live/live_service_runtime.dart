import 'dart:io';

import 'package:path/path.dart' as p;

/// Paths are resolved only inside the supplied distribution; never use PATH.
abstract final class LiveServiceRuntime {
  static bool supports(String operatingSystem) =>
      operatingSystem == 'windows' || operatingSystem == 'macos';

  static String defaultRoot({
    String? operatingSystem,
    String? resolvedExecutable,
  }) {
    final system = operatingSystem ?? Platform.operatingSystem;
    final executable = resolvedExecutable ?? Platform.resolvedExecutable;
    final paths = p.Context(
      style: system == 'windows' ? p.Style.windows : p.Style.posix,
    );
    final directory = paths.dirname(executable);
    if (system == 'macos' &&
        paths.basename(directory) == 'MacOS' &&
        paths.basename(paths.dirname(directory)) == 'Contents') {
      return paths.join(
        paths.dirname(directory),
        'Resources',
        'xiugou-runtime',
        'companion',
        'dist',
      );
    }
    return paths.join(directory, 'companion', 'dist');
  }

  static String executable(
    String root,
    String extension, {
    String? operatingSystem,
  }) {
    final system = operatingSystem ?? Platform.operatingSystem;
    if (!supports(system)) {
      throw const FormatException('本机脚本服务目前支持 Windows 和 macOS');
    }
    final paths = p.Context(
      style: system == 'windows' ? p.Style.windows : p.Style.posix,
    );
    return switch (extension) {
      'py' =>
        system == 'macos'
            ? paths.join(root, 'pyruntime', 'bin', 'python3')
            : paths.join(root, 'pyruntime', 'python.exe'),
      'php' => paths.join(
        root,
        'phpruntime',
        system == 'macos' ? 'php' : 'php.exe',
      ),
      'js' || 'mjs' || 'cjs' => paths.join(
        root,
        'noderuntime',
        system == 'macos' ? 'node' : 'node.exe',
      ),
      _ => throw const FormatException('不支持的脚本运行时'),
    };
  }

  static String supervisor(String root) =>
      p.join(root, 'live-service', 'xiugou-live-service');
}
