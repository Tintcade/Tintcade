import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../game_detail/achievement_sets.dart' show SaveGame;
import '../game_detail/controller_dialog.dart';
import '../game_detail/manage_dialog.dart';
import '../game_detail/settings_dialog.dart';
import '../game_library.dart';
import '../notifications.dart';
import '../pages/dialogs/picker_dialog.dart';
import '../store_install.dart';
import '../tokens.dart';
import '../uninstall_games.dart';
import '../widgets.dart';
import 'library_menu.dart';

Future<void> showGameOptions(
  BuildContext context,
  Game game, {
  required SaveGame save,
  required ValueChanged<InstallJob> onJob,
  required VoidCallback onRemoved,
}) async {
  final steam = game.store == 'Steam' && game.steamId != null;
  final method = uninstallMethod(game);

  Future<void> show(Widget dialog) => showDialog<void>(
        context: context,
        barrierColor: fade(C.scrim, .7),
        builder: (_) => dialog,
      );

  final options = <(String, String, VoidCallback)>[
    (
      steam ? 'Settings and Proton version' : 'Settings',
      'settings',
      () => unawaited(show(_Settings(game, save))),
    ),
    if (installedStore(game) != null)
      (
        steam ? 'DLC, version and files' : 'Files',
        'storage',
        () => unawaited(show(ManageDialog(game: game, onJob: onJob))),
      ),
    if (steam)
      (
        'Controller layout',
        'sports_esports',
        () => unawaited(
              show(ControllerDialog(appid: game.steamId!, title: game.name)),
            ),
      ),
    (
      'Collections',
      'folder_open',
      () => unawaited(showGameCollections(context, game)),
    ),
    if (method != null)
      (
        method == UninstallMethod.local ? 'Remove from Tintcade' : 'Uninstall',
        'delete',
        () => unawaited(removeGame(context, game).then((gone) {
              if (gone) onRemoved();
            })),
      ),
  ];

  await showDialog<void>(
    context: context,
    barrierColor: fade(C.scrim, .7),
    builder: (dialog) => PickerDialog(
      title: game.name,
      description: '',
      close: 'Close',
      children: [
        for (final (at, (label, icon, onTap)) in options.indexed)
          PickerOption(
            label: label,
            leading: SymbolIcon(icon, size: 24, color: C.onSurfaceVariant),
            autofocus: at == 0,
            onTap: () {
              Navigator.pop(dialog);
              onTap();
            },
          ),
      ],
    ),
  );
}

class _Settings extends StatefulWidget {
  const _Settings(this.game, this.save);

  final Game game;
  final SaveGame save;

  @override
  State<_Settings> createState() => _SettingsState();
}

class _SettingsState extends State<_Settings> {
  late final _game = ValueNotifier(widget.game);

  @override
  void dispose() {
    _game.dispose();
    super.dispose();
  }

  Future<void> _prioritize(String priority) async {
    final next = _game.value.copyWith(achievementPriority: priority);
    try {
      await widget.save(next);
      if (mounted) _game.value = next;
    } catch (_) {
      notifications.notify(
        title: widget.game.name,
        body: 'Could not save settings.',
        icon: 'error',
      );
    }
  }

  @override
  Widget build(BuildContext context) =>
      GameSettingsDialog(game: _game, onPriority: _prioritize);
}
