part of '../game_library.dart';

class _BaseLibrary {
  _BaseLibrary(this.local, this.shortcuts, this.saved, this.plugins);
  final List<Game> local;
  final List<Game> shortcuts;
  final List<SavedGame> saved;
  final List<Game> plugins;
}

Future<_BaseLibrary> _baseLibrary({
  bool ignoreTintcadeSystem = false,
  bool steam = true,
}) async {
  await _moveOutAllArt();
  final localEntries =
      ignoreTintcadeSystem ? <LocalEntry>[] : await loadLocalGames();
  final saved = await loadSaved();
  return _BaseLibrary(
    [for (final entry in localEntries) localGame(entry)],
    [
      if (steam)
        for (final entry in await steamShortcuts())
          // Also added to Tintcade itself.
          if (!localEntries.any((game) => game.executable == entry.target))
            shortcutGame(entry),
    ],
    saved,
    await pluginGames(),
  );
}

Map<int, InstalledSteamGame> _installedMap(List<InstalledSteamGame> list) =>
    {for (final game in list) game.appid: game};

List<Game> steamLibrary(
  List<SteamGame> owned,
  Map<int, InstalledSteamGame> installed,
  Map<int, SteamPlayed> played, {
  String? activeId,
  List<SteamAccountLibrary> others = const [],
  List<SteamGame> family = const [],
}) {
  final games = <Game>[];
  final seen = <int>{};
  for (final entry in owned) {
    seen.add(entry.appid);
    games.add(steamGame(
      entry,
      installed: installed[entry.appid],
      played: played[entry.appid],
    ));
  }
  for (final entry in family) {
    if (!seen.add(entry.appid)) continue;
    games.add(steamGame(
      entry,
      installed: installed[entry.appid],
      played: played[entry.appid],
      family: true,
    ));
  }
  for (final entry in installed.values) {
    if (!seen.add(entry.appid)) continue;
    games.add(Game(
      id: -entry.appid,
      steamOwner: entry.owner == activeId && activeId != null
          ? null
          : steamOwnerOf(entry, others),
      name: entry.name,
      store: 'Steam',
      steamAppId: entry.appid,
      installPath: entry.installPath,
      installed: true,
      outdated: entry.outdated,
      favorite: false,
      art: steamStoreArt(entry.appid),
      description: '',
      genres: [],
      playtime: formatPlaytime(played[entry.appid]?.minutes ?? 0),
      lastPlayed: formatLastPlayed(played[entry.appid]?.lastPlayedAt),
      lastPlayedAt: played[entry.appid]?.lastPlayedAt ?? 0,
      size: entry.sizeBytes == null
          ? null
          : formatSizeBytes(entry.sizeBytes!),
    ));
  }
  for (final (:account, games: library) in others) {
    for (final entry in library) {
      if (seen.add(entry.appid)) games.add(steamGame(entry, owner: account));
    }
  }
  return games;
}

/// Whose game this is when the account Steam uses has no record of it.
SteamAccount? steamOwnerOf(
  InstalledSteamGame game,
  List<SteamAccountLibrary> others,
) {
  for (final other in others) {
    if (other.account.id == game.owner) return other.account;
  }
  for (final other in others) {
    if (other.games.any((entry) => entry.appid == game.appid)) {
      return other.account;
    }
  }
  return null;
}

String _titleKey(String title) => steamTitleKey(title);

GameArt steamStoreArt(int appid, {String? logo, String? icon}) => GameArt(
      cover: coverUrl(appid),
      wide: wideUrl(appid),
      background: heroUrl(appid),
      logo: logo,
      icon: icon,
    );

List<Game> combineStores(
  List<Game> steam,
  List<EpicEntry> epic, {
  bool useSteamArtForEpic = true,
}) {
  final games = [...steam];
  final candidates = <String, List<int>>{};
  for (var i = 0; i < steam.length; i++) {
    candidates.putIfAbsent(_titleKey(steam[i].name), () => []).add(i);
  }
  final counts = <String, int>{};
  for (final entry in epic) {
    counts.update(_titleKey(entry.title), (n) => n + 1, ifAbsent: () => 1);
  }
  for (final entry in epic) {
    final epicArt = GameArt(
      cover: entry.cover,
      wide: entry.wide,
      background: entry.background ?? entry.wide,
      logo: entry.logo,
    );
    final key = _titleKey(entry.title);
    final match = candidates[key];
    if (key.isNotEmpty && match?.length == 1 && counts[key] == 1) {
      final i = match!.single;
      games[i] = games[i].copyWith(
        epic: entry,
        outdated: games[i].outdated || entry.outdated,
        art: useSteamArtForEpic
            ? games[i].art
            : mergeArt(epicArt, games[i].art),
      );
    } else {
      final cached = useSteamArtForEpic
          ? cachedSteamStoreMatch(entry.title)
          : null;
      final steamAppId = cached != null && cached > 0 ? cached : null;
      games.add(Game(
        id: entry.id,
        name: entry.title,
        store: 'Epic',
        epic: entry,
        steamAppId: steamAppId,
        installed: entry.installPath != null,
        outdated: entry.outdated,
        favorite: false,
        art: steamAppId != null
            ? steamStoreArt(steamAppId, logo: entry.logo)
            : epicArt,
        description: entry.description,
        genres: [],
      ));
    }
  }
  return games;
}

GameArt _cleanSavedArt(
  GameArt saved,
  EpicEntry? epic,
  bool preferSteam,
) {
  if (!preferSteam || epic == null) return saved;
  final epicBackground = saved.background == epic.background ||
      saved.background == epic.wide;
  final epicLogo = epic.logo != null && saved.logo == epic.logo;
  if (!epicBackground && !epicLogo) return saved;
  return GameArt(
    cover: saved.cover,
    wide: saved.wide,
    icon: saved.icon,
    background: epicBackground ? null : saved.background,
    logo: epicLogo ? null : saved.logo,
  );
}

List<Game> _combine(
  _BaseLibrary base,
  List<Game> steam,
  List<EpicEntry> epic,
  bool useSteamArtForEpic,
) {
  final saved = {for (final item in base.saved) item.id: item};
  return [
    ...base.local,
    for (final game in [
      ...base.shortcuts,
      ...base.plugins,
      ...combineStores(steam, epic, useSteamArtForEpic: useSteamArtForEpic),
    ])
      if ((saved[game.id] ?? saved[game.epic?.id]) case final record?)
        game.copyWith(
          name: record.name,
          favorite: record.favorite,
          art: mergeArt(
            _cleanSavedArt(
              record.art,
              game.epic,
              useSteamArtForEpic &&
                  (game.store == 'Steam' || game.steamAppId != null),
            ),
            game.art,
          ),
          achievementPriority: record.achievementPriority,
        )
      else
        game,
  ];
}

