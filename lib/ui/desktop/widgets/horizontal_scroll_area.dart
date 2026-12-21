/// 桌面横栏支持鼠标拖动和滚轮；触控板保留原生方向。
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 桌面鼠标横向拖拽阈值（逻辑像素）。
///
/// Flutter 默认对鼠标仅使用 [kPrecisePointerHitSlop]（1.0px），在高 DPI 下
/// 仅 2px 物理抖动就会抢赢手势竞技场，导致内层选集卡片 / 按钮点击无反应。
const double kMouseHorizontalDragSlop = 10.0;

class _MouseHorizontalDragGestureRecognizer
    extends HorizontalDragGestureRecognizer {
  _MouseHorizontalDragGestureRecognizer({
    super.debugOwner,
    super.supportedDevices,
    this.mouseDragSlop = kMouseHorizontalDragSlop,
    this.canDrag,
  });

  double mouseDragSlop;
  bool Function()? canDrag;

  @override
  bool isPointerAllowed(PointerEvent event) {
    if (canDrag != null && !canDrag!()) return false;
    return super.isPointerAllowed(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final threshold = pointerDeviceKind == PointerDeviceKind.mouse
        ? mouseDragSlop
        : computeHitSlop(pointerDeviceKind, gestureSettings);
    return globalDistanceMoved.abs() > threshold;
  }
}

/// 桌面横轨鼠标横向拖拽包装：仅在水平位移超过 [dragSlop] 后接管，避免吞掉正常点击。
class MouseHorizontalDragArea extends StatelessWidget {
  final bool enabled;
  final bool Function()? canDrag;
  final GestureDragUpdateCallback? onHorizontalDragUpdate;
  final HitTestBehavior behavior;
  final DragStartBehavior dragStartBehavior;
  final double dragSlop;
  final Widget child;

  const MouseHorizontalDragArea({
    super.key,
    this.enabled = true,
    this.canDrag,
    required this.onHorizontalDragUpdate,
    this.behavior = HitTestBehavior.opaque,
    this.dragStartBehavior = DragStartBehavior.down,
    this.dragSlop = kMouseHorizontalDragSlop,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final onUpdate = enabled ? onHorizontalDragUpdate : null;
    return RawGestureDetector(
      behavior: behavior,
      gestures: onUpdate == null
          ? const <Type, GestureRecognizerFactory>{}
          : <Type, GestureRecognizerFactory>{
              _MouseHorizontalDragGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    _MouseHorizontalDragGestureRecognizer
                  >(
                    () => _MouseHorizontalDragGestureRecognizer(
                      debugOwner: this,
                      supportedDevices: const {PointerDeviceKind.mouse},
                      mouseDragSlop: dragSlop,
                      canDrag: canDrag,
                    ),
                    (_MouseHorizontalDragGestureRecognizer instance) {
                      instance
                        ..dragStartBehavior = dragStartBehavior
                        ..mouseDragSlop = dragSlop
                        ..canDrag = canDrag
                        ..onUpdate = onUpdate;
                    },
                  ),
            },
      child: child,
    );
  }
}

class HorizontalScrollArea extends StatelessWidget {
  final ScrollController controller;
  final Widget child;

  /// 是否显示滚动条（默认隐藏，胶囊条里出现滚动条很挤）。
  final bool showScrollbar;

  const HorizontalScrollArea({
    super.key,
    required this.controller,
    required this.child,
    this.showScrollbar = false,
  });

  bool _canMouseDrag() {
    if (!controller.hasClients) return false;
    final position = controller.position;
    return position.hasContentDimensions &&
        position.physics.shouldAcceptUserOffset(position) &&
        position.maxScrollExtent > position.minScrollExtent;
  }

  void _onMouseDragUpdate(DragUpdateDetails details) {
    if (!controller.hasClients) return;
    final position = controller.position;
    if (!position.hasContentDimensions ||
        !position.physics.shouldAcceptUserOffset(position)) {
      return;
    }
    final delta = axisDirectionIsReversed(position.axisDirection)
        ? details.delta.dx
        : -details.delta.dx;
    final target = (position.pixels + delta)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (target != position.pixels) position.jumpTo(target);
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.kind != PointerDeviceKind.mouse ||
        event.scrollDelta.dx != 0 ||
        event.scrollDelta.dy == 0 ||
        !controller.hasClients) {
      return;
    }
    final position = controller.position;
    if (!position.physics.shouldAcceptUserOffset(position)) return;
    final delta = axisDirectionIsReversed(position.axisDirection)
        ? -event.scrollDelta.dy
        : event.scrollDelta.dy;
    if (delta > 0 ? position.extentAfter == 0 : position.extentBefore == 0) {
      return;
    }
    // 与内外层 Scrollable 仲裁同一事件；到边时不登记，由外层接手。
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      position.pointerScroll(delta);
      event.respond(allowPlatformDefault: false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final content = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        // 鼠标横向拖拽由 MouseHorizontalDragArea 接管（10px 防误触阈值）；
        // 触控与触控板沿用原生滚动物理。
        dragDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
        },
        scrollbars: showScrollbar,
      ),
      child: child,
    );
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: MouseHorizontalDragArea(
        behavior: HitTestBehavior.translucent,
        canDrag: _canMouseDrag,
        onHorizontalDragUpdate: _onMouseDragUpdate,
        child: content,
      ),
    );
  }
}
