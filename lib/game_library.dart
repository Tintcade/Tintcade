import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'paths.dart';
import 'platform.dart';
import 'steam.dart';

const artSlots = [
  ('cover', 'Cover', '600 × 900 px'),
  ('background', 'Background', '3840 × 1240 px'),
  ('logo', 'Logo', '1280 px wide or 720 px tall'),
  ('wide', 'Wide cover', '920 × 430 px'),
  ('icon', 'App icon', '256 × 256 px'),
];

class GameArt {
  GameArt({this.cover, this.background, this.logo, this.wide, this.icon});

  String? cover;
  String? background;
  String? logo;
  String? wide;
  String? icon;

  String? operator [](String key) {
    switch (key) {
      case 'cover':
        return cover;
      case 'background':
        return background;
      case 'logo':
        return logo;
      case 'wide':
        return wide;
      case 'icon':
        return icon;
    }
    return null;
  }

  void set(String key, String? value) {
    switch (key) {
      case 'cover':
        cover = value;
      case 'background':
        background = value;
      case 'logo':
        logo = value;
      case 'wide':
        wide = value;
      case 'icon':
        icon = value;
    }
  }

  GameArt copy() => GameArt(
        cover: cover,
        background: background,
        logo: logo,
        wide: wide,
        icon: icon,
      );

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{};
    if (cover != null) map['cover'] = cover;
    if (background != null) map['background'] = background;
    if (logo != null) map['logo'] = logo;
    if (wide != null) map['wide'] = wide;
    if (icon != null) map['icon'] = icon;
    return map;
  }

  factory GameArt.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    String? pick(String key) => map[key] is String ? map[key] as String : null;
    return GameArt(
      cover: pick('cover'),
      background: pick('background'),
      logo: pick('logo'),
      wide: pick('wide'),
      icon: pick('icon'),
    );
  }
}

class Game {
  Game({
    required this.id,
    required this.name,
    required this.store,
    required this.installed,
    required this.favorite,
    required this.art,
    required this.description,
    required this.genres,
    this.lastPlayed,
    this.playtime,
    this.size,
    this.achievements,
    this.achievementTotal,
  });

  final int id;
  String name;
  final String store;
  final bool installed;
  bool favorite;
  GameArt art;
  String description;
  List<String> genres;
  final String? lastPlayed;
  final String? playtime;
  final String? size;
  List<int>? achievements;
  int? achievementTotal;

  Game copyWith({
    String? name,
    bool? favorite,
    GameArt? art,
    String? description,
    List<String>? genres,
    List<int>? achievements,
    int? achievementTotal,
  }) {
    return Game(
      id: id,
      name: name ?? this.name,
      store: store,
      installed: installed,
      favorite: favorite ?? this.favorite,
      art: art ?? this.art,
      description: description ?? this.description,
      genres: genres ?? this.genres,
      lastPlayed: lastPlayed,
      playtime: playtime,
      size: size,
      achievements: achievements ?? this.achievements,
      achievementTotal: achievementTotal ?? this.achievementTotal,
    );
  }
}

class LocalEntry {
  LocalEntry({
    required this.id,
    required this.name,
    required this.executable,
    required this.favorite,
    required this.art,
  });

  final int id;
  String name;
  final String executable;
  bool favorite;
  GameArt art;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'executable': executable,
        'favorite': favorite,
        'art': art.toJson(),
      };

  factory LocalEntry.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return LocalEntry(
      id: map['id'] is num ? (map['id'] as num).toInt() : 0,
      name: map['name'] is String ? map['name'] as String : '',
      executable: map['executable'] is String ? map['executable'] as String : '',
      favorite: map['favorite'] == true,
      art: GameArt.fromJson(map['art']),
    );
  }
}

class SavedGame {
  SavedGame({
    required this.id,
    required this.name,
    required this.art,
    required this.favorite,
  });

  final int id;
  String name;
  GameArt art;
  bool favorite;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'art': art.toJson(),
        'favorite': favorite,
      };

  factory SavedGame.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return SavedGame(
      id: map['id'] is num ? (map['id'] as num).toInt() : 0,
      name: map['name'] is String ? map['name'] as String : '',
      art: GameArt.fromJson(map['art']),
      favorite: map['favorite'] == true,
    );
  }
}

class LibraryLoad {
  const LibraryLoad({
    required this.games,
    required this.steamError,
    required this.steamCount,
  });

  final List<Game> games;
  final String steamError;
  final int steamCount;
}

GameArt mergeArt(GameArt primary, GameArt fallback) => GameArt(
      cover: primary.cover ?? fallback.cover,
      background: primary.background ?? fallback.background,
      logo: primary.logo ?? fallback.logo,
      wide: primary.wide ?? fallback.wide,
      icon: primary.icon ?? fallback.icon,
    );

class SteamDetailsUpdate {
  const SteamDetailsUpdate({
    required this.description,
    required this.genres,
    required this.art,
    this.achievementTotal,
    this.achievements,
  });

  final String description;
  final List<String> genres;
  final GameArt art;
  final int? achievementTotal;
  final List<int>? achievements;
}

Game localGame(LocalEntry entry) => Game(
      id: entry.id,
      name: entry.name,
      store: 'Local',
      installed: true,
      favorite: entry.favorite,
      art: entry.art,
      description: '',
      genres: [],
    );

String? formatPlaytime(int minutes) {
  if (minutes <= 0) return null;
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours > 0 && rest > 0) return '$hours h $rest m';
  return hours > 0 ? '$hours h' : '$rest m';
}

String? formatLastPlayed(int? seconds) {
  if (seconds == null || seconds == 0) return null;
  final minutes =
      ((DateTime.now().millisecondsSinceEpoch - seconds * 1000) ~/ 60000);
  if (minutes < 1) return 'Just now';
  if (minutes < 60) return '$minutes minute${minutes == 1 ? '' : 's'} ago';
  final hours = minutes ~/ 60;
  if (hours < 24) return '$hours hour${hours == 1 ? '' : 's'} ago';
  final days = hours ~/ 24;
  if (days == 1) return 'Yesterday';
  if (days < 30) return '$days days ago';
  final months = days ~/ 30;
  if (months < 12) return '$months month${months == 1 ? '' : 's'} ago';
  final years = days ~/ 365;
  return '$years year${years == 1 ? '' : 's'} ago';
}

Game steamGame(SteamGame entry) {
  return Game(
    id: -entry.appid,
    name: entry.name,
    store: 'Steam',
    installed: false,
    favorite: false,
    art: GameArt(
      cover: entry.cover,
      wide: entry.wide,
      icon: entry.icon,
    ),
    description: '',
    genres: [],
    playtime: formatPlaytime(entry.playtimeMinutes),
    lastPlayed: formatLastPlayed(entry.lastPlayedAt),
  );
}

Future<SteamDetailsUpdate> loadSteamDetails(Game game) async {
  final details = await steamGameDetails(-game.id);
  final art = GameArt();
  if (details.background != null) art.background = details.background;
  if (details.logo != null) art.logo = details.logo;
  return SteamDetailsUpdate(
    description: details.description,
    genres: details.genres,
    art: art,
    achievementTotal:
        (details.achievementTotal != null && details.achievementTotal! > 0)
            ? details.achievementTotal
            : null,
    achievements: details.achievements,
  );
}

Future<List<SavedGame>> loadSaved() async {
  try {
    final file = savedGamesFile();
    if (!await file.exists()) return [];
    final raw = jsonDecode(await file.readAsString());
    final list = raw is Map ? raw['games'] : raw;
    if (list is! List) return [];
    return [for (final item in list) SavedGame.fromJson(item)];
  } catch (_) {
    return [];
  }
}

Future<void> _writeSaved(List<SavedGame> games) async {
  final file = savedGamesFile();
  await file.parent.create(recursive: true);
  final json = const JsonEncoder.withIndent('  ')
      .convert({'games': [for (final g in games) g.toJson()]});
  final temp = File('${file.path}.tmp');
  await temp.writeAsString('$json\n');
  await temp.rename(file.path);
}

Future<void> _saveRecord(SavedGame record) async {
  final saved = await loadSaved();
  final index = saved.indexWhere((g) => g.id == record.id);
  if (index >= 0) {
    saved[index] = record;
  } else {
    saved.add(record);
  }
  await _writeSaved(saved);
}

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
    );
  });
}

Future<LocalEntry?> _updateLocalGame(
  int id,
  String name,
  bool favorite,
  GameArt art,
) async {
  final path = libraryFile();
  return _updateLibrary(path, (library) async {
    for (final game in library.games) {
      if (game.id == id) {
        game.name = _trimText(name, game.name, 100);
        game.favorite = favorite;
        game.art = art.copy();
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

Future<void> _launchLocalGame(int id) async {
  final exe = await _findExecutable(id);
  final runtime = await _runtime(exe);
  final dir = File(exe).parent.path;
  try {
    if (runtime == _Runtime.native) {
      final child = await Process.start(exe, [], workingDirectory: dir);
      child.exitCode.then((_) {}, onError: (_) {});
    } else {
      final child =
          await Process.start('wine', [exe], workingDirectory: dir);
      child.exitCode.then((_) {}, onError: (_) {});
    }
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

class _BaseLibrary {
  _BaseLibrary(this.local, this.saved);
  final List<Game> local;
  final List<SavedGame> saved;
}

Future<_BaseLibrary> _baseLibrary() async {
  final localEntries = await loadLocalGames();
  final saved = await loadSaved();
  return _BaseLibrary(
    [for (final entry in localEntries) localGame(entry)],
    saved,
  );
}

List<Game> _combine(_BaseLibrary base, List<Game> steam) {
  final merged = <Game>[];
  for (final game in steam) {
    SavedGame? record;
    for (final item in base.saved) {
      if (item.id == game.id) {
        record = item;
        break;
      }
    }
    if (record != null) {
      merged.add(Game(
        id: game.id,
        name: record.name,
        store: game.store,
        installed: game.installed,
        favorite: record.favorite,
        art: record.art.copy(),
        description: game.description,
        genres: game.genres,
        lastPlayed: game.lastPlayed,
        playtime: game.playtime,
        size: game.size,
        achievements: game.achievements,
        achievementTotal: game.achievementTotal,
      ));
    } else {
      merged.add(game);
    }
  }
  return [...base.local, ...merged];
}

Future<LibraryLoad> loadGames() async {
  final base = await _baseLibrary();
  var steam = <Game>[];
  var steamError = '';
  try {
    final account = await steamAccount();
    if (account != null) {
      steam = [for (final entry in await steamGamesCached()) steamGame(entry)];
    }
  } catch (e) {
    steamError = errorText(e);
  }
  return LibraryLoad(
    games: _combine(base, steam),
    steamError: steamError,
    steamCount: steam.length,
  );
}

Future<LibraryLoad?> refreshSteamGames() async {
  final account = await steamAccount();
  if (account == null) return null;
  final base = await _baseLibrary();
  final steam = [for (final entry in await steamGames()) steamGame(entry)];
  return LibraryLoad(
    games: _combine(base, steam),
    steamError: '',
    steamCount: steam.length,
  );
}

Future<Game?> pickGame() async {
  final selected = await pickFile(title: 'Add a game');
  if (selected == null) return null;
  final entry = await _addLocalGame(selected);
  return localGame(entry);
}

Future<String> playGame(Game game) async {
  if (game.store == 'Local') {
    await _launchLocalGame(game.id);
    return 'Launching ${game.name}…';
  }
  if (game.store == 'Steam') {
    return game.installed
        ? 'Launching ${game.name}…'
        : 'Installing Steam games from Tintcade is not built yet.';
  }
  return game.installed
      ? 'Launching ${game.name}…'
      : 'Installing this game is not built yet.';
}

Future<String> showGameFolder(Game game) async {
  if (game.store != 'Local') return 'This game has no install folder yet.';
  await _revealLocalGame(game.id);
  return '';
}

Future<void> saveGame(Game game) async {
  if (game.store == 'Local') {
    final updated =
        await _updateLocalGame(game.id, game.name, game.favorite, game.art);
    if (updated == null) throw PlatformExceptionText('Unknown game.');
    return;
  }
  await _saveRecord(SavedGame(
    id: game.id,
    name: game.name,
    art: game.art.copy(),
    favorite: game.favorite,
  ));
}

Future<Uint8List> readImageFile(String path) => File(path).readAsBytes();

Future<String?> pickImagePath() => pickFile(
      title: 'Choose image',
      extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'],
    );
