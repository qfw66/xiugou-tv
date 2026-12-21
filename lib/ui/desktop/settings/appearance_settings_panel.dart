part of 'settings_page.dart';

/// 外观：重启后应用的样式、主题与壁纸。
class AppearancePanel extends StatefulWidget {
  final SettingsRepository settingsRepository;
  final WallpaperStore wallpaperStore;
  final Future<String?> Function()? pickWallpaperPath;
  final Future<void> Function()? onRestart;
  final MdblistApiKeyAccount? mdblistApiKeyAccount;
  final Future<bool> Function()? checkMdblistAuthorization;
  final Future<void> Function()? onMdblistAuthorize;
  final ValueListenable<SettingsSection>? activeSection;
  final Future<void> Function()? onMdblistDisconnect;

  const AppearancePanel({
    super.key,
    required this.settingsRepository,
    required this.wallpaperStore,
    this.pickWallpaperPath,
    this.onRestart,
    this.mdblistApiKeyAccount,
    this.checkMdblistAuthorization,
    this.onMdblistAuthorize,
    this.activeSection,
    this.onMdblistDisconnect,
  });

  @override
  State<AppearancePanel> createState() => _AppearancePanelState();
}

class _AppearancePanelState extends State<AppearancePanel> {
  bool _busy = false;
  String? _message;
  bool _messageIsError = false;

  void _setMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _message = message;
      _messageIsError = isError;
    });
  }

  Future<String?> _pickPath() async {
    final picker = widget.pickWallpaperPath;
    if (picker != null) return picker();
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: '图片',
          extensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp'],
        ),
      ],
    );
    return file?.path;
  }

  Future<void> _choose() async {
    if (_busy) return;
    final path = await _pickPath();
    if (path == null || !mounted) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final imported = await widget.wallpaperStore.importFrom(
        path,
        widget.settingsRepository.appearancePreferences,
      );
      final repo = widget.settingsRepository;
      await repo.updateAppearancePreferences(
        repo.appearancePreferences.withWallpaper(imported.wallpaperFileName),
      );
      _setMessage('壁纸已更新');
    } on WallpaperImportException catch (error) {
      _setMessage(error.message, isError: true);
    } on DataRestorePendingRestartException catch (error) {
      _setMessage(error.message, isError: true);
    } catch (_) {
      _setMessage('壁纸保存失败，请重试', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreDefault() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.wallpaperStore.clear();
      final repo = widget.settingsRepository;
      await repo.updateAppearancePreferences(
        repo.appearancePreferences.withWallpaper(null),
      );
      _setMessage('已恢复默认背景');
    } on DataRestorePendingRestartException catch (error) {
      _setMessage(error.message, isError: true);
    } catch (_) {
      _setMessage('恢复默认失败，请重试', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseTheme(AppThemeMode mode) async {
    final current = widget.settingsRepository.appearancePreferences;
    if (current.themeMode == mode) return;
    try {
      await widget.settingsRepository.updateAppearancePreferences(
        current.withThemeMode(mode),
      );
      _setMessage('已切换主题：${mode.label}');
    } on DataRestorePendingRestartException catch (error) {
      _setMessage(error.message, isError: true);
    } catch (_) {
      _setMessage('主题切换失败，请重试', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _PanelScaffold(
      title: '外观',
      subtitle: '切换经典版、流行版或 Liquid Glass（液态玻璃）需重启；深浅色与壁纸可即时调整。',
      children: [
        StreamBuilder<AppearancePreferences>(
          stream: widget.settingsRepository.appearancePreferencesStream,
          initialData: widget.settingsRepository.appearancePreferences,
          builder: (context, snapshot) {
            final preferences = snapshot.data ?? AppearancePreferences.none;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppearanceProfileControl(
                  settingsRepository: widget.settingsRepository,
                  onRestart: widget.onRestart,
                ),
                _ThemeCard(
                  value: preferences.themeMode,
                  onChanged: _chooseTheme,
                ),
                CustomThemeSettingsCard(settingsRepository: widget.settingsRepository),
                _WallpaperCard(
                  preferences: preferences,
                  store: widget.wallpaperStore,
                  busy: _busy,
                  message: _message,
                  messageIsError: _messageIsError,
                  onChoose: _choose,
                  onReset: _restoreDefault,
                ),
                TmdbSettingsCard(
                  preferences: preferences.tmdb,
                  onSave: (next) {
                    final repo = widget.settingsRepository;
                    return repo.updateAppearancePreferences(
                      repo.appearancePreferences.withTmdb(next),
                    );
                  },
                ),
                MdblistSettingsCard(
                  preferences: preferences.mdblist,
                  onSave: (next) {
                    final repo = widget.settingsRepository;
                    return repo.updateAppearancePreferences(
                      repo.appearancePreferences.withMdblist(next),
                    );
                  },
                  apiKeyAccount: widget.mdblistApiKeyAccount,
                  checkAuthorization: widget.checkMdblistAuthorization,
                  authorize: widget.onMdblistAuthorize,
                  activeSection: widget.activeSection,
                  disconnect: widget.onMdblistDisconnect,
                ),
                const SizedBox(height: 16),
                DecoratedBox(
                  decoration: context.isGlass
                      ? GlassTokens.decoration(context)
                      : BoxDecoration(
                          color: context.palette.s1,
                          border: Border.all(color: context.palette.line),
                          borderRadius: BorderRadius.circular(AppRadii.md),
                        ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Wrap(
                      spacing: AppSpacing.md,
                      runSpacing: AppSpacing.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: AppOverlay.ink,
                            borderRadius: BorderRadius.circular(AppRadii.xs),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Image.asset(
                              'assets/icons/tmdb-wordmark-white.png',
                              width: 60,
                              semanticLabel: 'TMDB',
                            ),
                          ),
                        ),
                        Text(
                          'This product uses the TMDB API but is not endorsed or certified by TMDB.',
                          style: TextStyle(
                            fontSize: AppType.caption,
                            color: context.palette.t2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// 只保存下次启动样式，当前运行始终显示仓库初始化时的样式。
class AppearanceProfileControl extends StatefulWidget {
  const AppearanceProfileControl({
    super.key,
    required this.settingsRepository,
    this.onRestart,
  });

  final SettingsRepository settingsRepository;
  final Future<void> Function()? onRestart;

  @override
  State<AppearanceProfileControl> createState() =>
      _AppearanceProfileControlState();
}

class _AppearanceProfileControlState extends State<AppearanceProfileControl> {
  bool _saving = false;
  String? _restoreError;
  AppearanceProfile? _requestedProfile;
  StreamSubscription<SettingsSaveState>? _saveSubscription;

  @override
  void initState() {
    super.initState();
    _observeSaves();
  }

  @override
  void didUpdateWidget(AppearanceProfileControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settingsRepository != widget.settingsRepository) {
      _requestedProfile = null;
      _observeSaves();
    }
  }

  void _observeSaves() {
    unawaited(_saveSubscription?.cancel());
    _saveSubscription = widget.settingsRepository.saveStateStream.listen((_) {
      _offerRestart();
    });
  }

  @override
  void dispose() {
    unawaited(_saveSubscription?.cancel());
    super.dispose();
  }

  void _offerRestart() {
    final requested = _requestedProfile;
    final restart = widget.onRestart;
    final repo = widget.settingsRepository;
    if (!mounted ||
        requested == null ||
        repo.appearancePreferences.profile != requested ||
        !repo.appearanceProfileSaved) {
      return;
    }
    _requestedProfile = null;
    if (restart == null || !repo.appearanceRestartRequired) return;
    appMessageKey.currentState?.showConfirmation(
      message: '已保存${requested.label}。是否立即重启？',
      deferLabel: '稍后',
      action: AppMessageAction(
        label: '立即重启',
        onPressed: () {
          if (repo.appearanceProfileSaved &&
              repo.appearanceRestartRequired &&
              repo.appearancePreferences.profile == requested) {
            unawaited(_restartWithMessage(restart));
          }
        },
      ),
    );
  }

  static Future<void> _restartWithMessage(
    Future<void> Function() restart,
  ) async {
    try {
      await restart();
    } catch (_) {
      showAppMessage('无法自动重启，请手动关闭后重新打开应用', type: AppMessageType.error);
    }
  }

  Future<void> _choose(AppearanceProfile profile) async {
    final repo = widget.settingsRepository;
    if (_saving || profile == repo.appearancePreferences.profile) return;
    _requestedProfile = profile;
    if (widget.onRestart != null) {
      appMessageKey.currentState?.dismissConfirmation();
    }
    setState(() {
      _saving = true;
      _restoreError = null;
    });
    try {
      await repo.updateAppearancePreferences(
        repo.appearancePreferences.withProfile(profile),
      );
      _offerRestart();
    } on DataRestorePendingRestartException catch (error) {
      if (mounted) setState(() => _restoreError = error.message);
    } catch (_) {
      // The repository's save state drives the retry banner and status below.
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = widget.settingsRepository;
    return StreamBuilder<AppearancePreferences>(
      stream: repo.appearancePreferencesStream,
      initialData: repo.appearancePreferences,
      builder: (context, snapshot) {
        final selected = repo.appearancePreferences.profile;
        // The switch reflects the saved layout, including its glass variant.
        final glass = selected == AppearanceProfile.liquidGlass;
        final layout = glass ? AppearanceProfile.popular : selected;
        final active = repo.activeAppearanceProfile;
        final enabled = !_saving && !repo.appearanceReadFailed;
        Widget profileLabel(AppearanceProfile profile) => Flexible(
          child: GestureDetector(
            excludeFromSemantics: true,
            onTap: enabled && layout != profile
                ? () => unawaited(_choose(profile))
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Text(
                profile.label,
                key: ValueKey('appearance-profile-${profile.name}'),
                style: TextStyle(
                  color: layout == profile
                      ? context.palette.t1
                      : context.palette.t3,
                  fontWeight: layout == profile
                      ? FontWeight.w600
                      : FontWeight.normal,
                ),
              ),
            ),
          ),
        );
        return SettingsGroup(
          title: '界面样式',
          searchLabels: [
            for (final profile in AppearanceProfile.values) profile.label,
            '液态玻璃',
            '玻璃材质',
          ],
          children: _profileRows(context,
            layout: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  profileLabel(AppearanceProfile.classic),
                  const SizedBox(width: AppSpacing.sm),
                  Tooltip(
                    message: '关闭为经典版，开启为流行版；重启后生效',
                    child: Semantics(
                      label: '流行版界面样式',
                      child: FocusOutline(
                        child: Switch.adaptive(
                          key: const ValueKey('appearance-profile-switch'),
                          value: layout == AppearanceProfile.popular,
                          onChanged: !enabled
                              ? null
                              : (popular) => unawaited(
                                  _choose(
                                    popular
                                        ? AppearanceProfile.popular
                                        : AppearanceProfile.classic,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  profileLabel(AppearanceProfile.popular),
                ],
              ),
            material: ChoiceChip(
                key: const ValueKey('appearance-profile-liquidGlass'),
                shape: context.isGlass ? const StadiumBorder() : null,
                selectedColor: context.isGlass ? context.palette.wash : null,
                side: context.isGlass ? BorderSide(color: context.palette.line) : null,
                labelStyle: context.isGlass
                    ? Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: glass ? context.palette.ink : context.palette.t1,
                      )
                    : null,
                avatar: const Icon(Icons.blur_on_rounded, size: 16),
                label: Text(AppearanceProfile.liquidGlass.label),
                tooltip: '在流行版布局上使用玻璃材质，再次点击恢复普通流行版。重启后生效。',
                selected: glass,
                onSelected: !enabled
                    ? null
                    : (value) => unawaited(
                        _choose(
                          value
                              ? AppearanceProfile.liquidGlass
                              : AppearanceProfile.popular,
                        ),
                      ),
              ),
            current: Text(
              '当前运行：${active.label}',
              key: const ValueKey('appearance-profile-current'),
            ),
            status: StreamBuilder<SettingsSaveState>(
              stream: repo.saveStateStream,
              initialData: repo.saveState,
              builder: (context, save) {
                final state = save.data ?? repo.saveState;
                final String status;
                if (repo.appearanceReadFailed) {
                  status = '外观偏好读取失败，请修复文件后重新读取';
                } else if (_restoreError != null &&
                    !repo.appearanceProfileSaved) {
                  status = _restoreError!;
                } else if (!repo.appearanceProfileSaved) {
                  status =
                      _saving ||
                          state.isSaving &&
                              !state.failedTargets.contains(
                                SettingsSaveTarget.appearance,
                              )
                      ? '正在保存样式…'
                      : '样式尚未保存，重启前请重试保存';
                } else if (repo.appearanceRestartRequired) {
                  status = '待重启：${selected.label}，重启应用后生效';
                } else {
                  status = '已生效，无需重启';
                }
                return Semantics(
                  liveRegion: true,
                  child: Text(
                    status,
                    key: const ValueKey('appearance-profile-status'),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  List<Widget> _profileRows(BuildContext context, {
    required Widget layout, required Widget material,
    required Widget current, required Widget status,
  }) {
    if (!context.isGlass) {
      return [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(alignment: Alignment.centerLeft, child: layout),
            const SizedBox(height: AppSpacing.sm),
            Align(alignment: Alignment.centerLeft, child: material),
            const SizedBox(height: AppSpacing.md),
            current,
            const SizedBox(height: AppSpacing.sm),
            status,
          ],
        ),
      ];
    }
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [current, status],
    );
    final choices = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 14, runSpacing: 8,
      children: [layout, material],
    );
    return [LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < MediaQuery.textScalerOf(context).scale(590)) {
        return Column(crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10, children: [summary, choices]);
      }
      return Row(spacing: 18, children: [Expanded(child: summary), choices]);
    })];
  }
}

class _ThemeCard extends StatelessWidget {
  final AppThemeMode value;
  final ValueChanged<AppThemeMode> onChanged;

  const _ThemeCard({required this.value, required this.onChanged});

  static const _icons = {
    AppThemeMode.dark: Icons.dark_mode_rounded,
    AppThemeMode.light: Icons.light_mode_rounded,
    AppThemeMode.system: Icons.brightness_auto_rounded,
  };
  static const _themeNote = '深色保持现有观感；跟随系统会随 Windows 的亮暗设置自动切换。';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final glass = context.isGlass;
    return SettingsGroup(
      title: '主题',
      searchLabels: [for (final mode in AppThemeMode.values) mode.label],
      searchDescription: _themeNote,
      note: const Text(_themeNote),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(AppType.body);
            final columns = constraints.maxWidth >= scale * 16 + 48 ? 3 : 1;
            final width =
                (constraints.maxWidth - (columns - 1) * AppSpacing.md) /
                columns;
            return Wrap(
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.sm,
              children: [
                for (final mode in AppThemeMode.values)
                  SizedBox(
                    width: width,
                    child: Semantics(
                      selected: value == mode,
                      inMutuallyExclusiveGroup: true,
                      child: FocusOutline(
                        child: TextButton(
                          key: ValueKey('theme-mode-${mode.name}'),
                          onPressed: () => onChanged(mode),
                          style: ButtonStyle(
                            minimumSize: glass ? WidgetStatePropertyAll(Size(width, 78)) : null,
                            animationDuration: Duration.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const WidgetStatePropertyAll(
                              EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 16,
                              ),
                            ),
                            shape: WidgetStatePropertyAll(
                              RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  glass ? 16 : AppRadii.sm,
                                ),
                              ),
                            ),
                            side: WidgetStateProperty.fromMap({
                              WidgetState.any: BorderSide(
                                color: value == mode ? p.ink : p.line,
                              ),
                            }),
                            backgroundColor: WidgetStateProperty.fromMap({
                              if (value != mode)
                                WidgetState.hovered: glass ? p.wash : p.s3,
                              WidgetState.any: value == mode
                                  ? (glass ? p.ink.withValues(alpha: .15) : p.wash)
                                  : (glass ? GlassTokens.wash(context) : p.s2),
                            }),
                            foregroundColor: WidgetStatePropertyAll(
                              value == mode ? p.ink : p.t1,
                            ),
                            overlayColor: const WidgetStatePropertyAll(
                              Colors.transparent,
                            ),
                            textStyle: const WidgetStatePropertyAll(
                              TextStyle(
                                fontFamily: AppType.family,
                                fontFamilyFallback: AppType.fallback,
                                fontSize: AppType.body,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ExcludeSemantics(
                                child: Icon(
                                  _icons[mode],
                                  size: 20,
                                  color: value == mode ? p.ink : p.t2,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              Text(mode.label, textAlign: TextAlign.center),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _WallpaperCard extends StatelessWidget {
  final AppearancePreferences preferences;
  final WallpaperStore store;
  final bool busy;
  final String? message;
  final bool messageIsError;
  final VoidCallback onChoose;
  final VoidCallback onReset;

  const _WallpaperCard({
    required this.preferences,
    required this.store,
    required this.busy,
    required this.message,
    required this.messageIsError,
    required this.onChoose,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    const imageDescription =
        '支持 jpg / jpeg / png / webp / bmp；单张不超过 20 MB、8000×8000。'
        '选图后会复制一份到数据目录，移动或删除原图都不影响壁纸。';
    const chooseLabel = '选择壁纸…';
    final information = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          imageDescription,
          style: TextStyle(
            fontSize: AppType.caption,
            height: 1.5,
            color: context.palette.t2,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            CurtainButton(
              key: const ValueKey('appearance-pick'),
              onPressed: busy ? null : onChoose,
              icon: Icons.image_outlined,
              label: chooseLabel,
              loading: busy,
              variant: CurtainButtonVariant.secondary,
            ),
            FocusOutline(
              radius: AppRadii.pill,
              child: OutlinedButton(
                key: const ValueKey('appearance-reset'),
                onPressed: busy || !preferences.hasWallpaper ? null : onReset,
                child: const Text('恢复默认'),
              ),
            ),
          ],
        ),
        if (message case final message?) ...[
          const SizedBox(height: AppSpacing.sm),
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: TextStyle(
                fontSize: AppType.caption,
                color: messageIsError
                    ? context.palette.danger
                    : context.palette.success,
              ),
            ),
          ),
        ],
      ],
    );
    final preview = _WallpaperPreview(
      fileName: preferences.wallpaperFileName,
      store: store,
    );
    return SettingsGroup(
      title: '壁纸',
      searchDescription: imageDescription,
      searchLabels: const [chooseLabel],
      note: const Text(
        '「恢复默认」只删除应用内的副本，不会删除你的原图；'
        '壁纸不计入数据备份（备份只含配置 / 收藏 / 历史等 13 个文件）。',
      ),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final inline =
                (!context.isGlass || SettingsPane.widthOf(context) > 780) &&
                constraints.maxWidth >=
                232 +
                    16 *
                        MediaQuery.textScalerOf(context).scale(AppType.caption);
            return Flex(
              direction: inline ? Axis.horizontal : Axis.vertical,
              crossAxisAlignment: inline
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                if (inline)
                  SizedBox(width: context.isGlass ? 205 : 216, child: preview)
                else if (context.isGlass)
                  SizedBox(width: 220, child: preview)
                else
                  preview,
                SizedBox(
                  width: inline ? AppSpacing.lg : 0,
                  height: inline ? 0 : AppSpacing.md,
                ),
                if (inline) Expanded(child: information) else information,
              ],
            );
          },
        ),
      ],
    );
  }
}

/// 壁纸预览：自己缓存解析 Future，避免每次 rebuild 都新建 Future 造成无限重建。
class _WallpaperPreview extends StatefulWidget {
  final String? fileName;
  final WallpaperStore store;

  const _WallpaperPreview({required this.fileName, required this.store});

  @override
  State<_WallpaperPreview> createState() => _WallpaperPreviewState();
}

class _WallpaperPreviewState extends State<_WallpaperPreview> {
  String? _fileName;
  Future<String?>? _resolved;

  @override
  void initState() {
    super.initState();
    _fileName = widget.fileName;
    _resolved = widget.store.resolvePath(_fileName);
  }

  @override
  void didUpdateWidget(_WallpaperPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.fileName != _fileName) {
      _fileName = widget.fileName;
      _resolved = widget.store.resolvePath(_fileName);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: _resolved,
      builder: (context, snapshot) {
        final path = snapshot.data;
        final missing =
            widget.fileName != null &&
            snapshot.connectionState == ConnectionState.done &&
            path == null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              key: const ValueKey('appearance-preview'),
              width: 216,
              height: 122,
              decoration: BoxDecoration(
                color: context.palette.background,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(color: context.palette.lineStrong),
              ),
              clipBehavior: Clip.antiAlias,
              child: path == null
                  ? Center(
                      child: Text(
                        '默认深色背景',
                        style: TextStyle(
                          fontSize: AppType.caption,
                          color: context.palette.textSub,
                        ),
                      ),
                    )
                  : Image.file(
                      File(path),
                      fit: BoxFit.cover,
                      cacheWidth: 432,
                      errorBuilder: (_, __, ___) => Center(
                        child: Text(
                          '默认深色背景',
                          style: TextStyle(
                            fontSize: AppType.caption,
                            color: context.palette.textSub,
                          ),
                        ),
                      ),
                    ),
            ),
            if (missing) ...[
              const SizedBox(height: 12),
              Text(
                '壁纸文件已失效，请重新选择',
                style: TextStyle(
                  fontSize: AppType.body,
                  color: context.palette.warning,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
