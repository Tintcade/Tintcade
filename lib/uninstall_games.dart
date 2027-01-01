import 'package:material_ui/material_ui.dart';

import 'css.dart';
import 'game_action.dart';
import 'game_library.dart';
import 'notifications.dart';
import 'platform.dart' show errorText;
import 'steam.dart';
import 'steam_ready.dart';

/// Removes several games one after the other, once the user agreed. [size] is
/// what they take in words. Returns those that are gone.
Future<List<Game>> uninstallGames(
  BuildContext context,
  List<Game> games, {
  String size = '',
  Future<bool> Function(Game game) uninstall = uninstallGame,
  Future<bool> Function() browserOff = steamBrowserOff,
  Future<bool> Function(BuildContext context, {SteamAccount? owner}) ready =
      readySteam,
}) async {
  final possible = <Game>[];
  for (final game in games) {
    if (isGameActive(game)) {
      notifications.notify(
        title: game.name,
        body: 'Close the game first.',
        icon: 'error',
      );
    } else if (uninstallMethod(game) != null &&
        uninstallMethod(game) != UninstallMethod.local) {
      possible.add(game);
    } else {
      notifications.notify(
        title: game.name,
        body: 'Uninstall it with the launcher it was installed with.',
        icon: 'error',
      );
    }
  }
  if (possible.isEmpty) return const [];
  final quiet = await browserOff();
  final asks = !quiet &&
      possible.any((game) => uninstallMethod(game) == UninstallMethod.steam);
  if (!context.mounted) return const [];
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      // The names of many games are longer than the window.
      scrollable: true,
      title: CssText(
        possible.length == 1
            ? 'Uninstall ${possible.first.name}?'
            : 'Uninstall ${possible.length} games?',
      ),
      content: CssText([
        if (possible.length > 1)
          '${possible.map((game) => game.name).join(', ')}.',
        if (size.isNotEmpty) 'This frees about $size.',
        'The game files will be deleted. Saves that are not in the cloud may be lost.',
        if (asks) 'Steam asks once more for each of its games.',
      ].join(' ')),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const CssText('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const CssText('Uninstall'),
        ),
      ],
    ),
  );
  if (confirmed != true) return const [];
  final gone = <Game>[];
  for (final game in possible) {
    try {
      if (quiet && uninstallMethod(game) == UninstallMethod.steam) {
        if (!context.mounted || !await ready(context, owner: game.steamOwner)) {
          break;
        }
      }
      if (await uninstall(game)) gone.add(game);
    } catch (error) {
      notifications.notify(
        title: game.name,
        body: errorText(error),
        icon: 'error',
      );
    }
  }
  if (gone.isNotEmpty) {
    notifications.notify(
      title: gone.length == 1 ? gone.first.name : '${gone.length} games',
      body: 'Uninstalled.',
      icon: 'delete',
    );
  }
  return gone;
}

Future<bool> removeGame(BuildContext context, Game game) async {
  final method = uninstallMethod(game);
  if (method == null) return false;
  void notify(String body, {String icon = 'delete'}) =>
      notifications.notify(title: game.name, body: body, icon: icon);
  if (isGameActive(game)) {
    notify('Close the game first.', icon: 'error');
    return false;
  }
  // Steam asks by itself, when it has a window to do so.
  if (method != UninstallMethod.steam || await steamBrowserOff()) {
    if (!context.mounted) return false;
    final local = method == UninstallMethod.local;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: CssText(
          local ? 'Remove ${game.name}?' : 'Uninstall ${game.name}?',
        ),
        content: CssText(
          local
              ? 'It will only disappear from Tintcade. The game files stay on your computer.'
              : 'The game files will be deleted. Saves that are not in the cloud may be lost.',
        ),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const CssText('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: CssText(local ? 'Remove' : 'Uninstall'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return false;
  } else {
    notify('Confirm in the Steam window that opens.');
  }
  try {
    if (method == UninstallMethod.steam && await steamBrowserOff()) {
      if (!context.mounted ||
          !await readySteam(context, owner: game.steamOwner)) {
        return false;
      }
    }
    if (await uninstallGame(game)) {
      notify(method == UninstallMethod.local
          ? 'Removed from Tintcade.'
          : 'Uninstalled.');
      return true;
    }
  } catch (error) {
    notify(errorText(error), icon: 'error');
  }
  return false;
}
