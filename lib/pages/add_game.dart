import 'package:material_ui/material_ui.dart';

import '../game_library.dart';
import '../tokens.dart';
import '../widgets.dart';

class AddGameView extends StatelessWidget {
  const AddGameView({
    super.key,
    required this.loaded,
    required this.loadError,
    required this.picking,
    required this.added,
    required this.pickError,
    required this.onChoose,
    required this.onViewGame,
  });

  final bool loaded;
  final String loadError;
  final bool picking;
  final Game? added;
  final String pickError;
  final VoidCallback onChoose;
  final ValueChanged<int> onViewGame;

  @override
  Widget build(BuildContext context) {
    final added = this.added;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Add game',
          style: gs(32,
              weight: 500,
              lineHeight: 1.2,
              letterSpacingEm: -0.035,
              color: C.onSurface),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: C.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(S.xl),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Select the executable for an installed game.',
                style:
                    gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    CssButton(
                      label: picking ? 'Choosing…' : 'Choose executable',
                      kind: CssButtonKind.filled,
                      enabled: !(!loaded || loadError.isNotEmpty || picking),
                      onTap: onChoose,
                    ),
                    if (added != null)
                      CssButton(
                        label: 'View game',
                        kind: CssButtonKind.tonal,
                        onTap: () => onViewGame(added.id),
                      ),
                  ],
                ),
              ),
              if (added != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(
                    '${added.name} is in your library.',
                    style: gs(16),
                  ),
                ),
              if (pickError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(pickError, style: gs(16)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
