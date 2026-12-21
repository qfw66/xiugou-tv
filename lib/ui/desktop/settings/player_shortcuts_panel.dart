part of 'settings_page.dart';

class PlayerShortcutsPanel extends StatefulWidget {
  final SettingsRepository settingsRepository;
  final DesktopControlsController desktopControls;

  const PlayerShortcutsPanel({
    super.key,
    required this.settingsRepository,
    required this.desktopControls,
  });

  @override
  State<PlayerShortcutsPanel> createState() => _PlayerShortcutsPanelState();
}

class _PlayerShortcutsPanelState extends State<PlayerShortcutsPanel> {
  late Stream<PlayerSettings> _settingsStream;
  late Stream<DesktopControlsPreferences> _desktopStream;
  bool _openingCapture = false;
  bool _capturing = false;
  bool _retrying = false;
  Object? _captureError;

  @override
  void initState() {
    super.initState();
    _settingsStream = widget.settingsRepository.playerSettingsStream;
    _desktopStream = widget.settingsRepository.desktopControlsPreferencesStream;
  }

  @override
  void didUpdateWidget(covariant PlayerShortcutsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settingsRepository != widget.settingsRepository) {
      _settingsStream = widget.settingsRepository.playerSettingsStream;
      _desktopStream =
          widget.settingsRepository.desktopControlsPreferencesStream;
    }
  }

  Future<void> _withCapture(Widget Function(BuildContext) builder) async {
    if (_openingCapture) return;
    setState(() {
      _openingCapture = true;
      _captureError = null;
    });
    HotkeyCaptureLease? lease;
    try {
      lease = await widget.desktopControls.suspendHotkeys();
      if (!mounted) return;
      setState(() => _capturing = true);
      await showAppDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: builder,
      );
    } catch (error) {
      if (mounted) setState(() => _captureError = error);
    } finally {
      try {
        await lease?.release();
      } catch (error) {
        if (mounted) setState(() => _captureError = error);
      } finally {
        if (mounted) {
          setState(() {
            _openingCapture = false;
            _capturing = false;
          });
        }
      }
    }
  }

  Future<void> _edit(PlayerShortcutAction action) => _withCapture(
    (_) => _ShortcutCaptureDialog(
      action: action,
      settingsRepository: widget.settingsRepository,
    ),
  );

  Future<void> _editGlobal(DesktopControlAction action) => _withCapture(
    (_) => _GlobalHotkeyCaptureDialog(
      action: action,
      settingsRepository: widget.settingsRepository,
    ),
  );

  Future<void> _retryHotkeys() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await widget.desktopControls.retryHotkeys();
      if (mounted) setState(() => _captureError = null);
    } catch (error) {
      if (mounted) setState(() => _captureError = error);
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  Widget _globalSettings() => StreamBuilder<DesktopControlsPreferences>(
    stream: _desktopStream,
    initialData: widget.settingsRepository.desktopControlsPreferences,
    builder: (context, _) => ValueListenableBuilder<Object?>(
      valueListenable: widget.desktopControls.hotkeyCleanupError,
      builder: (context, cleanupError, _) =>
          ValueListenableBuilder<Map<DesktopControlAction, HotkeyRegistration>>(
            valueListenable: widget.desktopControls.hotkeyRegistrations,
            builder: (context, registrations, _) {
              final repository = widget.settingsRepository;
              final preferences = repository.desktopControlsPreferences;
              final readFailed = repository.desktopControlsReadFailed;
              final error = cleanupError ?? _captureError;
              return SettingsGroup(
                title: '全局快捷键',
                children: [
                  SettingsRow(
                    title: '启用全局快捷键',
                    description: '成功注册的同组合优先作为全局动作；未注册的键不会阻止本地快捷键。',
                    controlWidth: 56,
                    trailing: Switch.adaptive(
                      key: const ValueKey('global-hotkeys-enabled'),
                      value: preferences.globalHotkeysEnabled,
                      onChanged: readFailed
                          ? null
                          : (value) => unawaited(
                              _saveWithStatus(
                                repository.updateDesktopControlsPreferences(
                                  repository.desktopControlsPreferences
                                      .copyWith(globalHotkeysEnabled: value),
                                ),
                              ),
                            ),
                    ),
                  ),
                  if (readFailed)
                    _DesktopControlsReadFailure(
                      repository: repository,
                      reloadKey: const ValueKey('reload-desktop-controls'),
                    ),
                  if (error != null)
                    SettingsRow(
                      title: '全局快捷键暂停或恢复失败',
                      description: '$error',
                      searchDescription: '全局快捷键暂停或恢复失败，可重试注册',
                      descriptionColor: context.palette.warning,
                    ),
                  if (_openingCapture)
                    SettingsRow(
                      title: _capturing ? '采集期间全局快捷键暂挂' : '正在暂停全局快捷键…',
                    ),
                  for (final action in DesktopControlAction.values)
                    SettingsRow(
                      title: _desktopControlLabel(action),
                      footer: Text(
                        _registrationStatus(
                          preferences,
                          action,
                          registrations[action],
                          cleanupError,
                        ),
                        key: ValueKey('global-hotkey-status-${action.name}'),
                        style: TextStyle(
                          color: registrations[action]?.registered == false
                              ? context.palette.warning
                              : context.palette.t2,
                        ),
                      ),
                      trailing: Wrap(
                        spacing: AppSpacing.sm,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _ShortcutKeycaps([
                            preferences.bindingFor(action).label,
                          ]),
                          CurtainButton(
                            key: ValueKey('edit-global-hotkey-${action.name}'),
                            onPressed: readFailed || _openingCapture
                                ? null
                                : () => unawaited(_editGlobal(action)),
                            label: '更改',
                            size: CurtainButtonSize.small,
                            variant: CurtainButtonVariant.secondary,
                          ),
                        ],
                      ),
                    ),
                  SettingsRow(
                    title: '注册状态',
                    description: '注册失败时可重试；期望键位会保留。',
                    trailing: TextButton(
                      key: const ValueKey('retry-global-hotkeys'),
                      onPressed: _retrying || _openingCapture
                          ? null
                          : () => unawaited(_retryHotkeys()),
                      child: Text(_retrying ? '正在重试…' : '重试注册'),
                    ),
                  ),
                ],
              );
            },
          ),
    ),
  );

  String _registrationStatus(
    DesktopControlsPreferences preferences,
    DesktopControlAction action,
    HotkeyRegistration? registration,
    Object? cleanupError,
  ) {
    if (cleanupError != null) return '清理失败，等待重试';
    if (_capturing) return '采集期间暂挂';
    if (_openingCapture) return '正在暂停…';
    if (!preferences.globalHotkeysEnabled) return '未启用';
    if (registration == null ||
        registration.binding != preferences.bindingFor(action)) {
      return '等待注册';
    }
    if (registration.registered) return '已注册';
    final details = _desktopNativeDetails(
      registration.errorCode,
      registration.message,
    );
    return details.isEmpty ? '注册失败' : '注册失败：$details';
  }

  String _description(
    PlayerSettings settings,
    PlayerShortcutAction action, {
    bool showPreference = true,
  }) {
    if (action != PlayerShortcutAction.seekForward) return '';
    final key = showPreference
        ? ' ${settings.shortcuts.primarySeekForward.label} '
        : '';
    final rate = showPreference
        ? ' ${settings.holdRate.toStringAsFixed(0)} '
        : '';
    return '长按主键$key超过 0.4 秒，临时$rate倍速，松开恢复；直播不生效。';
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<PlayerSettings>(
    stream: _settingsStream,
    initialData: widget.settingsRepository.playerSettings,
    builder: (context, snapshot) {
      final settings =
          snapshot.data ?? widget.settingsRepository.playerSettings;
      return _PanelScaffold(
        title: '快捷键',
        subtitle: '更改后立即生效并自动保存，支持 Ctrl、Alt、Shift 组合。',
        actions: [
          FocusOutline(
            child: OutlinedButton.icon(
              key: const ValueKey('reset-player-shortcuts'),
              style: _outlinedStyle(context),
              icon: const Icon(Icons.restore_rounded, size: 18),
              label: const Text('恢复默认'),
              onPressed: settings.shortcuts == PlayerShortcutBindings.defaults
                  ? null
                  : () => unawaited(
                      _saveWithStatus(
                        widget.settingsRepository.resetPlayerShortcuts(),
                      ),
                    ),
            ),
          ),
        ],
        children: [
          if (Platform.isWindows) _globalSettings(),
          const SettingsInfo(
            icon: Icons.keyboard_outlined,
            child: Text(
              '点击“更改”后按下新组合键。更改会替换该动作的全部旧按键；'
              '输入文字或操作抽屉时，播放快捷键暂停响应。',
            ),
          ),
          SettingsGroup(
            title: '播放操作',
            children: [
              for (final action in PlayerShortcutAction.values)
                SettingsRow(
                  title: action.label,
                  description: _description(settings, action),
                  searchDescription: _description(
                    settings,
                    action,
                    showPreference: false,
                  ),
                  trailing: Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _ShortcutKeycaps(
                        settings.shortcuts
                            .keysFor(action)
                            .map((key) => key.label),
                      ),
                      Semantics(
                        label: '更改${action.label}快捷键',
                        child: CurtainButton(
                          key: ValueKey('edit-shortcut-${action.name}'),
                          onPressed: _openingCapture
                              ? null
                              : () => unawaited(_edit(action)),
                          label: '更改',
                          size: CurtainButtonSize.small,
                          variant: CurtainButtonVariant.secondary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      );
    },
  );
}

class _ShortcutKeycaps extends StatelessWidget {
  const _ShortcutKeycaps(this.labels);

  final Iterable<String> labels;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: p.s2,
        border: Border.all(color: p.lineStrong),
        borderRadius: BorderRadius.circular(AppRadii.xs),
      ),
      child: Text(
        labels.join(' / '),
        style: TextStyle(
          fontSize: AppType.caption,
          color: p.t1,
          fontFamily: AppType.monoFamily,
          fontFamilyFallback: AppType.monoFallback,
        ),
      ),
    );
  }
}

class _ShortcutCaptureDialog extends StatefulWidget {
  final PlayerShortcutAction action;
  final SettingsRepository settingsRepository;

  const _ShortcutCaptureDialog({
    required this.action,
    required this.settingsRepository,
  });

  @override
  State<_ShortcutCaptureDialog> createState() => _ShortcutCaptureDialogState();
}

class _ShortcutCaptureDialogState extends State<_ShortcutCaptureDialog> {
  final FocusNode _captureFocus = FocusNode(debugLabel: 'shortcut-capture');
  final ShortcutManager _dialogShortcuts = ShortcutManager(
    modal: true,
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      SingleActivator(LogicalKeyboardKey.tab): NextFocusIntent(),
      SingleActivator(LogicalKeyboardKey.tab, shift: true):
          PreviousFocusIntent(),
      SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
    },
  );
  PlayerKeyBinding? _candidate;
  String? _error;
  bool _captureFocused = false;
  bool _saving = false;

  static final _modifiers = {
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
  };

  @override
  void dispose() {
    _captureFocus.dispose();
    _dialogShortcuts.dispose();
    super.dispose();
  }

  KeyEventResult _capture(FocusNode node, KeyEvent event) {
    if (_saving) return KeyEventResult.handled;
    // Dialog navigation remains local; Escape cancels and Tab moves to buttons.
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    if (event.logicalKey == LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    if (_modifiers.contains(event.logicalKey)) return KeyEventResult.handled;
    final candidate = playerKeyBindingFromEvent(event);
    setState(() {
      _candidate = candidate;
      _error = candidate == null
          ? '该按键保留用于界面或系统操作，请选择其他按键。'
          : widget.settingsRepository.playerSettings.shortcuts.validationError(
              widget.action,
              candidate,
            );
    });
    return KeyEventResult.handled;
  }

  Future<void> _save() async {
    final candidate = _candidate;
    if (_saving || candidate == null) return;
    final error = widget.settingsRepository.playerSettings.shortcuts
        .validationError(widget.action, candidate);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    await _persist(
      () =>
          widget.settingsRepository.setPlayerShortcut(widget.action, candidate),
    );
  }

  Future<void> _restoreDefaults() => _persist(() {
    final current = widget.settingsRepository.playerSettings;
    return widget.settingsRepository.updatePlayerSettings(
      current.copyWith(
        shortcuts: current.shortcuts.restoreDefaultsFor(widget.action),
      ),
    );
  });

  Future<void> _persist(Future<void> Function() save) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await save();
    } on FormatException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _saving = false;
        });
      }
      return;
    } catch (_) {
      // The repository retains the in-memory change and exposes retry in the
      // settings save-status banner, shared with all other settings panels.
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Shortcuts.manager(
    // Unrecognized keys stop here even when a dialog button has focus. No
    // global listener is installed, so capture ends when this route closes.
    manager: _dialogShortcuts,
    child: Actions(
      actions: {
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (_) {
            if (!_saving) Navigator.of(context).pop();
            return null;
          },
        ),
      },
      child: SettingsDialog(
        key: const ValueKey('player-shortcut-capture-dialog'),
        title: '更改${widget.action.label}快捷键',
        width: 440,
        content: SizedBox(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '当前：${widget.settingsRepository.playerSettings.shortcuts.keysFor(widget.action).map((key) => key.label).join(' / ')}',
                style: TextStyle(color: context.palette.textSub),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FocusOutline(
                  child: OutlinedButton.icon(
                    key: const ValueKey('restore-player-shortcut'),
                    style: _outlinedStyle(context),
                    icon: const Icon(Icons.restore_rounded, size: 18),
                    label: const Text('恢复此项默认'),
                    onPressed: _saving
                        ? null
                        : () => unawaited(_restoreDefaults()),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Focus(
                focusNode: _captureFocus,
                autofocus: true,
                onFocusChange: (focused) =>
                    setState(() => _captureFocused = focused),
                onKeyEvent: _capture,
                child: Semantics(
                  label: '快捷键捕获区，按下新按键，可组合 Ctrl、Alt、Shift',
                  button: true,
                  liveRegion: true,
                  onTap: _captureFocus.requestFocus,
                  child: GestureDetector(
                    key: const ValueKey('player-shortcut-capture-area'),
                    onTap: _captureFocus.requestFocus,
                    child: Container(
                      padding: const EdgeInsets.all(24),
                      constraints: const BoxConstraints(minHeight: 76),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: context.palette.s2,
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        border: Border.all(
                          color: _captureFocused
                              ? context.palette.accentInk
                              : context.palette.borderStrong,
                          width: _captureFocused ? 2 : 1,
                        ),
                      ),
                      child: _candidate == null
                          ? const Text('请按下新组合键', textAlign: TextAlign.center)
                          : _ShortcutKeycaps([_candidate!.label]),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '采集期间全局快捷键暂挂。\n'
                '可组合 Ctrl、Alt、Shift。Tab 切换焦点，Esc 取消。\n'
                'Enter、Tab、系统快捷键不可绑定。点击捕获区可重新录入。',
                style: TextStyle(
                  fontSize: AppType.body,
                  height: 1.5,
                  color: context.palette.textSub,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    key: const ValueKey('player-shortcut-error'),
                    style: TextStyle(
                      color: context.palette.danger,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          FocusOutline(
            child: OutlinedButton(
              key: const ValueKey('cancel-player-shortcut'),
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
          ),
          FocusOutline(
            child: ElevatedButton(
              key: const ValueKey('save-player-shortcut'),
              style: FilledButtonTheme.of(
                context,
              ).style?.copyWith(elevation: const WidgetStatePropertyAll(0)),
              onPressed: _saving || _candidate == null || _error != null
                  ? null
                  : () => unawaited(_save()),
              child: Text(_saving ? '正在保存…' : '保存'),
            ),
          ),
        ],
      ),
    ),
  );
}

class _GlobalHotkeyCaptureDialog extends StatefulWidget {
  final DesktopControlAction action;
  final SettingsRepository settingsRepository;

  const _GlobalHotkeyCaptureDialog({
    required this.action,
    required this.settingsRepository,
  });

  @override
  State<_GlobalHotkeyCaptureDialog> createState() =>
      _GlobalHotkeyCaptureDialogState();
}

class _GlobalHotkeyCaptureDialogState
    extends State<_GlobalHotkeyCaptureDialog> {
  final FocusNode _captureFocus = FocusNode(
    debugLabel: 'global-hotkey-capture',
  );
  final ShortcutManager _dialogShortcuts = ShortcutManager(
    modal: true,
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      SingleActivator(LogicalKeyboardKey.tab): NextFocusIntent(),
      SingleActivator(LogicalKeyboardKey.tab, shift: true):
          PreviousFocusIntent(),
      SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
    },
  );
  PlayerKeyBinding? _candidate;
  String? _error;
  bool _captureFocused = false;
  bool _saving = false;

  static final _modifiers = {
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
  };

  @override
  void dispose() {
    _captureFocus.dispose();
    _dialogShortcuts.dispose();
    super.dispose();
  }

  KeyEventResult _capture(FocusNode node, KeyEvent event) {
    if (_saving) return KeyEventResult.handled;
    // Dialog navigation remains local; Escape cancels and Tab moves to buttons.
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    if (event.logicalKey == LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    if (_modifiers.contains(event.logicalKey)) return KeyEventResult.handled;
    final candidate = playerKeyBindingFromEvent(event);
    setState(() {
      _candidate = candidate;
      _error = candidate == null
          ? '该按键保留用于界面或系统操作，请选择其他按键。'
          : DesktopControlsPreferences.validationError(
              widget.action,
              candidate,
              widget.settingsRepository.desktopControlsPreferences.hotkeys,
            );
    });
    return KeyEventResult.handled;
  }

  Future<void> _save() async {
    final candidate = _candidate;
    if (_saving || candidate == null) return;
    final error = DesktopControlsPreferences.validationError(
      widget.action,
      candidate,
      widget.settingsRepository.desktopControlsPreferences.hotkeys,
    );
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    await _persist(
      () => widget.settingsRepository.updateDesktopControlsPreferences(
        widget.settingsRepository.desktopControlsPreferences.withHotkey(
          widget.action,
          candidate,
        ),
      ),
    );
  }

  Future<void> _restoreDefaults() => _persist(
    () => widget.settingsRepository.updateDesktopControlsPreferences(
      widget.settingsRepository.desktopControlsPreferences.withHotkey(
        widget.action,
        DesktopControlsPreferences.defaults.bindingFor(widget.action),
      ),
    ),
  );

  Future<void> _persist(Future<void> Function() save) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await save();
    } on FormatException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _saving = false;
        });
      }
      return;
    } catch (_) {
      // The repository retains the in-memory change and exposes retry in the
      // settings save-status banner, shared with all other settings panels.
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Shortcuts.manager(
    // Unrecognized keys stop here even when a dialog button has focus. No
    // global listener is installed, so capture ends when this route closes.
    manager: _dialogShortcuts,
    child: Actions(
      actions: {
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (_) {
            if (!_saving) Navigator.of(context).pop();
            return null;
          },
        ),
      },
      child: SettingsDialog(
        key: const ValueKey('global-hotkey-capture-dialog'),
        title: '更改${_desktopControlLabel(widget.action)}快捷键',
        width: 440,
        content: SizedBox(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '当前：${widget.settingsRepository.desktopControlsPreferences.bindingFor(widget.action).label}',
                style: TextStyle(color: context.palette.textSub),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FocusOutline(
                  child: OutlinedButton.icon(
                    key: const ValueKey('restore-global-hotkey'),
                    style: _outlinedStyle(context),
                    icon: const Icon(Icons.restore_rounded, size: 18),
                    label: const Text('恢复此项建议'),
                    onPressed: _saving
                        ? null
                        : () => unawaited(_restoreDefaults()),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Focus(
                focusNode: _captureFocus,
                autofocus: true,
                onFocusChange: (focused) =>
                    setState(() => _captureFocused = focused),
                onKeyEvent: _capture,
                child: Semantics(
                  label: '快捷键捕获区，按下新按键，可组合 Ctrl、Alt、Shift',
                  button: true,
                  liveRegion: true,
                  onTap: _captureFocus.requestFocus,
                  child: GestureDetector(
                    key: const ValueKey('global-hotkey-capture-area'),
                    onTap: _captureFocus.requestFocus,
                    child: Container(
                      padding: const EdgeInsets.all(24),
                      constraints: const BoxConstraints(minHeight: 76),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: context.palette.s2,
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                        border: Border.all(
                          color: _captureFocused
                              ? context.palette.accentInk
                              : context.palette.borderStrong,
                          width: _captureFocused ? 2 : 1,
                        ),
                      ),
                      child: _candidate == null
                          ? const Text('请按下新组合键', textAlign: TextAlign.center)
                          : _ShortcutKeycaps([_candidate!.label]),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '采集期间全局快捷键暂挂。\n'
                '可组合 Ctrl、Alt、Shift。Tab 切换焦点，Esc 取消。\n'
                '必须包含 Ctrl 或 Alt；系统保留键不可绑定。点击捕获区可重新录入。',
                style: TextStyle(
                  fontSize: AppType.body,
                  height: 1.5,
                  color: context.palette.textSub,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    key: const ValueKey('global-hotkey-error'),
                    style: TextStyle(
                      color: context.palette.danger,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          FocusOutline(
            child: OutlinedButton(
              key: const ValueKey('cancel-global-hotkey'),
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
          ),
          FocusOutline(
            child: ElevatedButton(
              key: const ValueKey('save-global-hotkey'),
              style: FilledButtonTheme.of(
                context,
              ).style?.copyWith(elevation: const WidgetStatePropertyAll(0)),
              onPressed: _saving || _candidate == null || _error != null
                  ? null
                  : () => unawaited(_save()),
              child: Text(_saving ? '正在保存…' : '保存'),
            ),
          ),
        ],
      ),
    ),
  );
}
