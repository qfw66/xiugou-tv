import '../../net/site_icon_url.dart';
import 'source_context.dart';

enum ConfigSourceKind { url, file }

/// 配置内容与来源同次保存；sourceKind 为 null 表示粘贴内容。
class ConfigSnapshot {
  final String rawContent;
  final ConfigSourceKind? sourceKind;
  final String? sourceLocation;
  final List<String> depotPath;
  final String? sourceIcon;

  /// 远程配置正文的解析基址，不用于标识或重新请求订阅。
  final String? contentBaseUrl;
  final bool aggregate;
  final List<ConfigLeaf> leaves;

  ConfigSnapshot({
    required this.rawContent,
    this.sourceKind,
    this.sourceLocation,
    List<String> depotPath = const [],
    this.sourceIcon,
    this.contentBaseUrl,
    this.aggregate = false,
    List<ConfigLeaf> leaves = const [],
  }) : depotPath = List.unmodifiable(depotPath), leaves = List.unmodifiable(leaves);

  factory ConfigSnapshot.fromJson(Map<String, dynamic> json) {
    if (![1, 2].contains(json['version']) || json['rawContent'] is! String) {
      throw const FormatException('当前配置快照格式无效');
    }
    final kind = switch (json['sourceKind']) {
      'url' => ConfigSourceKind.url,
      'file' => ConfigSourceKind.file,
      'paste' => null,
      _ => throw const FormatException('当前配置来源类型无效'),
    };
    final location = json['sourceLocation'];
    if (kind != null && (location is! String || location.trim().isEmpty)) {
      throw const FormatException('当前配置来源位置缺失');
    }
    final path = json['depotPath'];
    if ((path != null && (path is! List || path.any((entry) => entry is! String))) ||
        (json['contentBaseUrl'] != null && json['contentBaseUrl'] is! String)) {
      throw const FormatException('当前配置快照路径格式无效');
    }
    final aggregate = json['version'] == 2 && json['importMode'] == 'aggregate';
    if (json['version'] == 2 && (!aggregate || json['leaves'] is! List || (json['leaves'] as List).isEmpty)) {
      throw const FormatException('聚合配置快照格式无效');
    }
    final leaves = <ConfigLeaf>[];
    if (aggregate) {
      final identities = <String>{};
      for (final entry in json['leaves'] as List) {
        if (entry is! Map || entry.keys.any((key) => key is! String)) {
          throw const FormatException('聚合配置文档格式无效');
        }
        final leaf = ConfigLeaf.fromJson(Map<String, dynamic>.from(entry));
        if (!identities.add(leaf.identity) || leaves.length >= 256) {
          throw const FormatException('聚合配置文档重复或超过上限');
        }
        leaves.add(leaf);
      }
    }
    return ConfigSnapshot(
      rawContent: json['rawContent'] as String,
      aggregate: aggregate,
      leaves: leaves,
      sourceKind: kind,
      sourceLocation: kind == null ? null : location as String,
      depotPath: path == null ? const [] : (path as List).cast<String>(),
      sourceIcon: resolveSiteIconUrl(json['sourceIcon']),
      contentBaseUrl: switch (json['contentBaseUrl']) {
        final String url => url,
        _ => null,
      },
    );
  }
  bool sameContentAs(ConfigSnapshot other) {
    if (rawContent != other.rawContent ||
        sourceKind != other.sourceKind ||
        sourceLocation != other.sourceLocation ||
        sourceIcon != other.sourceIcon ||
        contentBaseUrl != other.contentBaseUrl ||
        aggregate != other.aggregate ||
        depotPath.length != other.depotPath.length ||
        leaves.length != other.leaves.length) {
      return false;
    }
    for (var i = 0; i < depotPath.length; i++) {
      if (depotPath[i] != other.depotPath[i]) return false;
    }
    for (var i = 0; i < leaves.length; i++) {
      if (!leaves[i].sameContentAs(other.leaves[i])) return false;
    }
    return true;
  }

  Map<String, dynamic> toJson() => {
    'version': aggregate ? 2 : 1,
    if (aggregate) 'importMode': 'aggregate',
    if (aggregate) 'leaves': leaves.map((leaf) => leaf.toJson()).toList(),
    'rawContent': rawContent,
    'sourceKind': sourceKind?.name ?? 'paste',
    if (sourceLocation != null) 'sourceLocation': sourceLocation,
    'depotPath': depotPath,
    if (sourceIcon != null) 'sourceIcon': sourceIcon,
    if (contentBaseUrl != null) 'contentBaseUrl': contentBaseUrl,
  };
}
