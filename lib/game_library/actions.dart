part of '../game_library.dart';

Future<Game?> pickGame() async {
  final selected = await pickFile(title: 'Add a game');
  if (selected == null) return null;
  final entry = await _addLocalGame(selected);
  return localGame(entry);
}

Future<GameProcess> startGame(Game game) async {
  if (game.store == 'Local') return _launchLocalGame(game.id);
  final steamId = game.steamId;
  if (game.store == 'Steam' &&
      steamId != null &&
      (game.installed ||
          (game.installPath != null && game.installPath!.isNotEmpty))) {
    return launchSteamGame(steamId, gameInfo: steamOverlayGameInfo(game));
  }
  final epic = game.epic;
  if (epic != null && epic.installPath != null) {
    if (Platform.isLinux && epic.executable != null) {
      final relative = epic.executable!.replaceAll('\\', '/');
      return followGameImage('${epic.installPath}/$relative', epic.launch);
    }
    await epic.launch();
    throw PlatformExceptionText('Opened the launcher. Use it to stop this game.');
  }
  throw PlatformExceptionText(game.store == 'Epic'
      ? 'Install ${game.name} in your Epic launcher.'
      : 'Installing this game from Tintcade is not built yet.');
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

Future<void> openTintcadeAppsFolder() async {
  final dir = tintcadeAppsDir();
  await dir.create(recursive: true);
  await revealInFolder(dir.path);
}

Future<void> saveGame(Game game) async {
  if (game.store == 'Local') {
    final updated = await _updateLocalGame(
      game.id,
      game.name,
      game.favorite,
      game.art,
      game.achievementPriority,
    );
    if (updated == null) throw PlatformExceptionText('Unknown game.');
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
    appid: game.steamId ?? (game.id < 0 ? -game.id : 0),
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
