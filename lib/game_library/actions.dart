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
      game.installPath != null &&
      game.installPath!.isNotEmpty) {
    await launchSteamGame(steamId);
    throw PlatformExceptionText('Opened the game in Steam.');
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
