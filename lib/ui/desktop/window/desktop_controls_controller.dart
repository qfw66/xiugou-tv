import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/player/playback_commands.dart';
import '../../../core/settings/models/desktop_controls_preferences.dart';
import '../../../core/settings/models/player_shortcut_bindings.dart';
import '../../../core/settings/settings_repository.dart';
import '../player/player_focus_guard.dart';
import 'desktop_integration.dart';

class DesktopCloseChoice {
  const DesktopCloseChoice(this.behavior, {this.remember = false});

  final DesktopCloseBehavior behavior;
  final bool remember;
}

/// One capture owner; releasing twice cannot release another owner's suspension.
class HotkeyCaptureLease {
  HotkeyCaptureLease._(this._release);

  final Future<void> Function() _release;
  Future<void>? _released;

  Future<void> release() => _released ??= _release();
}

/// Owns tray/window/hotkey policy. Window geometry remains with the manager.
class DesktopControlsController {
  DesktopControlsController({
    required SettingsRepository settings,
    required DesktopIntegration integration,
    // Keep the public named injection contract while storing dependencies privately.
    // ignore: prefer_initializing_formals
  }) : _settings = settings,
       // ignore: prefer_initializing_formals
       _integration = integration;

  final SettingsRepository _settings;
  final DesktopIntegration _integration;
  late final PlayerFocusGuard focusGuard = PlayerFocusGuard(
    readWindowState: () {
      if (!_canAct) throw StateError('Desktop controls are closing');
      return _integration.getWindowState();
    },
  );
  final _trayStatus = ValueNotifier<TrayStatus>(
    const TrayStatus(available: false),
  );
  ValueListenable<TrayStatus> get trayStatus => _trayStatus;
  final _windowState = ValueNotifier<DesktopWindowState?>(null);
  ValueListenable<DesktopWindowState?> get windowState => _windowState;
  final _hotkeyRegistrations =
      ValueNotifier<Map<DesktopControlAction, HotkeyRegistration>>(const {});
  final _registeredBindings = ValueNotifier<Set<PlayerKeyBinding>>(const {});
  ValueListenable<Map<DesktopControlAction, HotkeyRegistration>>
  get hotkeyRegistrations => _hotkeyRegistrations;
  ValueListenable<Set<PlayerKeyBinding>> get registeredBindings =>
      _registeredBindings;
  final _hotkeyCleanupError = ValueNotifier<Object?>(null);

  /// The original native cleanup failure, retained until release is confirmed.
  ValueListenable<Object?> get hotkeyCleanupError => _hotkeyCleanupError;
  bool _hotkeyCleanupPending = false;
  Map<DesktopControlAction, PlayerKeyBinding> _desiredHotkeys = const {};
  final _registrationGenerations = <DesktopControlAction, int>{};
  int _hotkeyGeneration = 0;
  int _captureOwners = 0;
  bool _hotkeysDirty = false;
  bool _nativeHotkeysMayBeActive = false;
  Future<void> Function(DesktopControlAction action)? _actionHandler;
  Future<void> Function(DesktopControlAction action, String? mediaCommand)?
      _mediaCommandHandler;
  bool Function()? _shouldSuppressMinimizeToTray;

  void setActionHandler(
    Future<void> Function(DesktopControlAction action)? handler, {
    Future<void> Function(DesktopControlAction action, String? mediaCommand)?
        onMediaCommand,
  }) {
    if (!_disposed) {
      _actionHandler = handler;
      _mediaCommandHandler = onMediaCommand;
    }
  }

  void setSuppressMinimizeToTray(bool Function()? predicate) {
    if (!_disposed) _shouldSuppressMinimizeToTray = predicate;
  }

  /// Read the live repository, including preferences whose persistence failed.
  /// This also runs at event acceptance, before asynchronous settings delivery.
  void _refreshDesiredHotkeys() {
    final preferences = _settings.desktopControlsPreferences;
    final desired =
        _canAct &&
            _captureOwners == 0 &&
            !_hotkeyCleanupPending &&
            preferences.globalHotkeysEnabled
        ? preferences.hotkeys
        : const <DesktopControlAction, PlayerKeyBinding>{};
    if (mapEquals(desired, _desiredHotkeys)) return;
    _desiredHotkeys = Map.unmodifiable(desired);
    _hotkeyGeneration++;
    _hotkeysDirty = true;
    final retained = <DesktopControlAction, HotkeyRegistration>{
      for (final entry in _hotkeyRegistrations.value.entries)
        if (desired[entry.key] == entry.value.binding) entry.key: entry.value,
    };
    _publishHotkeys(retained);
  }

  void _publishHotkeys(
    Map<DesktopControlAction, HotkeyRegistration> registrations,
  ) {
    _registrationGenerations.clear();
    for (final entry in registrations.entries) {
      if (entry.value.registered) {
        _registrationGenerations[entry.key] = _hotkeyGeneration;
      }
    }
    _hotkeyRegistrations.value = Map.unmodifiable(registrations);
    final bindings = Set<PlayerKeyBinding>.unmodifiable(
      registrations.values.where((r) => r.registered).map((r) => r.binding),
    );
    if (!setEquals(bindings, _registeredBindings.value)) {
      _registeredBindings.value = bindings;
    }
  }

  Future<void> _reconcileHotkeys() async {
    _refreshDesiredHotkeys();
    while (_canAct && _hotkeysDirty) {
      final generation = _hotkeyGeneration;
      final requested = _desiredHotkeys;
      _hotkeysDirty = false;
      if (requested.isEmpty &&
          !_nativeHotkeysMayBeActive &&
          !_hotkeyCleanupPending) {
        continue;
      }
      // A throwing native call may have partially changed OS state. An empty
      // reconciliation must still be attempted before capture or shutdown.
      _nativeHotkeysMayBeActive |= requested.isNotEmpty;
      Map<DesktopControlAction, HotkeyRegistration> registrations;
      try {
        final result = await _integration.configureHotkeys(requested);
        _nativeHotkeysMayBeActive = requested.isNotEmpty;
        if (requested.isEmpty) {
          _hotkeyCleanupPending = false;
          _hotkeyCleanupError.value = null;
        }
        registrations = {
          for (final registration in result) registration.action: registration,
        };
      } catch (error) {
        if (requested.isEmpty) {
          // Keep global dispatch invalid until an explicit, bounded retry
          // confirms OS release. A failed capture must not silently own a lease.
          _hotkeyCleanupPending = true;
          _hotkeyCleanupError.value = error;
          return;
        }
        registrations = {
          for (final entry in requested.entries)
            entry.key: HotkeyRegistration(
              action: entry.key,
              binding: entry.value,
              registered: false,
              message: '$error',
            ),
        };
      }
      _refreshDesiredHotkeys();
      if (!_canAct) return;
      if (generation != _hotkeyGeneration) continue;
      _publishHotkeys(registrations);
    }
  }

  Future<void> retryHotkeys() {
    if (!_canAct) return Future.value();
    _refreshDesiredHotkeys();
    if (_hotkeyCleanupPending ||
        _hotkeyRegistrations.value.values.any((r) => !r.registered)) {
      _hotkeysDirty = true;
    }
    return _enqueue(_reconcileHotkeys);
  }

  /// Refuse events/exclusions now; grant a lease only after confirmed OS release.
  Future<HotkeyCaptureLease> suspendHotkeys() async {
    if (!_canAct) throw StateError('Desktop controls are unavailable');
    _captureOwners++;
    _refreshDesiredHotkeys();
    try {
      await _enqueue(() async {
        if (_nativeHotkeysMayBeActive || _hotkeyCleanupPending) {
          _hotkeysDirty = true;
        }
        await _reconcileHotkeys();
        final error = _hotkeyCleanupError.value;
        if (error != null) throw error;
        if (!_canAct || _nativeHotkeysMayBeActive) {
          throw StateError('Hotkey capture requires confirmed native release');
        }
      });
    } catch (_) {
      _captureOwners--;
      _refreshDesiredHotkeys();
      rethrow;
    }
    return HotkeyCaptureLease._(() {
      if (_disposed) return Future.value();
      _captureOwners--;
      _refreshDesiredHotkeys();
      return _enqueue(_reconcileHotkeys);
    });
  }

  void _dispatchHotkey(DesktopIntegrationEvent event) {
    _refreshDesiredHotkeys();
    final registration = _hotkeyRegistrations.value[event.action];
    if (!_canAct ||
        _captureOwners != 0 ||
        registration == null ||
        !registration.registered ||
        registration.token != event.token ||
        registration.binding.key != event.key ||
        ((registration.binding.alt ? 1 : 0) |
                (registration.binding.control ? 2 : 0) |
                (registration.binding.shift ? 4 : 0)) !=
            event.modifiers ||
        _registrationGenerations[event.action] != _hotkeyGeneration) {
      return;
    }
    if (registration.action == DesktopControlAction.toggleWindow) {
      _observe(toggleWindow());
      return;
    }
    final handler = _actionHandler;
    if (handler != null) {
      // Player work must not hold the lifecycle queue or leak async failures.
      _observe(Future<void>.sync(() => handler(registration.action)));
    }
  }

  StreamSubscription<DesktopControlsPreferences>? _settingsSubscription;
  StreamSubscription<DesktopIntegrationEvent>? _eventSubscription;
  Future<void> _tail = Future.value();
  Future<void>? _initialization;
  Future<void>? _closePreparation;
  Future<void>? _disposal;
  Future<void> Function()? _close;
  bool _closing = false;
  bool _choosingClose = false;
  int _closeRequestGeneration = 0;
  Future<void>? _closeRequest;
  bool _closeTraySession = false;
  bool _disposed = false;
  bool _hiddenByControls = false;
  bool _initialShowSuperseded = false;
  bool? _appliedTrayPreference;

  void attachCloseCallback(Future<void> Function() close) => _close = close;

  /// Window X/system close asks here; explicit Exit keeps using [_close].
  Future<void> requestWindowClose({
    required Future<DesktopCloseChoice?> Function(bool canRemember) choose,
    required void Function(String message) showError,
  }) {
    if (_closeRequest != null) return _closeRequest!;
    if (!_canAct) return Future.value();
    _choosingClose = true;
    final generation = ++_closeRequestGeneration;
    focusGuard.beginInteraction(PlaybackInteractionOrigin.background);
    _initialShowSuperseded = true;
    return _closeRequest = _requestWindowClose(
      choose: choose,
      showError: showError,
      generation: generation,
    ).whenComplete(() => _closeRequest = null);
  }

  Future<void> _requestWindowClose({
    required Future<DesktopCloseChoice?> Function(bool canRemember) choose,
    required void Function(String message) showError,
    required int generation,
  }) async {
    bool current() =>
        !_closing && !_disposed && generation == _closeRequestGeneration;
    try {
      final behavior = _settings.desktopControlsPreferences.closeBehavior;
      if (behavior == DesktopCloseBehavior.ask) {
        // Closing via the taskbar can arrive while minimized. Make the choice
        // reachable, after all already accepted native window work has drained.
        await _enqueue(() async {
          if (!current()) return;
          final state = await _integration.getWindowState();
          if (!current()) return;
          if (!state.visible || state.minimized) {
            await _integration.showWindow(activate: true);
            _hiddenByControls = false;
          }
        });
      }
      if (!current()) return;
      final choice = behavior == DesktopCloseBehavior.ask
          ? await choose(!_settings.desktopControlsReadFailed)
          : DesktopCloseChoice(behavior);
      if (!current() ||
          choice == null ||
          choice.behavior == DesktopCloseBehavior.ask) {
        return;
      }

      if (choice.behavior == DesktopCloseBehavior.tray) {
        await _enqueue(() async {
          if (!current()) return;
          _closeTraySession = true;
          // Retry even if the last enable returned unavailable.
          _appliedTrayPreference = null;
          await _applyTrayPolicy();
        });
        if (!current()) return;
        if (!_trayStatus.value.available) {
          showError('托盘暂不可用，窗口已保留。请重试，或在“设置 → 通用”更改关闭方式。');
          return;
        }
      }

      if (choice.remember) {
        final previous = _settings.desktopControlsPreferences.closeBehavior;
        try {
          await _settings.updateDesktopControlsPreferences(
            _settings.desktopControlsPreferences.copyWith(
              closeBehavior: choice.behavior,
            ),
          );
        } catch (_) {
          // Repository edits are optimistic. Undo only this field so a failed
          // write cannot silently suppress subsequent close prompts.
          try {
            await _settings.updateDesktopControlsPreferences(
              _settings.desktopControlsPreferences.copyWith(
                closeBehavior: previous,
              ),
            );
          } catch (_) {}
          if (current()) showError('关闭选择未能保存，窗口已保留，请重试。');
          return;
        }
      }
      if (!current()) return;
      if (choice.behavior == DesktopCloseBehavior.exit) {
        await _close?.call();
      } else {
        await _enqueue(() async {
          if (!current()) return;
          if (!_trayStatus.value.available) {
            showError('托盘已失效，窗口已保留，请重试。');
            return;
          }
          _hiddenByControls = true;
          try {
            await _integration.hideWindow();
          } catch (_) {
            // A throwing bridge call may have hidden the window already.
            try {
              await _integration.showWindow(activate: false);
            } catch (_) {
              await _integration.restoreToTaskbar();
            }
            _hiddenByControls = false;
            rethrow;
          }
        });
      }
    } catch (error, stack) {
      debugPrint('[xiugou-tv] close choice failed: $error\n$stack');
      if (!_closing && !_disposed) showError('未能关闭或隐藏窗口，请重试。');
    } finally {
      _choosingClose = false;
      if (!_hiddenByControls) _closeTraySession = false;
      if (_canAct) await _enqueue(_applyPolicies);
    }
  }

  // A failed operation reaches its caller without poisoning subsequent work.
  // Task 4 registration reconciliation must use this same lifecycle queue.
  Future<void> _enqueue(Future<void> Function() operation) {
    final next = _tail.then((_) => operation());
    _tail = next.catchError((Object _) {});
    return next;
  }

  void _observe(Future<void> operation) {
    unawaited(
      operation.catchError((Object error, StackTrace stack) {
        debugPrint('[xiugou-tv] desktop controls failed: $error\n$stack');
      }),
    );
  }

  Future<void> initialize() {
    if (_disposed) return Future.value();
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() {
    _settingsSubscription = _settings.desktopControlsPreferencesStream.listen(
      (_) {
        if (!_closing && !_disposed) {
          _refreshDesiredHotkeys();
          _observe(_enqueue(_applyPolicies));
        }
      },
      onError: (Object error) {
        debugPrint('[xiugou-tv] desktop settings stream failed: $error');
      },
    );
    _eventSubscription = _integration.events.listen(
      _onEvent,
      onError: (Object error) {
        debugPrint('[xiugou-tv] desktop event stream failed: $error');
      },
    );
    _refreshDesiredHotkeys();
    return _enqueue(_applyPolicies);
  }

  Future<void> _applyPolicies() async {
    try {
      await _applyTrayPolicy();
    } finally {
      await _reconcileHotkeys();
    }
  }

  bool get _canAct => !_closing && !_disposed && !_choosingClose;
  bool get _canHide =>
      _canAct &&
      _settings.desktopControlsPreferences.minimizeToTray &&
      _trayStatus.value.available &&
      !(_shouldSuppressMinimizeToTray?.call() ?? false);

  bool get _trayWanted =>
      _settings.desktopControlsPreferences.minimizeToTray ||
      _settings.desktopControlsPreferences.closeBehavior ==
          DesktopCloseBehavior.tray ||
      _closeTraySession;

  Future<void> _applyTrayPolicy({bool recovering = false}) async {
    if (_disposed || (_closing && !recovering)) return;
    final enabled = _trayWanted;
    if (_appliedTrayPreference == enabled) return;
    if (!enabled) await _restoreHiddenToTaskbar();
    try {
      _trayStatus.value = await _integration.setTrayEnabled(enabled);
      _appliedTrayPreference = enabled;
    } catch (error) {
      _trayStatus.value = TrayStatus(available: false, message: '$error');
      _appliedTrayPreference = null;
    }
    if (!_trayStatus.value.available) await _restoreHiddenToTaskbar();
  }

  Future<void> _restoreHiddenToTaskbar() async {
    if (!_hiddenByControls) return;
    await _integration.restoreToTaskbar();
    _hiddenByControls = false;
  }

  Future<void> _action(Future<void> Function() operation) {
    if (!_canAct) return Future.value();
    return _enqueue(() async {
      if (_canAct) await operation();
    });
  }

  /// Reserve the existing lifecycle queue for the complete readiness/setup flow.
  /// The caller must not await this Future before mounting the first app frame.
  Future<void> scheduleInitialShow(
    Future<void> Function(bool Function() canShow) initializeWindow,
  ) => _enqueue(() async {
    if (!_canAct) return;
    await initializeWindow(() => _canAct && !_initialShowSuperseded);
  });

  Future<void> _windowAction(Future<void> Function(int revision) operation) {
    if (!_canAct) return Future.value();
    // Revoke at acceptance, even while readiness blocks the existing queue.
    // Only this unsuperseded explicit show may start a foreground epoch.
    final revision = focusGuard.beginInteraction(
      PlaybackInteractionOrigin.background,
    );
    _initialShowSuperseded = true;
    return _action(() => operation(revision));
  }

  Future<void> minimize() => _windowAction((_) => _hideOrMinimize());
  Future<void> hideWindow() => _windowAction((_) => _hideOrMinimize());

  Future<void> _hideOrMinimize() async {
    if (_canHide) {
      await _integration.hideWindow();
      _hiddenByControls = true;
    } else {
      await _integration.restoreToTaskbar();
      _hiddenByControls = false;
    }
  }

  /// A system notification is already minimized; never minimize it a second time.
  Future<void> handleSystemMinimize() => _windowAction((_) async {
    if (_canHide) {
      await _integration.hideWindow();
      _hiddenByControls = true;
    }
  });

  Future<void> showWindow() => _windowAction(_showWindow);

  Future<void> _showWindow(int revision) async {
    await _integration.showWindow(activate: true);
    // Successful show relinquishes physical hidden ownership even if newer
    // input/background/close has superseded this request's focus permission.
    _hiddenByControls = false;
    if (_closeTraySession) {
      _closeTraySession = false;
      await _applyTrayPolicy();
    }
    if (!_canAct || focusGuard.revision != revision) return;
    focusGuard.beginInteraction(PlaybackInteractionOrigin.foreground);
  }

  Future<void> toggleWindow() => _windowAction((revision) async {
    final state = await _integration.getWindowState();
    if (!_canAct) return;
    if (!state.visible || state.minimized) {
      await _showWindow(revision);
    } else {
      await _hideOrMinimize();
    }
  });

  void _onEvent(DesktopIntegrationEvent event) {
    // Explicit Exit can supersede an open choice dialog.
    if (event.type == DesktopIntegrationEventType.trayExit &&
        !_closing &&
        !_disposed) {
      final close = _close;
      if (close != null) _observe(close());
      return;
    }
    // Tray health can change while the user decides or the choice is saving.
    if (event.type == DesktopIntegrationEventType.trayState &&
        !_closing &&
        !_disposed) {
      _observe(
        _enqueue(() async {
          if (_closing || _disposed) return;
          _trayStatus.value = event.trayStatus!;
          if (!_trayStatus.value.available) await _restoreHiddenToTaskbar();
        }),
      );
      return;
    }
    if (!_canAct) return;
    switch (event.type) {
      case DesktopIntegrationEventType.trayShow:
        _observe(showWindow());
      case DesktopIntegrationEventType.trayHide:
        _observe(hideWindow());
      case DesktopIntegrationEventType.trayExit:
        break;
      case DesktopIntegrationEventType.trayState:
        break;
      case DesktopIntegrationEventType.hotkey:
        _dispatchHotkey(event);
      case DesktopIntegrationEventType.mediaCommand:
        final action = event.action;
        if (action == null) break;
        final mediaHandler = _mediaCommandHandler;
        if (mediaHandler != null) {
          _observe(mediaHandler(action, event.mediaCommand));
        } else if (_actionHandler case final handler?) {
          _observe(handler(action));
        }
        break;
      case DesktopIntegrationEventType.windowState:
        final state = event.windowState!;
        _windowState.value = state;
        if (!state.visible || state.minimized || !state.foreground) {
          focusGuard.beginInteraction(PlaybackInteractionOrigin.background);
        }
        break;
    }
  }

  /// Reject new actions synchronously, then reversibly release system resources.
  Future<void> beginClose() {
    if (_disposed) return Future.value();
    _closing = true;
    _closeRequestGeneration++;
    focusGuard.beginInteraction(PlaybackInteractionOrigin.background);
    _initialShowSuperseded = true;
    _refreshDesiredHotkeys();
    return _closePreparation ??= _enqueue(() async {
      try {
        await _integration.configureHotkeys({});
        _nativeHotkeysMayBeActive = false;
        _hotkeyCleanupPending = false;
        _hotkeyCleanupError.value = null;
        _hotkeysDirty = false;
      } catch (error) {
        _hotkeyCleanupPending = true;
        _hotkeyCleanupError.value = error;
        rethrow;
      } finally {
        _appliedTrayPreference = null;
        _trayStatus.value = const TrayStatus(available: false);
        await _integration.setTrayEnabled(false);
      }
    });
  }

  /// Keep streams/bridge alive across a fallible beforeClose and read live settings.
  Future<void> recoverAfterFailedClose() {
    if (_disposed) return Future.value();
    return _enqueue(() async {
      focusGuard.beginInteraction(PlaybackInteractionOrigin.background);
      try {
        try {
          await _integration.showWindow(activate: false);
          _hiddenByControls = false;
        } catch (error) {
          debugPrint('[xiugou-tv] close recovery show failed: $error');
          try {
            await _integration.restoreToTaskbar();
            _hiddenByControls = false;
          } catch (fallbackError) {
            debugPrint(
              '[xiugou-tv] close recovery fallback failed: $fallbackError',
            );
          }
        }
        // Settings events are suppressed while closing. A preference can also
        // change during the asynchronous recovery bridge call, so converge on
        // the latest value before accepting actions again.
        bool preference;
        do {
          preference = _trayWanted;
          await _applyTrayPolicy(recovering: true);
        } while (!_disposed && preference != _trayWanted);
      } finally {
        _closePreparation = null;
        _closing = false;
        await _reconcileHotkeys();
      }
    });
  }

  Future<void> dispose() {
    if (_disposal != null) return _disposal!;
    _disposed = true;
    focusGuard.beginInteraction(PlaybackInteractionOrigin.background);
    _refreshDesiredHotkeys();
    _actionHandler = null;
    return _disposal = _enqueue(() async {
      await _settingsSubscription?.cancel();
      await _eventSubscription?.cancel();
      try {
        await _integration.dispose();
      } finally {
        _trayStatus.dispose();
        _windowState.dispose();
        _hotkeyRegistrations.dispose();
        _registeredBindings.dispose();
        _hotkeyCleanupError.dispose();
      }
    });
  }
}
