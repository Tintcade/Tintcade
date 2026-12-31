import 'dart:io';

import 'game_library.dart';
import 'steam.dart';

typedef DiskSpace = ({int total, int free});

/// How big the disk of [path] is and what is left of it, or null.
Future<DiskSpace?> diskSpace(String path) async {
  try {
    final result = await Process.run(
      'df',
      ['-Pk', '--', path],
      environment: {'LC_ALL': 'C'},
    );
    final lines = '${result.stdout}'.trim().split('\n');
    // The name of the disk may have spaces, the numbers are followed by "%".
    final match = RegExp(r'\s(\d+)\s+(\d+)\s+(\d+)\s+\d+%').firstMatch(lines.last);
    if (result.exitCode != 0 || lines.length < 2 || match == null) return null;
    return (
      total: int.parse(match[1]!) * 1024,
      free: int.parse(match[3]!) * 1024,
    );
  } on ProcessException {
    return null;
  }
}

/// What the files in [path] take, or null when it cannot be read.
Future<int?> folderSize(String path) async {
  try {
    final result = await Process.run('du', ['-skx', '--', path]);
    final kb = int.tryParse('${result.stdout}'.split('\t').first.trim());
    return kb == null ? null : kb * 1024;
  } on ProcessException {
    return null;
  }
}

/// Where the files of an installed game are, or null when they are not known or
/// not the store's to move or remove.
String? gameFolder(Game game) {
  if (!game.installed || game.store == 'Local') return null;
  final path = game.epic?.installPath ?? game.installPath;
  if (path == null || path.isEmpty) return null;
  return path.length > 1 && path.endsWith('/')
      ? path.substring(0, path.length - 1)
      : path;
}

class StoredGame {
  StoredGame(this.game, this.path, this.size);

  final Game game;
  final String path;

  /// Null until it is known.
  int? size;
}

/// A folder games are installed in.
class StorageFolder {
  StorageFolder(this.path, {required this.steam});

  final String path;

  /// Whether it is one of Steam's libraries.
  final bool steam;
  final games = <StoredGame>[];
  DiskSpace? space;

  /// What the games take whose size is known.
  int get size => games.fold(0, (sum, game) => sum + (game.size ?? 0));

  void sort() => games.sort((a, b) {
        final size = (b.size ?? -1).compareTo(a.size ?? -1);
        return size != 0
            ? size
            : a.game.name.toLowerCase().compareTo(b.game.name.toLowerCase());
      });
}

/// The folders with games, those of Steam first. Steam notes the size of its
/// games, so nothing is measured here.
Future<List<StorageFolder>> readStorage(
  List<Game> games, {
  Future<List<InstalledSteamGame>> Function() installed = installedSteamGames,
  List<String> Function() libraries = steamLibraryRoots,
  Future<DiskSpace?> Function(String path) space = diskSpace,
}) async {
  final sizes = {
    for (final game in await installed()) game.appid: game.sizeBytes,
  };
  final folders = {
    for (final root in libraries()) root: StorageFolder(root, steam: true),
  };
  final seen = <String>{};
  for (final game in games) {
    final path = gameFolder(game);
    // The same files can be in the library twice, from two stores.
    if (path == null || !seen.add(path)) continue;
    final parent = Directory(path).parent;
    final steam = path.contains('/steamapps/common/');
    final root = steam ? parent.parent.parent.path : parent.path;
    (folders[root] ??= StorageFolder(root, steam: steam))
        .games
        .add(StoredGame(game, path, steam ? sizes[game.steamId] : null));
  }
  final all = folders.values.toList();
  await Future.wait([
    for (final folder in all)
      space(folder.path).then((value) => folder.space = value),
  ]);
  for (final folder in all) {
    folder.sort();
  }
  return all;
}
