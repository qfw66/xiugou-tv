import 'dart:async';
import 'dart:ui' show PlatformDispatcher;
import 'models/player_settings.dart';

/// 方法成功返回意味着已完成回读确认，而不只是发出了写入请求。
abstract interface class PlayerSettingsTarget {
  Future<void> setProperty(String name, String value);
  Future<void> setStartupVolume(double value);
  Future<void> setStartupRate(double value);
}

enum SettingsApplicationPhase { waiting, applying, confirmed, failed, closed }

class SettingsApplicationState {
  final SettingsApplicationPhase phase;
  final Map<String, String> failures;
  final bool defaultsPending;
  final bool canRetry;

  const SettingsApplicationState({
    this.phase = SettingsApplicationPhase.waiting,
    this.failures = const {},
    this.defaultsPending = false,
    this.canRetry = false,
  });
}

/// 管理首选项与播放器之间的确认状态，不承担磁盘保存职责。
class PlayerSettingsApplication {
  PlayerSettings _settings = PlayerSettings.defaults;
  PlayerSettings? _startupSettings;
  PlayerSettingsTarget? _target;
  final _confirmed = <String, String>{};
  final _startupConfirmed = <String>{};
  Map<String, String> _failures = {};
  final _states = StreamController<SettingsApplicationState>.broadcast();
  Future<void> _chain = Future<void>.value();
  int _generation = 0;
  int _pending = 0;
  bool _closed = false;

  PlayerSettings get settings => _settings;
  SettingsApplicationState get state => SettingsApplicationState(
        phase: _closed
            ? SettingsApplicationPhase.closed
            : _pending > 0
                ? SettingsApplicationPhase.applying
                : _failures.isNotEmpty
                    ? SettingsApplicationPhase.failed
                    : _target == null
                        ? SettingsApplicationPhase.waiting
                        : SettingsApplicationPhase.confirmed,
        failures: Map.unmodifiable(_failures),
        // 默认倍速已改为每次起播应用（见 MpvPlayerEngine.play），只剩音量需等下次初始化。
        defaultsPending: _startupSettings != null &&
            _settings.defaultVolume != _startupSettings!.defaultVolume,
        canRetry: !_closed &&
            _target != null &&
            _pending == 0 &&
            _failures.isNotEmpty,
      );

  Stream<SettingsApplicationState> get states => _states.stream;

  Future<void> update(PlayerSettings settings) {
    if (_closed) throw StateError('播放器设置应用已关闭');
    final normalized = settings.normalized();
    if (normalized == _settings && _failures.isEmpty) {
      return Future<void>.value();
    }
    final prevDefaultsPending = _startupSettings != null &&
        _settings.defaultVolume != _startupSettings!.defaultVolume;
    _settings = normalized;
    if (_target == null) {
      _generation++;
      _publish();
      return Future<void>.value();
    }
    if (_pending == 0 && _failures.isEmpty && _startupConfirmed.length == 2) {
      final nextProps = _settings.toMpvProperties(
        detectedDisplayFps: _detectDisplayRefreshRate(),
      );
      final hasRemoved = _confirmed.keys.any(
        (k) => !nextProps.containsKey(k) && _resetDefaults.containsKey(k),
      );
      final hasChanged = !hasRemoved &&
          nextProps.entries.any((e) => _confirmed[e.key] != e.value);
      if (!hasRemoved && !hasChanged) {
        final nextDefaultsPending = _startupSettings != null &&
            _settings.defaultVolume != _startupSettings!.defaultVolume;
        if (nextDefaultsPending != prevDefaultsPending) _publish();
        return Future<void>.value();
      }
    }
    _generation++;
    return _enqueue();
  }

  Future<void> attach(PlayerSettingsTarget target) {
    if (_closed || _target != null) throw StateError('播放器设置目标不可重复连接');
    _target = target;
    _startupSettings = _settings;
    return _enqueue();
  }

  Future<void> replaceTarget(PlayerSettingsTarget target) {
    if (_closed) return Future<void>.value();
    _target = target;
    _generation++;
    _confirmed.clear();
    return _enqueue();
  }

  void initializationFailed() {
    if (_closed) return;
    _failures = {'初始化': '播放器初始化失败，请重新启动应用后重试'};
    _publish();
  }

  Future<void> retry() {
    if (!state.canRetry) return _chain;
    return _enqueue();
  }

  static const Map<String, String> _resetDefaults = {
    'hdr-compute-peak': 'yes',
    'target-peak': 'auto',
    'tone-mapping-max-boost': '1.0',
    'gamut-mapping-mode': 'auto',
    'icc-profile-auto': 'no',
    'icc-profile': '',
    'target-prim': 'auto',
    'target-trc': 'auto',
    'video-output-levels': 'auto',
    'deband': 'no',
    'dither-depth': 'auto',
    'scale': 'lanczos',
    'cscale': 'bilinear',
    'dscale': 'hermite',
    'sigmoid-upscaling': 'no',
    'correct-downscaling': 'no',
    'interpolation': 'no',
    'video-sync': 'audio',
    'tscale': 'oversample',
    'display-fps-override': '0',
    'volume-max': '100',
    'af': '',
    'sub-pos': '100',
    'sub-color': '#FFFFFF',
    'sub-border-size': '3.0',
    'sub-bold': 'no',
  };

  static double? _detectDisplayRefreshRate() {
    try {
      final views = PlatformDispatcher.instance.views;
      if (views.isEmpty) return null;
      final hz = views.first.display.refreshRate;
      return hz.isFinite && hz >= 24 && hz <= 480 ? hz : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _enqueue() {
    final settings = _settings;
    final generation = _generation;
    final target = _target!;
    bool sameTarget() => !_closed && identical(_target, target);
    bool current() => sameTarget() && _generation == generation;
    _pending++;
    _publish();
    final next = _chain.then((_) async {
      try {
        if (!current()) return;
        final failures = <String, String>{};
        final nextProps = settings.toMpvProperties(
          detectedDisplayFps: _detectDisplayRefreshRate(),
        );
        final removedKeys = _confirmed.keys
            .where((k) => !nextProps.containsKey(k) && _resetDefaults.containsKey(k))
            .toList();
        for (final key in removedKeys) {
          if (!current()) return;
          final resetValue = _resetDefaults[key]!;
          try {
            await target.setProperty(key, resetValue);
            if (!sameTarget()) return;
            _confirmed.remove(key);
          } catch (_) {
            if (!sameTarget()) return;
            _confirmed.remove(key);
          }
        }
        for (final entry in nextProps.entries) {
          if (!current()) return;
          if (_confirmed[entry.key] == entry.value) continue;
          try {
            await target.setProperty(entry.key, entry.value);
            // A newer settings revision does not undo a completed native write.
            // Keep its confirmation so unrelated updates cannot restart hwdec.
            if (!sameTarget()) return;
            _confirmed[entry.key] = entry.value;
          } catch (error) {
            if (!sameTarget()) return;
            _confirmed.remove(entry.key);
            if (!current()) return;
            failures[entry.key] = '${entry.value}：$error';
          }
        }
        final startup = _startupSettings!;
        for (final name in ['默认音量', '默认倍速']) {
          if (!current()) return;
          if (_startupConfirmed.contains(name)) continue;
          try {
            if (name == '默认音量') {
              await target.setStartupVolume(startup.defaultVolume);
            } else {
              await target.setStartupRate(startup.defaultRate);
            }
            if (!sameTarget()) return;
            _startupConfirmed.add(name);
          } catch (error) {
            if (!current()) return;
            failures[name] = '$error';
          }
        }
        _failures = failures;
      } finally {
        _pending--;
        _publish();
      }
    });
    _chain =
        next.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return next;
  }

  void _publish() {
    if (!_closed) _states.add(state);
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _states.add(state);
    await _chain;
    await _states.close();
  }
}
