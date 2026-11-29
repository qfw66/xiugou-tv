part of '../dialogs/live_channels_dialog.dart';

class _LiveManualInputDialog extends StatefulWidget {
  const _LiveManualInputDialog({required this.repository});

  final LiveRepository repository;

  @override
  State<_LiveManualInputDialog> createState() => _LiveManualInputDialogState();
}

class _LiveManualInputDialogState extends State<_LiveManualInputDialog> {
  final _input = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.repository.applySourceInput(_input.text);
      if (!mounted) return;
      final channel = result.channel;
      final notice = channel != null
          ? (result.updated
                ? '已更新手动频道：${channel.name}'
                : '已添加手动频道：${channel.name}')
          : '已切换直播源：${result.source!.displayName}';
      Navigator.of(context).pop((channel: channel, notice: notice));
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is StateError
              ? error.message
              : liveErrorMessage(error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => EscapeClosable(
    autofocus: false,
    child: PopScope(
      canPop: !_busy,
      child: CurtainDialog(
        title: '手动添加',
        body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('live-manual-input'),
                controller: _input,
                autofocus: true,
                enabled: !_busy,
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(
                  labelText: '播放地址，或「频道名,地址」',
                  errorText: _error,
                  errorMaxLines: 3,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '单个播放地址加入「手动添加」，不替换当前来源。识别为清单时会切换独立直播源。',
                style: TextStyle(
                  color: context.palette.t3,
                  fontSize: AppType.body,
                ),
              ),
            ],
          ),
        actions: [
          CurtainButton(
            label: '取消',
            variant: CurtainButtonVariant.secondary,
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
          ),
          CurtainButton(
            key: const ValueKey('live-manual-save'),
            label: '添加',
            loading: _busy,
            onPressed: _save,
          ),
        ],
      ),
    ),
  );
}
