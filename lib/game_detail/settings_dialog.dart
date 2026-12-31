import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_library.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'achievement_sets.dart';
import 'steam_launch_settings.dart';

class GameSettingsDialog extends StatelessWidget {
  const GameSettingsDialog({super.key, required this.game, required this.onPriority});

  final ValueNotifier<Game> game;
  final Future<void> Function(String priority) onPriority;

  @override
  Widget build(BuildContext context) {
    return PopDialog(
      backgroundColor: C.surfaceContainer,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(S.xl),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Shortcuts(
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
          },
          child: Actions(
            actions: <Type, Action<Intent>>{
              DismissIntent: CallbackAction<DismissIntent>(
                onInvoke: (_) {
                  Navigator.of(context).pop();
                  return null;
                },
              ),
            },
            child: Focus(
              autofocus: true,
              child: ValueListenableBuilder<Game>(
                valueListenable: game,
                builder: (context, value, _) {
                  final stores = achievementStores(value);
                  final current = effectiveAchievementStore(value);
                  final options = [
                    for (final store in stores) storeLabel(store),
                    'Total',
                  ];
                  final selected =
                      current == 'Total' ? 'Total' : storeLabel(current);
                  final steamId = value.steamId;
                  final showSteam = value.store == 'Steam' && steamId != null;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 24, 4),
                        child: CssText(
                          'Settings',
                          style: gs(24, weight: 700, color: C.onSurface),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                        child: CssText(
                          'Choose which launcher’s achievements to prioritize on this game’s card.',
                          style: gs(14,
                              lineHeight: 20 / 14, color: C.onSurfaceVariant),
                        ),
                      ),
                      if (stores.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                          child: CssText(
                            'This game has no launcher achievements.',
                            style: gs(16, color: C.onSurfaceVariant),
                          ),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Choice(
                            label: 'Achievements priority',
                            options: options,
                            value: selected,
                            onChange: (label) {
                              final key = label == 'Total'
                                  ? 'Total'
                                  : label == 'Epic Games'
                                      ? 'Epic'
                                      : label;
                              onPriority(key);
                            },
                          ),
                        ),
                      if (showSteam) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
                          child: CssText(
                            'Steam launch',
                            style: gs(16,
                                weight: 500, color: C.onSurfaceVariant),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: SteamLaunchSettings(appid: steamId),
                        ),
                      ],
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            CssButton(
                              label: 'Close',
                              kind: CssButtonKind.text,
                              onTap: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

