import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../easings.dart';
import '../tokens.dart';
import 'pad.dart';

class ThumbSpot {
  ThumbSpot(TickerProvider vsync)
      : near = AnimationController(
          vsync: vsync,
          duration: const Duration(milliseconds: 160),
        ),
        beat = AnimationController(
          vsync: vsync,
          duration: const Duration(milliseconds: 260),
          value: 1,
        );

  final AnimationController near;
  final AnimationController beat;
  final at = ValueNotifier(Offset.zero);
  ThumbReading thumb = (touched: false, pressed: false, x: 0, y: 0);
  RenderMetaData? key;

  Listenable get changes => Listenable.merge([near, beat, at]);

  void follow(ThumbReading next, {required bool still}) {
    if (next.touched != thumb.touched) {
      if (still) {
        near.value = next.touched ? 1 : 0;
      } else {
        next.touched ? near.forward() : near.reverse();
      }
    }
    thumb = next;
  }

  void dispose() {
    near.dispose();
    beat.dispose();
    at.dispose();
  }
}

Offset thumbOn(Size size, int side, ThumbReading thumb) {
  double reach(double value) => (value * 1.2).clamp(-1, 1);
  const edge = 14.0;
  final half = size.width * .275;
  return Offset(
    ((side == 0 ? half : size.width - half) + reach(thumb.x) * half)
        .clamp(edge, size.width - edge),
    (size.height / 2 * (1 - reach(thumb.y))).clamp(edge, size.height - edge),
  );
}

class ThumbPainter extends CustomPainter {
  ThumbPainter(this.spots, this.plate)
      : super(
          repaint: Listenable.merge([for (final spot in spots) spot.changes]),
        );

  final List<ThumbSpot> spots;
  final GlobalKey plate;

  @override
  void paint(Canvas canvas, Size size) {
    final plate = this.plate.currentContext?.findRenderObject();
    for (final spot in spots) {
      final near = spot.near.value;
      final beat = easeOutCubic.transform(spot.beat.value);
      final key = spot.key;
      if (near > 0 && key != null && key.attached && plate != null) {
        final rect = MatrixUtils.transformRect(
          key.getTransformTo(plate),
          Offset.zero & key.size,
        );
        final shape = RRect.fromRectAndRadius(rect, Radius.circular(S.s));
        canvas
          ..drawRRect(
            shape,
            Paint()..color = fade(C.primary, near * (.2 + .4 * (1 - beat))),
          )
          ..drawRRect(
            shape.deflate(1),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2
              ..color = fade(C.primary, near),
          );
      }
      final shown = .35 + .65 * near;
      final radius = 17 - 4 * math.sin(math.pi * beat);
      if (beat < 1) {
        canvas.drawCircle(
          spot.at.value,
          17 + 16 * beat,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = fade(C.primary, .6 * (1 - beat)),
        );
      }
      canvas
        ..drawCircle(
          spot.at.value,
          radius,
          Paint()..color = fade(C.primary, .3 * shown),
        )
        ..drawCircle(
          spot.at.value,
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = fade(C.primary, shown),
        );
    }
  }

  @override
  bool shouldRepaint(ThumbPainter oldDelegate) =>
      oldDelegate.spots != spots || oldDelegate.plate != plate;
}
