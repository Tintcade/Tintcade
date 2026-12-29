part of '../steam.dart';

typedef SteamLocalAccount = ({
  String id,
  String accountId,
  String login,
  String name,
  bool remembered,
});

/// Everyone who has signed in to this Steam, most recent first.
List<SteamLocalAccount> readSteamLocalAccounts(String root) {
  final Map<String, dynamic> users;
  try {
    users = _asMap(
      parseSteamVdf(
        File('$root/config/loginusers.vdf').readAsStringSync(),
      )['users'],
    );
  } on FileSystemException {
    return const [];
  }
  final found = <(int, SteamLocalAccount)>[];
  for (final entry in users.entries) {
    final accountId = steamAccountIdFromId64(entry.key);
    final values = {
      for (final value in _asMap(entry.value).entries)
        value.key.toLowerCase(): '${value.value}',
    };
    final login = _nonEmpty(values['accountname']);
    if (accountId == null || login == null) continue;
    found.add((
      int.tryParse(values['timestamp'] ?? '') ?? 0,
      (
        id: entry.key,
        accountId: accountId,
        login: login,
        name: _nonEmpty(values['personaname']) ?? login,
        remembered: values['rememberpassword'] == '1',
      ),
    ));
  }
  found.sort((a, b) => b.$1.compareTo(a.$1));
  return [for (final (_, account) in found) account];
}

File steamRegistryFile() =>
    File('${Platform.environment['HOME'] ?? '.'}/.steam/registry.vdf');

/// Makes Steam's next start sign in as [login], or ask who is playing when it
/// is null. This is the choice Steam's own account picker stores; the saved
/// sign-ins themselves are Steam's and stay untouched. Steam must be closed.
Future<void> writeSteamAutoLogin(
  String? login, {
  required String root,
  File? registry,
  DateTime? now,
}) async {
  final users = File('$root/config/loginusers.vdf');
  if (await users.exists()) {
    final stamp = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    final next = (await users.readAsString()).replaceAllMapped(
      // Names may hold braces, so quoted text is skipped as a whole.
      RegExp(r'"\d{17}"\s*\{(?:\s|"(?:[^"\\]|\\.)*")*\}'),
      (match) {
        final block = match[0]!;
        final name = RegExp(
          r'"AccountName"\s+"([^"]*)"',
          caseSensitive: false,
        ).firstMatch(block)?[1];
        final chosen =
            login != null && name?.toLowerCase() == login.toLowerCase();
        var out = block;
        void set(String key, String value) => out = out.replaceFirstMapped(
              RegExp('("$key"\\s+)"[^"]*"', caseSensitive: false),
              (match) => '${match[1]}"$value"',
            );
        set('AutoLogin', chosen ? '1' : '0');
        set('MostRecent', chosen ? '1' : '0');
        if (chosen) set('Timestamp', '$stamp');
        return out;
      },
    );
    await _replaceSteamFile(users, next);
  }

  final file = registry ?? steamRegistryFile();
  if (!await file.exists()) return;
  final text = await file.readAsString();
  final value = login ?? '';
  final line = RegExp(r'("AutoLoginUser"\s+)"[^"]*"', caseSensitive: false);
  final next = line.hasMatch(text)
      ? text.replaceFirstMapped(line, (match) => '${match[1]}"$value"')
      : text.replaceFirstMapped(
          RegExp(r'"Valve"\s*\{\s*"Steam"\s*\{', caseSensitive: false),
          (match) => '${match[0]}\n\t\t\t\t\t"AutoLoginUser"\t\t"$value"',
        );
  await _replaceSteamFile(file, next);
}

/// Never leaves a half-written file behind, and keeps one copy of the original.
Future<void> _replaceSteamFile(File file, String text) async {
  final backup = File('${file.path}.tintcade-backup');
  if (!await backup.exists()) await file.copy(backup.path);
  final temp = await file.copy('${file.path}.tintcade-new');
  await temp.writeAsString(text, flush: true);
  await temp.rename(file.path);
}

String _steamAvatar(String root, String id) {
  final file = File('$root/config/avatarcache/$id.png');
  return file.existsSync() ? file.uri.toString() : '';
}

/// The account Steam on this computer is signed in to.
Future<SteamAccount?> steamAccount() async {
  final root = await _currentSteamRoot();
  if (root == null) return null;
  final active = activeSteamLocalAccount(root);
  final id = active.id;
  if (id == null || active.login == null) return null;
  return SteamAccount(
    id: id,
    name: active.name ?? active.login!,
    avatar: _steamAvatar(root, id),
  );
}

Future<List<SteamAccount>> steamSavedAccounts() async {
  final root = await _currentSteamRoot();
  if (root == null) return const [];
  return [
    for (final account in readSteamLocalAccounts(root))
      SteamAccount(
        id: account.id,
        name: account.name,
        avatar: _steamAvatar(root, account.id),
      ),
  ];
}

/// Signs Steam in to another remembered account, or opens its login window
/// when [accountId] is null. A running Steam closes, and opens again unless
/// [reopen] is off because the caller is about to use it.
Future<void> switchSteamAccount(String? accountId, {bool reopen = true}) async {
  final config = await loadConfig();
  final root = await _currentSteamRoot();
  if (root == null) throw PlatformExceptionText('Steam was not found.');
  SteamLocalAccount? target;
  if (accountId != null) {
    target = readSteamLocalAccounts(root)
        .where((account) => account.id == accountId)
        .firstOrNull;
    if (target == null) {
      throw PlatformExceptionText('Steam no longer remembers that account.');
    }
  }
  final needsWindow = target == null || !target.remembered;
  final wasRunning = await steamClient.shutdown(root);
  await writeSteamAutoLogin(target?.login, root: root);
  if ((wasRunning && reopen) || needsWindow) {
    await steamClient.openWindow(
      source: config.startup.steamSource,
      silent: !needsWindow,
      login: needsWindow,
    );
  }
}

/// Makes sure Steam uses the account that owns a game before it is needed.
Future<void> useSteamAccount(SteamAccount owner) async {
  if ((await steamAccount())?.id == owner.id) return;
  final root = await _currentSteamRoot();
  final saved = root == null ? null : readSteamLocalAccounts(root)
      .where((account) => account.id == owner.id)
      .firstOrNull;
  await switchSteamAccount(owner.id, reopen: false);
  if (saved?.remembered != true) {
    throw PlatformExceptionText(
      'Log in as ${owner.name} in Steam, then try again.',
    );
  }
}

typedef SteamAccountLibrary = ({SteamAccount account, List<SteamGame> games});

/// What the other people on this Steam own, for showing and switching to.
Future<List<SteamAccountLibrary>> otherSteamLibraries({
  bool fresh = false,
}) async {
  final root = await _currentSteamRoot();
  if (root == null) return const [];
  final active = activeSteamLocalAccount(root).id;
  final libraries = <SteamAccountLibrary>[];
  for (final account in readSteamLocalAccounts(root)) {
    if (account.id == active) continue;
    final cache = _asideCache(steamCacheFile(), account.id);
    var games = await _cachedGames(cache, account.id);
    if (fresh || games.isEmpty) {
      games = await _readLibraryInBackground(root, account.accountId, games);
      try {
        await _storeGamesCache(cache, account.id, games);
      } catch (_) {}
    }
    libraries.add((
      account: SteamAccount(
        id: account.id,
        name: account.name,
        avatar: _steamAvatar(root, account.id),
      ),
      games: games,
    ));
  }
  return libraries;
}

/// Changes whenever Steam signs someone in or learns about new licences.
Future<String> steamFilesStamp() async {
  final root = await _currentSteamRoot();
  if (root == null) return '';
  String modified(String path) {
    final stat = FileStat.statSync('$root/$path');
    return stat.type == FileSystemEntityType.notFound
        ? '-'
        : '${stat.modified.millisecondsSinceEpoch}';
  }

  final active = activeSteamLocalAccount(root);
  final config = 'userdata/${active.accountId}/config/localconfig.vdf';
  return [
    active.id ?? '',
    // It changes all the time while Steam runs; only its arrival matters.
    File('$root/$config').existsSync(),
    modified('config/loginusers.vdf'),
    modified('appcache/packageinfo.vdf'),
    for (final account in readSteamLocalAccounts(root))
      modified('userdata/${account.accountId}/config/shortcuts.vdf'),
  ].join('|');
}
