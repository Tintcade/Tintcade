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

/// The games of the account Steam is signed in to, read from Steam's files.
Future<List<SteamGame>> steamGames() async {
  final root = await _currentSteamRoot();
  final id = root == null ? null : activeSteamLocalAccount(root).id;
  final accountId = id == null ? null : steamAccountIdFromId64(id);
  if (root == null || id == null || accountId == null) return [];
  await _selectCache(steamCacheFile(), id);
  final known = await _cachedGames(steamCacheFile(), id);
  final games = await _readLibraryInBackground(root, accountId, known);
  try {
    await _storeGamesCache(steamCacheFile(), id, games);
  } catch (_) {}
  return games;
}

// Separate, so the isolate gets nothing but these three values.
Future<List<SteamGame>> _readLibraryInBackground(
  String root,
  String accountId,
  List<SteamGame> known,
) =>
    Isolate.run(() => readSteamLocalLibrary(root, accountId, known: known));

Future<SteamDetails> steamGameDetails(int appid) async {
  final details = await _steamGameDetails(appid);
  if (details.achievements != null) return details;
  final local = await localSteamAchievements(appid);
  if (local != null) {
    details.achievementTotal = local.total;
    details.achievements = [local.unlocked!, local.total!];
    if (details.achievementItems?.isNotEmpty != true) {
      details.achievementItems = local.items;
    }
  }
  return details;
}

Future<SteamDetails> _steamGameDetails(int appid) async {
  final id = (await steamAccount())?.id ?? '';
  final cacheFile = steamCacheFile();
  if (id.isNotEmpty) await _selectCache(cacheFile, id);
  final fresh = await _cachedDetails(cacheFile, id, appid, detailsMaxAge);
  if (fresh != null) return fresh;

  final localLogo = localLibraryLogo(appid);
  Future<String?>? remoteLogo;
  if (localLogo == null) {
    remoteLogo = fetchSteamcmdLogo(appid);
  }

  final accountDir = await _savedSession(id);
  SteamDetails details;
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
    } catch (error) {
      final cached = await _cachedDetails(cacheFile, id, appid, null);
      if (cached != null) return cached;
      details = await fetchStoreDetails(appid);
    }
  } else {
    details = await fetchStoreDetails(appid);
  }
  if (details.logo == null || isPlainLogo(appid, details.logo!)) {
    final hashed = localLogo ?? (remoteLogo == null ? null : await remoteLogo);
    if (hashed != null) details.logo = hashed;
  }
  try {
    await _storeDetailsCache(cacheFile, id, appid, details);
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
