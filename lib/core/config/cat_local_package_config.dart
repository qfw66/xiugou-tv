part of 'cat_local_package.dart';

/// 只读取配置结构和资源引用；引擎执行仍由 Site 与现有运行时负责。
class _LocalPackageConfig {
  const _LocalPackageConfig({
    required this.configRelative,
    required this.jarRelative,
    required this.siteCount,
  });

  final String configRelative;
  final String? jarRelative;
  final int siteCount;

  static Future<_LocalPackageConfig> select(
    Map<String, File> files, Directory directory, String packageId,
  ) async {
    final documents = <String, _PackageDocument>{};
    final names = files.keys.toList()..sort();
    for (final name in names) {
      if (!{'.json', '.json5', '.txt', '.conf', '.config', ''}
          .contains(p.posix.extension(name).toLowerCase())) {
        continue;
      }
      try {
        final document = _PackageDocument.decode(
          name,
          ConfigDecoder.decode(await files[name]!.readAsString()),
        );
        if (document != null) documents[name] = document;
      } on FormatException {
        // 资源 JSON、说明文本及不可解码的旁文件不作为配置入口。
      } on TypeError {
        // 与 VodConfig 字段类型不兼容的对象不能作为有效入口。
      }
    }
    if (documents.isEmpty) {
      return _scriptConfig(files, directory, packageId);
    }

    // 多仓的本地子配置是被引用的叶子，不与入口清单争夺优先级。
    final children = <String, Set<String>>{};
    final referenced = <String>{};
    for (final document in documents.values) {
      final links = <String>{};
      for (final url in document.depotUrls ?? const <String>[]) {
        final relative = _localReference(document.name, url);
        if (relative == null) continue;
        final member = _member(files, relative);
        if (member == null || !documents.containsKey(member)) {
          throw const CatLocalPackageException(
            '本地包的多仓清单引用了缺失或无法识别的包内配置，请保留完整目录后重试',
          );
        }
        links.add(member);
        referenced.add(member);
      }
      children[document.name] = links;
    }
    final roots = documents.keys
        .where((key) => !referenced.contains(key))
        .toList();
    if (roots.length != 1) {
      throw CatLocalPackageException(
        roots.isEmpty
            ? '本地包的配置入口存在循环引用，无法导入'
            : '本地包包含多个独立配置入口，无法自动选择。'
                '请解压后选择所需的配置文件，或用一份多仓清单明确入口。',
      );
    }

    final active = <String>{};
    final visited = <String>{};
    final jars = <String>{};
    var hasUndeclaredJar = false;
    void visit(String name) {
      if (active.contains(name) || active.length >= 64) {
        throw const CatLocalPackageException('本地包的多仓引用循环或层级过深，无法导入');
      }
      if (!visited.add(name)) return;
      active.add(name);
      final document = documents[name]!;
      for (final (index, site) in document.sites.indexed) {
        final api = site.api.trim();
        if (api.isEmpty) continue;
        // type:4 始终是 HTTP；脚本后缀和继承的 spider 不改变其引擎。
        if (site.type == 4) continue;
        if (site.isJavaScriptSource || site.isPythonSource) {
          _requireResource(
            files, name, api, site.isPythonSource ? 'Python' : 'JS',
          );
          final ext = site.ext?.trim();
          if (ext != null && _hasScriptSuffix(ext)) {
            _requireResource(files, name, ext, '脚本扩展');
          }
          continue;
        }
        if (api.toLowerCase().contains('.php')) {
          if (!_isHttp(api)) {
            throw const CatLocalPackageException(
              'PHP 站点需要 HTTP(S) 服务地址，不能直接执行包内 PHP 文件',
            );
          }
          continue;
        }
        // 保留现有工厂的配置契约；这里的资源检查不证明脚本能被运行时执行。
        final ext = site.ext?.trim() ?? '';
        if ((_isHttp(ext) && _hasScriptSuffix(ext, javascriptOnly: true)) ||
            _hasEmbeddedJs(ext) || api == 'csp_GM' || api == 'GM' ||
            api == 'catnode') {
          continue;
        }
        if (site.isJarSource || site.type == 3) {
          final jar = site.jar?.trim() ?? '';
          if (jar.isEmpty) {
            // 正式版允许省略声明；保留原文，由现有内置爬虫/类加载器解析。
            hasUndeclaredJar = true;
          } else {
            final member = _requireResource(files, name, jar, 'JAR');
            if (member != null) jars.add(member);
          }
          continue;
        }
        if (!site.usesCompanion && {0, 1, 2}.contains(site.type)) continue;
        throw CatLocalPackageException(
          '配置中第 ${index + 1} 个站点的引擎无法识别，请使用现有引擎支持的 api/type 声明',
        );
      }
      for (final child in children[name]!) {
        visit(child);
      }
      active.remove(name);
    }

    visit(roots.single);
    if (visited.length != documents.length) {
      throw const CatLocalPackageException('本地包包含循环引用的独立配置，无法确定完整入口');
    }
    // 兼容没有 jar/spider 声明但只附一个 JAR 的旧包；多个 JAR 不盲选。
    if (jars.isEmpty && hasUndeclaredJar) {
      final legacyJars = names
          .where((name) => p.posix.extension(name).toLowerCase() == '.jar')
          .toList();
      if (legacyJars.length == 1) jars.add(legacyJars.single);
    }
    final entry = documents[roots.single]!;
    return _LocalPackageConfig(
      configRelative: entry.name,
      jarRelative: jars.isEmpty ? null : jars.first,
      siteCount: entry.sites.length,
    );
  }

  static const generatedEntry = 'xiugou-sites.json';

  static Future<_LocalPackageConfig> _scriptConfig(
    Map<String, File> files, Directory directory, String packageId,
  ) async {
    final scripts = <String>[];
    for (final name in files.keys) {
      final parts = name.split('/');
      if (parts.any((part) => part.startsWith('.') ||
          const {'__MACOSX', '__pycache__', 'node_modules'}.contains(part))) {
        continue;
      }
      final file = parts.last.toLowerCase();
      if (file == '__init__.py' || file.endsWith('.config.js')) continue;
      if (file.endsWith('.py') || file.endsWith('.js')) scripts.add(name);
    }
    if (scripts.isEmpty) {
      throw const CatLocalPackageException(
        '本地包缺少可识别的 JSON 配置入口或 .py、.js 站点脚本。',
      );
    }
    scripts.sort();
    const entry = generatedEntry;
    if (files.keys.any((name) => name.toLowerCase() == entry)) {
      throw const CatLocalPackageException('本地包已有同名文件 xiugou-sites.json，无法生成配置');
    }
    final sites = <Map<String, Object>>[];
    for (final name in scripts) {
      final suffix = p.posix.extension(name).toLowerCase().substring(1);
      final identity = sha256.convert(utf8.encode('$packageId/$name'));
      // Store relative, escaped names so promotion out of staging keeps working.
      sites.add({
        'key': 'local-$suffix-$identity',
        'name': p.posix.basenameWithoutExtension(name),
        'type': 3,
        'api': './${name.split('/').map(Uri.encodeComponent).join('/')}',
        if (suffix == 'js')
          'ext': {
            'js': {'localSha256': (await sha256.bind(files[name]!.openRead()).first).toString()},
          },
      });
    }
    final output = File(p.join(directory.path, entry));
    await output.create(exclusive: true);
    await output.writeAsString(jsonEncode({'sites': sites}), flush: true);
    return _LocalPackageConfig(configRelative: entry, jarRelative: null, siteCount: sites.length);
  }

  static bool _isHttp(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  static bool _hasScriptSuffix(String value, {bool javascriptOnly = false}) {
    if (value.contains(r'$$$') || value.startsWith('{') || value.startsWith('[')) {
      return false;
    }
    final uri = Uri.tryParse(value.split(';').first);
    if (uri == null) return false;
    final extensions = javascriptOnly ? {'.js'} : {'.js', '.mjs', '.py'};
    return extensions.contains(p.posix.extension(uri.path).toLowerCase());
  }

  static bool _hasEmbeddedJs(String ext) {
    final decoded = ConfigDecoder.decode(ext);
    return decoded is Map && decoded['js'] != null;
  }

  static String? _member(Map<String, File> files, String name) {
    if (files.containsKey(name)) return name;
    if (!Platform.isWindows) return null;
    final matches = files.keys
        .where((key) => key.toLowerCase() == name.toLowerCase())
        .toList();
    return matches.length == 1 ? matches.single : null;
  }

  static String? _requireResource(
    Map<String, File> files,
    String config,
    String reference,
    String kind,
  ) {
    final relative = _localReference(config, reference);
    if (relative == null) return null;
    final member = _member(files, relative);
    if (member == null) {
      throw CatLocalPackageException('配置缺少引用的包内 $kind 文件，请保留原始目录结构后重试');
    }
    return member;
  }

  /// 仅核对包内相对资源；网络引用保留原文，不下载，不改写 MD5 后缀。
  static String? _localReference(String config, String reference) {
    final value = reference.split(';').first.trim().replaceAll('\\', '/');
    if (_isHttp(value)) return null;
    final uri = Uri.tryParse(value);
    if (uri == null || uri.hasScheme || uri.hasAuthority ||
        value.startsWith('/')) {
      throw const CatLocalPackageException('本地包配置引用了包外或无效的资源路径，无法导入');
    }
    final decoded = uri.pathSegments.join('/').replaceAll('\\', '/');
    if (p.posix.isAbsolute(decoded)) {
      throw const CatLocalPackageException('本地包配置引用了包外资源路径，无法导入');
    }
    final relative = p.posix.normalize(
      p.posix.join(p.posix.dirname(config), decoded),
    );
    if (relative == '..' || relative.startsWith('../') || relative.contains(':')) {
      throw const CatLocalPackageException('本地包配置的资源路径越出了包目录，无法导入');
    }
    return relative;
  }
}

class _PackageDocument {
  const _PackageDocument(this.name, this.sites, {this.depotUrls});

  final String name;
  final List<Site> sites;
  final List<String>? depotUrls;

  static _PackageDocument? decode(String name, dynamic decoded) {
    if (decoded is Map) {
      final json = Map<String, dynamic>.from(decoded);
      final sites = json['sites'];
      final references = sites is List
          ? sites.whereType<Map>().where(Site.isConfigReference).toList()
          : const <Map>[];
      final urls = json['urls'];
      if (references.isNotEmpty ||
          (!(sites is List && sites.isNotEmpty) && urls is List)) {
        final entries = <String>[];
        for (final item in [if (urls is List) ...urls, ...references]) {
          final url = (item is Map ? item['url'] : item)?.toString().trim() ?? '';
          if (url.isNotEmpty) entries.add(url);
        }
        if (entries.isNotEmpty) {
          return _PackageDocument(
            name, VodConfig.fromJson(json).sites, depotUrls: entries,
          );
        }
      }
      if (sites is! List && json['websites'] is! List && json['lives'] is! List) {
        return null;
      }
      return _PackageDocument(name, VodConfig.fromJson(json).sites);
    }
    // 与 ConfigRepository 已有的 CMS 资源站清单入口保持一致。
    if (decoded is List) {
      final sites = <Site>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final api = item['api']?.toString().trim() ?? '';
        if (!_LocalPackageConfig._isHttp(api) ||
            (!item.containsKey('apiType') && !item.containsKey('name'))) {
          continue;
        }
        sites.add(Site.fromJson({
          'key': api,
          'api': api,
          'name': item['name']?.toString() ?? '',
          'type': item['apiType']?.toString().trim().toLowerCase() == 'xml' ? 0 : 1,
        }));
      }
      if (sites.isNotEmpty) return _PackageDocument(name, sites);
    }
    return null;
  }
}
