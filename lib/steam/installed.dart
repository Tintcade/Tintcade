part of '../steam.dart';

class InstalledSteamGame {
  const InstalledSteamGame({
    required this.appid,
    required this.name,
    required this.installPath,
    this.sizeBytes,
  });

  final int appid;
  final String name;
  final String installPath;
  final int? sizeBytes;

  Map<String, dynamic> toJson() => {
        'appid': appid,
        'name': name,
        'installPath': installPath,
        'sizeBytes': sizeBytes,
      };

  factory InstalledSteamGame.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return InstalledSteamGame(
      appid: _asInt(map['appid']) ?? 0,
      name: map['name'] is String ? map['name'] as String : '',
      installPath: map['installPath'] is String ? map['installPath'] as String : '',
      sizeBytes: _asInt(map['sizeBytes']),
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
    await file.parent.create(recursive: true);
    final json = const JsonEncoder.withIndent('  ').convert({
      'games': [for (final game in games) game.toJson()],
    });
    final temp = File('${file.path}.tmp');
    await temp.writeAsString('$json\n');
    await temp.rename(file.path);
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
  if (!refresh && await file.exists()) return _readInstalledSteam();
  final games = scanInstalledSteamGames(libraryRoots: libraryRoots);
  await _writeInstalledSteam(games);
  return games;
}

Future<List<InstalledSteamGame>> importInstalledSteamGames({
  List<String>? libraryRoots,
  bool write = true,
}) async {
  final games = scanInstalledSteamGames(libraryRoots: libraryRoots);
  if (write) await _writeInstalledSteam(games);
  return games;
}

List<String> steamLaunchArgs(int appid) => ['-applaunch', '$appid'];

Future<GameProcess> launchSteamGame(int appid) async {
  if (!Platform.isLinux) {
    throw PlatformExceptionText(
      'Steam game launching is not available on this platform yet.',
    );
  }
  final config = await loadConfig();
  if (!await steamClient.launchGame(
    appid,
    source: config.startup.steamSource,
  )) {
    throw PlatformExceptionText('Steam is not ready. Try again.');
  }
  final game = await followSteamGame(appid);
  final root = config.startup.steamSource == steamSourceExisting
      ? findExistingSteamRoot()
      : steamClient.home.path;
  if (root != null) unawaited(_attachSteamOverlay(appid, game, root));
  return game;
}

Future<void> _attachSteamOverlay(
  int appid,
  GameProcess game,
  String root,
) async {
  final display = Platform.environment['DISPLAY'];
  if (display == null || display.isEmpty) return;
  final bundle = File(Platform.resolvedExecutable).parent.path;
  try {
    var shortcut = '<Shift>Tab';
    final config = findSteamLocalConfig(root);
    if (config != null) {
      final shared = File(
        '${config.parent.parent.path}/7/remote/sharedconfig.vdf',
      );
      final shortcutPattern = RegExp(
        r'"InGameOverlayShortcutKey"\s*"([^"]+)"',
        caseSensitive: false,
      );
      final match = shortcutPattern.firstMatch(await config.readAsString()) ??
          (await shared.exists()
              ? shortcutPattern.firstMatch(await shared.readAsString())
              : null);
      if (match != null) {
        final keys = match[1]!
            .toLowerCase()
            .split('+')
            .map((s) => s.trim())
            .toList();
        final key = keys.removeLast();
        if (key.isEmpty) return;
        const modifiers = {
          'ctrl': 'Control',
          'control': 'Control',
          'shift': 'Shift',
          'alt': 'Alt',
        };
        if (keys.any((part) => !modifiers.containsKey(part))) return;
        shortcut =
            keys.map((part) => '<${modifiers[part]}>').join() +
            (key.length == 1 ? key : key[0].toUpperCase() + key.substring(1));
      }
    }
    final overlay = await Process.start(
      '$bundle/libexec/tintcade-game-overlay',
      [
        '$appid',
        '$bundle/data/flutter_assets/assets/logo.svg',
        shortcut,
        if (appid == 730 && steamClient._ownedRoot == root)
          '$root/config/htmlcache/Default/History',
      ],
      environment: {'GDK_BACKEND': 'x11'},
    );
    unawaited(overlay.stdout.drain<void>());
    unawaited(overlay.stderr.drain<void>());
    final requests = steamClient.overlayRequests.listen((_) {
      overlay.stdin.add(const [1]);
    });
    try {
      await Future.any<void>([
        game.exited,
        overlay.exitCode.then<void>((_) {}),
        overlay.stdin.done,
      ]);
    } finally {
      await requests.cancel();
      await overlay.stdin.close();
    }
  } on IOException {
  }
}
