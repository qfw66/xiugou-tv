/// A parser explicitly refused playback or returned a known notice clip.
final class PlaybackParserFailure extends FormatException {
  const PlaybackParserFailure._(super.message);

  static void checkResponse(Map<Object?, Object?> response) {
    final data = response['data'];
    if (response['status'] == 'no_count' ||
        (data is Map && data['status'] == 'no_count')) {
      throw const PlaybackParserFailure._('解析服务提示签到次数不足，请完成站源签到或切换其他线路');
    }
  }

  static void checkAddress(String address) {
    final uri = Uri.tryParse(address.trim());
    if (uri != null &&
        uri.scheme == 'https' &&
        uri.host == 'oplist.wya6.cn' &&
        uri.port == 443 &&
        uri.userInfo.isEmpty &&
        uri.path == '/d/wydb/sp/jxdb.mp4') {
      throw const PlaybackParserFailure._('站源只返回了解析提示视频，没有提供正片地址，请切换其他线路或站源');
    }
  }
}

/// A source-local proxy command reached the player without host translation.
final class PlaybackProxyUnavailable extends FormatException {
  const PlaybackProxyUnavailable()
      : super('当前客户端未能处理站源的本机代理播放地址，请重启或更新客户端后重试');
}
