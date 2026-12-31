import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../folder_copy.dart' show partEnding;
import '../game_backup.dart';
import '../game_library.dart';
import '../platform.dart';
import '../steam.dart';
import '../store_install.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/picker_dialog.dart';

typedef PickFolder = Future<String?> Function();

Future<String?> _pickTarget() => pickFolder(title: 'Folder for the backup');
Future<String?> _pickBackup() =>
    pickFolder(title: 'Folder of the backup, or the one with all of them');

/// Lets the user choose where the backup of [game] goes. Null when they changed
/// their mind. An older backup is only replaced when they say so.
Future<InstallJob?> askBackup(
  BuildContext context,
  Game game, {
  PickFolder pick = _pickTarget,
}) async {
  final path = await pick();
  if (path == null || !context.mounted) return null;
  final own = game.installPath ?? '';
  if (own.isNotEmpty && '$path/'.startsWith('$own/')) {
    throw PlatformExceptionText('Choose a folder outside of the game.');
  }
  final target = backupFolder(Directory(path), game);
  if (await FileSystemEntity.type(target.path, followLinks: false) ==
      FileSystemEntityType.notFound) {
    return InstallJob(JobKind.backup, path: path);
  }
  final old = await GameBackup.read(target);
  if (old == null || old.appid != game.steamId) {
    throw PlatformExceptionText(
      'There is something else at ${target.path} already.',
    );
  }
  if (!context.mounted) return null;
  final replace = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: CssText('Replace the backup of ${game.name}?'),
      content: CssText(
        'The one from ${old.date} is deleted once the new one is complete.',
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const CssText('Keep it'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const CssText('Replace'),
        ),
      ],
    ),
  );
  return replace == true
      ? InstallJob(JobKind.backup, path: path, replace: true)
      : null;
}

/// Lets the user choose a backup and the library it goes to. Null when they
/// changed their mind; throws what is wrong, in words.
Future<(Game, InstallJob)?> askRestore(
  BuildContext context,
  List<Game> games, {
  PickFolder pick = _pickBackup,
  List<String> Function() libraries = steamLibraryRoots,
  Future<int?> Function(String path) free = freeBytes,
}) async {
  final path = await pick();
  if (path == null || !context.mounted) return null;
  final found = await GameBackup.find(Directory(path));
  if (!context.mounted) return null;
  if (found.isEmpty) {
    throw PlatformExceptionText(
      path.endsWith(partEnding)
          ? 'This backup was never finished.'
          : 'There is no backup in that folder.',
    );
  }
  final backup = found.length == 1
      ? found.first
      : await showDialog<GameBackup>(
          context: context,
          barrierColor: fade(C.scrim, .65),
          builder: (context) => PickerDialog(
            title: 'Restore a backup',
            description: 'Which game do you want back?',
            children: [
              for (final backup in found)
                PickerOption(
                  label: backup.name,
                  leading: SymbolIcon('storage',
                      size: 22, color: C.onSurfaceVariant),
                  trailing: CssText(
                    '${backup.date} · ${formatSizeBytes(backup.size)}',
                    style: gs(13, color: C.onSurfaceVariant),
                  ),
                  onTap: () => Navigator.pop(context, backup),
                ),
            ],
          ),
        );
  if (backup == null || !context.mounted) return null;
  final game = games
      .where((game) => game.store == 'Steam' && game.steamId == backup.appid)
      .firstOrNull;
  if (game == null) {
    throw PlatformExceptionText('${backup.name} is not in your Steam library.');
  }
  if (game.installed) {
    throw PlatformExceptionText('${backup.name} is installed already.');
  }
  final places = <(String, int?)>[
    for (final root in libraries()) (root, await free(root)),
  ];
  if (!context.mounted) return null;
  if (places.isEmpty) throw PlatformExceptionText('Steam was not found.');
  final library = await showDialog<String>(
    context: context,
    barrierColor: fade(C.scrim, .65),
    builder: (context) => PickerDialog(
      title: 'Restore ${backup.name}',
      description: 'It takes ${formatSizeBytes(backup.size)} on the disk. '
          'Steam then only downloads what changed since ${backup.date}.',
      children: [
        for (final (root, room) in places)
          PickerOption(
            label: root,
            leading:
                SymbolIcon('storage', size: 22, color: C.onSurfaceVariant),
            trailing: CssText(
              room == null
                  ? ''
                  : room < backup.size
                      ? 'Not enough space'
                      : '${formatSizeBytes(room)} free',
              style: gs(13,
                  color: room != null && room < backup.size
                      ? C.error
                      : C.onSurfaceVariant),
            ),
            onTap: room != null && room < backup.size
                ? () {}
                : () => Navigator.pop(context, root),
          ),
      ],
    ),
  );
  return library == null
      ? null
      : (
          game,
          InstallJob(JobKind.restore, path: library, from: backup.folder.path),
        );
}
