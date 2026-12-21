part of 'curtain_library_page.dart';

class _LibraryHeader extends StatefulWidget {
  const _LibraryHeader({
    super.key,
    required this.settings,
    required this.section,
    required this.historyCount,
    required this.favoriteCount,
    required this.onAnchor,
    required this.onClear,
  });
  final SettingsRepository settings;
  final _Section section;
  final int historyCount, favoriteCount;
  final ValueChanged<_Section> onAnchor;
  final VoidCallback? onClear;

  @override
  State<_LibraryHeader> createState() => _LibraryHeaderState();
}

class _LibraryHeaderState extends State<_LibraryHeader> {
  late final StreamSubscription<HistoryPreferences> _preferences;
  late final StreamSubscription<SettingsSaveState> _saves;
  bool _busy = false;
  String? _failureMessage;

  @override
  void initState() {
    super.initState();
    _preferences = widget.settings.historyPreferencesStream.listen(
      (_) => setState(() {}),
    );
    _saves = widget.settings.saveStateStream.listen((_) => setState(() {}));
  }

  @override
  void dispose() {
    _preferences.cancel();
    _saves.cancel();
    super.dispose();
  }

  Future<void> _save(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failureMessage = null;
    });
    try {
      await operation();
    } catch (e) {
      _failureMessage = _failure(e, '无痕偏好保存失败，本次仍按当前开关生效。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final repo = widget.settings;
    final incognito = repo.historyPreferences.incognito;
    final readFailed = repo.historyReadFailed;
    final saveFailed = repo.saveState.failedTargets.contains(
      SettingsSaveTarget.history,
    );
    final ValueChanged<bool>? onToggle = readFailed || _busy
        ? null
        : (value) => _save(
            () => repo.updateHistoryPreferences(
              repo.historyPreferences.copyWith(incognito: value),
            ),
          );
    final glass = context.isGlass;
    final width = MediaQuery.sizeOf(context).width;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          key: const ValueKey('curtain-library-page-header'),
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: EdgeInsets.only(
              top: glass ? (width <= 575 ? 16 : 26) : AppSpacing.lg,
              bottom: glass ? 20 : AppSpacing.sm,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Semantics(
                    header: true,
                    child: Text('我的', style: text.headlineLarge?.copyWith(
                      fontSize: glass ? width <= 575 ? 23 : width <= 720 ? 26 : width <= 1180 ? 30 : width < 1600 ? 34 : 40 : null,
                    )),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Flexible(
                  flex: 3,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 20,
                    runSpacing: AppSpacing.xs,
                    children: [
                      MergeSemantics(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: GestureDetector(
                                excludeFromSemantics: true,
                                onTap: onToggle == null
                                    ? null
                                    : () => onToggle(!incognito),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    ExcludeSemantics(
                                      child: Icon(
                                        Icons.visibility_outlined,
                                        size: 16,
                                        color: p.t2,
                                      ),
                                    ),
                                    const SizedBox(width: AppSpacing.sm),
                                    Flexible(
                                      child: Text(
                                        '无痕浏览',
                                        style: text.labelLarge!.copyWith(
                                          color: p.t2,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            FocusOutline(
                              radius: AppRadii.pill,
                              child: SizedBox(
                                key: const ValueKey(
                                  'curtain-library-incognito-track',
                                ),
                                width: 48,
                                height: 32,
                                child: FittedBox(
                                  fit: BoxFit.contain,
                                  child: SizedBox(
                                    width: 52,
                                    height: 32,
                                    child: Switch(
                                      key: const ValueKey(
                                        'curtain-library-incognito',
                                      ),
                                      value: incognito,
                                      onChanged: onToggle,
                                      padding: EdgeInsets.zero,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      trackColor: WidgetStateProperty.fromMap({
                                        WidgetState.selected: p.wash,
                                        WidgetState.any: Colors.transparent,
                                      }),
                                      trackOutlineWidth:
                                          const WidgetStatePropertyAll(1.25),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      FocusOutline(
                        radius: AppRadii.pill,
                        child: TextButton.icon(
                          onPressed: widget.onClear,
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 16,
                          ),
                          label: const Text('清空本机历史'),
                          style: ButtonStyle(
                            animationDuration: AppMotion.hover,
                            minimumSize: const WidgetStatePropertyAll(
                              Size(24, 36),
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const WidgetStatePropertyAll(
                              EdgeInsets.symmetric(horizontal: 10),
                            ),
                            textStyle: WidgetStatePropertyAll(
                              text.labelLarge!.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            foregroundColor: WidgetStateProperty.fromMap({
                              WidgetState.disabled: p.t3,
                              WidgetState.hovered: p.danger,
                              WidgetState.pressed: p.danger,
                              WidgetState.any: p.t2,
                            }),
                            overlayColor: WidgetStateProperty.fromMap({
                              WidgetState.hovered: p.s2,
                              WidgetState.pressed: p.s3,
                              WidgetState.any: Colors.transparent,
                            }),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        _LibraryChoices(
          anchors: true,
          options: [
            (
              label: '播放历史',
              count: widget.historyCount,
              selected: widget.section == _Section.history,
              onTap: () => widget.onAnchor(_Section.history),
            ),
            (
              label: '我的收藏',
              count: widget.favoriteCount,
              selected: widget.section == _Section.favorites,
              onTap: () => widget.onAnchor(_Section.favorites),
            ),
          ],
        ),
        if (readFailed)
          _Banner(
            icon: Icons.error_outline_rounded,
            color: p.danger,
            message: '历史偏好读取失败，原文件已保留。',
            actionLabel: '重新读取',
            onAction: _busy ? null : () => _save(repo.reloadHistoryPreferences),
          )
        else if (saveFailed)
          _Banner(
            icon: Icons.error_outline_rounded,
            color: p.danger,
            message: _failureMessage ?? '历史偏好未能保存，本次仍按当前开关生效。',
            actionLabel: '重试保存',
            onAction: _busy || repo.saveState.isSaving
                ? null
                : () => _save(repo.retryFailedSaves),
          )
        else if (_busy)
          _Banner(
            icon: Icons.schedule_rounded,
            color: p.t2,
            message: '正在保存历史偏好…',
          ),
        if (incognito)
          _Banner(
            key: const ValueKey('curtain-library-incognito-note'),
            color: p.warning,
            icon: Icons.visibility_outlined,
            warning: true,
            message: '无痕浏览已开启：接下来的播放不会写入历史，也不会更新断点进度。',
          ),
      ],
    );
  }
}

typedef _CountChoice = ({
  String label,
  int count,
  bool selected,
  VoidCallback onTap,
});

// The two library navigators share count typography, but only anchors have an underline.
class _LibraryChoices extends StatelessWidget {
  const _LibraryChoices({required this.options, this.anchors = false});
  final List<_CountChoice> options;
  final bool anchors;

  @override
  Widget build(BuildContext context) {
    if (context.isGlass) {
      final segment = CurtainSegmented<int>(
        key: ValueKey(anchors ? 'curtain-library-history-tabs' : 'curtain-library-favorite-segment'),
        value: options.indexWhere((option) => option.selected),
        options: [
          for (final (i, option) in options.indexed)
            CurtainOption(value: i, label: '${option.label} ${option.count}'),
        ],
        onChanged: (index) => options[index].onTap(),
      );
      return anchors ? Align(alignment: Alignment.centerLeft, child: segment) : segment;
    }
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final optionsRow = Wrap(
      spacing: anchors ? 28 : 2,
      runSpacing: AppSpacing.xs,
      children: [
        for (final option in options)
          Semantics(
            selected: option.selected,
            child: FocusOutline(
              radius: anchors ? AppRadii.xs : AppRadii.pill,
              child: Stack(
                alignment: Alignment.bottomCenter,
                children: [
                  TextButton(
                    onPressed: option.onTap,
                    style: ButtonStyle(
                      animationDuration: AppMotion.hover,
                      minimumSize: WidgetStatePropertyAll(
                        Size(24, anchors ? 40 : 24),
                      ),
                      padding: WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: anchors ? 0 : 10),
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: const WidgetStatePropertyAll(StadiumBorder()),
                      side: const WidgetStatePropertyAll(BorderSide.none),
                      foregroundColor: WidgetStateProperty.fromMap({
                        WidgetState.hovered: p.t1,
                        WidgetState.any: option.selected ? p.t1 : p.t2,
                      }),
                      backgroundColor: WidgetStatePropertyAll(
                        !anchors && option.selected
                            ? p.raise
                            : Colors.transparent,
                      ),
                      overlayColor: WidgetStateProperty.fromMap({
                        WidgetState.pressed: p.wash,
                        WidgetState.any: Colors.transparent,
                      }),
                      textStyle: WidgetStatePropertyAll(
                        (anchors ? text.bodyMedium! : text.bodySmall!).copyWith(
                          color: null,
                          fontWeight: anchors
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    child: Text.rich(
                      TextSpan(
                        text: option.label,
                        children: [
                          const TextSpan(
                            text: ' ',
                            style: TextStyle(wordSpacing: 2),
                          ),
                          TextSpan(
                            text: '${option.count}',
                            style: text.bodySmall!.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (anchors && option.selected)
                    Positioned(
                      bottom: 0,
                      child: IgnorePointer(
                        child: Container(
                          key: const ValueKey(
                            'curtain-library-anchor-underline',
                          ),
                          width: 20,
                          height: 2,
                          decoration: BoxDecoration(
                            color: p.ink,
                            borderRadius: BorderRadius.circular(
                              AppRadii.hairline,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
    return anchors
        ? Stack(
            key: const ValueKey('curtain-library-history-tabs'),
            alignment: Alignment.bottomLeft,
            children: [
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ColoredBox(
                  color: p.line,
                  child: const SizedBox(height: 1),
                ),
              ),
              optionsRow,
            ],
          )
        : DecoratedBox(
            key: const ValueKey('curtain-library-favorite-segment'),
            decoration: BoxDecoration(
              color: p.s2,
              borderRadius: BorderRadius.circular(AppRadii.pill),
              border: Border.all(color: p.line),
            ),
            child: Padding(padding: const EdgeInsets.all(4), child: optionsRow),
          );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.message,
    required this.icon,
    required this.color,
    this.actionLabel,
    this.onAction,
    this.warning = false,
  });
  final String message;
  final IconData icon;
  final Color color;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool warning;

  @override
  Widget build(BuildContext context) => Container(
    margin: EdgeInsets.only(top: context.isGlass ? 18 : (warning ? AppSpacing.lg : AppSpacing.sm)),
    padding: EdgeInsets.symmetric(
      vertical: context.isGlass ? 14 : (warning ? 10 : AppSpacing.sm),
      horizontal: context.isGlass ? 20 : (warning ? 14 : AppSpacing.md),
    ),
    decoration: context.isGlass ? GlassTokens.decoration(context, radius: 18) : BoxDecoration(
      color: warning ? context.palette.s1 : context.palette.s2,
      borderRadius: BorderRadius.circular(AppRadii.sm),
      border: Border.all(color: color.withValues(alpha: .45)),
    ),
    child: Row(
      children: [
        ExcludeSemantics(child: Icon(icon, color: color, size: 16)),
        SizedBox(width: warning ? 10 : AppSpacing.sm),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: warning
                  ? Theme.of(context).textTheme.labelLarge
                  : Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ),
        if (actionLabel case final label?)
          CurtainButton(
            label: label,
            size: CurtainButtonSize.small,
            variant: CurtainButtonVariant.text,
            onPressed: onAction,
          ),
      ],
    ),
  );
}
