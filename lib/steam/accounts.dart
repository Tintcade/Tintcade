part of '../steam.dart';

Future<_SteamSession?> _readSession(File path) async {
  try {
    final text = await path.readAsString();
    return _SteamSession.fromJson(jsonDecode(text));
  } on FileSystemException catch (e) {
    if (e.osError?.errorCode == 2) return null;
    throw PlatformExceptionText('Could not open steam.json: ${e.message}');
  } catch (e) {
    throw PlatformExceptionText('Could not read steam.json: $e');
  }
}

/// Aurelia's own session for one account, saved by an older Tintcade.
Future<Directory?> _savedSession(String accountId) async {
  if (accountId.isEmpty) return null;
  final dir = aureliaAccountDir(accountId);
  return await dir.exists() ? dir : null;
}

Future<List<SteamGame>> steamGamesCached() async {
  final account = await steamAccount();
  if (account == null) return [];
  await _selectCache(steamCacheFile(), account.id);
  final games = await _cachedGames(steamCacheFile(), account.id);
  // An account seen for the first time: without its games, everything
  // installed would look like someone else's.
  return games.isEmpty ? steamGames() : games;
}

/// The games of the account Steam is signed in to, read from Steam's files. The
/// running Steam is asked about those the files leave open.
Future<List<SteamGame>> steamGames({SteamAsk ask = SteamService.ask}) async {
  final root = await _currentSteamRoot();
  final id = root == null ? null : activeSteamLocalAccount(root).id;
  final accountId = id == null ? null : steamAccountIdFromId64(id);
  if (root == null || id == null || accountId == null) return [];
  await _selectCache(steamCacheFile(), id);
  final known = await _cachedGames(steamCacheFile(), id);
  final found = await _readLibraryInBackground(root, accountId, known);
  final lent = {
    for (final game in await steamFamilyGamesCached()) game.appid,
  };
  final asides = [
    for (final game in found.asides)
      if (!lent.contains(game.appid)) game,
  ];
  final more = await steamOwned(asides.map((game) => game.appid), ask: ask);
  final games = [
    ...found.games,
    for (final game in asides)
      if (more.contains(game.appid)) game,
  ];
  try {
    await _storeGamesCache(steamCacheFile(), id, games);
  } catch (_) {}
  return games;
}

/// Those of [appids] the signed-in user has. None when Steam is closed.
Future<Set<int>> steamOwned(
  Iterable<int> appids, {
  SteamAsk ask = SteamService.ask,
}) async {
  if (appids.isEmpty) return const {};
  try {
    final raw = await ask('owned ${appids.join(' ')}');
    return {for (final id in _asList(raw?['apps']) ?? const []) ?_asInt(id)};
  } catch (error) {
    logOverlay('owned games: ${error.runtimeType}');
    return const {};
  }
}

/// Puts a game that was just added into the library, before Steam's files
/// know about it.
Future<void> _rememberSteamGame(int appid, String title) async {
  final id = (await steamAccount())?.id;
  if (id == null) return;
  final games = await _cachedGames(steamCacheFile(), id);
  if (games.isEmpty || games.any((game) => game.appid == appid)) return;
  await _storeGamesCache(steamCacheFile(), id, [
    ...games,
    SteamGame(
      appid: appid,
      name: title,
      playtimeMinutes: 0,
      cover: coverUrl(appid),
      wide: wideUrl(appid),
    ),
  ]);
}

// Separate, so the isolate gets nothing but these values.
Future<_FoundGames> _readLibraryInBackground(
  String root,
  String accountId,
  List<SteamGame> known,
) =>
    Isolate.run(() => _ownedGames(_readLibraryFiles(root), accountId, known));

Future<List<List<SteamGame>>> _readLibrariesInBackground(
  String root,
  List<({String accountId, List<SteamGame> known})> accounts,
) =>
    Isolate.run(() {
      final files = _readLibraryFiles(root);
      return [
        for (final account in accounts)
          _ownedGames(files, account.accountId, account.known).games,
      ];
    });

const _mostIcons = 300;

Future<SteamDetails> steamGameDetails(int appid) async {
  final details = await _steamGameDetails(appid);
  if (details.achievements == null) {
    final local = await localSteamAchievements(appid);
    if (local != null) {
      details.achievementTotal = local.total;
      details.achievements = [local.unlocked!, local.total!];
      if (details.achievementItems?.isNotEmpty != true) {
        details.achievementItems = local.items;
      }
    }
  }
  // They are there without the internet too, once the game was looked at.
  unawaited(ArtCache.preloadAll([
    for (final item in details.achievementItems?.take(_mostIcons) ??
        const <GameAchievement>[])
      item.icon,
  ]));
  return details;
}

Future<SteamDetails> _steamGameDetails(int appid) async {
  final id = (await steamAccount())?.id ?? '';
  final fresh = await _cachedDetails(id, appid, detailsMaxAge);
  if (fresh != null) return fresh;

  final localLogo = localLibraryLogo(appid);
  final remoteLogo = localLogo == null ? fetchSteamcmdLogo(appid) : null;

  SteamDetails? details;
  final accountDir = await _savedSession(id);
  if (accountDir != null) {
    try {
      final infoBody = await _runAurelia(
        ['info', '$appid', '--extended'],
        configDir: accountDir,
      );
      String? achievementsBody;
      try {
        achievementsBody = await _runAurelia(
          ['achievements', '$appid'],
          configDir: accountDir,
        );
      } catch (_) {}
      details = parseAureliaDetails(appid, infoBody, achievementsBody);
    } catch (_) {
      final cached = await _cachedDetails(id, appid, null);
      if (cached != null) return cached;
    }
  }
  if (details == null) {
    try {
      details = await fetchStoreDetails(appid);
    } catch (_) {
      // Offline, for example. What was read before is better than nothing, and
      // what Steam itself knows is added in any case.
      unawaited(remoteLogo?.then((_) {}, onError: (_) {}));
      return await _cachedDetails(id, appid, null) ??
          SteamDetails(description: '', genres: [], logo: localLogo);
    }
  }
  if (details.logo == null || isPlainLogo(appid, details.logo!)) {
    final hashed = localLogo ?? await remoteLogo;
    if (hashed != null) details.logo = hashed;
  }
  try {
    await _storeDetailsCache(id, appid, details);
  } catch (_) {}
  return details;
}

/// Deletes every Steam sign-in Tintcade holds. Steam itself stays logged in.
Future<void> forgetSteamSignIn({Directory? dir}) async {
  for (final saved in [
    steamSessionFile(dir),
    steamAccountsFile(dir),
    aureliaRootDir(dir),
    if (dir == null) steamRequestsFile(),
  ]) {
    try {
      if (await saved.exists()) await saved.delete(recursive: true);
    } on FileSystemException catch (e) {
      throw PlatformExceptionText('Could not log out of Steam: ${e.message}');
    }
  }
}
