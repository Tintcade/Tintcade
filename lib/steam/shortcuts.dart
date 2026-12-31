part of '../steam.dart';

/// A game that does not come from Steam but was added to its library.
class SteamShortcut {
  const SteamShortcut({
    required this.appid,
    required this.name,
    required this.executable,
    this.directory = '',
    this.options = '',
    this.lastPlayedAt = 0,
    this.art = const {},
  });

  final int appid;
  final String name;

  /// As Steam keeps it: a piece of a command line, usually in quotes.
  final String executable;
  final String directory;
  final String options;
  final int lastPlayedAt;

  /// Files by art slot, like `cover`.
  final Map<String, String> art;

  /// The file [executable] starts.
  String get target {
    final text = executable.trim();
    if (!text.startsWith('"')) return text;
    final end = text.indexOf('"', 1);
    return end < 0 ? text.substring(1) : text.substring(1, end);
  }

  String get folder {
    final folder = directory.trim().replaceAll('"', '');
    return folder.isEmpty ? File(target).parent.path : folder;
  }

  /// The line Steam would run, with [runner] in front of the game.
  String command([String runner = '']) {
    final text = executable.trim();
    final game = [
      if (runner.isNotEmpty) runner,
      !text.startsWith('"') && File(text).existsSync()
          ? _shellQuote(text)
          : text,
    ].join(' ');
    return options.contains('%command%')
        ? options.replaceAll('%command%', game)
        : '$game $options'.trim();
  }
}

String _shellQuote(String text) => "'${text.replaceAll("'", r"'\''")}'";

List<SteamShortcut> parseSteamShortcuts(Uint8List bytes) {
  final Map<String, dynamic> list;
  try {
    list = _asMap(_BinaryVdf(bytes, 0).object()['shortcuts']);
  } on FormatException {
    return const [];
  } on RangeError {
    return const [];
  }
  final out = <SteamShortcut>[];
  for (final raw in list.values) {
    // The spelling of the keys differs between versions and other tools.
    final entry = {
      for (final value in _asMap(raw).entries)
        value.key.toLowerCase(): value.value,
    };
    String text(String key) => entry[key] is String ? entry[key] as String : '';
    // Steam fills in a missing number the next time it runs.
    final appid = (_asInt(entry['appid']) ?? 0) & 0xffffffff;
    final name = text('appname').trim();
    final executable = text('exe').trim();
    if (appid == 0 || name.isEmpty || executable.isEmpty) continue;
    if (_asInt(entry['ishidden']) == 1) continue;
    out.add(SteamShortcut(
      appid: appid,
      name: name,
      executable: executable,
      directory: text('startdir'),
      options: text('launchoptions').trim(),
      lastPlayedAt: _asInt(entry['lastplaytime']) ?? 0,
      art: {if (_isPicture(text('icon'))) 'icon': text('icon')},
    ));
  }
  return out;
}

bool _isPicture(String path) =>
    path.startsWith('/') &&
    RegExp(r'\.(png|jpe?g|webp)$', caseSensitive: false).hasMatch(path) &&
    File(path).existsSync();

const _gridSlots = {
  'p': 'cover',
  '': 'wide',
  '_hero': 'background',
  '_logo': 'logo',
  '_icon': 'icon',
};

/// What everyone who uses this Steam added to it. They only are files on this
/// computer, so the same one is listed once and needs no account.
List<SteamShortcut> readSteamShortcuts(String root) {
  // A fixed order keeps the numbers, and what was changed in Tintcade with
  // them, when Steam switches accounts.
  final accounts = [
    for (final account in readSteamLocalAccounts(root)) account.accountId,
  ]..sort();
  final found = <(String, String, String), SteamShortcut>{};
  for (final account in accounts) {
    final config = '$root/userdata/$account/config';
    final List<SteamShortcut> shortcuts;
    try {
      shortcuts = parseSteamShortcuts(
        File('$config/shortcuts.vdf').readAsBytesSync(),
      );
    } on FileSystemException {
      continue;
    }
    final pictures = <int, Map<String, String>>{};
    try {
      for (final file in Directory('$config/grid').listSync()) {
        final match = RegExp(r'^(\d+)(p|_hero|_logo|_icon|)\.\w+$')
            .firstMatch(_baseName(file.path));
        if (match == null || !_isPicture(file.path)) continue;
        (pictures[int.parse(match[1]!)] ??= {})[_gridSlots[match[2]]!] =
            file.path;
      }
    } on FileSystemException {
      // No pictures were chosen.
    }
    for (final entry in shortcuts) {
      final key = (entry.name, entry.target, entry.options);
      final first = found[key];
      found[key] = SteamShortcut(
        appid: first?.appid ?? entry.appid,
        name: entry.name,
        executable: first?.executable ?? entry.executable,
        directory: first?.directory ?? entry.directory,
        options: entry.options,
        lastPlayedAt: max(first?.lastPlayedAt ?? 0, entry.lastPlayedAt),
        art: {...entry.art, ...?pictures[entry.appid], ...?first?.art},
      );
    }
  }
  return found.values.toList();
}

Future<List<SteamShortcut>> steamShortcuts() async {
  if (!Platform.isLinux) return const [];
  final root = await _currentSteamRoot();
  if (root == null) return const [];
  try {
    return readSteamShortcuts(root);
  } catch (_) {
    return const [];
  }
}

/// How to start Windows programs with the Proton version picked in Steam, in
/// the folder Steam uses for this game. Null when none is picked.
Future<({String runner, Map<String, String> environment})?> steamProtonRunner(
  String root,
  int appid,
  String gameFolder,
) async {
  final config = File('$root/config/config.vdf');
  if (!await config.exists()) return null;
  final picked = steamCompatTools(await config.readAsString(), appid);
  final name = picked.game ?? picked.all;
  if (name == null) return null;
  final libraries = steamLibraryRoots(installRoots: [root]);
  final tool = scanSteamProtonTools(root)
      .where((tool) => tool.name == name)
      .firstOrNull;
  if (tool == null) {
    throw PlatformExceptionText(
      'Install $name, the Proton version picked for this game in Steam.',
    );
  }
  String runtime = '';
  try {
    final needed = readVdfValueText(
      await File('${tool.path}/toolmanifest.vdf').readAsString(),
      ['manifest', 'require_tool_appid'],
    );
    for (final library in libraries) {
      final manifest = File('$library/steamapps/appmanifest_$needed.acf');
      if (needed == null || !manifest.existsSync()) continue;
      final folder = parseSteamManifest(manifest.readAsStringSync());
      final path = '$library/steamapps/common/${folder['installdir']}';
      if (File('$path/_v2-entry-point').existsSync()) runtime = path;
    }
  } on FileSystemException {
    // Proton also runs without the container.
  }
  final data = Directory('$root/steamapps/compatdata/$appid');
  await data.create(recursive: true);
  return (
    runner: [
      if (runtime.isNotEmpty)
        '${_shellQuote('$runtime/_v2-entry-point')} --verb=waitforexitandrun --',
      '${_shellQuote('${tool.path}/proton')} waitforexitandrun',
    ].join(' '),
    environment: {
      'STEAM_COMPAT_DATA_PATH': data.path,
      'STEAM_COMPAT_CLIENT_INSTALL_PATH': root,
      'STEAM_COMPAT_INSTALL_PATH': gameFolder,
      'STEAM_COMPAT_LIBRARY_PATHS': libraries.join(':'),
      'STEAM_COMPAT_TOOL_PATHS':
          [tool.path, if (runtime.isNotEmpty) runtime].join(':'),
    },
  );
}

/// Starts the game the way Steam does, but without Steam.
Future<GameProcess> launchSteamShortcut(
  SteamShortcut game, {
  String? root,
  Map<String, String> extra = const {},
}) async {
  final target = game.target;
  if (target.startsWith('/') && !File(target).existsSync()) {
    throw PlatformExceptionText('$target is missing. Is its disk connected?');
  }
  var runner = '';
  var environment = const <String, String>{};
  if (target.toLowerCase().endsWith('.exe')) {
    final steam = root ?? await _currentSteamRoot();
    final proton = steam == null
        ? null
        : await steamProtonRunner(steam, game.appid, File(target).parent.path);
    runner = proton?.runner ?? 'wine';
    environment = proton?.environment ?? environment;
  }
  final folder = Directory(game.folder);
  final process = await GameMode.start(
    '/bin/sh',
    ['-c', game.command(runner)],
    workingDirectory: folder.existsSync() ? folder.path : null,
    environment: {...environment, ...extra},
  );
  final timer = Stopwatch()..start();
  unawaited(process.stdout.drain<void>());
  final errors = lastLines(process.stderr);
  final exited = process.exitCode.then((code) async {
    // Later it is the game's own business, and it may have been stopped.
    if (code <= 0 || timer.elapsed > const Duration(seconds: 5)) return;
    // GameMode and the loader write to the same place.
    final said = (await errors).where((line) =>
        line.trim().isNotEmpty &&
        !line.contains(RegExp(r'gamemode|ld\.so', caseSensitive: false)));
    throw PlatformExceptionText(
      said.isEmpty ? 'The game closed right away (exit $code).' : said.last,
    );
  });
  return GameProcess(
    exited,
    (force) async => signalProcessTree([process.pid], force: force),
    pid: process.pid,
  );
}
