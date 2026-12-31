import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';
import '../widgets.dart';

class SetupProgress extends StatefulWidget {
  const SetupProgress({super.key, required this.message, this.progress});

  final String message;
  final double? progress;

  @override
  State<SetupProgress> createState() => _SetupProgressState();
}

class _SetupProgressState extends State<SetupProgress>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _animation.stop();
    } else if (!_animation.isAnimating) {
      _animation.repeat();
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final percent = widget.progress == null
        ? null
        : '${(widget.progress! * 100).floor()}%';
    return IgnorePointer(
      child: Semantics(
        label: tr(widget.message),
        value: percent,
        liveRegion: true,
        excludeSemantics: true,
        child: CssBox('setup-progress',
          width: 340,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: C.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(S.l),
          ),
          child: Row(
            children: [
              CssBox('setup-progress-bar',
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: C.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: SymbolIcon(
                  'push_pin',
                  size: 20,
                  color: C.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: CssText(
                            widget.message,
                            style: gs(
                              14,
                              color: C.onSurface,
                              weight: 600,
                              lineHeight: 20 / 14,
                            ),
                          ),
                        ),
                        if (percent != null)
                          CssText(
                            percent,
                            style: gs(13, color: C.primary, weight: 500),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    RepaintBoundary(
                      child: CustomPaint(
                        size: const Size(double.infinity, 12),
                        painter: _Wave(_animation, widget.progress),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Wave extends CustomPainter {
  _Wave(this.animation, this.progress) : super(repaint: animation);

  final Animation<double> animation;
  final double? progress;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width - 4;
    if (width <= 0) return;
    canvas.translate(2, size.height / 2);
    final phase = animation.value * math.pi * 2;
    final start = progress == null
        ? width * 0.6 * (1 - math.cos(phase)) / 2
        : 0.0;
    final end = progress == null ? start + width * 0.4 : progress! * width;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 4
      ..color = C.secondaryContainer;
    if (start > 8) canvas.drawLine(Offset.zero, Offset(start - 8, 0), paint);
    if (end < width - 8) {
      canvas.drawLine(Offset(end + 8, 0), Offset(width, 0), paint);
    }

    final wave = Path();
    for (double x = start; x <= end; x++) {
      final y = 3 * math.sin(x * math.pi / 12 - phase * 3);
      if (x == start) {
        wave.moveTo(x, y);
      } else {
        wave.lineTo(x, y);
      }
    }
    canvas.drawPath(wave, paint..color = C.primary);
  }

  @override
  bool shouldRepaint(_Wave oldDelegate) =>
      animation != oldDelegate.animation || progress != oldDelegate.progress;
}
