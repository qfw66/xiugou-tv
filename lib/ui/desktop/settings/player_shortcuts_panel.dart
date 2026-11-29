part of 'settings_page.dart';

class PlayerShortcutsPanel extends StatefulWidget {
  final SettingsRepository settingsRepository;

  const PlayerShortcutsPanel({super.key, required this.settingsRepository});

  @override
  State<PlayerShortcutsPanel> createState() => _PlayerShortcutsPanelState();
}

class _PlayerShortcutsPanelState extends State<PlayerShortcutsPanel> {
  late Stream<PlayerSettings> _settingsStream;

  @override
  void initState() {
    super.initState();
    _settingsStream = widget.settingsRepository.playerSettingsStream;
  }

  @override
  void didUpdateWidget(covariant PlayerShortcutsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settingsRepository != widget.settingsRepository) {
      _settingsStream = widget.settingsRepository.playerSettingsStream;
    }
  }

  Future<void> _edit(PlayerShortcutAction action) => showAppDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ShortcutCaptureDialog(
      action: action,
      settingsRepository: widget.settingsRepository,
    ),
  );

  String _description(PlayerSettings settings, PlayerShortcutAction action) {
    if (action != PlayerShortcutAction.seekForward) return '';
    return '长按主键 ${settings.shortcuts.primarySeekForward.label} 超过 0.4 秒，'
        '临时 ${settings.holdRate.toStringAsFixed(0)} 倍速，松开恢复；直播不生效。';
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
                          onPressed: () => unawaited(_edit(action)),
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
