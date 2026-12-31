import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../logo.dart';
import '../tokens.dart';
import 'brand.dart';

class BrandIntro extends StatefulWidget {
  const BrandIntro({
    super.key,
    required this.pose,
    required this.falling,
    required this.screenHeight,
    required this.reducedMotion,
    required this.onComplete,
  });

  final BrandPose pose;
  final bool falling;
  final double screenHeight;
  final bool reducedMotion;
  final VoidCallback onComplete;

  @override
  State<BrandIntro> createState() => _BrandIntroState();
}

class _BrandIntroState extends State<BrandIntro> with TickerProviderStateMixin {
  late final AnimationController _land = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final AnimationController _word = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  );
  late final AnimationController _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1250),
  );
  final List<Timer> _timers = [];
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    _move.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_completed) {
        _completed = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onComplete();
        });
      }
    });
    if (widget.reducedMotion) {
      _word.duration = const Duration(milliseconds: 1);
      _move.duration = const Duration(milliseconds: 1);
      _word.forward();
      _move.forward();
      return;
    }
    if (widget.falling) {
      _land.forward();
      _timers.add(Timer(const Duration(milliseconds: 900), () {
        if (mounted) _word.forward();
      }));
      _timers.add(Timer(const Duration(milliseconds: 1700), () {
        if (mounted) _move.forward();
      }));
    } else {
      _word.forward();
      _timers.add(Timer(const Duration(milliseconds: 800), () {
        if (mounted) _move.forward();
      }));
    }
  }

  @override
  void dispose() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _land.dispose();
    _word.dispose();
    _move.dispose();
    super.dispose();
  }

  (double, double, double) _landAt(double t, double markSize) {
    if (t <= 0.72) {
      final k = M.land.transform((t / 0.72).clamp(0.0, 1.0));
      return (
        lerpDouble(-0.85 * widget.screenHeight, 0.03 * markSize, k)!,
        lerpDouble(0.84, 1.06, k)!,
        lerpDouble(1.14, 0.94, k)!,
      );
    }
    if (t <= 0.88) {
      final k = M.easeOut.transform(((t - 0.72) / 0.16).clamp(0.0, 1.0));
      return (
        lerpDouble(0.03 * markSize, -0.01 * markSize, k)!,
        lerpDouble(1.06, 0.99, k)!,
        lerpDouble(0.94, 1.01, k)!,
      );
    }
    final k = Curves.ease.transform(((t - 0.88) / 0.12).clamp(0.0, 1.0));
    return (
      lerpDouble(-0.01 * markSize, 0, k)!,
      lerpDouble(0.99, 1, k)!,
      lerpDouble(1.01, 1, k)!,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pose = widget.pose;
    final size = pose.size;
    final iconWidth = pose.iconWidth;
    final gap = pose.gap;
    final P = 0.5 * iconWidth + gap;
    final textStyle = gs(pose.font,
        weight: 700, lineHeight: size / pose.font, color: C.onSurface);
    final painter = TextPainter(
      text: TextSpan(text: 'Tintcade', style: textStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      textScaler: TextScaler.noScaling,
    )..layout();
    final textWidth = painter.width;
    final wordWidth = P + textWidth;

    return AnimatedBuilder(
      animation: Listenable.merge([_land, _word, _move]),
      builder: (context, _) {
        final moveT = M.emphasized.transform(_move.value);
        final tx = pose.dx * moveT;
        final ty = pose.dy * moveT;
        final scale = 1 + (pose.scale - 1) * moveT;

        final wordT = M.emphasized.transform(_word.value);
        final wordX = -(wordWidth - 10) * (1 - wordT);
        final wordOpacity = _word.value > 0 ? 1.0 : 0.0;

        Widget mark = LogoMark(
          width: iconWidth,
          height: size,
          droplet: true,
          play: true,
        );
        if (widget.falling && !widget.reducedMotion) {
          final (ly, sx, sy) = _landAt(_land.value, size);
          mark = Transform.translate(
            offset: Offset(0, ly),
            child: Transform.scale(scaleX: sx, scaleY: sy, child: mark),
          );
        }

        final contentWidth = 0.5 * iconWidth + wordWidth;
        return Stack(
          children: [
            Positioned(
              left: pose.left,
              top: pose.top,
              child: Transform(
                transform: Matrix4.identity()
                  ..setEntry(0, 3, tx)
                  ..setEntry(1, 3, ty)
                  ..setEntry(0, 0, scale)
                  ..setEntry(1, 1, scale),
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: contentWidth,
                  height: size,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: 0.5 * iconWidth,
                        top: 0,
                        width: wordWidth,
                        height: size,
                        child: ClipRect(
                          child: Opacity(
                            opacity: wordOpacity,
                            child: Transform.translate(
                              offset: Offset(wordX, 0),
                              child: SizedBox(
                                width: wordWidth,
                                height: size,
                                child: Padding(
                                  padding: EdgeInsets.only(left: P),
                                  child: CssText(
                                    'Tintcade',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: textStyle,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        width: iconWidth,
                        height: size,
                        child: mark,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

