part of '../game_library.dart';

Game shortcutGame(SteamShortcut entry) {
  String? art(String slot) {
    final path = entry.art[slot];
    return path == null ? null : '${Uri.file(path)}';
  }

  return Game(
    // Steam's numbers for these are above those of its own games.
    id: -entry.appid,
    name: entry.name,
    store: 'Local',
    shortcut: entry,
    installPath: entry.folder,
    installed: true,
    favorite: false,
    art: GameArt(
      cover: art('cover'),
      wide: art('wide'),
      background: art('background'),
      logo: art('logo'),
      icon: art('icon'),
    ),
    description: '',
    genres: [],
    lastPlayed: formatLastPlayed(entry.lastPlayedAt),
    lastPlayedAt: entry.lastPlayedAt,
  );
}

Game steamGame(
  SteamGame entry, {
  InstalledSteamGame? installed,
  SteamPlayed? played,
  SteamAccount? owner,
  bool family = false,
}) {
  final installPath = installed?.installPath ?? entry.installPath;
  return Game(
    id: -entry.appid,
    name: entry.name,
    store: 'Steam',
    steamAppId: entry.appid,
    steamOwner: owner,
    family: family,
    outdated: installed?.outdated ?? false,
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
    playtime: formatPlaytime(
      entry.playtimeMinutes > 0 ? entry.playtimeMinutes : played?.minutes ?? 0,
    ),
    lastPlayed: formatLastPlayed(entry.lastPlayedAt ?? played?.lastPlayedAt),
    lastPlayedAt: entry.lastPlayedAt ?? played?.lastPlayedAt ?? 0,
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

