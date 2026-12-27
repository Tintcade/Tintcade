import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

class _FnCurve extends Curve {
  const _FnCurve(this.fn);

  final double Function(double) fn;

  @override
  double transformInternal(double t) => fn(t);
}

const Curve easeInSine = Cubic(0.12, 0, 0.39, 0);
const Curve easeOutSine = Cubic(0.61, 1, 0.88, 1);
const Curve easeInOutSine = Cubic(0.37, 0, 0.63, 1);

const Curve easeInQuad = Cubic(0.11, 0, 0.5, 0);
const Curve easeOutQuad = Cubic(0.5, 1, 0.89, 1);
const Curve easeInOutQuad = Cubic(0.45, 0, 0.55, 1);

const Curve easeInCubic = Cubic(0.32, 0, 0.67, 0);
const Curve easeOutCubic = Cubic(0.33, 1, 0.68, 1);
const Curve easeInOutCubic = Cubic(0.65, 0, 0.35, 1);

const Curve easeInQuart = Cubic(0.5, 0, 0.75, 0);
const Curve easeOutQuart = Cubic(0.25, 1, 0.5, 1);
const Curve easeInOutQuart = Cubic(0.76, 0, 0.24, 1);

const Curve easeInQuint = Cubic(0.64, 0, 0.78, 0);
const Curve easeOutQuint = Cubic(0.22, 1, 0.36, 1);
const Curve easeInOutQuint = Cubic(0.83, 0, 0.17, 1);

const Curve easeInExpo = Cubic(0.7, 0, 0.84, 0);
const Curve easeOutExpo = Cubic(0.16, 1, 0.3, 1);
const Curve easeInOutExpo = Cubic(0.87, 0, 0.13, 1);

const Curve easeInCirc = Cubic(0.55, 0, 1, 0.45);
const Curve easeOutCirc = Cubic(0, 0.55, 0.45, 1);
const Curve easeInOutCirc = Cubic(0.85, 0, 0.15, 1);

const Curve easeInBack = Cubic(0.36, 0, 0.66, -0.56);
const Curve easeOutBack = Cubic(0.34, 1.56, 0.64, 1);
const Curve easeInOutBack = Cubic(0.68, -0.6, 0.32, 1.6);

double _easeInElastic(double t) {
  const c4 = (2 * math.pi) / 3;
  if (t == 0 || t == 1) return t;
  return (-math.pow(2, 10 * t - 10) * math.sin((t * 10 - 10.75) * c4))
      .toDouble();
}

double _easeOutElastic(double t) {
  const c4 = (2 * math.pi) / 3;
  if (t == 0 || t == 1) return t;
  return (math.pow(2, -10 * t) * math.sin((t * 10 - 0.75) * c4) + 1)
      .toDouble();
}

double _easeInOutElastic(double t) {
  const c5 = (2 * math.pi) / 4.5;
  if (t == 0 || t == 1) return t;
  if (t < 0.5) {
    return (-(math.pow(2, 20 * t - 10) *
                math.sin((20 * t - 11.125) * c5)) /
            2)
        .toDouble();
  }
  return ((math.pow(2, -20 * t + 10) *
              math.sin((20 * t - 11.125) * c5)) /
          2 +
      1)
      .toDouble();
}

double _easeOutBounce(double t) {
  const n1 = 7.5625;
  const d1 = 2.75;
  if (t < 1 / d1) return n1 * t * t;
  if (t < 2 / d1) {
    final t2 = t - 1.5 / d1;
    return n1 * t2 * t2 + 0.75;
  }
  if (t < 2.5 / d1) {
    final t2 = t - 2.25 / d1;
    return n1 * t2 * t2 + 0.9375;
  }
  final t2 = t - 2.625 / d1;
  return n1 * t2 * t2 + 0.984375;
}

double _easeInBounce(double t) => 1 - _easeOutBounce(1 - t);

double _easeInOutBounce(double t) {
  if (t < 0.5) return (1 - _easeOutBounce(1 - 2 * t)) / 2;
  return (1 + _easeOutBounce(2 * t - 1)) / 2;
}

final Curve easeInElastic = _FnCurve(_easeInElastic);
final Curve easeOutElastic = _FnCurve(_easeOutElastic);
final Curve easeInOutElastic = _FnCurve(_easeInOutElastic);

final Curve easeInBounce = _FnCurve(_easeInBounce);
final Curve easeOutBounce = _FnCurve(_easeOutBounce);
final Curve easeInOutBounce = _FnCurve(_easeInOutBounce);
