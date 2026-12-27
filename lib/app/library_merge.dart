import '../game_library.dart';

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


List<Game> mergeFresh(List<Game> old, List<Game> fresh) {
  final byId = {for (final game in old) game.id: game};
  return [
    for (final game in fresh)
      if (byId[game.id] == null)
        game
      else
        game.copyWith(
          name: byId[game.id]!.name,
          favorite: byId[game.id]!.favorite,
          steamAppId: byId[game.id]!.steamAppId,
          installPath: byId[game.id]!.installPath,
          installed: byId[game.id]!.installed || game.installed,
          description: byId[game.id]!.description,
          genres: byId[game.id]!.genres,
          achievements: byId[game.id]!.achievements,
          achievementTotal: byId[game.id]!.achievementTotal,
          achievementSets: byId[game.id]!.achievementSets,
          achievementPriority: byId[game.id]!.achievementPriority,
          art: mergeArt(byId[game.id]!.art, game.art),
        ),
  ];
}
