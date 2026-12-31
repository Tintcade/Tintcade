part of '../steam.dart';

class InstalledSteamGame {
  const InstalledSteamGame({
    required this.appid,
    required this.name,
    required this.installPath,
    this.sizeBytes,
    this.owner,
    this.outdated = false,
  });

  final int appid;
  final String name;
  final String installPath;
  final int? sizeBytes;

  /// SteamID64 of the account that installed it.
  final String? owner;

  /// Whether Steam has an update for it.
  final bool outdated;

  Map<String, dynamic> toJson() => {
        'appid': appid,
        'name': name,
        'installPath': installPath,
        'sizeBytes': sizeBytes,
        'owner': owner,
        if (outdated) 'outdated': true,
      };

  factory InstalledSteamGame.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return InstalledSteamGame(
      appid: _asInt(map['appid']) ?? 0,
      name: map['name'] is String ? map['name'] as String : '',
      installPath: map['installPath'] is String ? map['installPath'] as String : '',
      sizeBytes: _asInt(map['sizeBytes']),
      owner: _nonEmpty(map['owner']),
      outdated: map['outdated'] == true,
    );
  }
}

String _vdfText(String value) => value
    .replaceAll(r'\\', '\\')
    .replaceAll(r'\"', '"')
    .replaceAll(r'\n', '\n')
    .replaceAll(r'\t', '\t');

List<String> parseSteamLibraryFolders(String text) {
  final out = <String>[];
  final pattern = RegExp(r'"path"\s+"([^"]*)"', caseSensitive: false);
  for (final match in pattern.allMatches(text)) {
    final path = _vdfText(match.group(1) ?? '').trim();
    if (path.isNotEmpty && !out.contains(path)) out.add(path);
  }
  return out;
}

Map<String, String> parseSteamManifest(String text) {
  final out = <String, String>{};
  final pattern = RegExp(r'^\s*"([^"]+)"\s+"([^"]*)"', multiLine: true);
  for (final match in pattern.allMatches(text)) {
    final key = match.group(1) ?? '';
    final value = _vdfText(match.group(2) ?? '');
    if (key.isNotEmpty) out.putIfAbsent(key, () => value);
  }
  return out;
}

bool _steamToolName(String name) {
  final lower = name.toLowerCase();
  return lower.startsWith('steam linux runtime') ||
      lower.startsWith('proton ') ||
      lower == 'steamworks common redistributables' ||
      lower == 'steamvr';
}

List<String> steamLibraryRoots({List<String>? installRoots}) {
  final roots = <String>[];
  final seen = <String>{};
  void add(String root) {
    if (root.isEmpty) return;
    var resolved = root;
    try {
      resolved = Directory(root).resolveSymbolicLinksSync();
    } catch (_) {}
    if (!Directory(resolved).existsSync()) return;
    if (seen.add(resolved)) roots.add(resolved);
  }

  for (final root in installRoots ?? steamInstallRoots()) {
    add(root);
    for (final folder in ['steamapps/libraryfolders.vdf', 'config/libraryfolders.vdf']) {
      try {
        final file = File('$root/$folder');
        if (!file.existsSync()) continue;
        for (final path in parseSteamLibraryFolders(file.readAsStringSync())) {
          add(path);
        }
      } catch (_) {}
    }
  }
  return roots;
}

/// While a game is still downloading its folder is already there.
bool _fullyInstalled(Map<String, String> manifest) {
  final state = int.tryParse(manifest['StateFlags'] ?? '');
  return state == null || state & 4 != 0;
}

/// Steam notes the wanted build even when it waits with the update.
bool steamManifestOutdated(Map<String, String> manifest) {
  final state = int.tryParse(manifest['StateFlags'] ?? '') ?? 0;
  if (state & SteamAppState.installed == 0) return false;
  if (state & SteamAppState.updateRequired != 0) return true;
  final target = int.tryParse(manifest['TargetBuildID'] ?? '') ?? 0;
  final build = int.tryParse(manifest['buildid'] ?? '') ?? 0;
  return target > 0 && build > 0 && target != build;
}

final _manifests = <String, ({DateTime at, bool installed, bool outdated})>{};

/// The games that are installed now, for noticing what Steam does by itself.
/// Only manifests that changed are read.
String _installedStamp() {
  final installed = <String>[];
  final seen = <String>{};
  for (final root in steamLibraryRoots()) {
    try {
      for (final entry in Directory('$root/steamapps').listSync()) {
        final path = entry.path;
        if (!path.endsWith('.acf') || !path.contains('/appmanifest_')) continue;
        seen.add(path);
        final at = entry.statSync().modified;
        var known = _manifests[path];
        if (known == null || known.at != at) {
          final data = parseSteamManifest(File(path).readAsStringSync());
          known = _manifests[path] = (
            at: at,
            installed: _fullyInstalled(data),
            outdated: steamManifestOutdated(data),
          );
        }
        if (known.installed) {
          installed.add('${path.split('_').last}${known.outdated ? '!' : ''}');
        }
      }
    } catch (_) {
      // A library on a drive that is not there.
    }
  }
  _manifests.removeWhere((path, _) => !seen.contains(path));
  return (installed..sort()).join(',');
}

List<InstalledSteamGame> scanInstalledSteamGames({List<String>? libraryRoots}) {
  final games = <int, InstalledSteamGame>{};
  for (final root in libraryRoots ?? steamLibraryRoots()) {
    for (final folder in ['steamapps', 'SteamApps']) {
      final steamapps = Directory('$root/$folder');
      if (!steamapps.existsSync()) continue;
      List<FileSystemEntity> entries;
      try {
        entries = steamapps.listSync(followLinks: false);
      } catch (_) {
        continue;
      }
      for (final entry in entries) {
        if (entry is! File) continue;
        final base = entry.path.split(Platform.pathSeparator).last;
        if (!base.startsWith('appmanifest_') || !base.endsWith('.acf')) {
          continue;
        }
        try {
          final data = parseSteamManifest(entry.readAsStringSync());
          final appid = int.tryParse(data['appid'] ?? '') ??
              int.tryParse(base.substring(12, base.length - 4));
          final name = (data['name'] ?? '').trim();
          final installDir = (data['installdir'] ?? '').trim();
          if (appid == null || appid <= 0 || name.isEmpty) continue;
          if (installDir.isEmpty || _steamToolName(name)) continue;
          if (!_fullyInstalled(data)) continue;
          final installPath = '${steamapps.path}/common/$installDir';
          if (!Directory(installPath).existsSync()) continue;
          final size = int.tryParse(data['SizeOnDisk'] ?? '');
          games.putIfAbsent(
            appid,
            () => InstalledSteamGame(
              appid: appid,
              name: name,
              installPath: installPath,
              sizeBytes: size != null && size > 0 ? size : null,
              owner: _nonEmpty(data['LastOwner']),
              outdated: steamManifestOutdated(data),
            ),
          );
        } catch (_) {}
      }
    }
  }
  final list = games.values.toList();
  list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return list;
}

Future<void> _writeInstalledSteam(List<InstalledSteamGame> games) async {
  final file = steamInstalledFile();
  try {
    final json = const JsonEncoder.withIndent('  ').convert({
      'games': [for (final game in games) game.toJson()],
    });
    await inTurn(file.path, () => replaceFile(file, '$json\n'));
  } catch (_) {}
}

Future<List<InstalledSteamGame>> _readInstalledSteam() async {
  try {
    final file = steamInstalledFile();
    if (!await file.exists()) return [];
    final raw = jsonDecode(await file.readAsString());
    final list = raw is Map ? raw['games'] : raw;
    if (list is! List) return [];
    return [for (final item in list) InstalledSteamGame.fromJson(item)]
        .where((game) => game.appid > 0 && game.installPath.isNotEmpty)
        .toList();
  } catch (_) {
    return [];
  }
}

Future<List<InstalledSteamGame>> installedSteamGames({
  bool refresh = false,
  List<String>? libraryRoots,
}) async {
  final file = steamInstalledFile();
  if (!refresh && await file.exists()) {
    final saved = await _readInstalledSteam();
    // Lists from before owners were kept are read again.
    if (saved.isEmpty || saved.any((game) => game.owner != null)) return saved;
  }
  return importInstalledSteamGames(libraryRoots: libraryRoots);
}

// Separate, so the isolate gets nothing but the paths.
Future<List<InstalledSteamGame>> _scanInBackground(List<String> roots) =>
    Isolate.run(() => scanInstalledSteamGames(libraryRoots: roots));

Future<List<InstalledSteamGame>> importInstalledSteamGames({
  List<String>? libraryRoots,
  bool write = true,
}) async {
  final games = await _scanInBackground(libraryRoots ?? steamLibraryRoots());
  if (write) await _writeInstalledSteam(games);
  return games;
}

Future<InstalledSteamGame> recordSteamInstall(int appid, Directory library) async {
  final roots = {library.path, ...steamLibraryRoots()};
  final entry = scanInstalledSteamGames(libraryRoots: roots.toList())
      .where((game) => game.appid == appid)
      .firstOrNull;
  if (entry == null) {
    throw PlatformExceptionText('Steam did not register the installation.');
  }
  final cached = await installedSteamGames();
  await _writeInstalledSteam([
    for (final game in cached)
      if (game.appid != appid) game,
    entry,
  ]);
  return entry;
}

String steamGameUrl(int appid) => 'steam://rungameid/$appid';

Future<GameProcess> launchSteamGame(
  int appid, {
  SteamOverlayGameInfo? gameInfo,
  /// Another address that makes Steam start this game.
  String? url,
}) async {
  if (!Platform.isLinux) {
    throw PlatformExceptionText(
      'Steam game launching is not available on this platform yet.',
    );
  }
  final config = await loadConfig();
  final root = config.startup.steamSource == steamSourceExisting
      ? findExistingSteamRoot()
      : steamClient.home.path;
  final log = root == null ? null : SteamLaunchLog(File('$root/logs/console_log.txt'));
  final browserOff = config.startup.steamWebHelperOff;
  final Future<GameProcess> gameFuture;
  final withoutVac = browserOff &&
      root != null &&
      (await steamAppInfo(root, appid))?.vac == false;
  if (withoutVac && url == null) {
    GameProcess? game;
    try {
      game = await _playWithAurelia(appid, root);
    } on NoAureliaSession {
      // An Aurelia that cannot start games as Steam's account.
    }
    gameFuture =
        game == null ? _playWithSteam(appid, config, log, root) : Future.value(game);
  } else {
    gameFuture = _playWithSteam(appid, config, log, root, url: url);
  }
  if (root == null) return gameFuture;
  return _withOverlay(
    gameFuture,
    appid: appid,
    root: root,
    gameInfo: gameInfo,
    webHelperOff: browserOff,
    // Steam passes messages on only to a game. Games with VAC are left alone.
    chatAsGame: withoutVac,
  );
}

Future<GameProcess> _playWithSteam(
  int appid,
  Config config,
  SteamLaunchLog? log,
  String? root, {
  String? url,
}) async {
  // Steam does not start a game before its browser agreed.
  _browserUsers++;
  try {
    if (config.startup.steamWebHelperOff && root != null) {
      await minimizeSteamNotices(root);
    }
    await setSteamWebHelperRunning(true);
    if (!await steamClient.launchGame(
      appid,
      source: config.startup.steamSource,
      url: url,
    )) {
      throw PlatformExceptionText('Steam is not ready. Try again.');
    }
    final game = await followSteamGame(appid, log: log);
    // The last step comes just after the game's process.
    if (config.startup.steamWebHelperOff) {
      await Future.wait<void>([
        Future<void>.delayed(const Duration(seconds: 3)),
        // The balance can only be read while the browser is there.
        steamWallet()
            .timeout(const Duration(seconds: 5))
            .then<void>((_) {}, onError: (_) {}),
      ]);
    }
    return game;
  } finally {
    _browserUsers--;
    if (config.startup.steamWebHelperOff) {
      unawaited(setSteamWebHelperRunning(false));
    }
  }
}

/// Lets Steam uninstall the game, which includes asking for confirmation, and
/// waits for it. Returns false when that has not happened after [timeout].
Future<bool> uninstallSteamGame(
  int appid,
  String installPath, {
  Future<bool> Function(int appid)? open,
  Future<void> Function() rescan = importInstalledSteamGames,
  Duration timeout = const Duration(minutes: 10),
}) async {
  if (_steamGameProcessRunning()) {
    throw PlatformExceptionText('Close your game before uninstalling one.');
  }
  // <library>/steamapps/common/<game>
  final steamapps = Directory(installPath).parent.parent;
  final manifest = File('${steamapps.path}/appmanifest_$appid.acf');
  if (!await manifest.exists()) {
    throw PlatformExceptionText('Steam has no record of this game.');
  }
  final removed = Completer<bool>();
  final watch = steamapps.watch(events: FileSystemEvent.delete).listen((event) {
    if (event.path.endsWith('/appmanifest_$appid.acf') && !removed.isCompleted) {
      removed.complete(true);
    }
  });
  final config = await loadConfig();
  final source = config.startup.steamSource;
  // Asking is up to Tintcade then.
  if (open == null && config.startup.steamWebHelperOff) {
    try {
      if (await steamApps.info(appid) != null) {
        await steamApps.uninstall(appid);
        if (await removed.future
            .timeout(const Duration(minutes: 2), onTimeout: () => false)) {
          await rescan();
          return true;
        }
      }
    } on PlatformExceptionText {
      // Aurelia can do it as well.
    } finally {
      await watch.cancel();
    }
    final root = await _currentSteamRoot();
    if (root == null) throw PlatformExceptionText('Steam was not found.');
    await _uninstallWithAurelia(appid, root);
    await rescan();
    return true;
  }
  try {
    // The confirmation is one of Steam's own windows.
    if (open == null) await setSteamWebHelperRunning(true);
    final opened = open != null
        ? await open(appid)
        : await steamClient.openUninstall(appid, source: source);
    if (!opened) throw PlatformExceptionText('Steam is not ready. Try again.');
    final done = await removed.future.timeout(timeout, onTimeout: () => false);
    if (done) await rescan();
    return done;
  } finally {
    await watch.cancel();
  }
}
