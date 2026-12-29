part of '../game_library.dart';

Future<LibraryLoad> loadGames({
  List<EpicEntry> epic = const [],
  bool useSteamArtForEpic = true,
  bool ignoreTintcadeSystem = false,
  bool ownedSteamGames = true,
}) async {
  final base = await _baseLibrary(
    ignoreTintcadeSystem: ignoreTintcadeSystem,
    steam: ownedSteamGames,
  );
  final installed = _installedMap(await installedSteamGames(
    refresh: ignoreTintcadeSystem,
  ));
  var owned = <SteamGame>[];
  var steamError = '';
  try {
    if (ownedSteamGames) owned = await steamGamesCached();
  } catch (e) {
    steamError = errorText(e);
  }
  final steam = _steamLibrary(
    owned,
    installed,
    await localSteamPlayed(),
    activeId: (await steamAccount())?.id,
    others: ownedSteamGames ? await otherSteamLibraries() : const [],
  );
  return LibraryLoad(
    games: _combine(base, steam, epic, useSteamArtForEpic),
    steamError: steamError,
    steamCount: steam.length,
  );
}

Future<LibraryLoad?> refreshSteamGames({
  List<EpicEntry> epic = const [],
  bool useSteamArtForEpic = true,
  bool ignoreTintcadeSystem = false,
  bool ownedSteamGames = true,
}) async {
  if (!ownedSteamGames || await steamAccount() == null) return null;
  final base = await _baseLibrary(
    ignoreTintcadeSystem: ignoreTintcadeSystem,
    steam: ownedSteamGames,
  );
  final installed = _installedMap(await installedSteamGames(
    refresh: ignoreTintcadeSystem,
  ));
  final steam = _steamLibrary(
    await steamGames(),
    installed,
    await localSteamPlayed(),
    activeId: (await steamAccount())?.id,
    others: await otherSteamLibraries(fresh: true),
  );
  return LibraryLoad(
    games: _combine(base, steam, epic, useSteamArtForEpic),
    steamError: '',
    steamCount: steam.length,
  );
}

