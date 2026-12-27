import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'achievements.dart';
import 'epic.dart';
import 'game_process.dart';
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
    this.epic,
    this.steamAppId,
    this.installPath,
    this.lastPlayed,
    this.playtime,
    this.size,
    this.achievements,
    this.achievementTotal,
    Map<String, AchievementSet>? achievementSets,
    this.achievementPriority = '',
  }) : achievementSets = achievementSets ?? {};

  final int id;
  String name;
  final String store;
  final EpicEntry? epic;
  final int? steamAppId;
  final String? installPath;
  int? get steamId =>
      steamAppId ?? (store == 'Steam' && id < 0 ? -id : null);
  List<String> get stores => [store, if (store != 'Epic' && epic != null) 'Epic'];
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
  Map<String, AchievementSet> achievementSets;
  String achievementPriority;

  Game copyWith({
    EpicEntry? epic,
    int? steamAppId,
    String? installPath,
    bool? installed,
    String? name,
    bool? favorite,
    GameArt? art,
    String? description,
    List<String>? genres,
    List<int>? achievements,
    int? achievementTotal,
    Map<String, AchievementSet>? achievementSets,
    String? achievementPriority,
  }) {
    return Game(
      id: id,
      name: name ?? this.name,
      store: store,
      epic: epic ?? this.epic,
      steamAppId: steamAppId ?? this.steamAppId,
      installPath: installPath ?? this.installPath,
      installed:
          installed ?? (this.installed || epic?.installPath != null),
      favorite: favorite ?? this.favorite,
      art: art ?? this.art,
      description: description ?? this.description,
      genres: genres ?? this.genres,
      lastPlayed: lastPlayed,
      playtime: playtime,
      size: size,
      achievements: achievements ?? this.achievements,
      achievementTotal: achievementTotal ?? this.achievementTotal,
      achievementSets: achievementSets ?? this.achievementSets,
      achievementPriority: achievementPriority ?? this.achievementPriority,
    );
  }
}

String _priority(dynamic value) {
  if (value is String &&
      (value == 'Steam' || value == 'Epic' || value == 'Total')) {
    return value;
  }
  return '';
}

class LocalEntry {
  LocalEntry({
    required this.id,
    required this.name,
    required this.executable,
    required this.favorite,
    required this.art,
    this.achievementPriority = '',
  });

  final int id;
  String name;
  final String executable;
  bool favorite;
  GameArt art;
  String achievementPriority;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'executable': executable,
        'favorite': favorite,
        'art': art.toJson(),
        if (achievementPriority.isNotEmpty)
          'achievementPriority': achievementPriority,
      };

  factory LocalEntry.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return LocalEntry(
      id: map['id'] is num ? (map['id'] as num).toInt() : 0,
      name: map['name'] is String ? map['name'] as String : '',
      executable: map['executable'] is String ? map['executable'] as String : '',
      favorite: map['favorite'] == true,
      art: GameArt.fromJson(map['art']),
      achievementPriority: _priority(map['achievementPriority']),
    );
  }
}

class SavedGame {
  SavedGame({
    required this.id,
    required this.name,
    required this.art,
    required this.favorite,
    this.achievementPriority = '',
  });

  final int id;
  String name;
  GameArt art;
  bool favorite;
  String achievementPriority;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'art': art.toJson(),
        'favorite': favorite,
        if (achievementPriority.isNotEmpty)
          'achievementPriority': achievementPriority,
      };

  factory SavedGame.fromJson(dynamic raw) {
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return SavedGame(
      id: map['id'] is num ? (map['id'] as num).toInt() : 0,
      name: map['name'] is String ? map['name'] as String : '',
      art: GameArt.fromJson(map['art']),
      favorite: map['favorite'] == true,
      achievementPriority: _priority(map['achievementPriority']),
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
    this.achievementItems,
  });

  final String description;
  final List<String> genres;
  final GameArt art;
  final int? achievementTotal;
  final List<int>? achievements;
  final List<GameAchievement>? achievementItems;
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
      achievementPriority: entry.achievementPriority,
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

String formatSizeBytes(int bytes) {
  const gb = 1024 * 1024 * 1024;
  const mb = 1024 * 1024;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(1)} GB';
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(0)} MB';
  return '${(bytes / 1024).toStringAsFixed(0)} KB';
}

Game steamGame(SteamGame entry, {InstalledSteamGame? installed}) {
  return Game(
    id: -entry.appid,
    name: entry.name,
    store: 'Steam',
    steamAppId: entry.appid,
    installPath: installed?.installPath,
    installed: installed != null,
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
    size: installed?.sizeBytes == null
        ? null
        : formatSizeBytes(installed!.sizeBytes!),
  );
}

Future<SteamDetailsUpdate> loadSteamDetails(Game game) async {
  return loadSteamDetailsForApp(-game.id);
}

Future<SteamDetailsUpdate> loadSteamDetailsForApp(int appid) async {
  final details = await steamGameDetails(appid);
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
    achievementItems: details.achievementItems,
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

Future<GameProcess> _launchLocalGame(int id) async {
  final exe = await _findExecutable(id);
  final runtime = await _runtime(exe);
  final dir = File(exe).parent.path;
  try {
    final child = runtime == _Runtime.native
        ? await Process.start(exe, [], workingDirectory: dir)
        : await Process.start('wine', [exe], workingDirectory: dir);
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

class _BaseLibrary {
  _BaseLibrary(this.local, this.saved);
  final List<Game> local;
  final List<SavedGame> saved;
}

Future<_BaseLibrary> _baseLibrary({bool ignoreTintcadeSystem = false}) async {
  final localEntries =
      ignoreTintcadeSystem ? <LocalEntry>[] : await loadLocalGames();
  final saved = await loadSaved();
  return _BaseLibrary(
    [for (final entry in localEntries) localGame(entry)],
    saved,
  );
}

Map<int, InstalledSteamGame> _installedMap(List<InstalledSteamGame> list) =>
    {for (final game in list) game.appid: game};

List<Game> _steamLibrary(
  List<SteamGame> owned,
  Map<int, InstalledSteamGame> installed,
) {
  final games = <Game>[];
  final seen = <int>{};
  for (final entry in owned) {
    seen.add(entry.appid);
    games.add(steamGame(entry, installed: installed[entry.appid]));
  }
  for (final entry in installed.values) {
    if (seen.contains(entry.appid)) continue;
    games.add(Game(
      id: -entry.appid,
      name: entry.name,
      store: 'Steam',
      steamAppId: entry.appid,
      installPath: entry.installPath,
      installed: true,
      favorite: false,
      art: steamStoreArt(entry.appid),
      description: '',
      genres: [],
      size: entry.sizeBytes == null
          ? null
          : formatSizeBytes(entry.sizeBytes!),
    ));
  }
  return games;
}

String _titleKey(String title) => steamTitleKey(title);

GameArt steamStoreArt(int appid, {String? logo, String? icon}) => GameArt(
      cover: coverUrl(appid),
      wide: wideUrl(appid),
      background: heroUrl(appid),
      logo: logo,
      icon: icon,
    );

List<Game> combineStores(
  List<Game> steam,
  List<EpicEntry> epic, {
  bool useSteamArtForEpic = true,
}) {
  final games = [...steam];
  final candidates = <String, List<int>>{};
  for (var i = 0; i < steam.length; i++) {
    candidates.putIfAbsent(_titleKey(steam[i].name), () => []).add(i);
  }
  final counts = <String, int>{};
  for (final entry in epic) {
    counts.update(_titleKey(entry.title), (n) => n + 1, ifAbsent: () => 1);
  }
  for (final entry in epic) {
    final epicArt = GameArt(
      cover: entry.cover,
      wide: entry.wide,
      background: entry.background ?? entry.wide,
      logo: entry.logo,
    );
    final key = _titleKey(entry.title);
    final match = candidates[key];
    if (key.isNotEmpty && match?.length == 1 && counts[key] == 1) {
      final i = match!.single;
      games[i] = games[i].copyWith(
        epic: entry,
        art: useSteamArtForEpic
            ? games[i].art
            : mergeArt(epicArt, games[i].art),
      );
    } else {
      final cached = useSteamArtForEpic
          ? cachedSteamStoreMatch(entry.title)
          : null;
      final steamAppId = cached != null && cached > 0 ? cached : null;
      games.add(Game(
        id: entry.id,
        name: entry.title,
        store: 'Epic',
        epic: entry,
        steamAppId: steamAppId,
        installed: entry.installPath != null,
        favorite: false,
        art: steamAppId != null
            ? steamStoreArt(steamAppId, logo: entry.logo)
            : epicArt,
        description: entry.description,
        genres: [],
      ));
    }
  }
  return games;
}

GameArt _cleanSavedArt(
  GameArt saved,
  EpicEntry? epic,
  bool preferSteam,
) {
  if (!preferSteam || epic == null) return saved;
  final epicBackground = saved.background == epic.background ||
      saved.background == epic.wide;
  final epicLogo = epic.logo != null && saved.logo == epic.logo;
  if (!epicBackground && !epicLogo) return saved;
  return GameArt(
    cover: saved.cover,
    wide: saved.wide,
    icon: saved.icon,
    background: epicBackground ? null : saved.background,
    logo: epicLogo ? null : saved.logo,
  );
}

List<Game> _combine(
  _BaseLibrary base,
  List<Game> steam,
  List<EpicEntry> epic,
  bool useSteamArtForEpic,
) {
  final saved = {for (final item in base.saved) item.id: item};
  return [
    ...base.local,
    for (final game in combineStores(
      steam,
      epic,
      useSteamArtForEpic: useSteamArtForEpic,
    ))
      if ((saved[game.id] ?? saved[game.epic?.id]) case final record?)
        game.copyWith(
          name: record.name,
          favorite: record.favorite,
          art: mergeArt(
            _cleanSavedArt(
              record.art,
              game.epic,
              useSteamArtForEpic &&
                  (game.store == 'Steam' || game.steamAppId != null),
            ),
            game.art,
          ),
          achievementPriority: record.achievementPriority,
        )
      else
        game,
  ];
}

Future<LibraryLoad> loadGames({
  List<EpicEntry> epic = const [],
  bool useSteamArtForEpic = true,
  bool ignoreTintcadeSystem = false,
}) async {
  final base = await _baseLibrary(ignoreTintcadeSystem: ignoreTintcadeSystem);
  final installed = _installedMap(await installedSteamGames(
    refresh: ignoreTintcadeSystem,
  ));
  var owned = <SteamGame>[];
  var steamError = '';
  try {
    final account = await steamAccount();
    if (account != null) owned = await steamGamesCached();
  } catch (e) {
    steamError = errorText(e);
  }
  final steam = _steamLibrary(owned, installed);
  return LibraryLoad(
    games: _combine(base, steam, epic, useSteamArtForEpic),
    steamError: steamError,
    steamCount: steam.length,
  );
}

Future<LibraryLoad?> refreshSteamGames({
  List<EpicEntry> epic = const [],
  bool useSteamArtForEpic = true,
  bool ignoreTintcadeSystem = false,
}) async {
  final account = await steamAccount();
  if (account == null) return null;
  final base = await _baseLibrary(ignoreTintcadeSystem: ignoreTintcadeSystem);
  final installed = _installedMap(await installedSteamGames(
    refresh: ignoreTintcadeSystem,
  ));
  final steam = _steamLibrary(await steamGames(), installed);
  return LibraryLoad(
    games: _combine(base, steam, epic, useSteamArtForEpic),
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
