import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';

/// How far the widget of [context] is above or below what its page shows, 0
/// when some of it is in view. Null before it has a place.
double? distanceFromView(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  final view = Scrollable.maybeOf(context)?.context.findRenderObject();
  if (view is! RenderBox || !view.hasSize) return 0;
  final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
  return math.max(
    0,
    math.max(top - view.size.height, -(top + box.size.height)),
  );
}

/// Loads the pictures of [child] once it is scrolled close to, and lets go of
/// them when it is far away again.
class PicturesNear extends StatefulWidget {
  const PicturesNear({super.key, required this.child});

  final Widget child;

  @override
  State<PicturesNear> createState() => _PicturesNearState();
}

class _PicturesNearState extends State<PicturesNear> {
  static const _load = 400.0;
  static const _drop = 1200.0;

  bool _near = false;
  ScrollPosition? _position;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position == _position) return;
    _position?.removeListener(_look);
    _position = position?..addListener(_look);
  }

  @override
  void didUpdateWidget(covariant PicturesNear oldWidget) {
    super.didUpdateWidget(oldWidget);
    // What is above it may have another height now.
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void dispose() {
    _position?.removeListener(_look);
    super.dispose();
  }

  void _look() {
    if (!mounted) return;
    final distance = distanceFromView(context);
    if (distance == null) return;
    final near = distance < (_near ? _drop : _load);
    if (near != _near) setState(() => _near = near);
  }

  @override
  Widget build(BuildContext context) => PicturesAwake(
        awake: _near && PicturesAwake.of(context),
        child: widget.child,
      );
}
