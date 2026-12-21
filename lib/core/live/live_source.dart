import '../config/models/vod_config.dart';
import 'local_live_services.dart';

/// 自定义直播源与最后一次成功解析的频道快照。
class LiveSource {
  final String id;
  final String name;
  final String? location;
  final String? epg;
  final String? userAgent;
  final String note;
  final List<Live> channels;
  final LiveServiceSpec? service;

  const LiveSource({
    required this.id,
    required this.name,
    required this.channels,
    this.location,
    this.epg,
    this.userAgent,
    this.note = '',
    this.service,
  });
  factory LiveSource.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final name = json['name']?.toString() ?? '自定义直播';
    if (json.containsKey('service') || LiveServiceSpec.ownsSourceId(id)) {
      final service = LiveServiceSpec.read(json['service']);
      // 损坏的服务记录不可降级为直接可播放的普通订阅。
      if (service == null || service.sourceId != id) {
        return LiveSource(id: '', name: name, channels: const []);
      }
      return LiveSource(
        id: id,
        name: name,
        channels: const [],
        service: service,
      );
    }
    final rawUa = json['userAgent']?.toString().trim();
    return LiveSource(
      id: id,
      name: name,
      location: json['location']?.toString(),
      epg: json['epg']?.toString(),
      userAgent: rawUa == null || rawUa.isEmpty ? null : rawUa,
      note: json['note']?.toString().trim() ?? '',
      channels: List.unmodifiable(
        (json['channels'] is List ? json['channels'] as List : const [])
            .whereType<Map<String, dynamic>>()
            .map(Live.fromJson)
            .where((channel) => channel.url.isNotEmpty && !channel.isPlaylist),
      ),
    );
  }

  static bool isServiceChannel(Live channel) =>
      LiveServiceSpec.ownsSourceId(channel.scriptKey);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (location != null) 'location': location,
    if (epg != null) 'epg': epg,
    if (userAgent != null) 'userAgent': userAgent,
    if (note.isNotEmpty) 'note': note,
    if (service != null) 'service': service!.toJson(),
    'channels': service == null
        ? channels.map((channel) => channel.toJson()).toList()
        : const [],
  };
}

/// 浏览目录中的来源。ID 来自配置描述或持久化源，不是频道键。
class LiveCatalogSource {
  final String id;
  final String name;
  final bool canRefresh;
  final String? importedSourceId;
  final List<Live> channels;
  /// Null for ordinary sources; local services remain visible while disabled.
  final bool? serviceEnabled;

  const LiveCatalogSource({
    required this.id,
    required this.name,
    required this.canRefresh,
    required this.channels,
    this.importedSourceId,
    this.serviceEnabled,
  });
}

class LiveCatalog {
  final List<Live> channels;
  final List<String> warnings;
  List<LiveCatalogSource> get sources => const [];

  const LiveCatalog({required this.channels, this.warnings = const []});
}
