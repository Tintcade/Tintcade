import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'collection_actions.dart';
import 'cover_actions.dart';
import 'game_action.dart';
import 'game_detail/achievement_sets.dart' show SaveGame;
import 'game_library.dart';
import 'interests.dart';
import 'notifications.dart';
import 'open_files.dart';
import 'pages/dialogs/shortcut_dialog.dart';
import 'pages/other_computers.dart';
import 'platform.dart' show errorText;
import 'shelves.dart';
import 'tokens.dart';
import 'widgets.dart';

Future<void> toggleHidden(Game game) =>
    hideGames([game], !shelves.isHidden(game));

Future<void> hideGames(List<Game> games, bool hidden) async {
  if (games.isEmpty) return;
  final title = games.length == 1 ? games[0].name : '${games.length} games';
  try {
    await shelves.hide(games, hidden);
  } catch (_) {
    notifications.notify(
      title: title,
      body: 'Could not save it.',
      icon: 'error',
    );
    return;
  }
  notifications.notify(
    title: title,
    body: hidden
        ? 'Hidden. The Hidden filter of your library still shows it.'
        : 'Back in your library.',
    icon: hidden ? 'visibility_off' : 'visibility',
  );
}

Future<void> togglePrivate(Game game, bool private) async {
  try {
    await privateGames.set(game.steamId!, private);
    notifications.notify(
      title: game.name,
      body: private
          ? 'Nobody on Steam sees that you have or play it.'
          : 'Others on Steam can see it again.',
      icon: private ? 'lock' : 'visibility',
    );
  } catch (error) {
    notifications.notify(
      title: game.name,
      body: errorText(error),
      icon: 'error',
    );
  }
}

Future<void> openGameFolder(Game game) async {
  String problem;
  try {
    problem = await showGameFolder(game);
  } catch (error) {
    problem = errorText(error);
  }
  if (problem.isEmpty) return;
  notifications.notify(title: game.name, body: problem, icon: 'error');
}

/// What a right click on a game offers, in the collection [from] when it is
/// shown there. [context] has to outlive the menu.
Future<void> showGameMenu(
  BuildContext context,
  Offset at,
  Game game, {
  required VoidCallback onOpen,
  required ValueChanged<Game> onInstall,
  required ValueChanged<Game> onUpdate,
  required ValueChanged<Game> onFavorite,
  String? from,
  VoidCallback? onSelect,
  VoidCallback? onArt,
  SaveGame? save,
}) =>
    showPopMenu(context, at, [
      if (!game.installed)
        ('download', 'Install', () => onInstall(game))
      else if (!isGameActive(game))
        ('play_arrow', 'Play', () => unawaited(playGame(context, game))),
      if (game.installed && game.outdated)
        ('refresh', 'Update', () => onUpdate(game)),
      ('widgets', 'Open', onOpen),
      (
        'favorite',
        shelves.isFavorite(game) ? 'Remove from favorites' : 'Add to favorites',
        () => onFavorite(game),
      ),
      (
        'add',
        'Add to…',
        () => unawaited(showAddMenu(context, at, [game])),
      ),
      if (from != null && shelves.contains(from, game))
        (
          'close',
          'Remove from $from',
          () => unawaited(
                changeShelves(() => shelves.put(from, game, false)),
              ),
        ),
      if (onSelect != null) ('check_circle', 'Select', onSelect),
      if (onArt != null) ('image', 'Change art…', onArt),
      if (save != null) ...coverEntries(game, save),
      (
        shelves.isHidden(game) ? 'visibility' : 'visibility_off',
        shelves.isHidden(game) ? 'Unhide' : 'Hide',
        () => unawaited(toggleHidden(game)),
      ),
      if (game.store == 'Steam')
        if (privateGames.has(game.steamId) case final private?)
          (
            private ? 'visibility' : 'lock',
            private ? 'Show to others on Steam' : 'Keep private on Steam',
            () => unawaited(togglePrivate(game, !private)),
          ),
      if ((game.store, game.steamId) case ('Steam', final appid?))
        (
          'computer',
          'Install on another computer…',
          () => unawaited(showDialog<void>(
                context: context,
                barrierColor: fade(C.scrim, 0.65),
                builder: (context) =>
                    InstallElsewhereDialog(appid: appid, title: game.name),
              )),
        ),
      if (game.installed)
        (
          'open_in_new',
          'Create a shortcut…',
          () => unawaited(showShortcutDialog(context, game)),
        ),
      if (game.installed &&
          (game.installPath ?? game.epic?.installPath ?? '').isNotEmpty)
        ('folder_open', 'Open folder', () => unawaited(openGameFolder(game))),
      if (protonFilesOf(game) case final files?)
        (
          'folder_open',
          'Open saves and settings',
          () => unawaited(showInFiles(files)),
        ),
    ]);

/// Changes the cover alone.
List<(String, String, VoidCallback)> coverEntries(Game game, SaveGame save) => [
      (
        'folder_open',
        'Cover from a picture…',
        () => unawaited(pickCover(game, save)),
      ),
      if (storeCover(game) case final cover?)
        (
          'refresh',
          'Cover of the store',
          () => unawaited(setCover(game, save, cover)),
        ),
    ];

/// The same for several games at once.
Future<void> showGamesMenu(
  BuildContext context,
  Offset at,
  List<Game> games, {
  required void Function(List<Game> games) onUpdate,
  required void Function(List<Game> games, bool on) onFavorite,
  String? from,
}) {
  final old = [
    for (final game in games)
      if (game.installed && game.outdated) game,
  ];
  final liked = games.every(shelves.isFavorite);
  final hidden = games.every(shelves.isHidden);
  return showPopMenu(context, at, [
    if (old.isNotEmpty) ('refresh', 'Update ${old.length}', () => onUpdate(old)),
    (
      'favorite',
      liked ? 'Remove from favorites' : 'Add to favorites',
      () => onFavorite(games, !liked),
    ),
    ('add', 'Add to…', () => unawaited(showAddMenu(context, at, games))),
    if (from != null)
      (
        'close',
        'Remove from $from',
        () => unawaited(
              changeShelves(() => shelves.putAll(from, games, false)),
            ),
      ),
    (
      hidden ? 'visibility' : 'visibility_off',
      hidden ? 'Unhide' : 'Hide',
      () => unawaited(hideGames(games, !hidden)),
    ),
  ]);
}
