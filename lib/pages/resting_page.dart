import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';

/// A page that stays as it was left, but without its pictures while it is not
/// [awake]. They are most of what a page takes.
class RestingPage extends StatelessWidget {
  const RestingPage({super.key, required this.awake, required this.child});

  final bool awake;
  final Widget child;

  @override
  Widget build(BuildContext context) => _Drawing(
        awake: awake,
        child: PicturesAwake(awake: awake, child: child),
      );
}

class _Drawing extends SingleChildRenderObjectWidget {
  const _Drawing({required this.awake, super.child});

  final bool awake;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderDrawing(awake);

  @override
  void updateRenderObject(BuildContext context, _RenderDrawing drawing) =>
      drawing.awake = awake;
}

/// What was drawn last keeps the pictures in it alive, also out of sight.
class _RenderDrawing extends RenderProxyBox {
  _RenderDrawing(this._awake);

  bool _awake;

  set awake(bool value) {
    if (value == _awake) return;
    _awake = value;
    if (value) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached && !_awake) _forget(this);
    });
  }

  @override
  bool get isRepaintBoundary => true;

  static void _forget(RenderObject drawn) {
    // Clips and the like have a layer as well.
    // ignore: invalid_use_of_protected_member
    final layer = drawn.layer;
    if (layer != null && !layer.attached) {
      layer.removeAllChildren();
      // It is only drawn again once it is in sight.
      if (drawn.isRepaintBoundary) drawn.markNeedsPaint();
    }
    drawn.visitChildren(_forget);
  }
}
