import 'package:material_ui/material_ui.dart';

import '../tokens.dart';
import '../widgets.dart';

class SoundButton extends StatelessWidget {
  const SoundButton({super.key, required this.playing, required this.onTap});

  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: playing ? 'Pause music' : 'Play music',
      builder: (context, state) {
        return Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: C.secondaryContainer,
            shape: BoxShape.circle,
          ),
          child: SymbolIcon(
            playing ? 'volume_up' : 'volume_off',
            size: 22,
            color: C.onSecondaryContainer,
          ),
        );
      },
    );
  }
}
