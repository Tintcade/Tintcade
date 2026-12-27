import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

class AchievementProgress extends StatelessWidget {
  const AchievementProgress({super.key, required this.value, required this.max});

  final int value;
  final int max;

  @override
  Widget build(BuildContext context) {
    final fraction = max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0);
    return Semantics(
      label: 'Achievements unlocked',
      value: '$value of $max',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          height: 8,
          child: Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(color: fade(C.onSurface, 0.18)),
              ),
              FractionallySizedBox(
                widthFactor: fraction,
                child: const ColoredBox(color: C.primary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

