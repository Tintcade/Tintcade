part of '../game_library.dart';

Game steamGame(SteamGame entry, {InstalledSteamGame? installed}) {
  final installPath = installed?.installPath ?? entry.installPath;
  return Game(
    id: -entry.appid,
    name: entry.name,
    store: 'Steam',
    steamAppId: entry.appid,
    installPath: installPath,
    installed: installed != null || entry.installed,
    favorite: false,
    art: GameArt(
      cover: entry.cover,
      wide: entry.wide,
      icon: entry.icon,
    ),
    description: '',
    genres: [],
    playtime: formatPlaytime(entry.playtimeMinutes),
    lastPlayed: formatLastPlayed(entry.lastPlayedAt),
    size: installed?.sizeBytes == null
        ? null
        : formatSizeBytes(installed!.sizeBytes!),
  );
}

Future<SteamDetailsUpdate> loadSteamDetails(Game game) async {
  return loadSteamDetailsForApp(-game.id);
}

Future<SteamDetailsUpdate> loadSteamDetailsForApp(int appid) async {
  final details = await steamGameDetails(appid);
  final art = GameArt();
  if (details.background != null) art.background = details.background;
  if (details.logo != null) art.logo = details.logo;
  return SteamDetailsUpdate(
    description: details.description,
    genres: details.genres,
    art: art,
    achievementTotal:
        (details.achievementTotal != null && details.achievementTotal! > 0)
            ? details.achievementTotal
            : null,
    achievements: details.achievements,
    achievementItems: details.achievementItems,
  );
}

