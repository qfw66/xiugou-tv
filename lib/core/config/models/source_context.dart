import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'vod_config.dart';

/// Playback resources belong to a document, independently of its position in a depot.
class SourceContext {
  final String identity;
  final String label;
  final String? baseUrl;
  final String? localPackageRoot;
  final String? spider;
  final List<Parse> parses;
  final List<String> flags;
  final List<FlagRule> rules;
  final List<String> ads;
  final Map<String, String> headers;

  const SourceContext({required this.identity, required this.label,
    this.baseUrl, this.localPackageRoot, this.spider, this.parses = const [],
    this.flags = const [], this.rules = const [], this.ads = const [],
    this.headers = const {}});

  static String documentIdentity(String location) =>
      sha256.convert(utf8.encode(location)).toString();

  String siteIdentity(String key) =>
      'source:$identity:${Uri.encodeComponent(key)}';
}

/// A self-contained document in an aggregate snapshot; never a flattened config.
class ConfigLeaf {
  final String identity;
  final String location;
  final String label;
  final String rawContent;
  final String? baseUrl;
  final String? localPackageRoot;
  final List<String> path;

  ConfigLeaf({required this.identity, required this.location, required this.label,
    required this.rawContent, this.baseUrl, this.localPackageRoot,
    List<String> path = const []}) : path = List.unmodifiable(path);

  factory ConfigLeaf.fromJson(Map<String, dynamic> json) {
    if (json['identity'] is! String || json['location'] is! String ||
        json['label'] is! String || json['rawContent'] is! String ||
        json['identity'] != SourceContext.documentIdentity(json['location'] as String)) {
      throw const FormatException('聚合配置文档格式无效');
    }
    final path = json['path'];
    if (path is! List || path.any((entry) => entry is! String) || path.length > 8 ||
        (json['baseUrl'] != null && json['baseUrl'] is! String) ||
        (json['localPackageRoot'] != null && json['localPackageRoot'] is! String)) {
      throw const FormatException('聚合配置文档路径格式无效');
    }
    return ConfigLeaf(identity: json['identity'] as String,
      location: json['location'] as String, label: json['label'] as String,
      rawContent: json['rawContent'] as String, baseUrl: json['baseUrl'] as String?,
      localPackageRoot: json['localPackageRoot'] as String?,
      path: path.cast<String>());
  }
  bool sameContentAs(ConfigLeaf other) {
    if (identity != other.identity ||
        location != other.location ||
        label != other.label ||
        rawContent != other.rawContent ||
        baseUrl != other.baseUrl ||
        localPackageRoot != other.localPackageRoot ||
        path.length != other.path.length) {
      return false;
    }
    for (var i = 0; i < path.length; i++) {
      if (path[i] != other.path[i]) return false;
    }
    return true;
  }

  Map<String, dynamic> toJson() => {
    'identity': identity, 'location': location, 'label': label,
    'rawContent': rawContent, 'path': path,
    if (baseUrl != null) 'baseUrl': baseUrl,
    if (localPackageRoot != null) 'localPackageRoot': localPackageRoot,
  };
}
