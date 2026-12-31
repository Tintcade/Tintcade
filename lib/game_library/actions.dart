part of '../game_library.dart';

Future<Game?> pickGame() async {
  final selected = await pickFile(title: 'Add a game');
  if (selected == null) return null;
  final entry = await _addLocalGame(selected);
  return localGame(entry);
}

/// Whether Steam starts the game, and with it counts how long it is played.
bool startsThroughSteam(Game game) =>
    game.store == 'Steam' &&
    game.steamId != null &&
    ((game.installed && game.epic?.installPath == null) ||
        (game.installPath != null && game.installPath!.isNotEmpty));

Future<GameProcess> startGame(Game game) async {
  if (pluginGame(game) case final own?) {
    if (!own.installed) {
      throw PlatformExceptionText('Install ${game.name} before playing.');
    }
    return playWithOverlay(
      steamOverlayGameInfo(game),
      (environment) => launchPluginGame(own, environment),
    );
  }
  if (game.store == 'Local') {
    final shortcut = game.shortcut;
    return playWithOverlay(
      steamOverlayGameInfo(game),
      (environment) => shortcut == null
          ? _launchLocalGame(game.id, environment)
          : launchSteamShortcut(shortcut, extra: environment),
    );
  }
  final steamId = game.steamId;
  if (steamId != null && startsThroughSteam(game)) {
    if (game.steamOwner case final owner?) await useSteamAccount(owner);
    return launchSteamGame(steamId, gameInfo: steamOverlayGameInfo(game));
  }
  final epic = game.epic;
  if (epic != null && epic.installPath != null) {
    if (Platform.isLinux && epic.executable != null) {
      final relative = epic.executable!.replaceAll('\\', '/');
      final image = '${epic.installPath}/$relative';
      // Its windows cannot be told apart without the environment.
      if (!epic.passesEnvironment) return followGameImage(image, epic.launch);
      return playWithOverlay(
        steamOverlayGameInfo(game),
        (environment) =>
            followGameImage(image, () => epic.launch(environment)),
      );
    }
    await epic.launch();
    throw PlatformExceptionText('Opened the launcher. Use it to stop this game.');
  }
  throw PlatformExceptionText('Install ${game.name} before playing.');
}

Future<String> showGameFolder(Game game) async {
  final installPath = game.installPath;
  if (installPath != null && installPath.isNotEmpty) {
    await revealInFolder(installPath);
    return '';
  }
  if (game.epic?.installPath case final path?) {
    await revealInFolder(path);
    return '';
  }
  if (game.store != 'Local') return 'This game has no install folder yet.';
  await _revealLocalGame(game.id);
  return '';
}

/// Where a Windows game that runs with Proton keeps its saves and settings: the
/// user's folder on its own drive C. Null for other games and before its first
/// start.
String? protonFilesOf(Game game) {
  final appid = game.steamId;
  final path = game.installPath ?? '';
  final library = path.indexOf('/steamapps/common/');
  if (game.store != 'Steam' || appid == null || library < 0) return null;
  final files = '${path.substring(0, library)}/steamapps/compatdata/$appid'
      '/pfx/drive_c/users/steamuser';
  return Directory(files).existsSync() ? files : null;
}

Future<void> openTintcadeAppsFolder() async {
  final dir = tintcadeAppsDir();
  await dir.create(recursive: true);
  await revealInFolder(dir.path);
}

Future<void> saveGame(Game game) async {
  if (game.store == 'Local' && game.shortcut == null) {
    final before = (await loadLocalGames())
        .where((entry) => entry.id == game.id)
        .firstOrNull;
    final updated = await _updateLocalGame(
      game.id,
      game.name,
      game.favorite,
      game.art,
      game.achievementPriority,
    );
    if (updated == null) throw PlatformExceptionText('Unknown game.');
    if (before != null) await _dropOldArt(before.art);
    return;
  }
  await _saveRecord(SavedGame(
    id: game.id,
    name: game.name,
    art: game.art.copy(),
    favorite: game.favorite,
    achievementPriority: game.achievementPriority,
  ));
}

Future<Uint8List> readImageFile(String path) => File(path).readAsBytes();

Future<String?> pickImagePath() => pickFile(
      title: 'Choose image',
      extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'],
    );

/// Far from the ids of Steam's games, which the overlay keeps notes for too.
const _localOverlayIds = 0x40000000;

/// Theirs are longer than what the overlay has room for.
int _pluginOverlayId(Game game) => 0x50000000 + game.id % 0x10000000;

SteamOverlayGameInfo steamOverlayGameInfo(Game game) {
  final set = game.achievementSets['Steam'];
  final items = set?.items ?? const <GameAchievement>[];
  var unlocked = set?.unlockedCount;
  var total = set?.totalCount ?? game.achievementTotal ?? 0;
  if (unlocked == null &&
      game.achievements != null &&
      game.achievements!.length >= 2) {
    unlocked = game.achievements![0];
    total = game.achievements![1];
  }
  if (unlocked == null && items.isNotEmpty) {
    unlocked = items.where((item) => item.unlocked).length;
  }
  if (items.isEmpty && total > 0 && unlocked != null) {
    // The overlay shows a progress summary even before individual items load.
    unlocked = unlocked.clamp(0, total);
  }
  return SteamOverlayGameInfo(
    appid: pluginGame(game) != null
        ? _pluginOverlayId(game)
        : game.steamId ??
        (game.id < 0 ? -game.id : _localOverlayIds + game.id),
    onSteam: game.store != 'Local' && (game.steamId != null || game.id < 0),
    lastPlayedAt: game.store == 'Steam' ? 0 : game.lastPlayedAt,
    name: game.name,
    playtime: game.playtime ?? '',
    achievementsUnlocked: unlocked ?? (total > 0 ? 0 : -1),
    achievementsTotal: total,
    achievements: [
      for (final item in items)
        SteamOverlayAchievement(
          title: item.title,
          description: item.description,
          unlocked: item.unlocked,
          icon: item.icon ?? '',
        ),
    ],
  );
}
