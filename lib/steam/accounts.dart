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

Future<void> _writeSession(File path, _SteamSession session) async {
  await path.parent.create(recursive: true);
  final json = const JsonEncoder.withIndent('  ').convert(session.toJson());
  await path.writeAsString('$json\n');
  if (!Platform.isWindows) {
    try {
      await Process.run('chmod', ['600', path.path]);
    } catch (_) {}
  }
}

Future<List<_SteamSession>> _readAccounts(File path) async {
  try {
    final raw = jsonDecode(await path.readAsString());
    final list = _asList(_asMap(raw)['accounts']) ?? const [];
    final accounts = <_SteamSession>[];
    for (final item in list) {
      final session = _SteamSession.fromJson(item);
      if (session.id.isNotEmpty) {
        accounts.add(session);
      }
    }
    return accounts;
  } catch (_) {
    return [];
  }
}

Future<void> _writeAccounts(File path, List<_SteamSession> accounts) async {
  try {
    await path.parent.create(recursive: true);
    final json = const JsonEncoder.withIndent('  ').convert({
      'accounts': [for (final account in accounts) account.toJson()],
    });
    final temp = File('${path.path}.tmp');
    await temp.writeAsString('$json\n');
    await temp.rename(path.path);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', path.path]);
      } catch (_) {}
    }
  } catch (_) {}
}

Future<void> _rememberAccount(_SteamSession session, {Directory? dir}) async {
  if (session.id.isEmpty) return;
  final path = steamAccountsFile(dir);
  final saved = await _readAccounts(path);
  final next = [
    for (final item in saved)
      if (item.id != session.id) item,
    session,
  ];
  await _writeAccounts(path, next);
}

Future<SteamAccount?> steamAccount() async {
  final path = steamSessionFile();
  var session = await _readSession(path);
  if (session == null || session.id.isEmpty) return null;
  if (!await aureliaAccountDir(session.id).exists()) return null;
  return session.account();
}

Future<List<SteamAccount>> steamSavedAccounts({Directory? dir}) async {
  final byId = <String, _SteamSession>{};
  for (final session in await _readAccounts(steamAccountsFile(dir))) {
    byId[session.id] = session;
  }
  try {
    final active = await _readSession(steamSessionFile(dir));
    if (active != null && active.id.isNotEmpty) {
      byId[active.id] = active;
    }
  } catch (_) {}
  final accounts = [for (final session in byId.values) session.account()];
  // Hide old web-login accounts once Aurelia profiles exist.
  if (await aureliaRootDir(dir).exists()) {
    final saved = <SteamAccount>[];
    for (final account in accounts) {
      if (await aureliaAccountDir(account.id, dir).exists()) saved.add(account);
    }
    return saved;
  }
  return accounts;
}

Future<SteamAccount> switchSteamAccount(String accountId, {Directory? dir}) async {
  final saved = await _readAccounts(steamAccountsFile(dir));
  _SteamSession? target;
  for (final session in saved) {
    if (session.id == accountId) {
      target = session;
      break;
    }
  }
  if (target == null ||
      (await aureliaRootDir(dir).exists() &&
          !await aureliaAccountDir(accountId, dir).exists())) {
    throw PlatformExceptionText('That Steam account is no longer saved.');
  }
  await _writeSession(steamSessionFile(dir), target);
  return target.account();
}

Future<List<SteamGame>> steamGamesCached() async {
  final session = await _readSession(steamSessionFile());
  if (session == null ||
      session.id.isEmpty ||
      !await aureliaAccountDir(session.id).exists()) {
    return [];
  }
  return _cachedGames(steamCacheFile(), session.id);
}

Future<List<SteamGame>> steamGames() async {
  final session = await _readSession(steamSessionFile());
  if (session == null ||
      session.id.isEmpty ||
      !await aureliaAccountDir(session.id).exists()) {
    throw PlatformExceptionText('Log in to Steam first.');
  }
  final accountDir = aureliaAccountDir(session.id);
  final body = await _runAurelia(['list'], configDir: accountDir);
  final games = parseAureliaList(body);
  try {
    await _storeGamesCache(steamCacheFile(), session.id, games);
  } catch (_) {}
  return games;
}

Future<SteamDetails> steamGameDetails(int appid) async {
  final session = await _readSession(steamSessionFile()) ?? _SteamSession();
  final cacheFile = steamCacheFile();
  final fresh = await _cachedDetails(cacheFile, session.id, appid, detailsMaxAge);
  if (fresh != null) return fresh;

  final localLogo = localLibraryLogo(appid);
  Future<String?>? remoteLogo;
  if (localLogo == null) {
    remoteLogo = fetchSteamcmdLogo(appid);
  }

  final hasAurelia =
      session.id.isNotEmpty && await aureliaAccountDir(session.id).exists();
  SteamDetails details;
  if (hasAurelia) {
    try {
      final accountDir = aureliaAccountDir(session.id);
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
      final cached = await _cachedDetails(cacheFile, session.id, appid, null);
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
    await _storeDetailsCache(cacheFile, session.id, appid, details);
  } catch (_) {}
  return details;
}

Future<void> steamLogout({Directory? dir}) async {
  _SteamSession? active;
  try {
    active = await _readSession(steamSessionFile(dir));
  } catch (_) {}
  try {
    await steamSessionFile(dir).delete();
  } on FileSystemException catch (e) {
    if (e.osError?.errorCode != 2) {
      throw PlatformExceptionText('Could not log out of Steam: ${e.message}');
    }
  }
  try {
    await steamCacheFile(dir).delete();
  } catch (_) {}
  if (active != null && active.id.isNotEmpty) {
    try {
      final accountDir = aureliaAccountDir(active.id, dir);
      if (await accountDir.exists()) await accountDir.delete(recursive: true);
    } catch (_) {}
    final path = steamAccountsFile(dir);
    final saved = await _readAccounts(path);
    final next = [
      for (final session in saved)
        if (session.id != active.id) session,
    ];
    if (next.length != saved.length) await _writeAccounts(path, next);
  }
}
