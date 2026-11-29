import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Converts a selected local script reference into the normal config snapshot.
/// The script contents are neither read nor executed by the importer.
final class LocalPythonConfigImporter {
  static bool isScriptPath(String path) =>
      p.extension(path).toLowerCase() == '.py';

  static Future<String> configContent(String path) async {
    final api = await validateScript(path);
    final key = sha256.convert(utf8.encode(api.toString()));
    return jsonEncode({
      'sites': [
        {
          'key': 'local-py-$key',
          'name': p.basenameWithoutExtension(api.toFilePath()),
          'type': 3,
          'api': api.toString(),
        },
      ],
    });
  }

  static Future<Uri> validateScript(String path) async {
    if (!p.isAbsolute(path) || p.isRootRelative(path) || !isScriptPath(path)) {
      throw const FormatException('请选择本地 .py 文件的完整路径');
    }
    final file = File(p.normalize(path));
    final uri = file.uri;
    if (uri.host.isNotEmpty) {
      throw const FormatException('请选择本机的 .py 文件，不支持网络共享路径');
    }
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      throw FileSystemException('所选 Python 文件已不存在，请重新选择', file.path);
    }
    if (type != FileSystemEntityType.file) {
      throw FileSystemException('所选路径不是普通的 Python 文件', file.path);
    }
    return uri;
  }
}
