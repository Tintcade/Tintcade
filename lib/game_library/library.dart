part of '../game_library.dart';

Future<LibraryLoad> loadGames({
  List<EpicEntry> epic = const [],
  bool useSteamArtForEpic = true,
  bool ignoreTintcadeSystem = false,
}) async {
  final base = await _baseLibrary(ignoreTintcadeSystem: ignoreTintcadeSystem);
  final installed = _installedMap(await installedSteamGames(
    refresh: ignoreTintcadeSystem,
  ));
  var owned = <SteamGame>[];
  var steamError = '';
  try {
    final account = await steamAccount();
    if (account != null) owned = await steamGamesCached();
  } catch (e) {
    steamError = errorText(e);
  }
  final steam = _steamLibrary(owned, installed);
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
}) async {
  final account = await steamAccount();
  if (account == null) return null;
  final base = await _baseLibrary(ignoreTintcadeSystem: ignoreTintcadeSystem);
  final installed = _installedMap(await installedSteamGames(
    refresh: ignoreTintcadeSystem,
  ));
  final steam = _steamLibrary(await steamGames(), installed);
  return LibraryLoad(
    games: _combine(base, steam, epic, useSteamArtForEpic),
    steamError: '',
    steamCount: steam.length,
  );
}

