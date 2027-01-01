import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../steam_deck.dart';
import '../theme/access.dart';

/// Whether Tintcade fills the screen.
final couchMode = ValueNotifier(false);

/// Draws everything as large as in a window of 1280 by 720 while Tintcade fills
/// the screen, dialogs included, and as large as the user wants it. Pictures
/// are still unpacked for every pixel.
class ScreenScale extends StatelessWidget {
  const ScreenScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([couchMode, access, device, saveBattery]),
        builder: (context, child) {
          final media = MediaQuery.of(context);
          final fits =
              math.min(media.size.width / 1280, media.size.height / 720);
          final (scale: chosen, :bigScale, :still) = access.value;
          final scale = couchMode.value
              ? math.max(1.0, fits) * bigScale * (inHands ? 1.1 : 1)
              // The window grows as well, unless the screen is too small.
              : chosen == 1
                  ? 1.0
                  : math.min(chosen, math.max(.5, fits));
          final size = media.size / scale;
          // The same widgets either way, so that nothing below starts anew.
          return FittedBox(
            fit: BoxFit.fill,
            child: SizedBox.fromSize(
              size: size,
              child: MediaQuery(
                data: media.copyWith(
                  size: size,
                  devicePixelRatio: media.devicePixelRatio * scale,
                  disableAnimations:
                      still || saveBattery.value || media.disableAnimations,
                ),
                child: child!,
              ),
            ),
          );
        },
        child: child,
      );
}
