part of 'cat_local_package.dart';

/// 只在 ZIP 的暂存副本中修正地址。保留未知字段、站点顺序和校验后缀。
class _PackageDocument {
  _PackageDocument(this.name, this.sites, {this.json, this.hasLives = false});

  final String name;
  final List<Site> sites;
  final Map<String, dynamic>? json;
  final bool hasLives;
  final depotUrls = <String>[];
  final children = <String, String>{};
  final skippedUrls = <String>{};
  final skippedSites = <int>{};
  final missingResources = <String>{};
  final jars = <String>{};
  bool hasUndeclaredJar = false;
  bool _changed = false;

  static _PackageDocument? decode(String name, dynamic decoded) {
    if (decoded is List) {
      final sites = <Site>[];
      for (final item in decoded.whereType<Map>()) {
        final api = item['api']?.toString().trim() ?? '';
        if (!_LocalPackageConfig._isHttp(api) ||
            (!item.containsKey('apiType') && !item.containsKey('name'))) {
          continue;
        }
        sites.add(
          Site.fromJson({
            'key': api,
            'api': api,
            'name': item['name']?.toString() ?? '',
            'type': item['apiType']?.toString().trim().toLowerCase() == 'xml'
                ? 0
                : 1,
          }),
        );
      }
      return sites.isEmpty ? null : _PackageDocument(name, sites);
    }
    if (decoded is! Map) return null;
    final data = Map<String, dynamic>.from(decoded);
    final rows = data['sites'];
    final urls = data['urls'];
    final references = rows is List
        ? rows.whereType<Map>().where(Site.isConfigReference).toList()
        : const <Map>[];
    final useUrls = references.isNotEmpty || !(rows is List && rows.isNotEmpty);
    if (rows is! List &&
        data['websites'] is! List &&
        data['lives'] is! List &&
        urls is! List) {
      return null;
    }

    var changed = false;
    String rewrite(String raw) {
      final value = raw.trim();
      if (!_android.hasMatch(value)) return raw;
      changed = true;
      return _relativeAndroidPath(name, value);
    }

    void field(Map map, String key) {
      final value = map[key];
      if (value is String) map[key] = rewrite(value);
    }

    field(data, 'spider');
    if (rows is List) {
      for (final row in rows.whereType<Map>()) {
        if (Site.isConfigReference(row)) {
          field(row, 'url');
        } else {
          for (final key in ['api', 'jar', 'ext']) {
            field(row, key);
          }
        }
      }
    }
    if (useUrls && urls is List) {
      for (final (i, item) in urls.indexed) {
        if (item is Map) field(item, 'url');
        if (item is String) urls[i] = rewrite(item);
      }
    }
    final config = VodConfig.fromJson(data);
    final document = _PackageDocument(
      name,
      config.sites,
      json: data,
      hasLives: config.lives.isNotEmpty,
    ).._changed = changed;
    for (final row in [if (useUrls && urls is List) ...urls, ...references]) {
      final url = _url(row);
      if (url.isNotEmpty) document.depotUrls.add(url);
    }
    if (document.depotUrls.isEmpty &&
        rows is! List &&
        data['websites'] is! List &&
        data['lives'] is! List) {
      return null;
    }
    return document;
  }

  static String _url(dynamic row) =>
      (row is Map ? row['url'] : row)?.toString().trim() ?? '';

  static final _android = RegExp(
    r'^(?:clan|file)://localhost/',
    caseSensitive: false,
  );

  static String _relativeAndroidPath(String config, String value) {
    // 在 Uri 归一化之前检查原始分段，避免绝对 URI 吞掉越界的 ..。
    final tail = value.substring(_android.firstMatch(value)!.end);
    final path = tail.split(';').first;
    const invalid = CatLocalPackageException('本地包配置引用了无效的安卓资源路径，无法导入');
    if (path.contains(RegExp(r'[?#]'))) throw invalid;
    final List<String> parts;
    try {
      final escapes = RegExp(r'(?:%[0-9a-fA-F]{2})+');
      parts = path
          .split('/')
          .map(
            (part) => part.replaceAllMapped(
              escapes,
              (match) => Uri.decodeComponent(match[0]!),
            ),
          )
          .toList();
    } on FormatException {
      throw invalid;
    } on ArgumentError {
      throw invalid;
    }
    for (final part in parts) {
      if (part.isEmpty ||
          part == '.' ||
          part == '..' ||
          part.contains(RegExp(r'[/\\:\x00]'))) {
        throw invalid;
      }
    }
    final relative = p.posix.relative(
      '/${parts.join('/')}',
      from: p.posix.dirname('/$config'),
    );
    final encoded = relative.split('/').map(Uri.encodeComponent).join('/');
    return '${encoded.startsWith('../') ? '' : './'}$encoded${tail.substring(path.length)}';
  }

  Future<void> save(File file) async {
    final data = json;
    if (data == null ||
        (!_changed && skippedUrls.isEmpty && skippedSites.isEmpty)) {
      return;
    }
    final urls = data['urls'];
    if (urls is List && skippedUrls.isNotEmpty) {
      urls.removeWhere((item) => skippedUrls.contains(_url(item)));
    }
    final rows = data['sites'];
    if (rows is List) {
      var index = 0;
      rows.removeWhere((row) {
        if (row is! Map<String, dynamic>) return false;
        if (Site.isConfigReference(row)) return skippedUrls.contains(_url(row));
        return skippedSites.contains(index++);
      });
    }
    await file.writeAsString(jsonEncode(data), flush: true);
  }
}
