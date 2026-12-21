import 'package:flutter/material.dart';

import '../../../core/update/update_controller.dart';
import '../../../core/update/update_preferences.dart';
import '../../../core/update/update_service.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../components/curtain_button.dart';
import '../widgets/focus_ring.dart';
import 'settings_dialog.dart';
import 'settings_group.dart';

/// 关于页的更新相关行（纯展示：状态与回调由宿主注入）。
///
/// 版本检查、启动检查开关与更新下载镜像设置。
class AboutUpdateSection extends StatelessWidget {
  final UpdatePreferences preferences;
  final UpdateUiState state;
  final String currentVersion;
  final VoidCallback onCheck;
  final ValueChanged<bool> onAutoCheckChanged;
  final VoidCallback onOpenResult;
  final VoidCallback? onMirrorSettings;

  /// 两行之间插入的内容（构建信息），由关于页提供，保持「版本 → 构建信息 → 自动检查」的顺序。
  final Widget? between;

  const AboutUpdateSection({
    super.key,
    required this.preferences,
    required this.state,
    required this.currentVersion,
    required this.onCheck,
    required this.onAutoCheckChanged,
    required this.onOpenResult,
    this.between,
    this.onMirrorSettings,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final checking = state.phase == UpdatePhase.checking;
    final result = state.result;
    final hasUpdate =
        result?.status == UpdateCheckStatus.available && !state.busy;
    final downloading =
        state.phase == UpdatePhase.downloading ||
        state.phase == UpdatePhase.verifying;
    final failed =
        result?.status == UpdateCheckStatus.error &&
        state.phase == UpdatePhase.idle;
    final upToDate =
        result?.status == UpdateCheckStatus.upToDate &&
        state.phase == UpdatePhase.idle;

    final (String? status, Color statusColor) = checking
        ? ('检查中…', palette.textSub)
        : downloading
        ? (
            state.phase == UpdatePhase.verifying
                ? '正在校验安装包…'
                : '正在下载 ${(state.progress * 100).toStringAsFixed(0)}%',
            palette.textSub,
          )
        : hasUpdate
        ? ('有新版本 ${result?.manifest?.tag ?? ''}', palette.accentInk)
        : failed
        ? ('检查失败，点击重试', palette.warning)
        : upToDate
        ? ('已是最新', palette.textSub)
        : (null, palette.textSub);

    final version = currentVersion.startsWith('v')
        ? currentVersion
        : 'v$currentVersion';
    const checkUpdateLabel = '点击检查更新';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AboutLine(
          key: const ValueKey('about-check-update'),
          label: '当前版本',
          tooltip: hasUpdate || downloading ? '查看更新' : checkUpdateLabel,
          searchLabels: const [checkUpdateLabel],
          // 有结果（新版本 / 下载中）时点开结果弹窗；否则发起检查
          onTap: checking
              ? null
              : (hasUpdate || downloading ? onOpenResult : onCheck),
          trailing: Wrap(
            alignment: WrapAlignment.end,
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (status != null) ...[
                if (checking)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: palette.textSub,
                      ),
                    ),
                  ),
                Text(
                  status,
                  key: const ValueKey('about-update-status'),
                  style: TextStyle(
                    fontSize: AppType.body,
                    color: statusColor,
                    fontFeatures: AppType.numbers,
                  ),
                ),
              ],
              Text(
                version,
                key: const ValueKey('about-version'),
                style: TextStyle(
                  fontSize: AppType.label,
                  color: palette.textMain,
                  fontWeight: FontWeight.w600,
                  fontFeatures: AppType.numbers,
                ),
              ),
            ],
          ),
        ),
        if (between != null) between!,
        AboutLine(
          label: '自动检查',
          description: '每次启动时检查一次更新，安装包优先通过可用镜像下载',
          trailing: Switch.adaptive(
            key: const ValueKey('about-auto-check'),
            value: preferences.autoCheck,
            onChanged: onAutoCheckChanged,
          ),
        ),
        AboutLine(
          key: const ValueKey('about-mirror-settings'),
          label: '下载镜像',
          description: !preferences.useMirror
              ? '已关闭，安装包从原始地址下载'
              : preferences.mirrorsUrl.isEmpty
              ? '优先尝试可用镜像，可设置远程镜像列表'
              : '镜像列表随远程配置更新，不可用时自动回退',
          tooltip: state.busy ? '更新操作结束后可修改' : '设置下载镜像',
          onTap: state.busy ? null : onMirrorSettings,
        ),
      ],
    );
  }
}

class MirrorSettingsDialog extends StatefulWidget {
  final UpdatePreferences preferences;
  final Future<void> Function(bool enabled, String url)? onSave;
  const MirrorSettingsDialog({
    super.key,
    required this.preferences,
    this.onSave,
  });

  @override
  State<MirrorSettingsDialog> createState() => _MirrorSettingsDialogState();
}

class _MirrorSettingsDialogState extends State<MirrorSettingsDialog> {
  late final TextEditingController _url;
  late bool _enabled;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _url = TextEditingController(text: widget.preferences.mirrorsUrl);
    _enabled = widget.preferences.useMirror;
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final url = _url.text.trim();
    if (!UpdatePreferences.isValidMirrorsUrl(url)) {
      setState(() => _error = '请输入有效的 HTTPS 地址，不支持本机地址、查询参数或登录信息');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave?.call(_enabled, url);
      if (mounted) Navigator.of(context).pop((enabled: _enabled, url: url));
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存失败，请检查数据目录权限后重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: SettingsDialog(
      width: 480,
      title: '下载镜像',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile.adaptive(
            key: const ValueKey('mirror-enabled'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('优先使用镜像'),
            subtitle: const Text('镜像超时或下载过慢时，自动尝试其他地址'),
            value: _enabled,
            onChanged: _saving
                ? null
                : (value) => setState(() => _enabled = value ?? false),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('mirror-catalog-url'),
            controller: _url,
            enabled: !_saving,
            keyboardType: TextInputType.url,
            autocorrect: false,
            maxLength: 2048,
            decoration: InputDecoration(
              labelText: '远程镜像配置地址',
              prefixIcon: const Icon(Icons.link_rounded, size: 16),
              prefixIconConstraints: const BoxConstraints(minWidth: 36),
              hintText: 'https://…/v1/mirrors',
              helperText: '留空使用默认列表；配置更新后自动生效',
              helperMaxLines: 2,
              errorText: _error,
              errorMaxLines: 3,
              counterText: '',
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _save(),
          ),
        ],
      ),
      actions: [
        CurtainButton(
          onPressed: _saving
              ? null
              : () {
                  _url.clear();
                  setState(() => _error = null);
                },
          label: '恢复默认',
          variant: CurtainButtonVariant.text,
        ),
        CurtainButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          label: '取消',
          variant: CurtainButtonVariant.secondary,
        ),
        CurtainButton(
          onPressed: _saving ? null : _save,
          label: _saving ? '保存中…' : '保存',
          loading: _saving,
        ),
      ],
    ),
  );
}

/// 关于页的可操作设置行，保留宿主使用的公共构造参数。
class AboutLine extends StatelessWidget {
  const AboutLine({
    super.key,
    required this.label,
    this.leadingIcon,
    this.description,
    this.trailing,
    this.onTap,
    this.onSecondaryTap,
    this.onLongPress,
    this.tooltip,
    this.searchLabels = const [],
    this.danger = false,
    this.leader = true,
  });

  final String label;
  final IconData? leadingIcon;
  final String? description;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onSecondaryTap;
  final VoidCallback? onLongPress;
  final String? tooltip;
  final List<String> searchLabels;
  final bool danger;

  /// 旧版虚线引导选项；幕布版由设置行统一布局。
  final bool leader;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final clickable =
        onTap != null || onSecondaryTap != null || onLongPress != null;
    Widget row = SettingsRow(
      title: label,
      titleColor: danger ? palette.danger : null,
      description: description ?? '',
      searchLabels: searchLabels,
      controlWidth: trailing is Switch ? 56 : 260,
      trailing:
          trailing ??
          (clickable
              ? Icon(Icons.chevron_right_rounded, size: 18, color: palette.t2)
              : null),
    );
    if (leadingIcon case final icon?) {
      row = Row(
        children: [
          Icon(icon, size: 16, color: palette.t2),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: row),
        ],
      );
    }
    if (!clickable) return row;
    row = FocusOutline(
      radius: AppRadii.sm,
      color: palette.focus,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.sm),
          onTap: onTap,
          onSecondaryTap: onSecondaryTap,
          onLongPress: onLongPress,
          child: row,
        ),
      ),
    );
    return tooltip == null
        ? row
        : Tooltip(
            message: tooltip!,
            excludeFromSemantics: true,
            waitDuration: const Duration(milliseconds: 500),
            child: row,
          );
  }
}
