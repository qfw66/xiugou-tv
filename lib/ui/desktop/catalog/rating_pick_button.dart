import 'package:flutter/material.dart';

import '../../../core/api/models/vod_models.dart';
import '../../../core/api/rating_picker.dart';
import '../components/curtain_button.dart';
import '../widgets/app_message.dart';

/// 「评分盲开」入口：点一下 → 拉候选 → 按评分随机挑一部 → 直接打开详情。
///
/// 只负责交互与提示：候选从哪来（[loadCandidates]）、挑中后怎么打开（[onOpen]）
/// 都由调用方注入，复用站源现有的详情链路。加载中 / 无评分数据 / 网络失败
/// 一律给中文提示，不静默。
class RatingPickButton extends StatefulWidget {
  const RatingPickButton({
    super.key,
    required this.loadCandidates,
    required this.onOpen,
    this.picker,
  });

  /// 拉候选影片；抛错时按钮会提示失败原因。
  final Future<List<VodItem>> Function() loadCandidates;

  /// 打开挑中的影片（详情 / 播放沿用调用方既有链路）。
  final Future<void> Function(VodItem item) onOpen;

  /// 去重窗口与随机源；由调用方持有可跨多次点击记住「最近挑过哪几部」，
  /// 省略时按钮自建一个。
  final RatingPicker? picker;

  @override
  State<RatingPickButton> createState() => _RatingPickButtonState();
}

class _RatingPickButtonState extends State<RatingPickButton> {
  late final RatingPicker _picker = widget.picker ?? RatingPicker();

  /// 正在拉候选 / 挑片：这段时间内按钮显示「正在挑片…」并禁止重复点击。
  bool _busy = false;

  Future<void> _handleTap() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final candidates = await widget.loadCandidates();
      if (!mounted) return;
      final pick = _picker.pick(candidates);
      if (pick == null) {
        showAppMessage(
          '评分盲开：这次没有拿到带评分的影片，稍后再试',
          type: AppMessageType.warning,
        );
        return;
      }
      showAppMessage('评分盲开：《${pick.item.name}》 ${pick.scoreText} 分');
      await widget.onOpen(pick.item);
    } catch (e) {
      if (!mounted) return;
      showAppMessage('评分盲开失败：$e', type: AppMessageType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: '按评分随机挑一部高评分影片，直接打开',
    excludeFromSemantics: true,
    child: CurtainButton(
      label: _busy ? '正在挑片…' : '评分盲开',
      icon: Icons.casino_outlined,
      variant: CurtainButtonVariant.secondary,
      loading: _busy,
      onPressed: _handleTap,
    ),
  );
}
