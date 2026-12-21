import 'package:flutter/material.dart';

import '../../../core/companion/browser_verification_request.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';

class BrowserVerificationBanner extends StatefulWidget {
  const BrowserVerificationBanner({
    super.key,
    required this.request,
    required this.command,
    required this.onVerified,
    required this.onCancel,
  });

  final BrowserVerificationRequest request;
  final Future<String> Function(String operation) command;
  final Future<void> Function() onVerified;
  final Future<void> Function() onCancel;

  @override
  State<BrowserVerificationBanner> createState() =>
      _BrowserVerificationBannerState();
}

class _BrowserVerificationBannerState extends State<BrowserVerificationBanner> {
  bool _busy = false;
  bool _opened = false;
  bool _canRestart = false;
  String? _message;
  int _epoch = 0;

  @override
  void didUpdateWidget(BrowserVerificationBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request.id != widget.request.id ||
        oldWidget.request.site.key != widget.request.site.key) {
      _epoch++;
      _busy = false;
      _opened = false;
      _canRestart = false;
      _message = null;
    }
  }

  Future<void> _run(String operation) async {
    final epoch = ++_epoch;
    final onVerified = widget.onVerified;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final state = await widget.command(operation);
      if (!mounted || epoch != _epoch) return;
      if (state == 'verified') {
        setState(() => _message = '验证已通过，正在继续原操作…');
        await onVerified();
      } else {
        setState(() {
          _opened = state == 'waiting';
          _canRestart = !_opened;
          _message = _opened
              ? '请在网页完成验证，保持窗口打开，再点击「确认已验证」'
              : '验证窗口已失效，请重新打开';
        });
      }
    } catch (_) {
      if (mounted && epoch == _epoch) {
        setState(() {
          _canRestart = true;
          _message = operation == 'open'
              ? '无法打开验证窗口，请确认已安装 Edge 或 Chrome 后重试'
              : '无法确认验证结果：请检查网页是否仍在验证、窗口是否仍打开';
        });
      }
    } finally {
      if (mounted && epoch == _epoch) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    _epoch++;
    await widget.onCancel();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 600),
      child: Material(
        key: const ValueKey('browser-verification-banner'),
        elevation: 8,
        color: palette.pop,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          side: BorderSide(color: palette.lineStrong),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.verified_user_outlined, color: palette.accentInk),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                    child: Text('${widget.request.site.name}需要网页验证',
                        style: TextStyle(
                            color: palette.textTitle,
                            fontWeight: FontWeight.w600))),
              ]),
              const SizedBox(height: AppSpacing.sm),
              Text(widget.request.origin.host,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.textSub)),
              const SizedBox(height: AppSpacing.sm),
              Text(_message ?? '在独立网页窗口中手动完成站点验证，然后返回重试',
                  key: const ValueKey('browser-verification-status'),
                  style: TextStyle(color: palette.textBody)),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    if (!_opened || _canRestart)
                      FilledButton.icon(
                        key: const ValueKey('browser-verification-open'),
                        onPressed: _busy ? null : () => _run('open'),
                        icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                        label: Text(_busy ? '正在打开…' : _opened
                            ? '重新开始验证' : '打开验证网页'),
                      ),
                    if (_opened)
                      OutlinedButton(
                        key: const ValueKey('browser-verification-complete'),
                        onPressed: _busy ? null : () => _run('complete'),
                        child: Text(_busy ? '正在确认…' : '确认已验证'),
                      ),
                    TextButton(
                      key: const ValueKey('browser-verification-cancel'),
                      onPressed: _cancel,
                      child: const Text('取消'),
                    ),
                  ]),
            ],
          ),
        ),
      ),
    );
  }
}
