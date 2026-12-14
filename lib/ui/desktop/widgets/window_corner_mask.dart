import 'package:flutter/widgets.dart';

import '../window/desktop_window_manager.dart';

/// Mask the final window surface once, including dialogs and video overlays.
/// Clipping each overlapping layer separately would darken the curved edge.
class WindowCornerMask extends StatelessWidget {
  const WindowCornerMask({
    super.key,
    required this.windowManager,
    required this.child,
  });

  final DesktopWindowManager windowManager;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _CornerPainter(windowManager),
    child: child,
  );
}

class _CornerPainter extends CustomPainter {
  _CornerPainter(this.window)
    : super(
        repaint: Listenable.merge([
          window.isMaximizedNotifier,
          window.isFullScreenNotifier,
        ]),
      );

  final DesktopWindowManager window;

  @override
  void paint(Canvas canvas, Size size) {
    if (window.isFullScreenNotifier.value || window.isMaximizedNotifier.value) {
      return;
    }
    final r = window.cornerRadius;
    if (r <= 0 || size.shortestSide < 2 * r) return;

    // Clear only the four small wedges. No full-window offscreen buffer.
    final wedge = Path()
      ..moveTo(0, r)
      ..lineTo(0, 0)
      ..lineTo(r, 0)
      ..arcToPoint(Offset(0, r), radius: Radius.circular(r), clockwise: false)
      ..close();
    final paint = Paint()..blendMode = BlendMode.clear;
    for (final x in [0.0, size.width]) {
      for (final y in [0.0, size.height]) {
        canvas.save();
        canvas.translate(x, y);
        canvas.scale(x == 0 ? 1 : -1, y == 0 ? 1 : -1);
        canvas.drawPath(wedge, paint);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_CornerPainter oldDelegate) => oldDelegate.window != window;
}
