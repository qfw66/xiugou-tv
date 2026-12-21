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
    Map<String, File> files,
    Directory directory,
    String packageId, {
    required Future<int> Function(List<String>)? selectEntry,
    required Future<void> Function(String)? confirmPartial,
  }) async {
    final documents = <String, _PackageDocument>{};
    final names = files.keys.toList()..sort();
    for (final name in names) {
      if (!{
        '.json',
        '.json5',
        '.txt',
        '.conf',
        '.config',
        '',
      }.contains(p.posix.extension(name).toLowerCase())) {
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

    final referenced = <String>{};
    for (final doc in documents.values) {
      for (final url in doc.depotUrls) {
        final relative = _localReference(doc.name, url);
        if (relative == null) continue;
        final member = _member(files, relative);
        if (member == null || !documents.containsKey(member)) {
          doc.skippedUrls.add(url);
          continue;
        }
        doc.children[url] = member;
        referenced.add(member);
      }
    }

    // 只从顶层清单进入；未被清单引用的备用接口、扩展 JSON 不参与选仓。
    final hasDepot = documents.values.any((doc) => doc.depotUrls.isNotEmpty);
    final roots = documents.values.where(
      (doc) =>
          !referenced.contains(doc.name) &&
          (!hasDepot || doc.depotUrls.isNotEmpty),
    );
    final active = <String>{};
    final usable = <String, bool>{};
    bool visit(String name) {
      if (active.contains(name) || active.length >= 64) {
        throw const CatLocalPackageException('本地包的多仓引用循环或层级过深，无法导入');
      }
      if (usable.containsKey(name)) return usable[name]!;
      active.add(name);
      final doc = documents[name]!;
      for (final link in doc.children.entries) {
        if (!visit(link.value)) doc.skippedUrls.add(link.key);
      }
      _validateSites(doc, files);
      active.remove(name);
      return usable[name] =
          doc.hasLives ||
          doc.sites.length > doc.skippedSites.length ||
          doc.depotUrls.any((url) => !doc.skippedUrls.contains(url)) ||
          (!hasDepot && doc.sites.isEmpty);
    }

    final choices = [
      for (final doc in roots)
        if (visit(doc.name)) doc.name,
    ];
    if (documents.values.any(
      (doc) => doc.depotUrls.isNotEmpty && !usable.containsKey(doc.name),
    )) {
      throw const CatLocalPackageException('本地包的配置入口存在循环引用，无法导入');
    }
    if (choices.isEmpty) {
      final missing = documents.values.expand((doc) => doc.missingResources);
      throw CatLocalPackageException(
        missing.isEmpty
            ? '本地包的多仓清单引用了缺失或无法识别的包内配置，没有可用的子仓'
            : '配置缺少引用的包内 ${missing.first}，没有可用的站点',
      );
    }
    var index = 0;
    if (choices.length > 1) {
      if (selectEntry == null) {
        throw const CatLocalPackageException('本地包包含多个独立配置入口，请选择所需的配置文件');
      }
      index = await selectEntry(List.unmodifiable(choices));
      if (index < 0 || index >= choices.length) {
        throw const CatLocalPackageException('未选择本地包入口');
      }
    }
    final entry = documents[choices[index]]!;
    final selected = <_PackageDocument>{};
    void collect(_PackageDocument doc) {
      if (!selected.add(doc)) return;
      for (final child in doc.children.values) {
        collect(documents[child]!);
      }
    }

    collect(entry);
    final warning = _warning(selected);
    if (warning.isNotEmpty) {
      if (confirmPartial == null) throw CatLocalPackageException(warning);
      await confirmPartial(warning);
    }
    // 同一 ZIP 的各个入口共享发布目录，重导另一个入口时也要保留旧入口的映射。
    for (final name in usable.keys) {
      await documents[name]!.save(files[name]!);
    }
    final jars = selected.expand((doc) => doc.jars).toSet();
    if (jars.isEmpty && selected.any((doc) => doc.hasUndeclaredJar)) {
      final legacyJars = names.where(
        (name) => p.posix.extension(name).toLowerCase() == '.jar',
      );
      if (legacyJars.length == 1) jars.add(legacyJars.single);
    }
    return _LocalPackageConfig(
      configRelative: entry.name,
      jarRelative: jars.isEmpty ? null : jars.first,
      siteCount: entry.sites.length - entry.skippedSites.length,
    );
  }

  static String _warning(Set<_PackageDocument> selected) {
    final depots = <String>{};
    final resources = <String>{};
    var count = 0;
    for (final doc in selected) {
      for (final url in doc.skippedUrls) {
        depots.add(_localReference(doc.name, url)!);
      }
      resources.addAll(doc.missingResources);
      count += doc.skippedSites.length;
    }
    String preview(Set<String> values) =>
        values
            .take(3)
            .map(
              (value) => value.length > 56
                  ? '…${value.substring(value.length - 55)}'
                  : value,
            )
            .join('、') +
        (values.length > 3 ? ' 等' : '');
    return [
      if (depots.isNotEmpty)
        '将跳过 ${depots.length} 个缺失或不可用的子仓：${preview(depots)}。',
      if (count > 0) '将跳过 $count 个缺少资源的站点：${preview(resources)}。',
    ].join('\n');
  }

  static void _validateSites(
    _PackageDocument document,
    Map<String, File> files,
  ) {
    for (final (index, site) in document.sites.indexed) {
      final api = site.api.trim();
      if (api.isEmpty) continue;
      // type:4 始终是 HTTP；脚本后缀和继承的 spider 不改变其引擎。
      if (site.type == 4) continue;
      if (site.isJavaScriptSource || site.isPythonSource) {
        _requireResource(
          files,
          document,
          index,
          api,
          site.isPythonSource ? 'Python' : 'JS',
        );
        final ext = site.ext?.trim();
        if (ext != null && _hasScriptSuffix(ext)) {
          _requireResource(files, document, index, ext, '脚本扩展');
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
          _hasEmbeddedJs(ext) ||
          api == 'csp_GM' ||
          api == 'GM' ||
          api == 'catnode') {
        continue;
      }
      if (site.isJarSource || site.type == 3) {
        final jar = site.jar?.trim() ?? '';
        if (jar.isEmpty) {
          // 正式版允许省略声明；保留原文，由现有内置爬虫/类加载器解析。
          document.hasUndeclaredJar = true;
        } else {
          final member = _requireResource(files, document, index, jar, 'JAR');
          if (member != null) document.jars.add(member);
        }
        continue;
      }
      if (!site.usesCompanion && {0, 1, 2}.contains(site.type)) continue;
      throw CatLocalPackageException(
        '配置中第 ${index + 1} 个站点的引擎无法识别，请使用现有引擎支持的 api/type 声明',
      );
    }
  }

  static const generatedEntry = 'xiugou-sites.json';

  static Future<_LocalPackageConfig> _scriptConfig(
    Map<String, File> files,
    Directory directory,
    String packageId,
  ) async {
    final scripts = <String>[];
    for (final name in files.keys) {
      final parts = name.split('/');
      if (parts.any(
        (part) =>
            part.startsWith('.') ||
            const {'__MACOSX', '__pycache__', 'node_modules'}.contains(part),
      )) {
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
      throw const CatLocalPackageException(
        '本地包已有同名文件 xiugou-sites.json，无法生成配置',
      );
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
            'js': {
              'localSha256': (await sha256.bind(files[name]!.openRead()).first)
                  .toString(),
            },
          },
      });
    }
    final output = File(p.join(directory.path, entry));
    await output.create(exclusive: true);
    await output.writeAsString(jsonEncode({'sites': sites}), flush: true);
    return _LocalPackageConfig(
      configRelative: entry,
      jarRelative: null,
      siteCount: sites.length,
    );
  }

  static bool _isHttp(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  static bool _hasScriptSuffix(String value, {bool javascriptOnly = false}) {
    if (value.contains(r'$$$') ||
        value.startsWith('{') ||
        value.startsWith('[')) {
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
    _PackageDocument document,
    int index,
    String reference,
    String kind,
  ) {
    final relative = _localReference(document.name, reference);
    if (relative == null) return null;
    final member = _member(files, relative);
    if (member == null) {
      document.skippedSites.add(index);
      final site = document.sites[index];
      final label = site.name.trim().isEmpty ? site.key : site.name.trim();
      document.missingResources.add(
        '$label（$kind ${p.posix.basename(relative)}）',
      );
    }
    return member;
  }

  /// 仅核对包内相对资源；网络引用保留原文，不下载，不改写 MD5 后缀。
  static String? _localReference(String config, String reference) {
    final value = reference.split(';').first.trim().replaceAll('\\', '/');
    if (_isHttp(value)) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.hasScheme ||
        uri.hasAuthority ||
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
    if (relative == '..' ||
        relative.startsWith('../') ||
        relative.contains(':')) {
      throw const CatLocalPackageException('本地包配置的资源路径越出了包目录，无法导入');
    }
    return relative;
  }
}
