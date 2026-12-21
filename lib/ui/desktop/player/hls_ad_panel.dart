import 'package:flutter/material.dart';

import '../../../core/player/mpv_player_engine.dart';
import '../../theme/app_tokens.dart';
import 'segment_panel.dart';
import 'hls_insert_replay.dart';

export '../../../core/player/hls_ad_session.dart' show canAnalyzeHlsAds;

class HlsAdPanel extends StatelessWidget {
  const HlsAdPanel({super.key, required this.engine});
  final MpvPlayerEngine engine;

  @override
  Widget build(BuildContext context) {
    final ads = engine.hlsAds;
    String time(Duration value) => formatSegmentTime(value.inMilliseconds);
    return ListenableBuilder(
      listenable: ads,
      builder: (_, _) {
        final report = ads.report;
        final splice = ads.activeSplice;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  if (splice == null)
                    OutlinedButton(
                      key: const ValueKey('hls-ad-analyze'),
                      onPressed: ads.loading ? null : ads.analyze,
                      child: Text(ads.loading ? '正在分析…' : '分析本集'),
                    ),
                  if (ads.canUndo)
                    TextButton(
                      key: const ValueKey('hls-ad-undo'),
                      onPressed: () => ads.undo(
                        replay: (body) => replayHlsInsert(context, engine, body),
                      ),
                      child: Text(splice == null ? '撤销自动跳过' : '回看刚跳过的广告'),
                    ),
                ],
              ),
              if (report != null) ...[
                Text(
                  report.failure ??
                      '可信广告 ${report.intervals.length} 段 · 共 ${time(report.adDuration)}',
                  style: const TextStyle(fontFeatures: AppType.numbers),
                ),
                if (splice != null)
                  for (final cut in splice.cuts)
                    Text(
                      '${time(cut.at)} · 插播 ${(cut.length.inMilliseconds / 1000).toStringAsFixed(2)} 秒',
                      style: const TextStyle(fontFeatures: AppType.numbers),
                    )
                else
                  for (final interval in report.intervals)
                    Text(
                      '${time(interval.start)}–${time(interval.end)} · ${interval.reason}',
                      style: const TextStyle(fontFeatures: AppType.numbers),
                    ),
                if (report.notes.isNotEmpty)
                  Text('疑似线索：${report.notes.join('、')}'),
                if (splice == null && report.intervals.isNotEmpty)
                  StreamBuilder<Duration>(
                    stream: engine.positionStream,
                    builder: (_, _) {
                      if (!ads.timelineMatches) return const Text('等待确认播放时间轴');
                      return TextButton(
                        key: const ValueKey('hls-ad-skip'),
                        onPressed: ads.current != null ? ads.skipCurrent : null,
                        child: const Text('跳过当前广告'),
                      );
                    },
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}
