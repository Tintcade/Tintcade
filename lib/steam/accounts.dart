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
      if (session.id.isNotEmpty && session.accessToken.isNotEmpty) {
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
  if (session.id.isEmpty || session.accessToken.isEmpty) return;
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
  if (session == null) return null;
  if (session.accessToken.isEmpty ||
      session.webCookie.isEmpty ||
      (session.avatar.isNotEmpty &&
          session.name.isNotEmpty &&
          !session.name.startsWith('Steam user'))) {
  } else {
    final profile = await fetchProfileXml(session.id, session.webCookie);
    if (profile != null) {
      session.name = profile.$1;
      session.avatar = profile.$2;
      await _writeSession(path, session);
      await _rememberAccount(session);
    }
  }
  if (session.id.isNotEmpty && session.accessToken.isNotEmpty) {
    return session.account();
  }
  return null;
}

Future<List<SteamAccount>> steamSavedAccounts({Directory? dir}) async {
  final byId = <String, _SteamSession>{};
  for (final session in await _readAccounts(steamAccountsFile(dir))) {
    byId[session.id] = session;
  }
  try {
    final active = await _readSession(steamSessionFile(dir));
    if (active != null &&
        active.id.isNotEmpty &&
        active.accessToken.isNotEmpty) {
      byId[active.id] = active;
    }
  } catch (_) {}
  return [for (final session in byId.values) session.account()];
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
  if (target == null) {
    throw PlatformExceptionText('That Steam account is no longer saved.');
  }
  await _writeSession(steamSessionFile(dir), target);
  return target.account();
}

Future<SteamAccount> steamLogin() async {
  final cookie = await steamLoginCookie();
  final creds = steamCredentials(cookie);
  if (creds == null) {
    throw PlatformExceptionText('Steam did not return a login token. Try again.');
  }
  final (id, accessToken) = creds;
  final profile = await fetchProfileXml(id, cookie);
  final name = profile?.$1 ?? fallbackName(id);
  final avatar = profile?.$2 ?? '';
  final session = _SteamSession(
    id: id,
    name: name,
    avatar: avatar,
    accessToken: accessToken,
    webCookie: cookie,
  );
  await _writeSession(steamSessionFile(), session);
  await _rememberAccount(session);
  return session.account();
}

Future<List<SteamGame>> steamGamesCached() async {
  final session = await _readSession(steamSessionFile());
  if (session == null || session.id.isEmpty) return [];
  return _cachedGames(steamCacheFile(), session.id);
}

Future<List<SteamGame>> steamGames() async {
  final session = await _readSession(steamSessionFile());
  if (session == null) {
    throw PlatformExceptionText('Log in to Steam first.');
  }
  if (session.id.isEmpty || session.accessToken.isEmpty) {
    throw PlatformExceptionText('Log in to Steam first.');
  }
  final cacheFile = steamCacheFile();
  final familyFuture = fetchFamilyGames(session.accessToken, session.id);
  final owned = await fetchOwnedGames(session.accessToken, session.id);
  final client = await fetchClientApps(session.accessToken);
  final family = await familyFuture;
  var games = owned;
  if (client != null) games = mergeSteamGames(games, client);
  if (family != null) games = mergeSteamGames(games, family);
  try {
    await _storeGamesCache(cacheFile, session.id, games);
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

  SteamDetails details;
  try {
    details = await fetchStoreDetails(appid);
  } catch (e) {
    final cached = await _cachedDetails(cacheFile, session.id, appid, null);
    if (cached != null) return cached;
    rethrow;
  }
  if (details.logo == null || isPlainLogo(appid, details.logo!)) {
    final hashed = localLogo ?? (remoteLogo == null ? null : await remoteLogo);
    if (hashed != null) details.logo = hashed;
  }
  if (details.achievementTotal != null) {
    final data = await fetchSteamAchievements(
      appid,
      session.id,
      session.webCookie,
    );
    if (data != null) {
      final total = data.total ?? details.achievementTotal!;
      if (total > 0) details.achievementTotal = total;
      if (data.items.isNotEmpty) details.achievementItems = data.items;
      if (data.unlocked != null) {
        final count = data.unlocked! < total ? data.unlocked! : total;
        details.achievements = [count, total];
      }
    }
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
    final path = steamAccountsFile(dir);
    final saved = await _readAccounts(path);
    final next = [
      for (final session in saved)
        if (session.id != active.id) session,
    ];
    if (next.length != saved.length) await _writeAccounts(path, next);
  }
}
