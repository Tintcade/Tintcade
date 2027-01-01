import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../game_action.dart' show activeGameCount, closeGames;
import '../notifications.dart';
import '../pages/dialogs/picker_dialog.dart';
import '../steam_deck.dart';
import '../tokens.dart';
import '../widgets.dart';

Future<T?> _show<T>(BuildContext context, Widget dialog) => showDialog<T>(
      context: context,
      barrierColor: fade(C.scrim, .7),
      builder: (_) => dialog,
    );

Widget _icon(String name) =>
    SymbolIcon(name, size: 24, color: C.onSurfaceVariant);

Future<void> confirmCloseGames(BuildContext context) async {
  final sure = await _show<bool>(
    context,
    Builder(
      builder: (context) => PickerDialog(
        title: 'Close the game?',
        description: 'What you did not save is lost.',
        children: [
          PickerOption(
            label: 'Close the game',
            leading: _icon('close'),
            autofocus: true,
            onTap: () => Navigator.pop(context, true),
          ),
        ],
      ),
    ),
  );
  if (sure == true) await closeGames();
}

Future<void> showPowerMenu(
  BuildContext context, {
  required bool downloading,
  required VoidCallback onRest,
  Future<bool> Function(PowerAction action) power = powerTo,
}) async {
  final chosen = await _show<Object>(
    context,
    Builder(
      builder: (context) => PickerDialog(
        title: 'Power',
        description: 'What should this device do?',
        close: 'Close',
        children: [
          for (final (label, icon, action) in const [
            ('Sleep', 'bedtime', PowerAction.sleep),
            ('Restart', 'restart_alt', PowerAction.restart),
            ('Shut down', 'power_settings_new', PowerAction.shutDown),
          ])
            PickerOption(
              label: label,
              leading: _icon(icon),
              autofocus: action == PowerAction.sleep,
              onTap: () => Navigator.pop(context, action),
            ),
          if (downloading)
            PickerOption(
              label: 'Turn off the screen and keep downloading',
              leading: _icon('download'),
              onTap: () => Navigator.pop(context, true),
            ),
        ],
      ),
    ),
  );
  if (chosen == true) return onRest();
  if (chosen is! PowerAction || !context.mounted) return;
  if (chosen != PowerAction.sleep && (downloading || activeGameCount > 0)) {
    final sure = await _show<bool>(
      context,
      Builder(
        builder: (context) => PickerDialog(
          title: chosen == PowerAction.restart ? 'Restart now?' : 'Shut down now?',
          description: activeGameCount > 0
              ? 'A game is still running. What you did not save is lost.'
              : 'A download is still running. It goes on the next time.',
          children: [
            PickerOption(
              label: chosen == PowerAction.restart ? 'Restart' : 'Shut down',
              leading: _icon('power_settings_new'),
              autofocus: true,
              onTap: () => Navigator.pop(context, true),
            ),
          ],
        ),
      ),
    );
    if (sure != true) return;
  }
  if (!await power(chosen)) {
    notifications.notify(
      title: 'Power',
      body: 'The computer did not allow it.',
      icon: 'error',
    );
  }
}
