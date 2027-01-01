import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

class PointerShield extends SingleChildRenderObjectWidget {
  const PointerShield({super.key, required this.covers, super.child});

  final bool Function(Offset position) covers;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderShield(covers);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderShield).covers = covers;
}

class _RenderShield extends RenderProxyBox {
  _RenderShield(this.covers);

  bool Function(Offset position) covers;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      covers(localToGlobal(position)) &&
      super.hitTest(result, position: position);
}
