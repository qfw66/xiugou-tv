/// 网盘/账号统一登录支持的服务商列表（顺序与设置页展示保持一致）。
enum CloudDriveProvider {
  quark(
    id: 'quark',
    label: '夸克',
    fullName: '夸克网盘',
    description: '用于夸克分享解析、原画转存与直链播放',
    supportsQrLogin: true,
    supportsPasswordLogin: false,
    supportsTokenField: false,
    isMount: false,
    domains: ['pan.quark.cn', 'drive.quark.cn', 'drive-pc.quark.cn', 'quark.cn'],
    cookieHint: '粘贴夸克 Cookie（需含 __pus 与 __puus）',
  ),
  uc(
    id: 'uc',
    label: 'UC',
    fullName: 'UC 网盘',
    description: '用于 UC 网盘分享解析与直链播放',
    supportsQrLogin: true,
    supportsPasswordLogin: false,
    supportsTokenField: false,
    isMount: false,
    domains: ['drive.uc.cn', 'fast.uc.cn', 'pc-api.uc.cn', 'uc.cn'],
    cookieHint: '粘贴 UC 网盘 Cookie（需含 __pus 与 __puus）',
  ),
  baidu(
    id: 'baidu',
    label: '百度',
    fullName: '百度网盘',
    description: '用于百度网盘分享解析与播放',
    supportsQrLogin: true,
    supportsPasswordLogin: false,
    supportsTokenField: false,
    isMount: false,
    domains: ['pan.baidu.com', 'pcs.baidu.com', 'yun.baidu.com', 'baidu.com'],
    cookieHint: '粘贴百度网盘 Cookie（需含 BDUSS 与 STOKEN）',
  ),
  p115(
    id: 'p115',
    label: '115',
    fullName: '115 网盘',
    description: '用于 115 网盘分享解析与高速播放',
    supportsQrLogin: true,
    supportsPasswordLogin: false,
    supportsTokenField: false,
    isMount: false,
    domains: ['115.com', '115cdn.com', 'anxia.com'],
    cookieHint: '粘贴 115 Cookie（需含 UID、CID、SEID、KID）',
  ),
  bilibili(
    id: 'bilibili',
    label: '哔哩哔哩',
    fullName: '哔哩哔哩',
    description: '用于 B 站高画质点播、番剧与站源登录态复用',
    supportsQrLogin: true,
    supportsPasswordLogin: false,
    supportsTokenField: false,
    isMount: false,
    domains: ['bilibili.com', 'api.bilibili.com', 'www.bilibili.com'],
    cookieHint: '粘贴 B 站 Cookie（需含 SESSDATA）',
  ),
  xunlei(
    id: 'xunlei',
    label: '迅雷',
    fullName: '迅雷云盘',
    description: '用于迅雷云盘分享解析与直链播放',
    supportsQrLogin: true,
    supportsPasswordLogin: false,
    supportsTokenField: true,
    isMount: false,
    domains: ['pan.xunlei.com', 'api-pan.xunlei.com', 'xunlei.com'],
    cookieHint: '粘贴迅雷 Cookie 或在下方填写 Refresh/Access Token',
    tokenHint: '可选：迅雷 Access Token / Refresh Token',
  ),
  guangya(
    id: 'guangya',
    label: '光鸭',
    fullName: '光鸭云盘',
    description: '用于光鸭云盘站源分享解析与直链播放',
    supportsQrLogin: false,
    supportsPasswordLogin: false,
    supportsTokenField: true,
    isMount: false,
    domains: ['guangya.com', 'pan.guangya.com', 'guangyapan.com'],
    cookieHint: '粘贴光鸭云盘 Cookie（如源使用 Token 可填下方）',
    tokenHint: '可选：光鸭 Authorization / Access Token',
  ),
  tianyi(
    id: 'tianyi',
    label: '天翼',
    fullName: '天翼云盘',
    description: '用于天翼云盘分享解析与播放',
    supportsQrLogin: true,
    supportsPasswordLogin: false,
    supportsTokenField: false,
    isMount: false,
    domains: ['cloud.189.cn', 'api.cloud.189.cn', 'm.cloud.189.cn', '189.cn'],
    cookieHint: '粘贴天翼云盘 Cookie（如 COOKIE_LOGIN_USER）',
  ),
  p123(
    id: 'p123',
    label: '123',
    fullName: '123 云盘',
    description: '用于 123 云盘分享解析与直链播放（支持账密登录）',
    supportsQrLogin: false,
    supportsPasswordLogin: true,
    supportsTokenField: true,
    isMount: false,
    domains: [
      '123pan.com',
      '123pan.cn',
      '123684.com',
      '123865.com',
      '123912.com',
      '123592.com',
    ],
    cookieHint: '可选：粘贴 123 云盘 Cookie',
    tokenHint: 'Authorization Token（账密登录后自动填入）',
  ),
  yun139(
    id: 'yun139',
    label: '移动',
    fullName: '移动云盘',
    description: '用于中国移动云盘分享解析与播放',
    supportsQrLogin: true,
    supportsPasswordLogin: false,
    supportsTokenField: true,
    isMount: false,
    domains: ['yun.139.com', 'caiyun.139.com', '139.com'],
    cookieHint: '粘贴移动云盘 Cookie 或填写下方 Authorization',
    tokenHint: '可选：移动云盘 Authorization（Basic ...）',
  ),
  mount(
    id: 'mount',
    label: '挂载直链',
    fullName: '挂载直链（AList / OpenList / WebDAV）',
    description: '配置 AList / OpenList / WebDAV 服务地址与凭据，供源与直链播放复用',
    supportsQrLogin: false,
    supportsPasswordLogin: false,
    supportsTokenField: true,
    isMount: true,
    domains: [],
    cookieHint: '',
    tokenHint: '可选：AList / OpenList 令牌（Token）',
  );

  const CloudDriveProvider({
    required this.id,
    required this.label,
    required this.fullName,
    required this.description,
    required this.supportsQrLogin,
    required this.supportsPasswordLogin,
    required this.supportsTokenField,
    required this.isMount,
    required this.domains,
    required this.cookieHint,
    this.tokenHint = '',
  });

  final String id;
  final String label;
  final String fullName;
  final String description;
  final bool supportsQrLogin;
  final bool supportsPasswordLogin;
  final bool supportsTokenField;
  final bool isMount;
  final List<String> domains;
  final String cookieHint;
  final String tokenHint;

  static CloudDriveProvider? byId(String id) {
    for (final provider in CloudDriveProvider.values) {
      if (provider.id == id) return provider;
    }
    return null;
  }
}

enum MountProtocol {
  alist('alist', 'AList'),
  openList('openlist', 'OpenList'),
  webdav('webdav', 'WebDAV');

  const MountProtocol(this.id, this.label);

  final String id;
  final String label;

  static MountProtocol fromId(String? raw) {
    for (final item in MountProtocol.values) {
      if (item.id == raw) return item;
    }
    return MountProtocol.alist;
  }
}

/// 单个网盘或挂载直链的本机凭据快照。
class CloudDriveCredential {
  const CloudDriveCredential({
    required this.provider,
    this.cookie = '',
    this.token = '',
    this.accountName = '',
    this.mountUrl = '',
    this.mountProtocol = MountProtocol.alist,
    this.username = '',
    this.password = '',
    this.updatedAt,
    this.verifiedAt,
    this.verified,
    this.statusMessage,
  });

  final CloudDriveProvider provider;
  final String cookie;
  final String token;
  final String accountName;
  final String mountUrl;
  final MountProtocol mountProtocol;
  final String username;
  final String password;
  final DateTime? updatedAt;
  final DateTime? verifiedAt;
  final bool? verified;
  final String? statusMessage;

  bool get isConfigured {
    if (provider.isMount) {
      final uri = Uri.tryParse(mountUrl.trim());
      return uri != null &&
          (uri.isScheme('http') || uri.isScheme('https')) &&
          uri.host.isNotEmpty;
    }
    return cookie.trim().isNotEmpty || token.trim().isNotEmpty;
  }

  /// 面向界面展示的安全摘要，绝不包含明文 Cookie / Token / 密码。
  String get displaySummary {
    if (!isConfigured) return '未登录';
    if (provider.isMount) {
      final uri = Uri.tryParse(mountUrl.trim());
      final host = uri == null
          ? mountUrl.trim()
          : '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}${uri.path == '/' ? '' : uri.path}';
      return '${mountProtocol.label} · $host';
    }
    if (accountName.trim().isNotEmpty) return accountName.trim();
    if (cookie.trim().isNotEmpty && token.trim().isNotEmpty) {
      return '已保存 Cookie 与 Token';
    }
    if (cookie.trim().isNotEmpty) return '已保存 Cookie';
    return '已保存 Token';
  }

  CloudDriveCredential copyWith({
    String? cookie,
    String? token,
    String? accountName,
    String? mountUrl,
    MountProtocol? mountProtocol,
    String? username,
    String? password,
    DateTime? updatedAt,
    DateTime? verifiedAt,
    bool? verified,
    bool clearVerified = false,
    String? statusMessage,
    bool clearStatusMessage = false,
  }) => CloudDriveCredential(
    provider: provider,
    cookie: cookie ?? this.cookie,
    token: token ?? this.token,
    accountName: accountName ?? this.accountName,
    mountUrl: mountUrl ?? this.mountUrl,
    mountProtocol: mountProtocol ?? this.mountProtocol,
    username: username ?? this.username,
    password: password ?? this.password,
    updatedAt: updatedAt ?? this.updatedAt,
    verifiedAt: clearVerified ? null : (verifiedAt ?? this.verifiedAt),
    verified: clearVerified ? null : (verified ?? this.verified),
    statusMessage: clearStatusMessage
        ? null
        : (statusMessage ?? this.statusMessage),
  );

  Map<String, dynamic> toJson() => {
    'provider': provider.id,
    'cookie': cookie,
    'token': token,
    'accountName': accountName,
    'mountUrl': mountUrl,
    'mountProtocol': mountProtocol.id,
    'username': username,
    'password': password,
    if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
    if (verifiedAt != null) 'verifiedAt': verifiedAt!.toUtc().toIso8601String(),
    if (verified != null) 'verified': verified,
    if (statusMessage != null) 'statusMessage': statusMessage,
  };

  /// 下发给本地伴随服务（loopback）的精简凭据载荷。
  Map<String, dynamic> toCompanionJson() => {
    'provider': provider.id,
    if (cookie.trim().isNotEmpty) 'cookie': normalizeCookieHeader(cookie),
    if (token.trim().isNotEmpty) 'token': token.trim(),
    if (mountUrl.trim().isNotEmpty) 'mountUrl': mountUrl.trim(),
    if (provider.isMount) 'mountProtocol': mountProtocol.id,
    if (username.trim().isNotEmpty) 'username': username.trim(),
    if (password.isNotEmpty) 'password': password,
  };

  static CloudDriveCredential? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['provider'];
    if (id is! String) return null;
    final provider = CloudDriveProvider.byId(id);
    if (provider == null) return null;
    return CloudDriveCredential(
      provider: provider,
      cookie: raw['cookie'] is String ? raw['cookie'] as String : '',
      token: raw['token'] is String ? raw['token'] as String : '',
      accountName: raw['accountName'] is String
          ? raw['accountName'] as String
          : '',
      mountUrl: raw['mountUrl'] is String ? raw['mountUrl'] as String : '',
      mountProtocol: MountProtocol.fromId(
        raw['mountProtocol'] is String ? raw['mountProtocol'] as String : null,
      ),
      username: raw['username'] is String ? raw['username'] as String : '',
      password: raw['password'] is String ? raw['password'] as String : '',
      updatedAt: raw['updatedAt'] is String
          ? DateTime.tryParse(raw['updatedAt'] as String)
          : null,
      verifiedAt: raw['verifiedAt'] is String
          ? DateTime.tryParse(raw['verifiedAt'] as String)
          : null,
      verified: raw['verified'] is bool ? raw['verified'] as bool : null,
      statusMessage: raw['statusMessage'] is String
          ? raw['statusMessage'] as String
          : null,
    );
  }
}

/// 规范化 Cookie 字符串：去掉换行、多余的 `Cookie:` 前缀和 Set-Cookie 属性。
String normalizeCookieHeader(String raw) {
  var text = raw.replaceAll('\r', '').replaceAll('\n', '; ').trim();
  if (text.toLowerCase().startsWith('cookie:')) {
    text = text.substring('cookie:'.length).trim();
  }
  const attributes = {
    'path',
    'domain',
    'expires',
    'max-age',
    'secure',
    'httponly',
    'samesite',
    'priority',
    'partitioned',
  };
  final map = <String, String>{};
  for (final part in text.split(';')) {
    final trimmed = part.trim();
    if (trimmed.isEmpty) continue;
    final eq = trimmed.indexOf('=');
    if (eq <= 0) continue;
    final name = trimmed.substring(0, eq).trim();
    final value = trimmed.substring(eq + 1).trim();
    if (name.isEmpty || attributes.contains(name.toLowerCase())) continue;
    map[name] = value;
  }
  return map.entries.map((e) => '${e.key}=${e.value}').join('; ');
}

/// 从一组 HTTP `Set-Cookie` 响应头中合并提取 Cookie 键值对。
String mergeSetCookieHeaders(
  Iterable<String> setCookies, {
  String existing = '',
}) {
  final merged = <String, String>{};
  void parseInto(String header) {
    for (final part in header.split(';')) {
      final trimmed = part.trim();
      final eq = trimmed.indexOf('=');
      if (eq <= 0) continue;
      final name = trimmed.substring(0, eq).trim();
      final value = trimmed.substring(eq + 1).trim();
      if (name.isEmpty) continue;
      merged[name] = value;
    }
  }

  if (existing.trim().isNotEmpty) {
    parseInto(normalizeCookieHeader(existing));
  }
  for (final raw in setCookies) {
    final first = raw.split(';').first.trim();
    final eq = first.indexOf('=');
    if (eq <= 0) continue;
    final name = first.substring(0, eq).trim();
    final value = first.substring(eq + 1).trim();
    if (name.isEmpty) continue;
    if (value.isEmpty || value.toLowerCase() == 'deleted') {
      merged.remove(name);
    } else {
      merged[name] = value;
    }
  }
  return merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
}
