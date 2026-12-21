import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../net/http_client_factory.dart';
import 'cloud_drive_models.dart';

/// 扫码登录会话：可以是二维码文本内容 [qrContent]（由本地组件绘制），
/// 也可以是服务商直接返回的二维码图片地址 [qrImageUrl]。
class CloudQrSession {
  const CloudQrSession({
    required this.provider,
    required this.sessionId,
    this.qrContent,
    this.qrImageUrl,
    this.qrImageHeaders = const {},
    this.hint = '',
    this.extras = const {},
    required this.createdAt,
  });

  final CloudDriveProvider provider;
  final String sessionId;
  final String? qrContent;
  final String? qrImageUrl;
  final Map<String, String> qrImageHeaders;
  final String hint;
  final Map<String, String> extras;
  final DateTime createdAt;
}

enum CloudQrPollStatus { waiting, scanned, confirmed, expired, failed }

class CloudQrPollResult {
  const CloudQrPollResult({
    required this.status,
    this.message = '',
    this.credential,
  });

  final CloudQrPollStatus status;
  final String message;
  final CloudDriveCredential? credential;
}

class CloudVerifyResult {
  const CloudVerifyResult({
    required this.valid,
    required this.message,
    this.accountName = '',
    this.updatedToken,
    this.updatedCookie,
  });

  final bool valid;
  final String message;
  final String accountName;
  final String? updatedToken;
  final String? updatedCookie;
}

/// 11 项网盘/账号的扫码登录、账密登录、挂载连通性测试与凭据校验服务。
class CloudDriveAuthService {
  CloudDriveAuthService({Dio? dio})
    : _dio =
          dio ??
          HttpClientFactory.createDio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 15),
              followRedirects: false,
              validateStatus: (status) => status != null && status < 500,
              headers: const {'User-Agent': _desktopUserAgent},
            ),
          );

  static const _desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const _quarkUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) quark-cloud-drive/2.5.20 Chrome/100.0.4896.160 '
      'Electron/18.3.5.4-b478491100 Safari/537.36 Channel/pckk_other_ch';

  final Dio _dio;
  final _random = math.Random.secure();

  String _uuid() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int n) => n.toRadixString(16).padLeft(2, '0');
    final h = bytes.map(hex).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-'
        '${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  Map<String, dynamic> _asMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) {
      return data.map((k, v) => MapEntry(k.toString(), v));
    }
    if (data is String) {
      var trimmed = data.trim();
      if (trimmed.isEmpty) return const {};
      // 兼容 JSONP 包装（如百度扫码接口）
      final start = trimmed.indexOf('{');
      final end = trimmed.lastIndexOf('}');
      if (start >= 0 && end > start) {
        trimmed = trimmed.substring(start, end + 1);
      }
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          return decoded.map((k, v) => MapEntry(k.toString(), v));
        }
      } catch (_) {}
    }
    return const {};
  }

  List<String> _setCookies(Response<dynamic> response) =>
      response.headers.map['set-cookie'] ?? const <String>[];

  Future<CloudQrSession> startQrLogin(CloudDriveProvider provider) async {
    return switch (provider) {
      CloudDriveProvider.quark => _startQuarkQr(),
      CloudDriveProvider.uc => _startUcQr(),
      CloudDriveProvider.baidu => _startBaiduQr(),
      CloudDriveProvider.p115 => _start115Qr(),
      CloudDriveProvider.bilibili => _startBiliQr(),
      CloudDriveProvider.xunlei => _startXunleiQr(),
      CloudDriveProvider.tianyi => _startTianyiQr(),
      CloudDriveProvider.yun139 => _startYun139Qr(),
      _ => throw UnsupportedError('${provider.fullName}暂不支持扫码登录，请使用账密或手动 Cookie'),
    };
  }

  Future<CloudQrPollResult> pollQrLogin(CloudQrSession session) async {
    return switch (session.provider) {
      CloudDriveProvider.quark => _pollQuarkQr(session),
      CloudDriveProvider.uc => _pollUcQr(session),
      CloudDriveProvider.baidu => _pollBaiduQr(session),
      CloudDriveProvider.p115 => _poll115Qr(session),
      CloudDriveProvider.bilibili => _pollBiliQr(session),
      CloudDriveProvider.xunlei => _pollXunleiQr(session),
      CloudDriveProvider.tianyi => _pollTianyiQr(session),
      CloudDriveProvider.yun139 => _pollYun139Qr(session),
      _ => const CloudQrPollResult(
        status: CloudQrPollStatus.failed,
        message: '该网盘不支持扫码轮询',
      ),
    };
  }

  // ── 1. 夸克扫码 ──────────────────────────────────────────────────────────
  Future<CloudQrSession> _startQuarkQr() async {
    final requestId = _uuid();
    final res = await _dio.get<dynamic>(
      'https://uop.quark.cn/cas/ajax/getTokenForQrcodeLogin',
      queryParameters: {
        'client_id': '532',
        'v': '1.2',
        'request_id': requestId,
      },
      options: Options(headers: const {'Referer': 'https://pan.quark.cn/'}),
    );
    final map = _asMap(res.data);
    final members = _asMap(_asMap(map['data'])['members']);
    final token = (members['token'] ?? '').toString().trim();
    if (token.isEmpty) {
      throw StateError('获取夸克登录二维码失败，请稍后重试或改用手动 Cookie');
    }
    final qrUrl =
        'https://su.quark.cn/4_eMHBJ?token=${Uri.encodeQueryComponent(token)}'
        '&client_id=532&ssb=weblogin&uc_param_str='
        '&uc_biz_str=S%3Acustom%7COPT%3ASAREA%400%7COPT%3AIMMERSIVE%401%7COPT%3ABACK_BTN_STYLE%400';
    return CloudQrSession(
      provider: CloudDriveProvider.quark,
      sessionId: token,
      qrContent: qrUrl,
      hint: '请使用「夸克 App」扫一扫登录',
      extras: {'requestId': requestId},
      createdAt: DateTime.now(),
    );
  }

  Future<CloudQrPollResult> _pollQuarkQr(CloudQrSession session) async {
    final res = await _dio.get<dynamic>(
      'https://uop.quark.cn/cas/ajax/getServiceTicketByQrcodeToken',
      queryParameters: {
        'client_id': '532',
        'v': '1.2',
        'token': session.sessionId,
        'request_id': session.extras['requestId'] ?? _uuid(),
      },
      options: Options(headers: const {'Referer': 'https://pan.quark.cn/'}),
    );
    final map = _asMap(res.data);
    final status = (map['status'] as num?)?.toInt() ?? -1;
    if (status == 50004001) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.waiting,
        message: '等待手机夸克扫码…',
      );
    }
    if (status == 50004002) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.expired,
        message: '二维码已过期，请点击刷新',
      );
    }
    if (status == 2000000) {
      final members = _asMap(_asMap(map['data'])['members']);
      final ticket = (members['service_ticket'] ?? '').toString().trim();
      if (ticket.isEmpty) {
        return const CloudQrPollResult(
          status: CloudQrPollStatus.failed,
          message: '夸克未返回登录票据，请重试',
        );
      }
      var cookie = mergeSetCookieHeaders(_setCookies(res));
      final infoRes = await _dio.get<dynamic>(
        'https://pan.quark.cn/account/info',
        queryParameters: {'st': ticket, 'lw': 'scan'},
        options: Options(
          headers: {
            'User-Agent': _quarkUserAgent,
            'Referer': 'https://pan.quark.cn/',
            if (cookie.isNotEmpty) 'Cookie': cookie,
          },
        ),
      );
      cookie = mergeSetCookieHeaders(_setCookies(infoRes), existing: cookie);
      final infoMap = _asMap(_asMap(infoRes.data)['data']);
      final nickname = (infoMap['nickname'] ?? '').toString().trim();
      // 补齐 drive-pc.quark.cn 的 __puus
      try {
        final cfgRes = await _dio.get<dynamic>(
          'https://drive-pc.quark.cn/1/clouddrive/config',
          queryParameters: {'pr': 'ucpro', 'fr': 'pc', 'uc_param_str': ''},
          options: Options(
            headers: {
              'User-Agent': _quarkUserAgent,
              'Referer': 'https://pan.quark.cn/',
              'Cookie': cookie,
            },
          ),
        );
        cookie = mergeSetCookieHeaders(_setCookies(cfgRes), existing: cookie);
      } catch (_) {}
      if (cookie.isEmpty) {
        return const CloudQrPollResult(
          status: CloudQrPollStatus.failed,
          message: '未能提取夸克 Cookie，请改用手动粘贴',
        );
      }
      final now = DateTime.now();
      return CloudQrPollResult(
        status: CloudQrPollStatus.confirmed,
        message: '夸克扫码登录成功',
        credential: CloudDriveCredential(
          provider: CloudDriveProvider.quark,
          cookie: normalizeCookieHeader(cookie),
          accountName: nickname,
          updatedAt: now,
          verifiedAt: now,
          verified: true,
          statusMessage: nickname.isEmpty ? '已通过扫码登录' : '已登录：$nickname',
        ),
      );
    }
    return const CloudQrPollResult(
      status: CloudQrPollStatus.waiting,
      message: '等待扫码确认…',
    );
  }

  // ── 2. UC 网盘扫码 ───────────────────────────────────────────────────────
  Future<CloudQrSession> _startUcQr() async {
    final requestId = _uuid();
    final res = await _dio.get<dynamic>(
      'https://api.open.uc.cn/cas/ajax/getTokenForQrcodeLogin',
      queryParameters: {
        '__t': DateTime.now().millisecondsSinceEpoch.toString(),
        'client_id': '381',
        'v': '1.2',
        'request_id': requestId,
      },
      options: Options(headers: const {'Referer': 'https://drive.uc.cn/'}),
    );
    final map = _asMap(res.data);
    final members = _asMap(_asMap(map['data'])['members']);
    final token = (members['token'] ?? '').toString().trim();
    if (token.isEmpty) {
      throw StateError('获取 UC 网盘二维码失败，请稍后重试或改用手动 Cookie');
    }
    final qrUrl =
        'https://su.uc.cn/1_n0ZCv?uc_param_str=dsdnfrpfbivesscpgimibtbmnijblauputogpintnwktprchmt'
        '&token=${Uri.encodeQueryComponent(token)}&client_id=381'
        '&uc_biz_str=S%3Acustom%7CC%3Atitlebar_fix';
    return CloudQrSession(
      provider: CloudDriveProvider.uc,
      sessionId: token,
      qrContent: qrUrl,
      hint: '请使用「UC 浏览器 / UC 网盘 App」扫一扫登录',
      extras: {'requestId': requestId},
      createdAt: DateTime.now(),
    );
  }

  Future<CloudQrPollResult> _pollUcQr(CloudQrSession session) async {
    final res = await _dio.get<dynamic>(
      'https://api.open.uc.cn/cas/ajax/getServiceTicketByQrcodeToken',
      queryParameters: {
        '__t': DateTime.now().millisecondsSinceEpoch.toString(),
        'client_id': '381',
        'v': '1.2',
        'token': session.sessionId,
        'request_id': session.extras['requestId'] ?? _uuid(),
      },
      options: Options(headers: const {'Referer': 'https://drive.uc.cn/'}),
    );
    final map = _asMap(res.data);
    final status = (map['status'] as num?)?.toInt() ?? -1;
    if (status == 50004001) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.waiting,
        message: '等待手机 UC 扫码…',
      );
    }
    if (status == 50004002) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.expired,
        message: '二维码已过期，请点击刷新',
      );
    }
    if (status == 2000000) {
      final members = _asMap(_asMap(map['data'])['members']);
      final ticket = (members['service_ticket'] ?? '').toString().trim();
      var cookie = mergeSetCookieHeaders(_setCookies(res));
      final infoRes = await _dio.get<dynamic>(
        'https://drive.uc.cn/account/info',
        queryParameters: {'st': ticket, 'lw': 'scan'},
        options: Options(
          headers: {
            'Referer': 'https://drive.uc.cn/',
            if (cookie.isNotEmpty) 'Cookie': cookie,
          },
        ),
      );
      cookie = mergeSetCookieHeaders(_setCookies(infoRes), existing: cookie);
      final nickname =
          (_asMap(_asMap(infoRes.data)['data'])['nickname'] ?? '')
              .toString()
              .trim();
      try {
        final cfgRes = await _dio.get<dynamic>(
          'https://pc-api.uc.cn/1/clouddrive/config',
          queryParameters: {'pr': 'UCBrowser', 'fr': 'pc'},
          options: Options(
            headers: {'Referer': 'https://drive.uc.cn/', 'Cookie': cookie},
          ),
        );
        cookie = mergeSetCookieHeaders(_setCookies(cfgRes), existing: cookie);
      } catch (_) {}
      if (cookie.isEmpty) {
        return const CloudQrPollResult(
          status: CloudQrPollStatus.failed,
          message: '未能提取 UC Cookie，请改用手动粘贴',
        );
      }
      final now = DateTime.now();
      return CloudQrPollResult(
        status: CloudQrPollStatus.confirmed,
        message: 'UC 网盘扫码登录成功',
        credential: CloudDriveCredential(
          provider: CloudDriveProvider.uc,
          cookie: normalizeCookieHeader(cookie),
          accountName: nickname,
          updatedAt: now,
          verifiedAt: now,
          verified: true,
          statusMessage: nickname.isEmpty ? '已通过扫码登录' : '已登录：$nickname',
        ),
      );
    }
    return const CloudQrPollResult(
      status: CloudQrPollStatus.waiting,
      message: '等待扫码确认…',
    );
  }

  // ── 3. 百度网盘扫码 ──────────────────────────────────────────────────────
  Future<CloudQrSession> _startBaiduQr() async {
    final gid = _uuid().toUpperCase();
    final res = await _dio.get<dynamic>(
      'https://passport.baidu.com/v2/api/getqrcode',
      queryParameters: {
        'lp': 'pc',
        'qrloginfrom': 'pc',
        'gid': gid,
        'apiver': 'v3',
        'tt': DateTime.now().millisecondsSinceEpoch.toString(),
      },
      options: Options(headers: const {'Referer': 'https://pan.baidu.com/'}),
    );
    final map = _asMap(res.data);
    final sign = (map['sign'] ?? '').toString().trim();
    var imgUrl = (map['imgurl'] ?? '').toString().trim();
    if (sign.isEmpty || imgUrl.isEmpty) {
      throw StateError('获取百度网盘二维码失败，请稍后重试或改用手动 Cookie');
    }
    if (!imgUrl.startsWith('http://') && !imgUrl.startsWith('https://')) {
      imgUrl = 'https://$imgUrl';
    }
    return CloudQrSession(
      provider: CloudDriveProvider.baidu,
      sessionId: sign,
      qrImageUrl: imgUrl,
      qrImageHeaders: const {
        'Referer': 'https://pan.baidu.com/',
        'User-Agent': _desktopUserAgent,
      },
      hint: '请使用「百度网盘 App」或「百度 App」扫一扫登录',
      extras: {'gid': gid},
      createdAt: DateTime.now(),
    );
  }

  Future<CloudQrPollResult> _pollBaiduQr(CloudQrSession session) async {
    final res = await _dio.get<dynamic>(
      'https://passport.baidu.com/channel/unicast',
      queryParameters: {
        'channel_id': session.sessionId,
        'tpl': 'netdisk',
        'gid': session.extras['gid'] ?? '',
        'apiver': 'v3',
        'tt': DateTime.now().millisecondsSinceEpoch.toString(),
      },
      options: Options(
        receiveTimeout: const Duration(seconds: 8),
        headers: const {'Referer': 'https://pan.baidu.com/'},
      ),
    );
    final map = _asMap(res.data);
    final errno = (map['errno'] as num?)?.toInt() ?? -1;
    if (errno == 1) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.waiting,
        message: '等待手机百度网盘扫码…',
      );
    }
    if (errno != 0) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.expired,
        message: '二维码已失效，请刷新二维码',
      );
    }
    final channelV = _asMap(map['channel_v']);
    final status = (channelV['status'] as num?)?.toInt() ?? -1;
    if (status == 1) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.scanned,
        message: '已扫码，请在手机端确认登录…',
      );
    }
    if (status == 0) {
      final v = (channelV['v'] ?? '').toString().trim();
      if (v.isEmpty) {
        return const CloudQrPollResult(
          status: CloudQrPollStatus.failed,
          message: '百度未返回登录凭证，请重试',
        );
      }
      final loginRes = await _dio.get<dynamic>(
        'https://passport.baidu.com/v3/login/main/qrbdusslogin',
        queryParameters: {
          'v': DateTime.now().millisecondsSinceEpoch.toString(),
          'bduss': v,
          'u': 'https://pan.baidu.com/',
          'loginVersion': 'v4',
          'qrcode': '1',
          'tpl': 'netdisk',
          'apiver': 'v3',
        },
        options: Options(headers: const {'Referer': 'https://pan.baidu.com/'}),
      );
      var cookie = mergeSetCookieHeaders(_setCookies(loginRes));
      if (!cookie.contains('BDUSS=')) {
        cookie = mergeSetCookieHeaders(['BDUSS=$v'], existing: cookie);
      }
      try {
        final panRes = await _dio.get<dynamic>(
          'https://pan.baidu.com/disk/main',
          options: Options(
            headers: {'Cookie': cookie, 'Referer': 'https://pan.baidu.com/'},
          ),
        );
        cookie = mergeSetCookieHeaders(_setCookies(panRes), existing: cookie);
      } catch (_) {}
      final verify = await verifyCredential(
        CloudDriveCredential(
          provider: CloudDriveProvider.baidu,
          cookie: normalizeCookieHeader(cookie),
        ),
      );
      final now = DateTime.now();
      return CloudQrPollResult(
        status: CloudQrPollStatus.confirmed,
        message: '百度网盘扫码登录成功',
        credential: CloudDriveCredential(
          provider: CloudDriveProvider.baidu,
          cookie: normalizeCookieHeader(cookie),
          accountName: verify.accountName,
          updatedAt: now,
          verifiedAt: now,
          verified: verify.valid,
          statusMessage: verify.accountName.isEmpty
              ? '已通过扫码登录'
              : '已登录：${verify.accountName}',
        ),
      );
    }
    return const CloudQrPollResult(
      status: CloudQrPollStatus.waiting,
      message: '等待扫码…',
    );
  }

  // ── 4. 115 网盘扫码 ──────────────────────────────────────────────────────
  Future<CloudQrSession> _start115Qr() async {
    final res = await _dio.get<dynamic>(
      'https://qrcodeapi.115.com/api/1.0/web/1.0/token/',
    );
    final map = _asMap(res.data);
    final data = _asMap(map['data']);
    final uid = (data['uid'] ?? '').toString().trim();
    final time = (data['time'] ?? '').toString().trim();
    final sign = (data['sign'] ?? '').toString().trim();
    final qrcode = (data['qrcode'] ?? '').toString().trim();
    if (uid.isEmpty || qrcode.isEmpty) {
      throw StateError('获取 115 网盘二维码失败，请稍后重试或改用手动 Cookie');
    }
    return CloudQrSession(
      provider: CloudDriveProvider.p115,
      sessionId: uid,
      qrContent: qrcode,
      hint: '请使用「115 App」扫一扫登录',
      extras: {'time': time, 'sign': sign},
      createdAt: DateTime.now(),
    );
  }

  Future<CloudQrPollResult> _poll115Qr(CloudQrSession session) async {
    final res = await _dio.get<dynamic>(
      'https://qrcodeapi.115.com/get/status/',
      queryParameters: {
        'uid': session.sessionId,
        'time': session.extras['time'] ?? '',
        'sign': session.extras['sign'] ?? '',
        '_': DateTime.now().millisecondsSinceEpoch.toString(),
      },
      options: Options(receiveTimeout: const Duration(seconds: 8)),
    );
    final map = _asMap(res.data);
    final data = _asMap(map['data']);
    final status = (data['status'] as num?)?.toInt() ?? 0;
    if (status == 1) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.scanned,
        message: '已扫码，请在 115 App 内点击确认登录…',
      );
    }
    if (status == -1 || status == -2) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.expired,
        message: '二维码已过期或已取消，请刷新',
      );
    }
    if (status == 2) {
      final loginRes = await _dio.post<dynamic>(
        'https://passportapi.115.com/app/1.0/web/1.0/login/qrcode/',
        data: FormData.fromMap({'account': session.sessionId, 'app': 'web'}),
      );
      final loginMap = _asMap(loginRes.data);
      final loginData = _asMap(loginMap['data']);
      final cookieMap = _asMap(loginData['cookie']);
      final pairs = <String>[
        for (final entry in cookieMap.entries)
          if (entry.value != null && entry.value.toString().isNotEmpty)
            '${entry.key}=${entry.value}',
      ];
      final cookie = normalizeCookieHeader(
        pairs.isNotEmpty
            ? pairs.join('; ')
            : mergeSetCookieHeaders(_setCookies(loginRes)),
      );
      if (cookie.isEmpty) {
        return const CloudQrPollResult(
          status: CloudQrPollStatus.failed,
          message: '115 登录未返回 Cookie，请改用手动粘贴',
        );
      }
      final name = (loginData['user_name'] ?? '').toString().trim();
      final now = DateTime.now();
      return CloudQrPollResult(
        status: CloudQrPollStatus.confirmed,
        message: '115 扫码登录成功',
        credential: CloudDriveCredential(
          provider: CloudDriveProvider.p115,
          cookie: cookie,
          accountName: name,
          updatedAt: now,
          verifiedAt: now,
          verified: true,
          statusMessage: name.isEmpty ? '已通过扫码登录' : '已登录：$name',
        ),
      );
    }
    return const CloudQrPollResult(
      status: CloudQrPollStatus.waiting,
      message: '等待 115 App 扫码…',
    );
  }

  // ── 5. 哔哩哔哩扫码 ──────────────────────────────────────────────────────
  Future<CloudQrSession> _startBiliQr() async {
    final res = await _dio.get<dynamic>(
      'https://passport.bilibili.com/x/passport-login/web/qrcode/generate',
      options: Options(headers: const {'Referer': 'https://www.bilibili.com/'}),
    );
    final map = _asMap(res.data);
    final data = _asMap(map['data']);
    final url = (data['url'] ?? '').toString().trim();
    final key = (data['qrcode_key'] ?? '').toString().trim();
    if (url.isEmpty || key.isEmpty) {
      throw StateError('获取哔哩哔哩二维码失败，请稍后重试或改用手动 Cookie');
    }
    return CloudQrSession(
      provider: CloudDriveProvider.bilibili,
      sessionId: key,
      qrContent: url,
      hint: '请使用「哔哩哔哩 App」扫一扫登录',
      createdAt: DateTime.now(),
    );
  }

  Future<CloudQrPollResult> _pollBiliQr(CloudQrSession session) async {
    final res = await _dio.get<dynamic>(
      'https://passport.bilibili.com/x/passport-login/web/qrcode/poll',
      queryParameters: {'qrcode_key': session.sessionId},
      options: Options(headers: const {'Referer': 'https://www.bilibili.com/'}),
    );
    final map = _asMap(res.data);
    final data = _asMap(map['data']);
    final code = (data['code'] as num?)?.toInt() ?? -1;
    if (code == 86101) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.waiting,
        message: '等待哔哩哔哩 App 扫码…',
      );
    }
    if (code == 86090) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.scanned,
        message: '已扫码，请在哔哩哔哩 App 内点击确认…',
      );
    }
    if (code == 86038) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.expired,
        message: '二维码已失效，请点击刷新',
      );
    }
    if (code == 0) {
      var cookie = mergeSetCookieHeaders(_setCookies(res));
      final callbackUrl = (data['url'] ?? '').toString().trim();
      final uri = Uri.tryParse(callbackUrl);
      if (uri != null && uri.queryParameters.isNotEmpty) {
        final fromQuery = [
          for (final key in ['DedeUserID', 'DedeUserID__ckMd5', 'SESSDATA', 'bili_jct'])
            if ((uri.queryParameters[key] ?? '').isNotEmpty)
              '$key=${uri.queryParameters[key]}',
        ];
        cookie = mergeSetCookieHeaders(fromQuery, existing: cookie);
      }
      final normalized = normalizeCookieHeader(cookie);
      if (normalized.isEmpty) {
        return const CloudQrPollResult(
          status: CloudQrPollStatus.failed,
          message: '未能提取 B 站 Cookie，请改用手动粘贴',
        );
      }
      final verify = await verifyCredential(
        CloudDriveCredential(
          provider: CloudDriveProvider.bilibili,
          cookie: normalized,
        ),
      );
      final now = DateTime.now();
      return CloudQrPollResult(
        status: CloudQrPollStatus.confirmed,
        message: '哔哩哔哩扫码登录成功',
        credential: CloudDriveCredential(
          provider: CloudDriveProvider.bilibili,
          cookie: normalized,
          accountName: verify.accountName,
          updatedAt: now,
          verifiedAt: now,
          verified: verify.valid,
          statusMessage: verify.accountName.isEmpty
              ? '已通过扫码登录'
              : '已登录：${verify.accountName}',
        ),
      );
    }
    return const CloudQrPollResult(
      status: CloudQrPollStatus.waiting,
      message: '等待扫码确认…',
    );
  }

  // ── 6. 迅雷扫码 ──────────────────────────────────────────────────────────
  Future<CloudQrSession> _startXunleiQr() async {
    final deviceId = _uuid().replaceAll('-', '');
    final res = await _dio.post<dynamic>(
      'https://xluser-ssl.xunlei.com/v1/qrcode/create',
      data: {
        'client_id': 'Xqp0kJBXWhwaTPB6',
        'device_id': deviceId,
      },
      options: Options(
        contentType: Headers.jsonContentType,
        headers: const {'Origin': 'https://pan.xunlei.com', 'Referer': 'https://pan.xunlei.com/'},
      ),
    );
    final map = _asMap(res.data);
    final qrId = (map['qrcode_id'] ?? map['id'] ?? '').toString().trim();
    final qrUrl = (map['qrcode_url'] ?? map['url'] ?? '').toString().trim();
    if (qrId.isEmpty || qrUrl.isEmpty) {
      throw StateError('迅雷扫码接口当前受限，请改用下方「手动 Cookie / Token」登录');
    }
    return CloudQrSession(
      provider: CloudDriveProvider.xunlei,
      sessionId: qrId,
      qrContent: qrUrl,
      hint: '请使用「迅雷 App」扫一扫登录',
      extras: {'deviceId': deviceId},
      createdAt: DateTime.now(),
    );
  }

  Future<CloudQrPollResult> _pollXunleiQr(CloudQrSession session) async {
    final res = await _dio.post<dynamic>(
      'https://xluser-ssl.xunlei.com/v1/qrcode/query',
      data: {
        'client_id': 'Xqp0kJBXWhwaTPB6',
        'device_id': session.extras['deviceId'] ?? '',
        'qrcode_id': session.sessionId,
      },
      options: Options(contentType: Headers.jsonContentType),
    );
    final map = _asMap(res.data);
    final status = (map['status'] ?? '').toString().toUpperCase();
    if (status == 'CONFIRMED' || map['access_token'] != null) {
      final token = (map['refresh_token'] ?? map['access_token'] ?? '')
          .toString()
          .trim();
      final cookie = normalizeCookieHeader(mergeSetCookieHeaders(_setCookies(res)));
      if (token.isEmpty && cookie.isEmpty) {
        return const CloudQrPollResult(
          status: CloudQrPollStatus.failed,
          message: '迅雷未返回有效凭据，请改用手动 Cookie / Token',
        );
      }
      final now = DateTime.now();
      return CloudQrPollResult(
        status: CloudQrPollStatus.confirmed,
        message: '迅雷扫码登录成功',
        credential: CloudDriveCredential(
          provider: CloudDriveProvider.xunlei,
          cookie: cookie,
          token: token,
          updatedAt: now,
          verifiedAt: now,
          verified: true,
          statusMessage: '已通过扫码登录',
        ),
      );
    }
    if (status == 'SCANNED') {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.scanned,
        message: '已扫码，请在迅雷 App 内确认…',
      );
    }
    if (status == 'EXPIRED') {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.expired,
        message: '二维码已过期，请刷新',
      );
    }
    return const CloudQrPollResult(
      status: CloudQrPollStatus.waiting,
      message: '等待迅雷 App 扫码…',
    );
  }

  // ── 7. 天翼云盘扫码 ──────────────────────────────────────────────────────
  Future<CloudQrSession> _startTianyiQr() async {
    final res = await _dio.get<dynamic>(
      'https://open.e.189.cn/api/logbox/oauth2/getUUID.do',
      queryParameters: {'appId': '8025431004'},
      options: Options(headers: const {'Referer': 'https://cloud.189.cn/'}),
    );
    final map = _asMap(res.data);
    final uuid = (map['uuid'] ?? '').toString().trim();
    final encodeUuid = (map['encodeuuid'] ?? uuid).toString().trim();
    if (uuid.isEmpty) {
      throw StateError('获取天翼云盘二维码失败，请稍后重试或改用手动 Cookie');
    }
    return CloudQrSession(
      provider: CloudDriveProvider.tianyi,
      sessionId: uuid,
      qrImageUrl:
          'https://open.e.189.cn/api/logbox/oauth2/image.do?uuid=${Uri.encodeQueryComponent(encodeUuid)}',
      qrImageHeaders: const {
        'Referer': 'https://cloud.189.cn/',
        'User-Agent': _desktopUserAgent,
      },
      hint: '请使用「天翼云盘 App」扫一扫登录',
      extras: {'encodeUuid': encodeUuid},
      createdAt: DateTime.now(),
    );
  }

  Future<CloudQrPollResult> _pollTianyiQr(CloudQrSession session) async {
    final res = await _dio.post<dynamic>(
      'https://open.e.189.cn/api/logbox/oauth2/qrcodeLoginState.do',
      data: FormData.fromMap({
        'appId': '8025431004',
        'uuid': session.sessionId,
        'date': DateTime.now().millisecondsSinceEpoch.toString(),
      }),
      options: Options(headers: const {'Referer': 'https://cloud.189.cn/'}),
    );
    final map = _asMap(res.data);
    final status = (map['status'] as num?)?.toInt() ?? -106;
    if (status == -106) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.waiting,
        message: '等待天翼云盘 App 扫码…',
      );
    }
    if (status == -11002) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.scanned,
        message: '已扫码，请在手机端确认登录…',
      );
    }
    if (status == -11001) {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.expired,
        message: '二维码已过期，请刷新',
      );
    }
    if (status == 0) {
      var cookie = mergeSetCookieHeaders(_setCookies(res));
      final redirectUrl = (map['redirectUrl'] ?? '').toString().trim();
      if (redirectUrl.startsWith('http://') ||
          redirectUrl.startsWith('https://')) {
        var next = redirectUrl;
        for (var i = 0; i < 4; i++) {
          final hop = await _dio.get<dynamic>(
            next,
            options: Options(
              headers: {
                if (cookie.isNotEmpty) 'Cookie': cookie,
                'Referer': 'https://cloud.189.cn/',
              },
            ),
          );
          cookie = mergeSetCookieHeaders(_setCookies(hop), existing: cookie);
          final loc = hop.headers.value('location');
          if (loc == null || loc.isEmpty) break;
          next = Uri.parse(next).resolve(loc).toString();
        }
      }
      final normalized = normalizeCookieHeader(cookie);
      if (normalized.isEmpty) {
        return const CloudQrPollResult(
          status: CloudQrPollStatus.failed,
          message: '未能提取天翼云盘 Cookie，请改用手动粘贴',
        );
      }
      final now = DateTime.now();
      return CloudQrPollResult(
        status: CloudQrPollStatus.confirmed,
        message: '天翼云盘扫码登录成功',
        credential: CloudDriveCredential(
          provider: CloudDriveProvider.tianyi,
          cookie: normalized,
          updatedAt: now,
          verifiedAt: now,
          verified: true,
          statusMessage: '已通过扫码登录',
        ),
      );
    }
    return const CloudQrPollResult(
      status: CloudQrPollStatus.waiting,
      message: '等待扫码确认…',
    );
  }

  // ── 8. 移动云盘扫码 ──────────────────────────────────────────────────────
  Future<CloudQrSession> _startYun139Qr() async {
    final res = await _dio.post<dynamic>(
      'https://yun.139.com/orchestration/auth-rebuild/qrcode/v1.0/getQrCode',
      data: const {'clientType': '656'},
      options: Options(
        contentType: Headers.jsonContentType,
        headers: const {'Referer': 'https://yun.139.com/'},
      ),
    );
    final map = _asMap(res.data);
    final data = _asMap(map['data']);
    final qrCode = (data['qrCode'] ?? data['qrcode'] ?? '').toString().trim();
    final qrId = (data['qrCodeId'] ?? data['uuid'] ?? qrCode).toString().trim();
    if (qrCode.isEmpty) {
      throw StateError('移动云盘扫码接口当前不可用，请改用手动 Cookie / Authorization 登录');
    }
    return CloudQrSession(
      provider: CloudDriveProvider.yun139,
      sessionId: qrId,
      qrContent: qrCode,
      hint: '请使用「中国移动云盘 App」扫一扫登录',
      createdAt: DateTime.now(),
    );
  }

  Future<CloudQrPollResult> _pollYun139Qr(CloudQrSession session) async {
    final res = await _dio.post<dynamic>(
      'https://yun.139.com/orchestration/auth-rebuild/qrcode/v1.0/queryQrCodeStatus',
      data: {'qrCodeId': session.sessionId, 'clientType': '656'},
      options: Options(
        contentType: Headers.jsonContentType,
        headers: const {'Referer': 'https://yun.139.com/'},
      ),
    );
    final map = _asMap(res.data);
    final data = _asMap(map['data']);
    final status = (data['status'] ?? '').toString();
    if (status == '2' || status.toUpperCase() == 'CONFIRMED') {
      final token = (data['authorization'] ?? data['token'] ?? '')
          .toString()
          .trim();
      final cookie = normalizeCookieHeader(mergeSetCookieHeaders(_setCookies(res)));
      if (token.isEmpty && cookie.isEmpty) {
        return const CloudQrPollResult(
          status: CloudQrPollStatus.failed,
          message: '移动云盘未返回有效凭据，请改用手动填写',
        );
      }
      final now = DateTime.now();
      return CloudQrPollResult(
        status: CloudQrPollStatus.confirmed,
        message: '移动云盘扫码登录成功',
        credential: CloudDriveCredential(
          provider: CloudDriveProvider.yun139,
          cookie: cookie,
          token: token,
          updatedAt: now,
          verifiedAt: now,
          verified: true,
          statusMessage: '已通过扫码登录',
        ),
      );
    }
    if (status == '1' || status.toUpperCase() == 'SCANNED') {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.scanned,
        message: '已扫码，请在移动云盘 App 内确认…',
      );
    }
    if (status == '3' || status.toUpperCase() == 'EXPIRED') {
      return const CloudQrPollResult(
        status: CloudQrPollStatus.expired,
        message: '二维码已过期，请刷新',
      );
    }
    return const CloudQrPollResult(
      status: CloudQrPollStatus.waiting,
      message: '等待移动云盘 App 扫码…',
    );
  }

  // ── 9. 123 云盘账密登录 ──────────────────────────────────────────────────
  Future<CloudDriveCredential> login123WithPassword({
    required String passport,
    required String password,
  }) async {
    final user = passport.trim();
    if (user.isEmpty || password.isEmpty) {
      throw const FormatException('请输入 123 云盘手机号/邮箱与密码');
    }
    final res = await _dio.post<dynamic>(
      'https://login.123pan.com/api/user/sign_in',
      data: {'passport': user, 'password': password, 'remember': true},
      options: Options(
        contentType: Headers.jsonContentType,
        headers: const {
          'Origin': 'https://www.123pan.com',
          'Referer': 'https://www.123pan.com/',
          'App-Version': '3',
          'Platform': 'web',
        },
      ),
    );
    final map = _asMap(res.data);
    final code = (map['code'] as num?)?.toInt() ?? -1;
    final token = (_asMap(map['data'])['token'] ?? '').toString().trim();
    if (code != 200 || token.isEmpty) {
      final msg = (map['message'] ?? '账号或密码错误').toString().trim();
      throw StateError('123 云盘登录失败：$msg');
    }
    final cookie = normalizeCookieHeader(mergeSetCookieHeaders(_setCookies(res)));
    final now = DateTime.now();
    return CloudDriveCredential(
      provider: CloudDriveProvider.p123,
      cookie: cookie,
      token: token,
      accountName: _maskAccount(user),
      username: user,
      updatedAt: now,
      verifiedAt: now,
      verified: true,
      statusMessage: '已通过账号登录',
    );
  }

  // ── 10. 凭据有效性验证 & 挂载直链测试 ─────────────────────────────────────
  Future<CloudVerifyResult> verifyCredential(
    CloudDriveCredential credential,
  ) async {
    if (!credential.isConfigured) {
      return const CloudVerifyResult(valid: false, message: '尚未填写登录凭据');
    }
    try {
      return switch (credential.provider) {
        CloudDriveProvider.quark => await _verifyQuark(credential),
        CloudDriveProvider.uc => await _verifyUc(credential),
        CloudDriveProvider.baidu => await _verifyBaidu(credential),
        CloudDriveProvider.p115 => await _verify115(credential),
        CloudDriveProvider.bilibili => await _verifyBili(credential),
        CloudDriveProvider.xunlei => await _verifyXunlei(credential),
        CloudDriveProvider.guangya => await _verifyGuangya(credential),
        CloudDriveProvider.tianyi => await _verifyTianyi(credential),
        CloudDriveProvider.p123 => await _verify123(credential),
        CloudDriveProvider.yun139 => await _verifyYun139(credential),
        CloudDriveProvider.mount => await _verifyMount(credential),
      };
    } on DioException catch (error) {
      return CloudVerifyResult(
        valid: false,
        message: '网络校验失败（${error.type.name}），请检查网络或代理设置',
      );
    } catch (error) {
      return CloudVerifyResult(valid: false, message: '校验失败：$error');
    }
  }

  Future<CloudVerifyResult> _verifyQuark(CloudDriveCredential c) async {
    final res = await _dio.get<dynamic>(
      'https://pan.quark.cn/account/info',
      queryParameters: {'fr': 'pc', 'platform': 'pc'},
      options: Options(
        headers: {
          'User-Agent': _quarkUserAgent,
          'Referer': 'https://pan.quark.cn/',
          'Cookie': c.cookie,
        },
      ),
    );
    final map = _asMap(res.data);
    final data = _asMap(map['data']);
    final nickname = (data['nickname'] ?? '').toString().trim();
    if (map['success'] == true && nickname.isNotEmpty) {
      return CloudVerifyResult(
        valid: true,
        accountName: nickname,
        message: '夸克 Cookie 有效（$nickname）',
      );
    }
    return const CloudVerifyResult(valid: false, message: '夸克 Cookie 无效或已过期');
  }

  Future<CloudVerifyResult> _verifyUc(CloudDriveCredential c) async {
    final res = await _dio.get<dynamic>(
      'https://drive.uc.cn/account/info',
      queryParameters: {'fr': 'pc', 'platform': 'pc'},
      options: Options(
        headers: {'Referer': 'https://drive.uc.cn/', 'Cookie': c.cookie},
      ),
    );
    final map = _asMap(res.data);
    final data = _asMap(map['data']);
    final nickname = (data['nickname'] ?? '').toString().trim();
    if (map['success'] == true && nickname.isNotEmpty) {
      return CloudVerifyResult(
        valid: true,
        accountName: nickname,
        message: 'UC Cookie 有效（$nickname）',
      );
    }
    return const CloudVerifyResult(valid: false, message: 'UC Cookie 无效或已过期');
  }

  Future<CloudVerifyResult> _verifyBaidu(CloudDriveCredential c) async {
    final res = await _dio.get<dynamic>(
      'https://pan.baidu.com/rest/2.0/xpan/nas',
      queryParameters: {'method': 'uinfo'},
      options: Options(
        headers: {'Referer': 'https://pan.baidu.com/', 'Cookie': c.cookie},
      ),
    );
    final map = _asMap(res.data);
    final errno = (map['errno'] as num?)?.toInt() ?? -1;
    final name = (map['netdisk_name'] ?? map['baidu_name'] ?? '')
        .toString()
        .trim();
    if (errno == 0 && name.isNotEmpty) {
      return CloudVerifyResult(
        valid: true,
        accountName: name,
        message: '百度网盘 Cookie 有效（$name）',
      );
    }
    return const CloudVerifyResult(valid: false, message: '百度网盘 Cookie 无效或已过期');
  }

  Future<CloudVerifyResult> _verify115(CloudDriveCredential c) async {
    final res = await _dio.get<dynamic>(
      'https://my.115.com/',
      queryParameters: {'ct': 'ajax', 'ac': 'nav'},
      options: Options(
        headers: {'Referer': 'https://115.com/', 'Cookie': c.cookie},
      ),
    );
    final map = _asMap(res.data);
    final data = _asMap(map['data']);
    final name = (data['user_name'] ?? '').toString().trim();
    if (map['state'] == true || name.isNotEmpty) {
      return CloudVerifyResult(
        valid: true,
        accountName: name,
        message: name.isEmpty ? '115 Cookie 有效' : '115 Cookie 有效（$name）',
      );
    }
    return const CloudVerifyResult(valid: false, message: '115 Cookie 无效或已过期');
  }

  Future<CloudVerifyResult> _verifyBili(CloudDriveCredential c) async {
    final res = await _dio.get<dynamic>(
      'https://api.bilibili.com/x/web-interface/nav',
      options: Options(
        headers: {'Referer': 'https://www.bilibili.com/', 'Cookie': c.cookie},
      ),
    );
    final map = _asMap(res.data);
    final data = _asMap(map['data']);
    if (data['isLogin'] == true) {
      final uname = (data['uname'] ?? '').toString().trim();
      return CloudVerifyResult(
        valid: true,
        accountName: uname,
        message: uname.isEmpty ? '哔哩哔哩 Cookie 有效' : '哔哩哔哩已登录（$uname）',
      );
    }
    return const CloudVerifyResult(valid: false, message: '哔哩哔哩 Cookie 无效或已过期');
  }

  Future<CloudVerifyResult> _verifyXunlei(CloudDriveCredential c) async {
    final headers = <String, String>{
      'Referer': 'https://pan.xunlei.com/',
      if (c.cookie.isNotEmpty) 'Cookie': c.cookie,
      if (c.token.isNotEmpty)
        'Authorization': c.token.startsWith('Bearer ')
            ? c.token
            : 'Bearer ${c.token}',
    };
    final res = await _dio.get<dynamic>(
      'https://api-pan.xunlei.com/drive/v1/about',
      options: Options(headers: headers),
    );
    if ((res.statusCode ?? 0) == 200) {
      return const CloudVerifyResult(valid: true, message: '迅雷凭据有效');
    }
    return const CloudVerifyResult(
      valid: false,
      message: '迅雷接口返回未授权（如仅填 Refresh Token，将在源解析时自动使用）',
    );
  }

  Future<CloudVerifyResult> _verifyGuangya(CloudDriveCredential c) async {
    final hasCookie = c.cookie.trim().contains('=');
    final hasToken = c.token.trim().isNotEmpty;
    if (hasCookie || hasToken) {
      return const CloudVerifyResult(
        valid: true,
        message: '光鸭凭据格式有效，将在导入源请求时自动附带',
      );
    }
    return const CloudVerifyResult(
      valid: false,
      message: '请输入有效的光鸭 Cookie（键值对）或 Token',
    );
  }

  Future<CloudVerifyResult> _verifyTianyi(CloudDriveCredential c) async {
    final res = await _dio.get<dynamic>(
      'https://cloud.189.cn/api/open/user/getUserInfoForPortal.action',
      options: Options(
        headers: {
          'Referer': 'https://cloud.189.cn/',
          'Accept': 'application/json;charset=UTF-8',
          'Cookie': c.cookie,
        },
      ),
    );
    final map = _asMap(res.data);
    final name = (map['loginName'] ?? '').toString().trim();
    if ((res.statusCode ?? 0) == 200 && name.isNotEmpty) {
      return CloudVerifyResult(
        valid: true,
        accountName: _maskAccount(name),
        message: '天翼云盘 Cookie 有效（${_maskAccount(name)}）',
      );
    }
    return const CloudVerifyResult(valid: false, message: '天翼云盘 Cookie 无效或已过期');
  }

  Future<CloudVerifyResult> _verify123(CloudDriveCredential c) async {
    final headers = <String, String>{
      'Referer': 'https://www.123pan.com/',
      'App-Version': '3',
      'Platform': 'web',
      if (c.cookie.isNotEmpty) 'Cookie': c.cookie,
      if (c.token.isNotEmpty)
        'Authorization': c.token.startsWith('Bearer ')
            ? c.token
            : 'Bearer ${c.token}',
    };
    final res = await _dio.get<dynamic>(
      'https://www.123pan.com/b/api/user/info',
      options: Options(headers: headers),
    );
    final map = _asMap(res.data);
    final data = _asMap(map['data']);
    final nickname = (data['Nickname'] ?? data['Passport'] ?? '')
        .toString()
        .trim();
    if ((map['code'] as num?)?.toInt() == 0 && nickname.isNotEmpty) {
      return CloudVerifyResult(
        valid: true,
        accountName: nickname,
        message: '123 云盘凭据有效（$nickname）',
      );
    }
    return const CloudVerifyResult(valid: false, message: '123 云盘 Token/Cookie 无效或已过期');
  }

  Future<CloudVerifyResult> _verifyYun139(CloudDriveCredential c) async {
    final headers = <String, String>{
      'Referer': 'https://yun.139.com/',
      if (c.cookie.isNotEmpty) 'Cookie': c.cookie,
      if (c.token.isNotEmpty) 'Authorization': c.token.trim(),
    };
    final res = await _dio.post<dynamic>(
      'https://yun.139.com/orchestration/personalCloud/user/v1.0/getUserInfo',
      data: const {},
      options: Options(contentType: Headers.jsonContentType, headers: headers),
    );
    final map = _asMap(res.data);
    if (map['success'] == true || (res.statusCode ?? 0) == 200 && map['data'] != null) {
      return const CloudVerifyResult(valid: true, message: '移动云盘凭据有效');
    }
    return const CloudVerifyResult(valid: false, message: '移动云盘凭据无效或已过期');
  }

  Future<CloudVerifyResult> _verifyMount(CloudDriveCredential c) async {
    final rawUrl = c.mountUrl.trim();
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        !(uri.isScheme('http') || uri.isScheme('https')) ||
        uri.host.isEmpty) {
      return const CloudVerifyResult(
        valid: false,
        message: '请输入以 http:// 或 https:// 开头的有效挂载地址',
      );
    }
    final base = rawUrl.replaceAll(RegExp(r'/+$'), '');
    if (c.mountProtocol == MountProtocol.webdav) {
      final headers = <String, String>{'Depth': '0'};
      if (c.username.isNotEmpty || c.password.isNotEmpty) {
        final encoded = base64Encode(utf8.encode('${c.username}:${c.password}'));
        headers['Authorization'] = 'Basic $encoded';
      }
      final res = await _dio.request<dynamic>(
        rawUrl,
        options: Options(method: 'PROPFIND', headers: headers),
      );
      final code = res.statusCode ?? 0;
      if (code == 207 || code == 200) {
        return CloudVerifyResult(
          valid: true,
          message: 'WebDAV 连接正常（HTTP $code）',
        );
      }
      return CloudVerifyResult(
        valid: false,
        message: 'WebDAV 校验失败（HTTP $code），请检查地址与账密',
      );
    }

    // AList / OpenList: 如填写了用户名密码且未填 Token，先尝试换取 Token
    var effectiveToken = c.token.trim();
    if (effectiveToken.isEmpty &&
        c.username.trim().isNotEmpty &&
        c.password.isNotEmpty) {
      final authRes = await _dio.post<dynamic>(
        '$base/api/auth/login',
        data: {'username': c.username.trim(), 'password': c.password},
        options: Options(contentType: Headers.jsonContentType),
      );
      final authMap = _asMap(authRes.data);
      final authCode = (authMap['code'] as num?)?.toInt() ?? -1;
      final token = (_asMap(authMap['data'])['token'] ?? '').toString().trim();
      if (authCode == 200 && token.isNotEmpty) {
        effectiveToken = token;
      }
    }
    final listRes = await _dio.post<dynamic>(
      '$base/api/fs/list',
      data: const {'path': '/', 'page': 1, 'per_page': 1, 'refresh': false},
      options: Options(
        contentType: Headers.jsonContentType,
        headers: {
          if (effectiveToken.isNotEmpty) 'Authorization': effectiveToken,
        },
      ),
    );
    final listMap = _asMap(listRes.data);
    final code = (listMap['code'] as num?)?.toInt() ?? -1;
    if (code == 200) {
      return CloudVerifyResult(
        valid: true,
        message: '${c.mountProtocol.label} 连接正常',
        updatedToken: effectiveToken != c.token.trim() ? effectiveToken : null,
      );
    }
    final msg = (listMap['message'] ?? 'HTTP ${listRes.statusCode}').toString();
    return CloudVerifyResult(
      valid: false,
      message: '${c.mountProtocol.label} 校验失败：$msg',
    );
  }

  static String _maskAccount(String input) {
    final text = input.trim();
    if (text.length <= 4) return text;
    if (text.length >= 11 && RegExp(r'^\d+$').hasMatch(text)) {
      return '${text.substring(0, 3)}****${text.substring(text.length - 4)}';
    }
    return '${text.substring(0, 2)}***${text.substring(text.length - 2)}';
  }
}
