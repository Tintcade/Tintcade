import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../logo.dart';
import '../tokens.dart';

class LoadingScreen extends StatefulWidget {
  const LoadingScreen({
    super.key,
    required this.fading,
    required this.reducedMotion,
  });

  final bool fading;
  final bool reducedMotion;

  @override
  State<LoadingScreen> createState() => _LoadingScreenState();
}

class _LoadingScreenState extends State<LoadingScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    if (!widget.reducedMotion) _spin.repeat();
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: widget.fading ? 0 : 1,
      duration: widget.reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 400),
      curve: M.emphasized,
      child: ColoredBox(
        color: C.surface,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 72,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const LogoMark(width: 54, height: 72),
                    const SizedBox(width: 18),
                    CssText(
                      'Tintcade',
                      style: gs(46,
                          weight: 700,
                          lineHeight: 72 / 46,
                          color: C.onSurface),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 40),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RotationTransition(
                    turns: widget.reducedMotion
                        ? const AlwaysStoppedAnimation(0)
                        : _spin,
                    child: const _Spinner(),
                  ),
                  const SizedBox(width: 12),
                  CssText(
                    'Loading games…',
                    style: gs(15, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(20, 20),
      painter: _SpinnerPainter(),
    );
  }
}

class _SpinnerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const center = Offset(10, 10);
    const radius = 8.5;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = C.outlineVariant;
    canvas.drawCircle(center, radius, track);
    final top = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = C.primary;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -135 * math.pi / 180,
      90 * math.pi / 180,
      false,
      top,
    );
  }

  @override
  bool shouldRepaint(covariant _SpinnerPainter oldDelegate) => false;
}

