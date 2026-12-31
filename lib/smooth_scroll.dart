import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';

class SmoothScrollController extends ScrollController {
  SmoothScrollController({
    super.initialScrollOffset,
    super.keepScrollOffset,
    super.debugLabel,
  });

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _SmoothScrollPosition(
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
    );
  }
}

class _SmoothScrollPosition extends ScrollPositionWithSingleContext {
  _SmoothScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  double? _wheelTarget;
  int _wheelToken = 0;

  @override
  void pointerScroll(double delta) {
    if (delta == 0) {
      _resetWheel();
      goBallistic(0);
      return;
    }
    // Trackpad steps are small; scroll them directly.
    if (delta.abs() < 16) {
      _resetWheel();
      super.pointerScroll(delta);
      return;
    }
    final base = _wheelTarget ?? pixels;
    final target =
        (base + delta).clamp(minScrollExtent, maxScrollExtent).toDouble();
    _wheelTarget = target;
    if ((target - pixels).abs() < 0.5) return;
    final token = ++_wheelToken;
    updateUserScrollDirection(
      -delta > 0.0 ? ScrollDirection.forward : ScrollDirection.reverse,
    );
    final distance = (target - pixels).abs();
    final ms = (distance * 2.2).clamp(120, 280).round();
    animateTo(
      target,
      duration: Duration(milliseconds: ms),
      curve: Curves.easeOutCubic,
    ).whenComplete(() {
      if (_wheelToken == token) _wheelTarget = null;
    });
  }

  void _resetWheel() {
    _wheelToken += 1;
    _wheelTarget = null;
  }

  @override
  void jumpTo(double value) {
    _resetWheel();
    super.jumpTo(value);
  }

  @override
  void goIdle() {
    _wheelTarget = null;
    super.goIdle();
  }
}
