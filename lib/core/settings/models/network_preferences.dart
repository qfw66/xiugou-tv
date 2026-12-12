/// 安全 DNS（DoH）可选服务。
class DohProviderOption {
  final String value;
  final String label;

  /// RFC 8484 端点（`application/dns-message`）；关闭 / 自定义为 null。
  final String? endpoint;

  const DohProviderOption(this.value, this.label, this.endpoint);
}

enum OutboundProxyMode { legacy, direct, system, manual }

/// 应用内网络偏好。
///
/// 持久化于应用数据目录的 `network_preferences.json`（version 1）。
/// 读取规则：结构 / 版本 / 字段类型非法视为损坏并抛出 [FormatException]（调用方保留原文件）；
/// 不认识的服务名、或自定义 URL 不合法时按「关闭」运行，不静默改写文件。
/// 缺省或不认识的代理模式沿用原策略；不合法的代理地址不返回给调用方。
///
/// 安全 DNS 只影响应用内 Dart 侧 HTTP 请求；mpv 与 Companion 不经过 DoH。
class NetworkPreferences {
  static const int formatVersion = 1;

  static const String off = 'off';
  static const String custom = 'custom';

  /// 内置服务一律走 RFC 8484 线格式（`/dns-query`），三家都支持同一协议，
  /// 自定义地址也按同一协议请求。
  static const List<DohProviderOption> providers = [
    DohProviderOption(off, '关闭（系统 DNS）', null),
    DohProviderOption(
      'alidns',
      '阿里 DNS（dns.alidns.com）',
      'https://dns.alidns.com/dns-query',
    ),
    DohProviderOption(
      'dnspod',
      '腾讯 DNSPod（doh.pub）',
      'https://doh.pub/dns-query',
    ),
    DohProviderOption(
      'cloudflare',
      'Cloudflare（cloudflare-dns.com）',
      'https://cloudflare-dns.com/dns-query',
    ),
    DohProviderOption(custom, '自定义', null),
  ];

  /// 当前选择的服务（[providers] 的 value）
  final String dohProvider;

  /// 自定义 DoH 地址（仅 [dohProvider] 为 [custom] 时生效；切走后保留以便切回）
  final String customDohUrl;

  /// [OutboundProxyMode.legacy] 保留各请求既有的代理路径，不等同于强制系统代理或直连。
  final OutboundProxyMode proxyMode;

  /// 手动 HTTP 代理的 `host:port`；切换模式时保留有效地址。
  final String customProxyAddress;

  const NetworkPreferences({
    this.dohProvider = off,
    this.customDohUrl = '',
    this.proxyMode = OutboundProxyMode.legacy,
    this.customProxyAddress = '',
  });

  static final _proxyAuthority = RegExp(
    r'^(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9.-]+):([0-9]+)$',
  );
  static final _dnsLabel = RegExp(
    r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$',
  );

  static Uri _requireProxyAddress(String raw) {
    final value = raw.trim();
    if (value.isEmpty) throw const FormatException('请输入代理地址');
    if (value.contains('@')) throw const FormatException('代理地址不能包含账号密码');
    final match = _proxyAuthority.firstMatch(value);
    if (match == null) {
      throw const FormatException('请输入主机:端口，IPv6 地址须加方括号');
    }
    final port = int.tryParse(match[2]!, radix: 10);
    if (port == null || port < 1 || port > 65535) {
      throw const FormatException('代理端口须为 1–65535');
    }
    final host = match[1]!;
    if (!host.startsWith('[')) {
      final name = host.endsWith('.')
          ? host.substring(0, host.length - 1)
          : host;
      if (name.length > 253 || !name.split('.').every(_dnsLabel.hasMatch)) {
        throw const FormatException('代理主机名格式不正确');
      }
    }
    final uri = Uri.tryParse('//$host:$port');
    if (uri == null) throw const FormatException('代理主机名或 IP 地址格式不正确');
    return uri;
  }

  /// 解析不含凭据的 HTTP 代理地址；支持域名、IPv4 和带方括号的 IPv6（不含 zone ID）。
  /// 返回无 scheme 的 URI，使 [Uri.authority] 保留显式端口（包括 80）。
  static Uri? parseCustomProxyAddress(String raw) {
    try {
      return _requireProxyAddress(raw);
    } on FormatException {
      return null;
    }
  }

  static String? validateCustomProxyAddress(String raw) {
    try {
      _requireProxyAddress(raw);
      return null;
    } on FormatException catch (error) {
      return error.message;
    }
  }

  /// 仅手动模式且地址有效时返回端点；手动模式地址无效不等同于旧策略。
  Uri? get manualProxyEndpoint => proxyMode == OutboundProxyMode.manual
      ? parseCustomProxyAddress(customProxyAddress)
      : null;

  static String _safeProxyAddress(String address) =>
      parseCustomProxyAddress(address) == null ? '' : address;

  /// 校验自定义 DoH 地址：合法返回 null，否则返回给用户看的原因。
  ///
  /// 必须是 https（DoH 本身要防篡改），且不能带账号密码或片段。
  static String? validateCustomUrl(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return '请输入 DoH 地址';
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return '地址格式不正确';
    if (uri.scheme != 'https') return '只支持 https 地址';
    if (uri.userInfo.isNotEmpty) return '地址不能包含账号密码';
    if (uri.hasFragment) return '地址不能包含 # 片段';
    return null;
  }

  /// 生效的 DoH 端点；关闭、未知服务或自定义地址不合法时为 null（= 系统 DNS）。
  Uri? get endpoint {
    if (dohProvider == custom) {
      return validateCustomUrl(customDohUrl) == null
          ? Uri.parse(customDohUrl.trim())
          : null;
    }
    for (final option in providers) {
      if (option.value == dohProvider && option.endpoint != null) {
        return Uri.parse(option.endpoint!);
      }
    }
    return null;
  }

  NetworkPreferences copyWith({
    String? dohProvider,
    String? customDohUrl,
    OutboundProxyMode? proxyMode,
    String? customProxyAddress,
  }) => NetworkPreferences(
    dohProvider: dohProvider ?? this.dohProvider,
    customDohUrl: customDohUrl ?? this.customDohUrl,
    proxyMode: proxyMode ?? this.proxyMode,
    customProxyAddress: customProxyAddress ?? this.customProxyAddress,
  );

  static NetworkPreferences fromJson(Map<String, dynamic> json) {
    if (json['version'] != formatVersion) {
      throw const FormatException('网络偏好格式无效');
    }
    final provider = json['dohProvider'];
    final url = json['customDohUrl'];
    final proxyMode = json['proxyMode'];
    final proxyAddress = json['customProxyAddress'];
    if ((provider != null && provider is! String) ||
        (url != null && url is! String) ||
        (proxyMode != null && proxyMode is! String) ||
        (proxyAddress != null && proxyAddress is! String)) {
      throw const FormatException('网络偏好格式无效');
    }
    final known = providers.any((o) => o.value == provider);
    return NetworkPreferences(
      dohProvider: known ? provider as String : off,
      customDohUrl: url as String? ?? '',
      proxyMode: OutboundProxyMode.values.firstWhere(
        (mode) => mode.name == proxyMode,
        orElse: () => OutboundProxyMode.legacy,
      ),
      customProxyAddress: _safeProxyAddress(proxyAddress as String? ?? ''),
    );
  }

  Map<String, dynamic> toJson() => {
    'version': formatVersion,
    'dohProvider': dohProvider,
    'customDohUrl': customDohUrl,
    'proxyMode': proxyMode.name,
    'customProxyAddress': _safeProxyAddress(customProxyAddress),
  };

  @override
  bool operator ==(Object other) =>
      other is NetworkPreferences &&
      other.dohProvider == dohProvider &&
      other.customDohUrl == customDohUrl &&
      other.proxyMode == proxyMode &&
      other.customProxyAddress == customProxyAddress;

  @override
  int get hashCode =>
      Object.hash(dohProvider, customDohUrl, proxyMode, customProxyAddress);

  @override
  String toString() =>
      'NetworkPreferences(dohProvider: $dohProvider, proxyMode: ${proxyMode.name})';
}
