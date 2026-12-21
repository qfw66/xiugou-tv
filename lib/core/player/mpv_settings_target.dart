import 'package:media_kit/media_kit.dart';
import 'player_settings_application.dart';

/// 数值化解析 mpv 宽高比取值：支持浮点（`1.777778`）与 `W:H`（`16:9`）。
///
/// 无法构成正比例时（`no` / `auto` / 空串 / 非法格式）返回 null；
/// 实测 mpv v0.36 的回读为 6 位小数字符串（如 `1.777778`）。
double? mpvAspectRatioOf(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  final direct = double.tryParse(value);
  if (direct != null) return direct.isFinite && direct > 0 ? direct : null;
  final parts = value.split(':');
  if (parts.length != 2) return null;
  final width = double.tryParse(parts[0].trim());
  final height = double.tryParse(parts[1].trim());
  if (width == null || height == null || width <= 0 || height <= 0) return null;
  return width / height;
}

/// media_kit 的原生写入会忽略返回码，必须以回读结果作为确认依据。
class MpvSettingsTarget implements PlayerSettingsTarget {
  final Player _player;
  final NativePlayer _native;

  MpvSettingsTarget(Player player)
      : _player = player,
        _native = _nativePlayer(player);

  static NativePlayer _nativePlayer(Player player) {
    final platform = player.platform;
    if (platform is! NativePlayer) throw UnsupportedError('当前播放器不支持 mpv 参数');
    return platform;
  }

  @override
  Future<void> setProperty(String name, String value) async {
    // Rewriting hwdec can rebuild an active decoder, even with the same value.
    // Compare the requested option (not hwdec-current): a native software
    // fallback must survive settings replay when adopting a preloaded player.
    if (name == 'hwdec' && await _native.getProperty(name) == value) return;
    await _native.setProperty(name, value);
    final actual = await _native.getProperty(name);
    // mpv 将旧 audio-channels=auto 规范化为 auto-safe。
    if (name == 'audio-channels' && value == 'auto' && actual == 'auto-safe') {
      return;
    }
    // mpv 将宽高比取值规范化为浮点（16:9 → 1.777778）：按数值容差确认。
    if (name == 'video-aspect-override' && value != actual) {
      final expected = mpvAspectRatioOf(value);
      final readBack = mpvAspectRatioOf(actual);
      if (expected != null && readBack != null && (expected - readBack).abs() < 0.001) {
        return;
      }
    }
    // mpv 对布尔属性（yes/no）及 target-peak=auto（可能回读为 auto 或 0）做兼容校验。
    if (name == 'target-peak' &&
        value == 'auto' &&
        (actual == 'auto' || actual == '0' || actual == '0.000000')) {
      return;
    }
    if ((value == 'yes' && actual == 'true') ||
        (value == 'no' && actual == 'false')) {
      return;
    }
    // mpv 对 af 滤镜可能做 %len% 规范化转义，按关键滤镜名确认实际滤镜链已生效。
    if (name == 'af' && _matchesAudioFilter(value, actual)) {
      return;
    }
    if (name == 'sub-color' && _sameMpvColor(value, actual)) {
      return;
    }
    _verify(name, value, actual);
  }

  @override
  Future<void> setStartupVolume(double value) async {
    await _player.setVolume(value);
    _verify('volume', '$value', await _native.getProperty('volume'));
  }

  @override
  Future<void> setStartupRate(double value) async {
    await _player.setRate(value);
    if (!_native.configuration.pitch) {
      _verify('speed', '$value', await _native.getProperty('speed'));
      return;
    }
    _verify('audio-pitch-correction', 'no',
        await _native.getProperty('audio-pitch-correction'));
    final filters = await _native.getProperty('af');
    // mpv 过滤器字符串会用 %长度% 转义 scale 数值；pitch 模式不通过 speed 控制倍速。
    final scale = RegExp(r'^scaletempo=scale=(?:%\d+%)?([0-9.eE+-]+)$')
        .firstMatch(filters)
        ?.group(1);
    _verify(
        'scaletempo:scale', '${value / _player.state.pitch}', scale ?? filters);
  }

  static bool _matchesAudioFilter(String expected, String actual) {
    final exp = expected.trim().toLowerCase();
    final act = actual.trim().toLowerCase();
    if (exp.isEmpty) return act.isEmpty;
    if (act.isEmpty) return false;
    if (act == exp) return true;
    final tokens = RegExp(r'[a-z][a-z0-9_]+(?==)')
        .allMatches(exp)
        .map((m) => m.group(0)!)
        .where((t) => t != 'lavfi' && t != 'f' && t != 'g' && t != 'p' && t != 'm' && t != 'w' && t != 'width_type')
        .toSet();
    if (tokens.isEmpty) return act.contains(exp);
    return tokens.every(act.contains);
  }
  static bool _sameMpvColor(String expected, String actual) {
    final exp = expected.trim().toLowerCase().replaceFirst('#', '');
    final act = actual.trim().toLowerCase().replaceFirst('#', '');
    if (exp.isEmpty || act.isEmpty) return false;
    if (act == exp || act == 'ff$exp' || act == '${exp}ff') return true;
    // 兼容 mpv 以 r/g/b/a 浮点格式回读的颜色字符串（例如 1.0/1.0/1.0/1.0）
    final parts = act.split('/');
    if (exp.length == 6 && (parts.length == 3 || parts.length == 4)) {
      final er = int.tryParse(exp.substring(0, 2), radix: 16);
      final eg = int.tryParse(exp.substring(2, 4), radix: 16);
      final eb = int.tryParse(exp.substring(4, 6), radix: 16);
      final ar = double.tryParse(parts[0]);
      final ag = double.tryParse(parts[1]);
      final ab = double.tryParse(parts[2]);
      if (er != null &&
          eg != null &&
          eb != null &&
          ar != null &&
          ag != null &&
          ab != null) {
        return (ar * 255 - er).abs() <= 2 &&
            (ag * 255 - eg).abs() <= 2 &&
            (ab * 255 - eb).abs() <= 2;
      }
    }
    return false;
  }

  void _verify(String name, String expected, String actual) {
    if (expected == actual) return;
    final left = double.tryParse(expected);
    final right = double.tryParse(actual);
    if (left != null &&
        right != null &&
        left.isFinite &&
        right.isFinite &&
        (left - right).abs() < 0.000001) {
      return;
    }
    throw StateError(
        '$name 未确认（期望 $expected，回读 ${actual.isEmpty ? '不可用' : actual}）');
  }
}
