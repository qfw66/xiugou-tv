import 'dart:async';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart' as wm;

import '../../../core/settings/models/desktop_controls_preferences.dart';
import '../../../core/settings/models/player_shortcut_bindings.dart';

abstract class DesktopIntegration {
  Stream<DesktopIntegrationEvent> get events;
  Future<TrayStatus> setTrayEnabled(bool enabled);
  Future<List<HotkeyRegistration>> configureHotkeys(
    Map<DesktopControlAction, PlayerKeyBinding> bindings,
  );
  Future<DesktopWindowState> getWindowState();
  Future<void> showWindow({required bool activate});
  Future<void> hideWindow();
  Future<void> restoreToTaskbar();
  Future<void> dispose();
}

class TrayStatus {
  final bool available;
  final int? errorCode;
  final String? message;

  const TrayStatus({required this.available, this.errorCode, this.message});

  factory TrayStatus.fromJson(Object? value) {
    final map = _map(value);
    return TrayStatus(
      available: _required<bool>(map, 'available'),
      errorCode: _optional<int>(map, 'errorCode'),
      message: _optional<String>(map, 'message'),
    );
  }
}

class HotkeyRegistration {
  final DesktopControlAction action;
  final PlayerKeyBinding binding;
  final bool registered;
  final int? token;
  final int? errorCode;
  final String? message;

  const HotkeyRegistration({
    required this.action,
    required this.binding,
    required this.registered,
    this.token,
    this.errorCode,
    this.message,
  });

  factory HotkeyRegistration.fromJson(Object? value) {
    final map = _map(value);
    final registered = _required<bool>(map, 'registered');
    final token = _optional<int>(map, 'token');
    if ((registered && (token == null || token <= 0)) ||
        (!registered && token != null)) {
      throw const FormatException('Invalid registration token');
    }
    return HotkeyRegistration(
      action: _action(map),
      binding: PlayerKeyBinding(
        _key(map),
        control: _required<bool>(map, 'control'),
        alt: _required<bool>(map, 'alt'),
        shift: _required<bool>(map, 'shift'),
      ),
      registered: registered,
      token: token,
      errorCode: _optional<int>(map, 'errorCode'),
      message: _optional<String>(map, 'message'),
    );
  }
}

class DesktopWindowState {
  final bool visible;
  final bool minimized;
  final bool foreground;

  const DesktopWindowState({
    required this.visible,
    required this.minimized,
    required this.foreground,
  });

  factory DesktopWindowState.fromJson(Object? value) {
    final map = _map(value);
    return DesktopWindowState(
      visible: _required<bool>(map, 'visible'),
      minimized: _required<bool>(map, 'minimized'),
      foreground: _required<bool>(map, 'foreground'),
    );
  }
}

enum DesktopIntegrationEventType {
  hotkey,
  mediaCommand,
  trayShow,
  trayHide,
  trayExit,
  trayState,
  windowState,
}

/// Hotkey modifiers use Win32 bits: Alt=1, Control=2, Shift=4 (no NOREPEAT).
/// A token identifies one native registration, never an action or reusable ID.
/// The controller must also compare its current generation and registration set.
class DesktopIntegrationEvent {
  final DesktopIntegrationEventType type;
  final DesktopControlAction? action;
  final String? mediaCommand;
  final int? token;
  final String? key;
  final int? modifiers;
  final TrayStatus? trayStatus;
  final DesktopWindowState? windowState;

  const DesktopIntegrationEvent._(
    this.type, {
    this.action,
    this.mediaCommand,
    this.token,
    this.key,
    this.modifiers,
    this.trayStatus,
    this.windowState,
  });
  factory DesktopIntegrationEvent.fromJson(Object? value) {
    final map = _map(value);
    final name = _required<String>(map, 'type');
    final type = DesktopIntegrationEventType.values
        .where((candidate) => candidate.name == name)
        .firstOrNull;
    if (type == null) throw FormatException('Unknown desktop event: $name');
    switch (type) {
      case DesktopIntegrationEventType.hotkey:
        final token = _required<int>(map, 'token');
        final modifiers = _required<int>(map, 'modifiers');
        if (token <= 0 ||
            modifiers < 1 ||
            modifiers > 7 ||
            modifiers & 3 == 0) {
          throw const FormatException('Invalid hotkey identity or modifiers');
        }
        return DesktopIntegrationEvent._(
          type,
          action: _action(map),
          token: token,
          key: _key(map),
          modifiers: modifiers,
        );
      case DesktopIntegrationEventType.mediaCommand:
        final rawCmd = map['command'];
        return DesktopIntegrationEvent._(
          type,
          action: _action(map),
          mediaCommand: rawCmd is String && rawCmd.isNotEmpty ? rawCmd : null,
        );
      case DesktopIntegrationEventType.trayState:
        return DesktopIntegrationEvent._(
          type,
          trayStatus: TrayStatus.fromJson(map),
        );
      case DesktopIntegrationEventType.windowState:
        return DesktopIntegrationEvent._(
          type,
          windowState: DesktopWindowState.fromJson(map),
        );
      case DesktopIntegrationEventType.trayShow:
      case DesktopIntegrationEventType.trayHide:
      case DesktopIntegrationEventType.trayExit:
        return DesktopIntegrationEvent._(type);
    }
  }
}

/// Other desktop platforms keep their existing window lifecycle and local focus.
/// Tray and global hotkeys are implemented by the Windows runner only.
class WindowManagerDesktopIntegration implements DesktopIntegration {
  @override
  Stream<DesktopIntegrationEvent> get events => const Stream.empty();

  @override
  Future<TrayStatus> setTrayEnabled(bool enabled) async =>
      const TrayStatus(available: false);

  @override
  Future<List<HotkeyRegistration>> configureHotkeys(
    Map<DesktopControlAction, PlayerKeyBinding> bindings,
  ) async => [
    for (final entry in bindings.entries)
      HotkeyRegistration(
        action: entry.key,
        binding: entry.value,
        registered: false,
        message: 'Global hotkeys are available on Windows only',
      ),
  ];

  @override
  Future<DesktopWindowState> getWindowState() async => DesktopWindowState(
    visible: await wm.windowManager.isVisible(),
    minimized: await wm.windowManager.isMinimized(),
    foreground: await wm.windowManager.isFocused(),
  );

  @override
  Future<void> showWindow({required bool activate}) async {
    await wm.windowManager.show(inactive: !activate);
  }

  @override
  Future<void> hideWindow() => wm.windowManager.minimize();

  @override
  Future<void> restoreToTaskbar() => wm.windowManager.minimize();

  @override
  Future<void> dispose() async {}
}

class MethodChannelDesktopIntegration implements DesktopIntegration {
  final MethodChannel _channel;
  final StreamController<DesktopIntegrationEvent> _events =
      StreamController<DesktopIntegrationEvent>.broadcast();
  bool _disposed = false;
  Future<void>? _disposal;

  MethodChannelDesktopIntegration({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('xiugou/desktop_integration') {
    _channel.setMethodCallHandler(_onMethodCall);
  }

  @override
  Stream<DesktopIntegrationEvent> get events => _events.stream;

  Future<void> _onMethodCall(MethodCall call) async {
    if (_disposed || call.method != 'onEvent') return;
    try {
      _events.add(DesktopIntegrationEvent.fromJson(call.arguments));
    } on FormatException catch (error, stack) {
      _events.addError(error, stack);
    }
  }

  Future<Object?> _invoke(
    String method, [
    Map<String, Object?> arguments = const {},
  ]) {
    if (_disposed) {
      return Future.error(StateError('Desktop integration disposed'));
    }
    return _channel.invokeMethod<Object?>(method, arguments);
  }

  @override
  Future<TrayStatus> setTrayEnabled(bool enabled) async => TrayStatus.fromJson(
    await _invoke('setTrayEnabled', {'enabled': enabled}),
  );

  @override
  Future<List<HotkeyRegistration>> configureHotkeys(
    Map<DesktopControlAction, PlayerKeyBinding> bindings,
  ) async {
    final requested = Map<DesktopControlAction, PlayerKeyBinding>.of(bindings);
    final response = await _invoke('configureHotkeys', {
      'bindings': [
        for (final entry in requested.entries)
          {
            'action': entry.key.name,
            'key': entry.value.key,
            'control': entry.value.control,
            'alt': entry.value.alt,
            'shift': entry.value.shift,
          },
      ],
    });
    if (response is! List) {
      throw const FormatException('Expected registration list');
    }
    final seen = <DesktopControlAction>{};
    final result = <HotkeyRegistration>[];
    for (final value in response) {
      final registration = HotkeyRegistration.fromJson(value);
      if (!seen.add(registration.action) ||
          requested[registration.action] != registration.binding) {
        throw const FormatException('Unexpected hotkey registration');
      }
      result.add(registration);
    }
    if (seen.length != requested.length) {
      throw const FormatException('Incomplete hotkey registrations');
    }
    return List.unmodifiable(result);
  }

  @override
  Future<DesktopWindowState> getWindowState() async =>
      DesktopWindowState.fromJson(await _invoke('getWindowState'));

  @override
  Future<void> showWindow({required bool activate}) async {
    await _invoke('showWindow', {'activate': activate});
  }

  @override
  Future<void> hideWindow() async {
    await _invoke('hideWindow');
  }

  @override
  Future<void> restoreToTaskbar() async {
    await _invoke('restoreToTaskbar');
  }

  @override
  Future<void> dispose() => _disposal ??= _dispose();

  Future<void> _dispose() async {
    _disposed = true;
    _channel.setMethodCallHandler(null);
    try {
      await _channel.invokeMethod<void>('dispose', const <String, Object?>{});
    } finally {
      await _events.close();
    }
  }
}

Map<Object?, Object?> _map(Object? value) {
  if (value is! Map) {
    throw const FormatException('Expected desktop payload map');
  }
  return value;
}

T _required<T>(Map<Object?, Object?> map, String key) {
  final value = map[key];
  if (value is! T) throw FormatException('Invalid desktop field: $key');
  return value;
}

T? _optional<T>(Map<Object?, Object?> map, String key) {
  final value = map[key];
  if (value == null) return null;
  if (value is! T) throw FormatException('Invalid desktop field: $key');
  return value as T;
}

DesktopControlAction _action(Map<Object?, Object?> map) {
  final name = _required<String>(map, 'action');
  final action = DesktopControlAction.values
      .where((a) => a.name == name)
      .firstOrNull;
  if (action == null) throw FormatException('Unknown desktop action: $name');
  return action;
}

String _key(Map<Object?, Object?> map) {
  final key = _required<String>(map, 'key');
  if (!PlayerKeyBinding.isSupportedKey(key)) {
    throw FormatException('Unknown hotkey key: $key');
  }
  return key;
}
