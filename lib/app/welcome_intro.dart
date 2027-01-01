import 'package:material_ui/material_ui.dart';

import '../couch_mode/pad.dart';
import '../css.dart';
import '../tokens.dart';
import '../widgets.dart';

class WelcomeIntro extends StatefulWidget {
  const WelcomeIntro({
    super.key,
    required this.screenWidth,
    required this.screenHeight,
    required this.markHeight,
    required this.onStart,
  });

  final double screenWidth;
  final double screenHeight;
  final double markHeight;
  final VoidCallback onStart;

  @override
  State<WelcomeIntro> createState() => _WelcomeIntroState();
}

class _WelcomeIntroState extends State<WelcomeIntro> {
  @override
  void initState() {
    super.initState();
    pads.listen(_onPad);
  }

  @override
  void dispose() {
    pads.ignore(_onPad);
    super.dispose();
  }

  void _onPad(PadKey key) {
    if (key == PadKey.accept || key == PadKey.menu) widget.onStart();
  }

  @override
  Widget build(BuildContext context) {
    final top = widget.screenHeight * 0.5 +
        widget.markHeight / 2 +
        clampNum(widget.screenHeight * 0.04, 16, 32);
    final titleSize = clampNum(widget.screenWidth * 0.04, 26, 40);
    final buttonGap = clampNum(widget.screenHeight * 0.03, 12, 24);
    return Stack(
      children: [
        Positioned(
          left: 16,
          right: 16,
          top: top,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              CssText(
                'Welcome to Tintcade',
                textAlign: TextAlign.center,
                style: gs(titleSize,
                    weight: 450,
                    letterSpacingEm: -0.035,
                    lineHeight: 1.15,
                    color: C.onSurface),
              ),
              SizedBox(height: buttonGap),
              MDButton(
                label: 'Get Started',
                kind: MDButtonKind.filled,
                icon: 'arrow_forward',
                trailing: true,
                height: 48,
                textSize: 15,
                iconSize: 22,
                leadingSpace: 24,
                trailingSpace: 24,
                withTrailingIconTrailingSpace: 18,
                onTap: widget.onStart,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

