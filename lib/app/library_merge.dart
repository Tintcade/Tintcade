import '../game_library.dart';
import '../plugins/games.dart' show pluginGame;

List<String> _collectArt(
  List<Game> games,
  List<String?> Function(GameArt art) pick,
) {
  final urls = <String>[];
  for (final game in games) {
    for (final url in pick(game.art)) {
      if (url != null && url.isNotEmpty && !url.startsWith('data:')) {
        urls.add(url);
      }
    }
  }
  return urls;
}

List<String> artUrls(List<Game> games) => _collectArt(
      games,
      (art) => [art.wide, art.cover, art.icon],
    );

/// Games the user adds and removes in Tintcade, which the old list always has right.
bool _ownGame(Game game) => game.store == 'Local' && game.shortcut == null;

/// Puts what was just read into the library without undoing what happened to it
/// in the meantime.
List<Game> mergeFresh(List<Game> old, List<Game> fresh) {
  final byId = {for (final game in old) game.id: game};
  return [
    ...old.where(_ownGame),
    for (final game in fresh)
      if (!_ownGame(game))
        if (byId[game.id] case final before?)
          game.copyWith(
            name: before.name,
            favorite: before.favorite,
            steamAppId: before.steamAppId,
            // Steam's own files were read again. Epic's were not.
            installPath: game.store == 'Steam' || pluginGame(game) != null
                ? null
                : before.installPath,
            epic: before.epic,
            installed: game.store == 'Steam'
                ? game.installed || before.epic?.installPath != null
                : pluginGame(game) != null
                    ? game.installed
                    : before.installed,
            outdated: game.store == 'Steam' ? null : before.outdated,
            description: before.description,
            genres: before.genres,
            achievements: before.achievements,
            achievementTotal: before.achievementTotal,
            achievementSets: before.achievementSets,
            achievementPriority: before.achievementPriority,
            art: mergeArt(before.art, game.art),
          )
        else
          game,
  ];
}
