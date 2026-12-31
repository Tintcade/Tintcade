import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';
import '../widgets.dart';

class WelcomeIntro extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final top = screenHeight * 0.5 +
        markHeight / 2 +
        clampNum(screenHeight * 0.04, 16, 32);
    final titleSize = clampNum(screenWidth * 0.04, 26, 40);
    final buttonGap = clampNum(screenHeight * 0.03, 12, 24);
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
                onTap: onStart,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

