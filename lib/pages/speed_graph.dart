import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';

/// How fast a download was in the last minutes.
class SpeedGraph extends StatelessWidget {
  const SpeedGraph({super.key, required this.speeds});

  /// MB each second, one after the other.
  final List<double> speeds;

  @override
  Widget build(BuildContext context) {
    final peak = speeds.fold(0.0, math.max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            CssText('Speed', style: gs(13, color: C.onSurfaceVariant)),
            const Spacer(),
            CssText(
              'Peak ${peak.toStringAsFixed(1)} MB/s',
              style: gs(13, color: C.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 96,
          child: RepaintBoundary(
            child: TweenAnimationBuilder<double>(
              // A new peak does not make the line jump.
              tween: Tween(end: math.max(peak, .1) * 1.15),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 500),
              curve: M.emphasized,
              builder: (context, top, _) => CustomPaint(
                painter: _SpeedPainter(
                  speeds: speeds,
                  count: speeds.length,
                  top: top,
                  line: C.primary,
                  grid: fade(C.onSurface, .08),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SpeedPainter extends CustomPainter {
  _SpeedPainter({
    required this.speeds,
    required this.count,
    required this.top,
    required this.line,
    required this.grid,
  });

  static const _shown = 90;

  final List<double> speeds;

  /// The list itself grows.
  final int count;
  final double top;
  final Color line;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final thin = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = (size.height - 1) * i / 3 + .5;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), thin);
    }
    if (speeds.length < 2) return;
    final step = size.width / (_shown - 1);
    double x(int i) => size.width - (speeds.length - 1 - i) * step;
    double y(int i) =>
        size.height - (speeds[i] / top).clamp(0.0, 1.0) * (size.height - 3) - 1;
    final path = Path()..moveTo(x(0), y(0));
    for (var i = 1; i < speeds.length; i++) {
      final middle = (x(i - 1) + x(i)) / 2;
      path.cubicTo(middle, y(i - 1), middle, y(i), x(i), y(i));
    }
    final below = Path.from(path)
      ..lineTo(x(speeds.length - 1), size.height)
      ..lineTo(x(0), size.height)
      ..close();
    canvas
      ..save()
      ..clipRect(Offset.zero & size)
      ..drawPath(
        below,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [fade(line, .34), fade(line, 0)],
          ).createShader(Offset.zero & size),
      )
      ..drawPath(
        path,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_SpeedPainter old) =>
      old.count != count ||
      old.top != top ||
      old.line != line ||
      old.speeds.lastOrNull != speeds.lastOrNull;
}
