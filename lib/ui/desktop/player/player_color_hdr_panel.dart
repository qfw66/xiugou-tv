import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/player/models/player_settings.dart';
import '../../../core/settings/models/external_player_settings.dart';
import '../../../core/player/mpv_player_engine.dart';
import '../../../core/settings/settings_repository.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../widgets/app_select_menu.dart';

/// 播放页「画面与音轨」抽屉中的色彩与 HDR / 杜比视界快捷控制块。
///
/// 展示实时检测到的动态范围徽章（SDR / HLG / HDR10 / Dolby Vision），
/// 在 HDR/DV 片源下提供一键外部 mpv 原生直通入口，并与设置中心同步色调映射与四项色彩 EQ。
class PlayerColorHdrPanel extends StatefulWidget {
  const PlayerColorHdrPanel({
    super.key,
    required this.engine,
    required this.settingsRepository,
    this.onLaunchExternalHdr,
  });

  final MpvPlayerEngine engine;
  final SettingsRepository settingsRepository;
  final VoidCallback? onLaunchExternalHdr;

  @override
  State<PlayerColorHdrPanel> createState() => _PlayerColorHdrPanelState();
}

class _PlayerColorHdrPanelState extends State<PlayerColorHdrPanel> {
  final Map<String, double> _dragging = {};

  void _update(PlayerSettings next) {
    unawaited(widget.settingsRepository.updatePlayerSettings(next));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return StreamBuilder<PlayerSettings>(
      stream: widget.settingsRepository.playerSettingsStream,
      initialData: widget.settingsRepository.playerSettings,
      builder: (context, snapshot) {
        final s = snapshot.data ?? PlayerSettings.defaults;
        final hasColorEdits = s.brightness != 0 ||
            s.contrast != 0 ||
            s.saturation != 0 ||
            s.gamma != 0 ||
            s.toneMapping != PlayerSettings.defaults.toneMapping ||
            s.colorHdr.deband;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ValueListenableBuilder<VideoColorInfo?>(
              valueListenable: widget.engine.videoColorInfoNotifier,
              builder: (context, info, _) {
                if (info == null) return const SizedBox.shrink();
                return _DynamicRangeBanner(
                  info: info,
                  externalKind: s.externalPlayer.kind,
                  onLaunchExternalHdr: info.isHdr ? widget.onLaunchExternalHdr : null,
                );
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'HDR 色调映射',
                      style: TextStyle(
                        color: palette.playerText,
                        fontSize: AppType.label,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 172,
                    child: AppSelectMenu<String>(
                      controlKey: const ValueKey('player-tone-mapping-menu'),
                      label: 'HDR 色调映射',
                      value: s.toneMapping,
                      dense: true,
                      onPlayerOverlay: true,
                      options: {
                        for (final option in PlayerSettings.toneMappingOptions)
                          option.value: option.label,
                      },
                      onChanged: (v) {
                        if (v != s.toneMapping) {
                          _update(s.copyWith(toneMapping: v));
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 10, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '去色带（Deband）',
                      style: TextStyle(
                        color: palette.playerText,
                        fontSize: AppType.label,
                      ),
                    ),
                  ),
                  Transform.scale(
                    scale: 0.8,
                    alignment: Alignment.centerRight,
                    child: Switch(
                      key: const ValueKey('player-color-deband'),
                      value: s.colorHdr.deband,
                      onChanged: (v) => _update(
                        s.copyWith(colorHdr: s.colorHdr.copyWith(deband: v)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            for (final item in [
              ('contrast', '对比度', s.contrast, (int v) => s.copyWith(contrast: v)),
              ('saturation', '饱和度', s.saturation, (int v) => s.copyWith(saturation: v)),
              ('gamma', '伽马', s.gamma, (int v) => s.copyWith(gamma: v)),
            ])
              _eqSlider(
                context,
                key: item.$1,
                label: item.$2,
                value: item.$3,
                onCommit: (v) => _update(item.$4(v)),
              ),
            if (hasColorEdits)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: const ValueKey('player-color-reset'),
                    onPressed: () {
                      _dragging.clear();
                      _update(
                        s.copyWith(
                          brightness: 0,
                          contrast: 0,
                          saturation: 0,
                          gamma: 0,
                          toneMapping: PlayerSettings.defaults.toneMapping,
                          colorHdr: s.colorHdr.copyWith(deband: false),
                        ),
                      );
                    },
                    icon: const Icon(Icons.restart_alt_rounded, size: 15),
                    label: const Text('重置色彩'),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _eqSlider(
    BuildContext context, {
    required String key,
    required String label,
    required int value,
    required ValueChanged<int> onCommit,
  }) {
    final palette = context.palette;
    final shown = (_dragging[key] ?? value.toDouble()).round();
    final text = shown > 0 ? '+$shown' : '$shown';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: palette.playerText,
                    fontSize: AppType.label,
                  ),
                ),
              ),
              Text(
                text,
                style: TextStyle(
                  color: palette.playerText.withValues(alpha: 0.8),
                  fontSize: AppType.caption,
                  fontFeatures: AppType.numbers,
                ),
              ),
            ],
          ),
          Slider(
            key: ValueKey('player-color-$key'),
            value: shown.toDouble(),
            min: PlayerSettings.minPicture.toDouble(),
            max: PlayerSettings.maxPicture.toDouble(),
            divisions: 40,
            onChanged: (v) => setState(() => _dragging[key] = v),
            onChangeEnd: (v) {
              setState(() => _dragging.remove(key));
              onCommit(v.round());
            },
          ),
        ],
      ),
    );
  }
}

class _DynamicRangeBanner extends StatelessWidget {
  const _DynamicRangeBanner({
    required this.info,
    required this.externalKind,
    this.onLaunchExternalHdr,
  });

  final VideoColorInfo info;
  final ExternalPlayerKind externalKind;
  final VoidCallback? onLaunchExternalHdr;
  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final accent = info.isHdr ? palette.accent : palette.t3;
    return Container(
      key: const ValueKey('player-dynamic-range-badge'),
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: info.isHdr ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(
          color: accent.withValues(alpha: info.isHdr ? 0.36 : 0.18),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: info.isHdr ? 0.24 : 0.16),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: Text(
                  info.dynamicRange.label,
                  style: TextStyle(
                    color: palette.playerText,
                    fontSize: AppType.caption,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (info.summary.isNotEmpty) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    info.summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.playerText.withValues(alpha: 0.78),
                      fontSize: AppType.caption,
                      fontFeatures: AppType.numbers,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (info.isDolbyVisionProfile5) ...[
            const SizedBox(height: 6),
            Text(
              '内置 8-bit 通道不支持杜比视界 Profile 5 色彩重塑，建议使用外部 mpv（gpu-next）原盘输出。',
              style: TextStyle(
                color: palette.playerText.withValues(alpha: 0.78),
                fontSize: AppType.caption,
              ),
            ),
          ] else if (info.isHdr) ...[
            const SizedBox(height: 6),
            Text(
              '当前由 mpv 实时 HDR→SDR 色调映射输出；如需原生 10-bit HDR 直通可使用外部 mpv。',
              style: TextStyle(
                color: palette.playerText.withValues(alpha: 0.74),
                fontSize: AppType.caption,
              ),
            ),
          ],
          if (onLaunchExternalHdr != null) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const ValueKey('player-launch-external-hdr'),
                onPressed: onLaunchExternalHdr,
                icon: const Icon(Icons.open_in_new_rounded, size: 14),
                label: Text(
                  externalKind == ExternalPlayerKind.mpv
                      ? '外部 mpv 原生 HDR/DV 播放'
                      : '使用外部播放器打开',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
