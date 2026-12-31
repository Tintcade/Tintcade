import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

class LogoPainter extends CustomPainter {
  const LogoPainter({
    this.droplet = true,
    this.play = true,
    required this.dropletColor,
    required this.playColor,
  });

  final bool droplet;
  final bool play;
  final Color dropletColor;
  final Color playColor;

  static Path dropletPath() {
    final path = Path()
      ..moveTo(256, 64)
      ..cubicTo(256, 64, 112, 208, 112, 304)
      ..arcToPoint(
        const Offset(400, 304),
        radius: const Radius.circular(144),
        clockwise: false,
      )
      ..cubicTo(400, 208, 256, 64, 256, 64)
      ..close();
    return path;
  }

  static Path playPath() {
    return Path()
      ..moveTo(222, 254)
      ..lineTo(306, 304)
      ..lineTo(222, 354)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.height / 384.0;
    canvas.save();
    canvas.translate(-112 * s, -64 * s);
    canvas.scale(s);

    if (droplet) {
      canvas.drawPath(dropletPath(), Paint()..color = dropletColor);
    }

    if (play) {
      final paint = Paint()
        ..color = playColor
        ..style = PaintingStyle.fill;
      canvas.drawPath(playPath(), paint);
      final stroke = Paint()
        ..color = playColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 32
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(playPath(), stroke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant LogoPainter oldDelegate) {
    return oldDelegate.droplet != droplet ||
        oldDelegate.play != play ||
        oldDelegate.dropletColor != dropletColor ||
        oldDelegate.playColor != playColor;
  }
}

class LogoMark extends StatelessWidget {
  const LogoMark({
    super.key,
    this.width = 21,
    this.height = 28,
    this.droplet = true,
    this.play = true,
    this.dropletColor,
  });

  final double width;
  final double height;
  final bool droplet;
  final bool play;
  final Color? dropletColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: LogoPainter(
          droplet: droplet,
          play: play,
          dropletColor: dropletColor ?? C.primary,
          playColor: C.onPrimary,
        ),
      ),
    );
  }
}
