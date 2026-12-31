part of '../game_library.dart';

Future<LibraryLoad> loadGames({
  FutureOr<List<EpicEntry>> epic = const [],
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
  final steam = steamLibrary(
    owned,
    installed,
    await localSteamPlayed(),
    activeId: (await steamAccount())?.id,
    others: ownedSteamGames ? await otherSteamLibraries() : const [],
    family: ownedSteamGames ? await steamFamilyGamesCached() : const [],
  );
  return LibraryLoad(
    games: await notePlaytimes(
      _combine(base, steam, await epic, useSteamArtForEpic),
      account: (await steamAccount())?.id,
    ),
    steamError: steamError,
    steamCount: steam.length,
  );
}

Future<LibraryLoad?> refreshSteamGames({
  FutureOr<List<EpicEntry>> epic = const [],
  bool useSteamArtForEpic = true,
  bool ignoreTintcadeSystem = false,
  bool ownedSteamGames = true,
}) async {
  if (!ownedSteamGames || await steamAccount() == null) return null;
  final base = await _baseLibrary(
    ignoreTintcadeSystem: ignoreTintcadeSystem,
    steam: ownedSteamGames,
  );
  final installed = _installedMap(await installedSteamGames(refresh: true));
  final steam = steamLibrary(
    await steamGames(),
    installed,
    await localSteamPlayed(),
    activeId: (await steamAccount())?.id,
    others: await otherSteamLibraries(fresh: true),
    family: await steamFamilyGames(),
  );
  return LibraryLoad(
    games: await notePlaytimes(
      _combine(base, steam, await epic, useSteamArtForEpic),
      account: (await steamAccount())?.id,
      complete: true,
    ),
    steamError: '',
    steamCount: steam.length,
  );
}

