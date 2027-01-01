part of '../steam.dart';

typedef SteamLocalAccount = ({
  String id,
  String accountId,
  String login,
  String name,
  bool remembered,
});

/// Everyone who has signed in to this Steam, most recent first.
({String path, DateTime at, List<SteamLocalAccount> accounts})? _lastAccounts;

List<SteamLocalAccount> readSteamLocalAccounts(String root) {
  // It is looked at every few seconds, and hardly ever changes.
  final file = File('$root/config/loginusers.vdf');
  final at = file.statSync().modified;
  final last = _lastAccounts;
  if (last != null &&
      last.path == file.path &&
      last.at == at &&
      DateTime.now().difference(at) > const Duration(seconds: 2)) {
    return last.accounts;
  }
  final accounts = List<SteamLocalAccount>.unmodifiable(
    _parseLocalAccounts(root),
  );
  _lastAccounts = (path: file.path, at: at, accounts: accounts);
  return accounts;
}

List<SteamLocalAccount> _parseLocalAccounts(String root) {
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

Future<void> openSteamLogin(String source, {bool closeAfter = false}) async {
  await steamClient.openWindow(source: source, login: true);
  if (closeAfter) unawaited(closeSteamAfterLogin(source));
}

int _loginWaits = 0;

Future<void> closeSteamAfterLogin(
  String source, {
  Duration poll = const Duration(seconds: 2),
  Duration settle = const Duration(seconds: 5),
  Duration limit = const Duration(minutes: 10),
  Future<SteamAccount?> Function() account = steamAccount,
  Future<void> Function()? close,
}) async {
  final wait = ++_loginWaits;
  final waited = Stopwatch()..start();
  try {
    final before = (await account())?.id;
    while (waited.elapsed < limit) {
      await Future<void>.delayed(poll);
      if (wait != _loginWaits) return;
      final now = (await account())?.id;
      if (now == null || now == before) continue;
      await Future<void>.delayed(settle);
      if (wait != _loginWaits) return;
      await (close?.call() ?? steamClient.restart(source: source));
      return;
    }
  } catch (_) {}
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

/// Whether Steam starts without the internet next time, or already did.
Future<bool> steamOffline() async {
  final root = await _currentSteamRoot();
  if (root == null) return false;
  final id = activeSteamLocalAccount(root).id;
  final block = _accountBlock(root, id);
  return block != null &&
      RegExp(r'"WantsOfflineMode"\s+"1"', caseSensitive: false).hasMatch(block);
}

String? _accountBlock(String root, String? id) {
  if (id == null) return null;
  try {
    return RegExp('"$id"' r'\s*\{(?:\s|"(?:[^"\\]|\\.)*")*\}')
        .firstMatch(File('$root/config/loginusers.vdf').readAsStringSync())?[0];
  } on FileSystemException {
    return null;
  }
}

/// Has Steam work offline or online, as its own menu does: it closes, and
/// opens again that way when it was running.
Future<void> setSteamOffline(bool offline) async {
  final config = await loadConfig();
  final root = await _currentSteamRoot();
  if (root == null) throw PlatformExceptionText('Steam was not found.');
  final id = activeSteamLocalAccount(root).id;
  if (_accountBlock(root, id) == null) {
    throw PlatformExceptionText('Log in to Steam once first.');
  }
  if (steamClient._gameRunning()) {
    throw PlatformExceptionText('Close your game first.');
  }
  final wasRunning = await steamClient.shutdown(root);
  await writeSteamOffline(root, id!, offline);
  if (wasRunning) {
    await steamClient.openWindow(
      source: config.startup.steamSource,
      silent: true,
    );
  }
}

/// Steam must be closed.
Future<void> writeSteamOffline(String root, String id, bool offline) async {
  final block = _accountBlock(root, id);
  if (block == null) return;
  var next = block;
  void set(String key, String value) {
    final line = RegExp('("$key"\\s+)"[^"]*"', caseSensitive: false);
    next = line.hasMatch(next)
        ? next.replaceFirstMapped(line, (match) => '${match[1]}"$value"')
        : next.replaceFirst(RegExp(r'\s*\}$'), '\n\t\t"$key"\t\t"$value"\n\t}');
  }

  set('WantsOfflineMode', offline ? '1' : '0');
  // Nobody is there to answer the question it would ask.
  set('SkipOfflineModeWarning', offline ? '1' : '0');
  final file = File('$root/config/loginusers.vdf');
  final text = await file.readAsString();
  await _replaceSteamFile(file, text.replaceFirst(block, next));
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
  final others = [
    for (final account in readSteamLocalAccounts(root))
      if (account.id != active) account,
  ];
  final games = <String, List<SteamGame>>{};
  for (final account in others) {
    games[account.id] = await _cachedGames(
      _asideCache(steamCacheFile(), account.id),
      account.id,
    );
  }
  final read = [
    for (final account in others)
      if (fresh || games[account.id]!.isEmpty) account,
  ];
  if (read.isNotEmpty) {
    // Together, since Steam's lists of all games take long to read.
    final found = await _readLibrariesInBackground(root, [
      for (final account in read)
        (accountId: account.accountId, known: games[account.id]!),
    ]);
    for (final (index, account) in read.indexed) {
      games[account.id] = found[index];
      try {
        await _storeGamesCache(
          _asideCache(steamCacheFile(), account.id),
          account.id,
          found[index],
        );
      } catch (_) {}
    }
  }
  return [
    for (final account in others)
      (
        account: SteamAccount(
          id: account.id,
          name: account.name,
          avatar: _steamAvatar(root, account.id),
        ),
        games: games[account.id]!,
      ),
  ];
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
    _installedStamp(),
    for (final account in readSteamLocalAccounts(root))
      modified('userdata/${account.accountId}/config/shortcuts.vdf'),
  ].join('|');
}
