import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart' show tr;
import '../tokens.dart';

class AchievementProgress extends StatelessWidget {
  const AchievementProgress({super.key, required this.value, required this.max});

  final int value;
  final int max;

  @override
  Widget build(BuildContext context) {
    final fraction = max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0);
    return Semantics(
      label: tr('Achievements unlocked'),
      value: tr('$value of $max'),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(S.xs),
        child: SizedBox(
          height: 8,
          child: Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(color: fade(C.onSurface, 0.18)),
              ),
              FractionallySizedBox(
                widthFactor: fraction,
                child: ColoredBox(color: C.primary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

