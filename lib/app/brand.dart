import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

enum Phase {
  loading,
  loadingFade,
  welcome,
  expanding,
  dimming,
  setup,
  restoring,
  shrinking,
  branding,
  complete,
}

class BrandPose {
  const BrandPose({
    required this.left,
    required this.top,
    required this.size,
    required this.iconWidth,
    required this.gap,
    required this.font,
    required this.dx,
    required this.dy,
    required this.scale,
  });

  final double left;
  final double top;
  final double size;
  final double iconWidth;
  final double gap;
  final double font;
  final double dx;
  final double dy;
  final double scale;
}

double markHeightFor(double height) => clampNum(0.2 * height, 72, 156);

BrandPose brandPoseFor(Size size) {
  final h = markHeightFor(size.height);
  final iconWidth = h * 0.75;
  final gap = h * 10 / 28;
  final left = (size.width - iconWidth) / 2;
  final top = (size.height - h) / 2;
  return BrandPose(
    left: left,
    top: top,
    size: h,
    iconWidth: iconWidth,
    gap: gap,
    font: h * 18 / 28,
    dx: 76 - left,
    dy: 46 - top,
    scale: 28 / h,
  );
}
