import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/player/models/player_state.dart';
import '../../../core/player/playback_diagnostics.dart';
import '../../../core/player/playback_error_text.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../../theme/app_theme.dart';
import '../widgets/app_message.dart';
import '../widgets/focus_ring.dart';
import 'playback_source_nav.dart';

/// 播放失败时的恢复动作与可展开的脱敏诊断。
class PlaybackErrorPanel extends StatefulWidget {
  final String? rawError;
  final MediaPlaySpec? spec;
  final List<String> engineLogs;
  final PlayerSourceSwitchNav? sourceSwitchNav;
  final PlayerExternalNav? externalNav;
  final VoidCallback? onOpenChannelList;
  final VoidCallback? onOpenEpisodeList;
  final VoidCallback? onOpenLineList;
  final VoidCallback? onRetry;
  final VoidCallback? onCancel;
  final bool retryBusy;

  const PlaybackErrorPanel({
    super.key,
    required this.rawError,
    required this.spec,
    required this.engineLogs,
    this.sourceSwitchNav,
    this.externalNav,
    this.onOpenChannelList,
    this.onOpenEpisodeList,
    this.onOpenLineList,
    this.onRetry,
    this.onCancel,
    this.retryBusy = false,
  });

  @override
  State<PlaybackErrorPanel> createState() => _PlaybackErrorPanelState();
}

class _PlaybackErrorPanelState extends State<PlaybackErrorPanel> {
  bool _expanded = false;

  void _toggleExpanded() => setState(() => _expanded = !_expanded);

  bool get _hasExternalPlayer =>
      widget.externalNav != null && widget.spec?.url.trim().isNotEmpty == true;

  void _launchExternalPlayer() {
    final nav = widget.externalNav;
    if (!_hasExternalPlayer || nav == null || !nav.enabled || nav.busy) return;
    nav.onLaunch();
  }

  Future<void> _copyDiagnostics() async {
    final text = buildPlaybackDiagnosticText(
      rawError: widget.rawError,
      spec: widget.spec,
      engineLogs: widget.engineLogs,
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showAppMessage('诊断信息已复制', type: AppMessageType.success);
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _errorTheme,
      child: Builder(builder: _buildPanel),
    );
  }

  static final _errorTheme = buildAppTheme(
    brightness: Brightness.dark,
    palette: AppPalette.dark,
  );

  Widget _buildPanel(BuildContext context) {
    final palette = context.palette;
    final externalNav = _hasExternalPlayer ? widget.externalNav : null;
    final externalStatus = externalNav?.statusText?.trim();
    final sourceNav = widget.sourceSwitchNav;
    return Semantics(
      container: true,
      liveRegion: true,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: Container(
          key: const ValueKey('playback-error-surface'),
          width: 496,
          padding: const EdgeInsets.all(AppSpacing.xl),
          decoration: BoxDecoration(
            color: AppOverlay.panel,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(color: palette.lineStrong),
            boxShadow: AppShadows.level3(Brightness.dark),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox.square(
                dimension: 30,
                child: Icon(Icons.error_outline_rounded, size: 24, color: palette.danger),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                friendlyPlaybackError(widget.rawError),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.t1,
                  fontSize: AppType.heading,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (widget.rawError?.trim().isNotEmpty == true)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    _rawErrorText(),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.t2,
                      fontSize: AppType.label,
                    ),
                  ),
                ),
              const SizedBox(height: 20),
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  if (widget.onRetry != null)
                    FilledButton.icon(
                      key: const ValueKey('playback-error-retry'),
                      onPressed: widget.retryBusy ? null : widget.onRetry,
                      icon: widget.retryBusy
                          ? const SizedBox.square(
                              dimension: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 14),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.standard,
                        textStyle: const TextStyle(fontSize: AppType.label, fontWeight: FontWeight.w600),
                      ),
                      label: const Text('重试'),
                    ),
                  if (widget.onOpenLineList != null)
                    _PanelTextButton(
                      label: '换线路',
                      onPressed: widget.onOpenLineList,
                    ),
                  if (widget.onOpenEpisodeList != null)
                    _PanelTextButton(
                      label: '选线路与选集',
                      onPressed: widget.onOpenEpisodeList!,
                    ),
                  if (sourceNav != null) ...[
                    _PanelTextButton(
                      key: const ValueKey('player-source-search'),
                      label: sourceNav.busy ? '正在查找…' : '换源继续播放',
                      busy: sourceNav.busy,
                      onPressed: sourceNav.enabled && !sourceNav.busy ? sourceNav.onSearch : null,
                    ),
                    if (sourceNav.busy && sourceNav.onCancel != null)
                      _PanelTextButton(
                        key: const ValueKey('player-source-cancel'),
                        icon: Icons.close_rounded,
                        label: '取消查找',
                        onPressed: sourceNav.onCancel,
                      ),
                  ],
                  if (externalNav != null)
                    _PanelTextButton(
                      key: const ValueKey('playback-error-external'),
                      label: externalNav.busy ? '正在打开外部播放器…' : '外部播放器',
                      busy: externalNav.busy,
                      onPressed: externalNav.enabled && !externalNav.busy
                          ? _launchExternalPlayer
                          : null,
                    ),
                  if (widget.onOpenChannelList != null)
                    _PanelTextButton(
                      key: const ValueKey('playback-error-channels'),
                      icon: Icons.playlist_play_rounded,
                      label: '选台',
                      onPressed: widget.onOpenChannelList!,
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: AppSpacing.sm,
                children: [
                  _PanelTextButton(
                    secondary: false,
                    icon: _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    label: '详情',
                    onPressed: _toggleExpanded,
                  ),
                  _PanelTextButton(
                    secondary: false,
                    icon: Icons.copy_rounded,
                    label: '复制诊断信息',
                    onPressed: _copyDiagnostics,
                  ),
                  if (widget.onCancel != null)
                    TextButton(
                      onPressed: widget.onCancel,
                      child: const Text('返回'),
                    ),
                ],
              ),
              if (externalStatus != null && externalStatus.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: Text(
                    externalStatus,
                    style: TextStyle(
                      color: palette.playerText.withValues(alpha: 0.7),
                      fontSize: AppType.caption,
                    ),
                  ),
                ),
              if (sourceNav?.statusText?.trim().isNotEmpty == true)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(sourceNav!.statusText!, textAlign: TextAlign.center,
                    style: TextStyle(color: palette.t2, fontSize: AppType.caption)),
                ),
              AnimatedSize(
                duration: AppMotion.durationOf(context, AppMotion.enter),
                curve: AppMotion.ease,
                alignment: Alignment.topCenter,
                child: _expanded
                    ? _buildDetails(context)
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDetails(BuildContext context) {
    final palette = context.palette;
    final spec = widget.spec;
    final maskedUrl = spec == null ? null : maskSensitiveUrl(spec.url);
    final headers = maskSensitiveHeaders(spec?.headers);
    final logs = maskLogLines(
      widget.engineLogs,
      rawUrl: spec?.url,
      maskedUrl: maskedUrl,
      rawHeaders: spec?.headers,
    );
    final headerText = headers.isEmpty
        ? '(无)'
        : [for (final e in headers.entries) '${e.key}: ${e.value}'].join('\n');
    final logText = logs.isEmpty ? '(无)' : logs.join('\n');
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: palette.playerText.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppRadii.xs),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 220),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _DetailRow(
                label: '原始错误',
                value: _rawErrorText(),
                palette: palette,
              ),
              _DetailRow(
                label: '地址',
                value: maskedUrl ?? '(无)',
                palette: palette,
              ),
              _DetailRow(label: '请求头', value: headerText, palette: palette),
              _DetailRow(
                label: '引擎日志（最近 ${logs.length} 条）',
                value: logText,
                palette: palette,
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _rawErrorText() {
    final raw = widget.rawError?.trim() ?? '';
    if (raw.isEmpty) return '(空)';
    // 原始错误里常带完整播放地址：与日志同口径脱敏后再展示。
    final spec = widget.spec;
    return maskDiagnosticText(
      raw,
      rawUrl: spec?.url,
      maskedUrl: spec == null ? null : maskSensitiveUrl(spec.url),
      rawHeaders: spec?.headers,
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;
  final AppPalette palette;

  const _DetailRow({
    required this.label,
    required this.value,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: palette.playerText.withValues(alpha: 0.6),
              fontSize: AppType.caption,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          SelectableText(
            _wrapLongTokens(value),
            style: TextStyle(
              color: palette.playerText.withValues(alpha: 0.85),
              fontSize: AppType.caption,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  /// 长 token（URL / 哈希）插入零宽空格避免撑破面板（skill: long-token-wrapping）；
  /// 仅影响展示，复制诊断走独立文本通道不受影响。
  String _wrapLongTokens(String value) => value
      .replaceAll('/', '/\u200B')
      .replaceAll('&', '&\u200B')
      .replaceAll('?', '?\u200B');
}

/// 面板内小按钮：与播放器设置面板同款紧凑样式 + 叠画焦点描边（focus-states）。
class _PanelTextButton extends StatelessWidget {
  final IconData? icon;
  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final bool secondary;

  const _PanelTextButton({
    super.key,
    this.icon,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.secondary = true,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return FocusOutline(
      radius: AppRadii.pill,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: secondary ? palette.t1 : palette.ink,
          disabledForegroundColor: palette.t3,
          backgroundColor: secondary ? AppOverlay.fill : Colors.transparent,
          side: secondary ? const BorderSide(color: AppOverlay.line) : BorderSide.none,
          padding: EdgeInsets.symmetric(horizontal: secondary ? 16 : 12, vertical: 4),
          minimumSize: Size(0, secondary ? 36 : 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
          overlayColor: AppOverlay.fillHover,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: palette.playerText.withValues(alpha: 0.7),
                ),
              )
            else if (icon case final symbol?)
              Icon(symbol, size: secondary ? 16 : 12),
            if (busy || icon != null) const SizedBox(width: AppSpacing.xs),
            Flexible(child: Text(label, style: TextStyle(fontSize: secondary ? AppType.label : AppType.caption))),
          ],
        ),
      ),
    );
  }
}
