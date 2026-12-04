import 'player_shortcut_bindings.dart';

enum DesktopControlAction {
  playPause,
  previousEpisode,
  nextEpisode,
  toggleWindow,
}

enum DesktopCloseBehavior { ask, exit, tray }

/// Desktop controls are independent of in-player shortcuts and window geometry.
class DesktopControlsPreferences {
  final bool minimizeToTray;
  final DesktopCloseBehavior closeBehavior;
  final bool globalHotkeysEnabled;
  final Map<DesktopControlAction, PlayerKeyBinding> hotkeys;

  const DesktopControlsPreferences._({
    required this.minimizeToTray,
    required this.closeBehavior,
    required this.globalHotkeysEnabled,
    required this.hotkeys,
  });

  static const defaults = DesktopControlsPreferences._(
    minimizeToTray: false,
    closeBehavior: DesktopCloseBehavior.ask,
    globalHotkeysEnabled: false,
    hotkeys: {
      DesktopControlAction.playPause: PlayerKeyBinding(
        'space',
        control: true,
        alt: true,
      ),
      DesktopControlAction.previousEpisode: PlayerKeyBinding(
        'pageUp',
        control: true,
        alt: true,
      ),
      DesktopControlAction.nextEpisode: PlayerKeyBinding(
        'pageDown',
        control: true,
        alt: true,
      ),
      DesktopControlAction.toggleWindow: PlayerKeyBinding(
        'keyH',
        control: true,
        alt: true,
      ),
    },
  );

  PlayerKeyBinding bindingFor(DesktopControlAction action) => hotkeys[action]!;

  factory DesktopControlsPreferences.fromJson(Map<String, dynamic> json) {
    if (json['version'] is! int || json['version'] != 1) {
      throw const FormatException('Unsupported desktop controls version');
    }
    bool readFlag(String name) {
      if (!json.containsKey(name)) return false;
      final value = json[name];
      if (value is! bool) throw FormatException('Invalid $name');
      return value;
    }

    final closeBehavior = json.containsKey('closeBehavior')
        ? DesktopCloseBehavior.values
              .where((value) => value.name == json['closeBehavior'])
              .firstOrNull
        : DesktopCloseBehavior.ask;
    if (closeBehavior == null) {
      throw const FormatException('Invalid desktop close behavior');
    }

    final bindings = Map<DesktopControlAction, PlayerKeyBinding>.of(
      defaults.hotkeys,
    );
    if (json.containsKey('hotkeys')) {
      final value = json['hotkeys'];
      if (value is! Map) {
        throw const FormatException('Invalid desktop control hotkeys');
      }
      for (final entry in value.entries) {
        final action = DesktopControlAction.values
            .where((action) => action.name == entry.key)
            .firstOrNull;
        if (action == null || entry.value is! Map) {
          throw const FormatException('Invalid desktop control action');
        }
        final raw = entry.value as Map;
        if (raw.keys.any(
          (key) =>
              key != 'key' &&
              key != 'control' &&
              key != 'alt' &&
              key != 'shift',
        )) {
          throw const FormatException('Unsupported hotkey field');
        }
        final key = raw['key'];
        if (key is! String) throw const FormatException('Invalid hotkey key');
        bool modifier(String name) {
          if (!raw.containsKey(name)) return false;
          final flag = raw[name];
          if (flag is! bool) throw FormatException('Invalid hotkey $name');
          return flag;
        }

        bindings[action] = PlayerKeyBinding(
          key,
          control: modifier('control'),
          alt: modifier('alt'),
          shift: modifier('shift'),
        );
      }
    }
    for (final entry in bindings.entries) {
      final error = validationError(entry.key, entry.value, bindings);
      if (error != null) throw FormatException(error);
    }
    return DesktopControlsPreferences._(
      minimizeToTray: readFlag('minimizeToTray'),
      closeBehavior: closeBehavior,
      globalHotkeysEnabled: readFlag('globalHotkeysEnabled'),
      hotkeys: Map.unmodifiable(bindings),
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'minimizeToTray': minimizeToTray,
    'closeBehavior': closeBehavior.name,
    'globalHotkeysEnabled': globalHotkeysEnabled,
    'hotkeys': {
      for (final action in DesktopControlAction.values)
        action.name: bindingFor(action).toJson(),
    },
  };

  DesktopControlsPreferences copyWith({
    bool? minimizeToTray,
    DesktopCloseBehavior? closeBehavior,
    bool? globalHotkeysEnabled,
  }) => DesktopControlsPreferences._(
    minimizeToTray: minimizeToTray ?? this.minimizeToTray,
    closeBehavior: closeBehavior ?? this.closeBehavior,
    globalHotkeysEnabled: globalHotkeysEnabled ?? this.globalHotkeysEnabled,
    hotkeys: hotkeys,
  );

  DesktopControlsPreferences withHotkey(
    DesktopControlAction action,
    PlayerKeyBinding binding,
  ) {
    final error = validationError(action, binding, hotkeys);
    if (error != null) throw FormatException(error);
    return DesktopControlsPreferences._(
      minimizeToTray: minimizeToTray,
      closeBehavior: closeBehavior,
      globalHotkeysEnabled: globalHotkeysEnabled,
      hotkeys: Map.unmodifiable({...hotkeys, action: binding}),
    );
  }

  /// Global validation deliberately does not use the local shortcut policy.
  static String? validationError(
    DesktopControlAction action,
    PlayerKeyBinding binding,
    Map<DesktopControlAction, PlayerKeyBinding> existing,
  ) {
    if (!PlayerKeyBinding.isSupportedKey(binding.key) ||
        const {
          'f12',
          'tab',
          'enter',
          'numpadEnter',
          'escape',
        }.contains(binding.key)) {
      return 'Unsupported global hotkey key';
    }
    if (!binding.control && !binding.alt) {
      return 'Global hotkeys require Ctrl or Alt';
    }
    if ((binding.alt && binding.key == 'f4') ||
        (binding.alt && !binding.control && binding.key == 'space') ||
        (binding.control && binding.alt && binding.key == 'delete')) {
      return 'Reserved system hotkey';
    }
    if (existing.entries.any(
      (entry) => entry.key != action && entry.value == binding,
    )) {
      return 'Duplicate global hotkey';
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is DesktopControlsPreferences &&
      minimizeToTray == other.minimizeToTray &&
      closeBehavior == other.closeBehavior &&
      globalHotkeysEnabled == other.globalHotkeysEnabled &&
      DesktopControlAction.values.every(
        (action) => bindingFor(action) == other.bindingFor(action),
      );

  @override
  int get hashCode => Object.hash(
    minimizeToTray,
    closeBehavior,
    globalHotkeysEnabled,
    Object.hashAll(DesktopControlAction.values.map(bindingFor)),
  );
}
