import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/player/models/player_settings.dart';
import '../../../core/player/models/track_info.dart';
import '../../../core/player/mpv_player_engine.dart';
import '../../../core/settings/settings_repository.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';
import '../widgets/app_select_menu.dart';
import 'sleep_timer_controller.dart';

/// 播放页「画面与音轨」抽屉中的实用工具箱：
/// - 截图、逐帧步进（`.` / `,`）、画面旋转（0°/90°/180°/270°）、水平镜像
/// - 定时关闭（倒计时 / 播完本集）
/// - 字幕延迟微调（`sub-delay`）、双字幕次轨（`secondary-sid`）、字幕垂直位置（`sub-pos`）
/// - 音频增强模式（夜间响度均衡 / 人声增强）
class PlayerToolboxPanel extends StatelessWidget {
  const PlayerToolboxPanel({
    super.key,
    required this.engine,
    required this.settingsRepository,
    required this.sleepTimer,
    required this.onScreenshot,
    required this.onFrameStep,
    this.subtitleTracks = const [],
  });

  final MpvPlayerEngine engine;
  final SettingsRepository settingsRepository;
  final SleepTimerController sleepTimer;
  final VoidCallback onScreenshot;
  final ValueChanged<bool> onFrameStep;
  final List<TrackInfo> subtitleTracks;

  void _update(PlayerSettings next) {
    unawaited(settingsRepository.updatePlayerSettings(next));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return StreamBuilder<PlayerSettings>(
      stream: settingsRepository.playerSettingsStream,
      initialData: settingsRepository.playerSettings,
      builder: (context, snapshot) {
        final s = snapshot.data ?? PlayerSettings.defaults;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. 画面工具行：截图 / 逐帧 / 旋转 / 镜像
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _ToolChip(
                    key: const ValueKey('player-tool-screenshot'),
                    icon: Icons.camera_alt_outlined,
                    label: '截图',
                    onTap: onScreenshot,
                  ),
                  _ToolChip(
                    key: const ValueKey('player-tool-frame-back'),
                    icon: Icons.skip_previous_outlined,
                    label: '上一帧',
                    onTap: () => onFrameStep(true),
                  ),
                  _ToolChip(
                    key: const ValueKey('player-tool-frame-next'),
                    icon: Icons.skip_next_outlined,
                    label: '下一帧',
                    onTap: () => onFrameStep(false),
                  ),
                  ValueListenableBuilder<int>(
                    valueListenable: engine.videoRotateNotifier,
                    builder: (context, deg, _) => _ToolChip(
                      key: const ValueKey('player-tool-rotate'),
                      icon: Icons.rotate_right_rounded,
                      label: deg == 0 ? '旋转' : '旋转 $deg°',
                      active: deg != 0,
                      onTap: () => unawaited(
                        engine.setVideoRotate((deg + 90) % 360),
                      ),
                    ),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: engine.videoMirrorNotifier,
                    builder: (context, mirrored, _) => _ToolChip(
                      key: const ValueKey('player-tool-mirror'),
                      icon: Icons.flip_rounded,
                      label: mirrored ? '镜像 · 开' : '镜像',
                      active: mirrored,
                      onTap: () => unawaited(
                        engine.setHorizontalMirror(!mirrored),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // 2. 定时关闭
            ValueListenableBuilder<SleepTimerState>(
              valueListenable: sleepTimer.state,
              builder: (context, timerState, _) => Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '定时关闭',
                        style: TextStyle(
                          color: palette.playerText,
                          fontSize: AppType.label,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 162,
                      child: AppSelectMenu<String>(
                        controlKey: const ValueKey('player-sleep-timer-menu'),
                        label: '定时关闭',
                        value: !timerState.active
                            ? 'off'
                            : (timerState.mode == SleepTimerMode.afterEpisode
                                  ? 'episode'
                                  : '${timerState.totalMinutes}'),
                        dense: true,
                        onPlayerOverlay: true,
                        options: {
                          'off': '关闭',
                          'episode': '播完当前集',
                          for (final mins in SleepTimerController.presetMinutes)
                            '$mins': '$mins 分钟后',
                        },
                        selectedBuilder: (context, value, label) {
                          final display = timerState.active
                              ? timerState.shortLabel
                              : '关闭';
                          return Text(
                            display,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.playerText,
                              fontSize: AppType.caption,
                              fontWeight: timerState.active
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          );
                        },
                        onChanged: (value) {
                          if (value == 'off') {
                            sleepTimer.cancel();
                          } else if (value == 'episode') {
                            sleepTimer.setAfterEpisode();
                          } else {
                            final mins = int.tryParse(value) ?? 0;
                            sleepTimer.setMinutes(mins);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // 3. 音频增强（夜间模式 / 人声增强）
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '音频增强',
                      style: TextStyle(
                        color: palette.playerText,
                        fontSize: AppType.label,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 162,
                    child: AppSelectMenu<AudioEnhanceMode>(
                      controlKey: const ValueKey('player-audio-enhance-menu'),
                      label: '音频增强',
                      value: s.audioEnhanceMode,
                      dense: true,
                      onPlayerOverlay: true,
                      options: {
                        for (final mode in AudioEnhanceMode.values)
                          mode: mode.label,
                      },
                      onChanged: (mode) {
                        if (mode != s.audioEnhanceMode) {
                          _update(s.copyWith(audioEnhanceMode: mode));
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
            // 4. 字幕同步延迟（sub-delay，会话内生效，不跨片持久化）
            ValueListenableBuilder<int>(
              valueListenable: engine.subtitleDelayMsNotifier,
              builder: (context, subDelayMs, _) {
                final delaySec = (subDelayMs / 1000).toStringAsFixed(1);
                final delayText =
                    subDelayMs > 0 ? '+${delaySec}s' : '${delaySec}s';
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '字幕延迟',
                              style: TextStyle(
                                color: palette.playerText,
                                fontSize: AppType.label,
                              ),
                            ),
                          ),
                          Text(
                            delayText,
                            style: TextStyle(
                              color: palette.playerText.withValues(alpha: 0.85),
                              fontSize: AppType.caption,
                              fontFeatures: AppType.numbers,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 2, 14, 4),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final step in const [
                            (-500, '-0.5s'),
                            (-100, '-0.1s'),
                            (0, '重置'),
                            (100, '+0.1s'),
                            (500, '+0.5s'),
                          ])
                            _ToolChip(
                              key: ValueKey('player-sub-delay-${step.$1}'),
                              label: step.$2,
                              active: step.$1 == 0 && subDelayMs != 0,
                              onTap: () {
                                final nextMs = step.$1 == 0
                                    ? 0
                                    : (subDelayMs + step.$1).clamp(
                                        SubtitleStyleSettings.minDelayMs,
                                        SubtitleStyleSettings.maxDelayMs,
                                      );
                                unawaited(engine.setSubtitleDelayMs(nextMs));
                              },
                            ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
            // 5. 双字幕（次字幕 secondary-sid，动态监听字幕轨变化并过滤虚拟轨与当前主字幕）
            StreamBuilder<List<TrackInfo>>(
              stream: engine.subtitleTracksStream,
              initialData:
                  subtitleTracks.isNotEmpty ? subtitleTracks : engine.subtitleTracks,
              builder: (context, trackSnapshot) {
                final rawTracks = trackSnapshot.data ?? const <TrackInfo>[];
                final realTracks = rawTracks
                    .where(
                      (t) =>
                          t.id != 'no' &&
                          t.id != 'auto' &&
                          !t.id.startsWith('source:'),
                    )
                    .toList();
                if (realTracks.length < 2) return const SizedBox.shrink();
                final selectableTracks =
                    realTracks.where((t) => !t.isSelected).toList();
                return ValueListenableBuilder<String>(
                  valueListenable: engine.secondarySubtitleIdNotifier,
                  builder: (context, secondaryId, _) {
                    final options = <String, String>{
                      'no': '关闭次字幕',
                      for (final track in selectableTracks)
                        track.id: track.displayName,
                    };
                    final effectiveId = options.containsKey(secondaryId)
                        ? secondaryId
                        : 'no';
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '次字幕（双字幕）',
                              style: TextStyle(
                                color: palette.playerText,
                                fontSize: AppType.label,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 162,
                            child: AppSelectMenu<String>(
                              controlKey: const ValueKey(
                                'player-secondary-subtitle-menu',
                              ),
                              label: '次字幕（双字幕）',
                              value: effectiveId,
                              dense: true,
                              onPlayerOverlay: true,
                              itemTooltip: true,
                              options: options,
                              onChanged: (id) => unawaited(
                                engine.selectSecondarySubtitleTrack(id),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ],
        );
      },
    );
  }
}

class _ToolChip extends StatelessWidget {
  const _ToolChip({
    super.key,
    this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData? icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: active
          ? palette.accent.withValues(alpha: 0.22)
          : palette.playerText.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(AppRadii.sm),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: palette.playerText),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  color: palette.playerText,
                  fontSize: AppType.caption,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
