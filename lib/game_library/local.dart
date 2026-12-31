part of '../game_library.dart';

class _LocalLibrary {
  _LocalLibrary({List<LocalEntry>? games}) : games = games ?? [];
  List<LocalEntry> games;

  Map<String, dynamic> toJson() => {
        'games': [for (final g in games) g.toJson()],
      };
}

Future<_LocalLibrary> _readLibrary(File path) async {
  try {
    final text = await path.readAsString();
    final raw = jsonDecode(text);
    final list = raw is Map ? raw['games'] : null;
    if (list is List) {
      return _LocalLibrary(
        games: [for (final item in list) LocalEntry.fromJson(item)],
      );
    }
    return _LocalLibrary();
  } on FileSystemException catch (e) {
    if (e.osError?.errorCode == 2) return _LocalLibrary();
    throw PlatformExceptionText('Could not open library.json: ${e.message}');
  } catch (e) {
    throw PlatformExceptionText('Could not read library.json: $e');
  }
}

Future<T> _updateLibrary<T>(
  File path,
  Future<T> Function(_LocalLibrary library) edit,
) =>
    // The lock is only against another Tintcade.
    inTurn(path.path, () => _editLibrary(path, edit));

Future<T> _editLibrary<T>(
  File path,
  Future<T> Function(_LocalLibrary library) edit,
) async {
  final dir = path.parent;
  await dir.create(recursive: true);
  final lock = await libraryLockFile().open(mode: FileMode.append);
  await lock.lock(FileLock.exclusive);
  try {
    final library = await _readLibrary(path);
    final result = await edit(library);
    final json = const JsonEncoder.withIndent('  ').convert(library.toJson());
    final temp = File('${path.path}.tmp');
    final raf = await temp.open(mode: FileMode.write);
    await raf.writeString('$json\n');
    await raf.flush();
    await raf.close();
    await temp.rename(path.path);
    return result;
  } finally {
    try {
      await lock.unlock();
    } catch (_) {}
    await lock.close();
  }
}

enum _Runtime { native, wine }

Future<_Runtime> _runtime(String path) async {
  final file = File(path);
  if (!await file.exists() || !(await FileSystemEntity.isFile(path))) {
    throw PlatformExceptionText(
      'The selected game executable is missing or is not a file.',
    );
  }
  if (Platform.isLinux) {
    try {
      final raf = await file.open(mode: FileMode.read);
      final magic = await raf.read(4);
      await raf.close();
      if (magic.length == 4 &&
          magic[0] == 0x7f &&
          magic[1] == 0x45 &&
          magic[2] == 0x4c &&
          magic[3] == 0x46) {
        final mode = (await file.stat()).mode;
        if (mode & 0x49 == 0) {
          throw PlatformExceptionText(
            'Enable execute permission on this Linux game file and try again.',
          );
        }
        return _Runtime.native;
      }
    } catch (e) {
      if (e is PlatformExceptionText) rethrow;
      throw PlatformExceptionText('Could not open game: ${errorText(e)}');
    }
  }
  if (path.toLowerCase().endsWith('.exe')) {
    return Platform.isWindows ? _Runtime.native : _Runtime.wine;
  }
  if (Platform.isLinux) {
    throw PlatformExceptionText(
      'Choose a Linux game binary, AppImage, or Windows .exe.',
    );
  }
  throw PlatformExceptionText('Choose a game executable ending in .exe.');
}

String _fileStem(String path) {
  final base = path.split('/').last.split('\\').last;
  final dot = base.lastIndexOf('.');
  if (dot > 0) return base.substring(0, dot);
  return base;
}

Future<List<LocalEntry>> loadLocalGames() async {
  final library = await _readLibrary(libraryFile());
  return library.games;
}

Future<LocalEntry> _addLocalGame(String selectedPath) async {
  String exe;
  try {
    exe = File(selectedPath).resolveSymbolicLinksSync();
  } catch (e) {
    throw PlatformExceptionText('Game executable is unavailable: $e');
  }
  await _runtime(exe);
  final path = libraryFile();
  return _updateLibrary(path, (library) async {
    for (final game in library.games) {
      if (game.executable == exe) {
        return LocalEntry(
            id: game.id,
            name: game.name,
            executable: game.executable,
            favorite: game.favorite,
            art: game.art.copy(),
            achievementPriority: game.achievementPriority,
          );
      }
    }
    var maxId = 999;
    for (final game in library.games) {
      if (game.id > maxId) maxId = game.id;
    }
    if (maxId >= 0x7fffffff) {
      throw PlatformExceptionText('Library is full.');
    }
    final game = LocalEntry(
      id: maxId + 1,
      name: _fileStem(exe),
      executable: exe,
      favorite: false,
      art: GameArt(),
    );
    library.games.add(game);
    return LocalEntry(
      id: game.id,
      name: game.name,
      executable: game.executable,
      favorite: game.favorite,
      art: game.art.copy(),
      achievementPriority: game.achievementPriority,
    );
  });
}

Future<LocalEntry?> _updateLocalGame(
  int id,
  String name,
  bool favorite,
  GameArt art,
  String achievementPriority,
) async {
  final path = libraryFile();
  return _updateLibrary(path, (library) async {
    for (final game in library.games) {
      if (game.id == id) {
        game.name = _trimText(name, game.name, 100);
        game.favorite = favorite;
        game.art = art.copy();
        game.achievementPriority = achievementPriority;
        return game;
      }
    }
    return null;
  });
}

String _trimText(String value, String fallback, int maxLength) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return fallback;
  return String.fromCharCodes(trimmed.runes.take(maxLength));
}

Future<String> _findExecutable(int id) async {
  final library = await _readLibrary(libraryFile());
  for (final game in library.games) {
    if (game.id == id) return game.executable;
  }
  throw PlatformExceptionText('Unknown game.');
}

Future<GameProcess> _launchLocalGame(
  int id,
  Map<String, String> environment,
) async {
  final exe = await _findExecutable(id);
  final runtime = await _runtime(exe);
  final dir = File(exe).parent.path;
  try {
    final child = runtime == _Runtime.native
        ? await GameMode.start(exe, [],
            workingDirectory: dir, environment: environment)
        : await GameMode.start('wine', [exe],
            workingDirectory: dir, environment: environment);
    return GameProcess.child(child);
  } on ProcessException catch (e) {
    if (runtime == _Runtime.wine && e.errorCode == 2) {
      throw PlatformExceptionText(
        'Wine is required to run Windows games on this system. Install Wine and try again.',
      );
    }
    throw PlatformExceptionText('Could not launch the game: ${e.message}');
  } catch (e) {
    throw PlatformExceptionText('Could not launch the game: ${errorText(e)}');
  }
}

Future<void> _revealLocalGame(int id) async {
  final exe = await _findExecutable(id);
  try {
    await revealInFolder(exe);
  } catch (e) {
    throw PlatformExceptionText(errorText(e));
  }
}

