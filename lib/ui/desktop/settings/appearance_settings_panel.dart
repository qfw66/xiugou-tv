part of 'settings_page.dart';

/// 外观：主题（深色 / 浅色 / 跟随系统）+ 壁纸（本地图片，只影响主界面）。
class AppearancePanel extends StatefulWidget {
  final SettingsRepository settingsRepository;
  final WallpaperStore wallpaperStore;
  final Future<String?> Function()? pickWallpaperPath;

  const AppearancePanel({
    super.key,
    required this.settingsRepository,
    required this.wallpaperStore,
    this.pickWallpaperPath,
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
      subtitle: '主题可切换深色 / 浅色 / 跟随系统；壁纸只影响主界面，浅色主题使用浅色遮罩保证文字可读。',
      children: [
        StreamBuilder<AppearancePreferences>(
          stream: widget.settingsRepository.appearancePreferencesStream,
          initialData: widget.settingsRepository.appearancePreferences,
          builder: (context, snapshot) {
            final preferences = snapshot.data ?? AppearancePreferences.none;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ThemeCard(
                  value: preferences.themeMode,
                  onChanged: _chooseTheme,
                ),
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
                const SizedBox(height: 16),
                DecoratedBox(
                  decoration: BoxDecoration(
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

class _ThemeCard extends StatelessWidget {
  final AppThemeMode value;
  final ValueChanged<AppThemeMode> onChanged;

  const _ThemeCard({required this.value, required this.onChanged});

  static const _icons = {
    AppThemeMode.dark: Icons.dark_mode_rounded,
    AppThemeMode.light: Icons.light_mode_rounded,
    AppThemeMode.system: Icons.brightness_auto_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SettingsGroup(
      title: '主题',
      note: const Text('深色保持现有观感；跟随系统会随 Windows 的亮暗设置自动切换。'),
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
                                  AppRadii.sm,
                                ),
                              ),
                            ),
                            side: WidgetStateProperty.fromMap({
                              WidgetState.any: BorderSide(
                                color: value == mode ? p.ink : p.line,
                              ),
                            }),
                            backgroundColor: WidgetStateProperty.fromMap({
                              if (value != mode) WidgetState.hovered: p.s3,
                              WidgetState.any: value == mode ? p.wash : p.s2,
                            }),
                            foregroundColor: WidgetStatePropertyAll(
                              value == mode ? p.ink : p.t1,
                            ),
                            overlayColor: const WidgetStatePropertyAll(
                              Colors.transparent,
                            ),
                            textStyle: const WidgetStatePropertyAll(
                              TextStyle(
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
    final information = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '支持 jpg / jpeg / png / webp / bmp；单张不超过 20 MB、8000×8000。'
          '选图后会复制一份到数据目录，移动或删除原图都不影响壁纸。',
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
              label: '选择壁纸…',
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
      note: const Text(
        '「恢复默认」只删除应用内的副本，不会删除你的原图；'
        '壁纸不计入数据备份（备份只含配置 / 收藏 / 历史等 13 个文件）。',
      ),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final inline =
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
                if (inline) SizedBox(width: 216, child: preview) else preview,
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
