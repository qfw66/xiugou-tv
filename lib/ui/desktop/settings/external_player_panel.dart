part of 'settings_page.dart';

class _ExternalPlayerSettingsCard extends StatefulWidget {
  final ExternalPlayerSettings value;
  final ValueChanged<ExternalPlayerSettings> onChanged;
  final Future<String?> Function()? pickExecutable;

  const _ExternalPlayerSettingsCard({
    required this.value,
    required this.onChanged,
    this.pickExecutable,
  });

  @override
  State<_ExternalPlayerSettingsCard> createState() =>
      _ExternalPlayerSettingsCardState();
}

class _ExternalPlayerSettingsCardState
    extends State<_ExternalPlayerSettingsCard> {
  bool _selecting = false;
  String? _error;

  Future<void> _pick() async {
    if (_selecting) return;
    setState(() {
      _selecting = true;
      _error = null;
    });
    try {
      final String? selected;
      final picker = widget.pickExecutable;
      if (picker != null) {
        selected = await picker();
      } else {
        final file = await openFile(
          acceptedTypeGroups: Platform.isMacOS
              ? const []
              : const [
                  XTypeGroup(label: 'Windows 播放器程序', extensions: ['exe']),
                ],
          confirmButtonText: '选择播放器',
        );
        selected = file?.path;
      }
      if (!mounted || selected == null) return;
      final path = selected.trim();
      ExternalPlayerLauncher().validateExecutable(path);
      final name = path.replaceAll('\\', '/').split('/').last.toLowerCase();
      final kind = switch (name) {
        'mpv.exe' || 'mpv' || 'mpv.app' => ExternalPlayerKind.mpv,
        'vlc.exe' || 'vlc' || 'vlc.app' => ExternalPlayerKind.vlc,
        _ => ExternalPlayerKind.generic,
      };
      widget.onChanged(
        ExternalPlayerSettings(executablePath: path, kind: kind),
      );
    } on ExternalPlayerLaunchException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '无法打开文件选择器，请重试。');
    } finally {
      if (mounted) setState(() => _selecting = false);
    }
  }

  void _clear() {
    setState(() => _error = null);
    widget.onChanged(ExternalPlayerSettings.defaults);
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.value;
    final description = switch (value.kind) {
      ExternalPlayerKind.mpv => '传递全部请求头，并从当前点播进度开始播放。',
      ExternalPlayerKind.vlc => '传递 User-Agent、Referer 与当前点播进度；其他请求头不受支持。',
      ExternalPlayerKind.generic => '仅传递播放地址；适用于 PotPlayer 等播放器。',
    };
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsRow(
          title: '播放器程序',
          trailing: Wrap(
            alignment: WrapAlignment.end,
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('external-player-select'),
                onPressed: _selecting ? null : _pick,
                icon: _selecting
                    ? SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          value: AppMotion.reduced(context) ? .65 : null,
                        ),
                      )
                    : const Icon(Icons.folder_open_rounded, size: 16),
                label: Text(_selecting
                    ? '正在选择…'
                    : Platform.isMacOS ? '选择播放器应用' : '选择 .exe 程序'),
              ),
              TextButton(
                key: const ValueKey('external-player-clear'),
                onPressed: _selecting || !value.isConfigured ? null : _clear,
                child: const Text('清除'),
              ),
            ],
          ),
          footer: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: p.s2,
                  borderRadius: BorderRadius.circular(AppRadii.xs),
                  border: Border.all(color: p.line),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm,
                  ),
                  child: SelectableText(
                    value.isConfigured ? value.executablePath : '尚未选择播放器',
                    key: const ValueKey('external-player-path'),
                    style: TextStyle(
                      fontSize: AppType.caption,
                      color: p.t2,
                      fontFeatures: AppType.numbers,
                    ),
                  ),
                ),
              ),
              if (_error case final error?) ...[
                const SizedBox(height: AppSpacing.sm),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    key: const ValueKey('external-player-error'),
                    style: TextStyle(color: p.danger),
                  ),
                ),
              ],
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: _RowDivider(),
        ),
        SettingsRow(
          title: '播放器模式',
          description: description,
          controlWidth: 240,
          trailing: SettingsSelect<ExternalPlayerKind>(
            controlKey: const ValueKey('external-player-kind'),
            label: '播放器模式',
            value: value.kind,
            options: const {
              ExternalPlayerKind.generic: '通用（含 PotPlayer）',
              ExternalPlayerKind.mpv: 'mpv',
              ExternalPlayerKind.vlc: 'VLC',
            },
            onChanged: _selecting || !value.isConfigured
                ? null
                : (kind) {
                    if (kind != value.kind)
                      widget.onChanged(value.copyWith(kind: kind));
                  },
          ),
        ),
      ],
    );
  }
}
