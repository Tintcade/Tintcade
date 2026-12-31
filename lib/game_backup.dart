import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'files.dart';
import 'folder_copy.dart';
import 'game_library.dart';
import 'notifications.dart';
import 'platform.dart' show PlatformExceptionText, freeBytes;
import 'steam.dart';
import 'store_install.dart';

const _about = 'tintcade-backup.json';

/// Kept free on a disk that something is copied to.
const _reserve = 64 * 1024 * 1024;

/// A copy of a Steam game in a folder of its own, laid out like one of Steam's
/// libraries. The file that describes it is written last, so a folder without
/// it is no backup.
class GameBackup {
  const GameBackup({
    required this.folder,
    required this.appid,
    required this.name,
    required this.installDir,
    required this.size,
    required this.files,
    required this.at,
    this.programs = const [],
    this.links = const {},
  });

  final Directory folder;
  final int appid;
  final String name;

  /// The name of the game's folder in Steam's library.
  final String installDir;
  final int size;
  final int files;
  final DateTime at;

  /// Files that can be run and links, which not every disk can remember.
  final List<String> programs;
  final Map<String, String> links;

  Directory get content =>
      Directory('${folder.path}/steamapps/common/$installDir');
  File get manifest =>
      File('${folder.path}/steamapps/appmanifest_$appid.acf');

  String get date => '$at'.substring(0, 16);

  Map<String, dynamic> toJson() => {
        'version': 1,
        'store': 'Steam',
        'appid': appid,
        'name': name,
        'installDir': installDir,
        'size': size,
        'files': files,
        'at': at.toUtc().toIso8601String(),
        'programs': programs,
        'links': links,
      };

  /// Null when [folder] is no backup, or not a complete one.
  static Future<GameBackup?> read(Directory folder) async {
    try {
      final raw =
          jsonDecode(await File('${folder.path}/$_about').readAsString());
      if (raw is! Map || raw['version'] != 1 || raw['store'] != 'Steam') {
        return null;
      }
      final installDir = raw['installDir'], links = raw['links'];
      final appid = raw['appid'], size = raw['size'], files = raw['files'];
      if (installDir is! String ||
          !isFileName(installDir) ||
          appid is! int ||
          appid <= 0 ||
          size is! int ||
          files is! int) {
        return null;
      }
      return GameBackup(
        folder: folder,
        appid: appid,
        name: '${raw['name']}',
        installDir: installDir,
        size: size,
        files: files,
        at: (DateTime.tryParse('${raw['at']}') ?? DateTime(1970)).toLocal(),
        programs: [
          for (final path in raw['programs'] is List ? raw['programs'] : const [])
            if (path is String && staysInside(path)) path,
        ],
        links: {
          if (links is Map)
            for (final MapEntry(:key, :value) in links.entries)
              if (key is String && value is String && staysInside(key))
                key: value,
        },
      );
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// [folder] itself or the backups right in it, the latest first.
  static Future<List<GameBackup>> find(Directory folder) async {
    if (await read(folder) case final own?) return [own];
    final found = <GameBackup>[];
    try {
      await for (final entry in folder.list(followLinks: false)) {
        if (entry is! Directory || entry.path.endsWith(partEnding)) continue;
        if (await read(entry) case final backup?) found.add(backup);
      }
    } on FileSystemException {
      // It may not be looked into.
    }
    return found..sort((a, b) => b.at.compareTo(a.at));
  }
}

/// Where the backup of [game] goes in [folder].
Directory backupFolder(Directory folder, Game game) {
  final name = game.name
      .replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[ .]+|[ .]+$'), '');
  final short = name.length > 80 ? name.substring(0, 80).trim() : name;
  return Directory(
    '${folder.path}/${short.isEmpty ? 'Game' : short} (${game.steamId})',
  );
}

File _manifestIn(Directory library, int appid) =>
    File('${library.path}/steamapps/appmanifest_$appid.acf');

/// What both ways of copying have in common.
abstract class _CopyJob extends StoreInstall {
  _CopyJob(super.game, super.destination, this.job, this.free);

  final InstallJob job;
  final Future<int?> Function(String path) free;
  FolderCopy? _copy;
  bool _stopped = false;
  bool _keep = true;
  PartFolder get _part;

  int get _appid => game.steamId!;

  /// Copies [from] into [to]. False when it was stopped.
  Future<bool> _run(
    Directory from,
    Directory to,
    FolderContents contents,
    void Function() onProgress,
  ) async {
    final copy = _copy = FolderCopy(from, to, contents);
    if (_stopped) copy.stop();
    final there = await copy.alreadyThere();
    final needed = contents.size - there + _reserve;
    final room = await free(to.path);
    if (room != null && room < needed) {
      throw PlatformExceptionText(
        'Not enough space: ${formatSizeBytes(needed)} needed, '
        '${formatSizeBytes(room)} free.',
      );
    }
    progress
      ..phase = 'Copying'
      ..total = contents.size;
    final clock = Stopwatch()..start();
    var counted = 0, since = 0;
    await copy.run(() {
      final time = clock.elapsedMilliseconds;
      if (time - since >= 1000) {
        progress.speed =
            (copy.written - counted) / 1024 / 1024 / (time - since) * 1000;
        counted = copy.written;
        since = time;
      }
      final left = contents.size - copy.done;
      progress
        ..received = copy.done
        ..fraction = contents.size > 0 ? copy.done / contents.size : null
        ..seconds = progress.speed > 0
            ? (left / 1024 / 1024 / progress.speed).round()
            : null;
      onProgress();
    });
    progress
      ..speed = 0
      ..seconds = null;
    return !_stopped;
  }

  @override
  Future<void> stop({required bool pause}) async {
    _keep = pause;
    _stopped = true;
    _copy?.stop();
  }

  @override
  Future<void> leave() => stop(pause: true);

  @override
  Future<void> discard() => _part.remove();

  Future<Game?> _ended() async {
    if (!_keep) await discard();
    return null;
  }
}

/// Copies an installed Steam game and its manifest to another folder.
class BackupJob extends _CopyJob {
  BackupJob(super.game, super.destination, super.job, super.free);

  static Future<BackupJob> prepare(
    Game game,
    InstallJob job, {
    Future<int?> Function(String path) free = freeBytes,
  }) async {
    final path = job.path;
    if (path == null || game.installPath == null || game.steamId == null) {
      throw PlatformExceptionText('This game cannot be backed up.');
    }
    if (!await Directory(path).exists()) {
      throw PlatformExceptionText('The folder $path is not there.');
    }
    return BackupJob(game, Directory(path), job, free);
  }

  late final _target = backupFolder(destination, game);
  @override
  late final _part = PartFolder(_target);

  Future<(String, Map<String, String>)> _manifest(File file) async {
    final String text;
    try {
      text = await file.readAsString();
    } on FileSystemException {
      throw PlatformExceptionText('Steam has no record of this game.');
    }
    final data = parseSteamManifest(text);
    final state = int.tryParse(data['StateFlags'] ?? '') ?? 0;
    if (state & SteamAppState.installed == 0 || SteamAppState.busy(state)) {
      throw PlatformExceptionText(
        'Steam is changing this game. Wait until it is done.',
      );
    }
    return (text, data);
  }

  @override
  Future<Game?> run(void Function() onProgress) async {
    progress.phase = 'Looking at the files';
    onProgress();
    final content = Directory(game.installPath!);
    // <library>/steamapps/common/<game>
    final library = content.parent.parent.parent;
    final file = _manifestIn(library, _appid);
    final (text, before) = await _manifest(file);
    final installDir = content.uri.pathSegments
        .lastWhere((part) => part.isNotEmpty, orElse: () => '');
    if (!isFileName(installDir)) {
      throw PlatformExceptionText('This game cannot be backed up.');
    }
    await _checkTarget();
    final contents = await listFolder(content);
    if (_stopped) return _ended();
    await _part.claim();
    final backup = GameBackup(
      folder: _part.folder,
      appid: _appid,
      name: game.name,
      installDir: installDir,
      size: contents.size,
      files: contents.files.length,
      at: DateTime.now(),
      programs: [for (final file in contents.files) if (file.runs) file.path],
      links: contents.links,
    );
    if (!await _run(content, backup.content, contents, onProgress)) {
      return _ended();
    }
    progress.phase = 'Finishing';
    onProgress();
    final (_, after) = await _manifest(file);
    if (after['buildid'] != before['buildid']) {
      throw PlatformExceptionText(
        'Steam updated the game while it was copied. Try again.',
      );
    }
    await replaceFile(backup.manifest, text);
    await replaceFile(
      File('${_part.folder.path}/$_about'),
      const JsonEncoder.withIndent('  ').convert(backup.toJson()),
    );
    await writeOut(_part.folder);
    await _checkTarget();
    await _part.finish(replace: job.replace);
    return game;
  }

  /// Only a backup of the same game is ever replaced, once the user agreed.
  Future<void> _checkTarget() async {
    if (await FileSystemEntity.type(_target.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return;
    }
    final old = await GameBackup.read(_target);
    if (old == null || old.appid != _appid) {
      throw PlatformExceptionText(
        'There is something else at ${_target.path} already.',
      );
    }
    if (!job.replace) {
      throw PlatformExceptionText('There is a backup of this game already.');
    }
  }
}

/// Puts the files of a backup back into one of Steam's libraries.
class RestoreJob extends _CopyJob {
  RestoreJob(
    super.game,
    super.destination,
    super.job,
    this.backup,
    super.free, {
    SteamApps? apps,
    this.libraries = steamLibraryRoots,
    this.finished = recordSteamInstall,
  }) : _apps = apps ?? steamApps;

  static Future<RestoreJob> prepare(Game game, InstallJob job) async {
    final from = job.from, path = job.path;
    final backup =
        from == null ? null : await GameBackup.read(Directory(from));
    if (backup == null || path == null || backup.appid != game.steamId) {
      throw PlatformExceptionText('This is not a complete backup.');
    }
    return RestoreJob(game, Directory(path), job, backup, freeBytes);
  }

  /// Games whose files are back and that Steam is finishing.
  static final _handed = <int>{};

  final GameBackup backup;
  final SteamApps _apps;
  final List<String> Function() libraries;
  final Future<InstalledSteamGame> Function(int appid, Directory library)
      finished;
  SteamJob? _steam;

  late final _target = Directory(
    '${destination.path}/steamapps/common/${backup.installDir}',
  );
  @override
  late final _part = PartFolder(_target);

  @override
  Future<Game?> run(void Function() onProgress) async {
    if (_handed.contains(_appid)) return _finishWithSteam(onProgress);
    progress.phase = 'Looking at the files';
    onProgress();
    if (!await Directory('${destination.path}/steamapps').exists()) {
      throw PlatformExceptionText('Steam has no library in that folder.');
    }
    for (final root in {destination.path, ...libraries()}) {
      if (await _manifestIn(Directory(root), _appid).exists()) {
        throw PlatformExceptionText('Steam has this game installed already.');
      }
    }
    await _checkTarget();
    final contents = await listFolder(backup.content);
    if (contents.size != backup.size ||
        contents.files.length != backup.files ||
        !await backup.manifest.exists()) {
      throw PlatformExceptionText(
        'Files of this backup are missing or changed.',
      );
    }
    if (_stopped) return _ended();
    await _target.parent.create();
    await _part.claim();
    if (!await _run(backup.content, _part.folder, contents, onProgress)) {
      return _ended();
    }
    progress.phase = 'Finishing';
    onProgress();
    await markPrograms(_part.folder, backup.programs);
    await makeLinks(_part.folder, backup.links);
    await writeOut(_part.folder);
    await _checkTarget();
    await _part.finish();
    // A running Steam only looks for files it was told about.
    if (await _folder() != null) {
      _handed.add(_appid);
      return _finishWithSteam(onProgress);
    }
    await replaceFile(
      _manifestIn(destination, _appid),
      await backup.manifest.readAsString(),
    );
    final entry = await finished(_appid, destination);
    notifications.notify(
      title: game.name,
      body: 'Steam lists it the next time it starts.',
      icon: 'download',
    );
    return game.copyWith(installed: true, installPath: entry.installPath);
  }

  Future<void> _checkTarget() async {
    if (await FileSystemEntity.type(_target.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw PlatformExceptionText(
        'There is a folder at ${_target.path} already. Nothing was changed.',
      );
    }
  }

  /// The number the running Steam has for the library.
  Future<int?> _folder() async {
    final here = await _real(destination.path);
    for (final folder in (await _apps.downloads())?.folders ?? const []) {
      if (await _real(folder.path) == here) return folder.index;
    }
    return null;
  }

  static Future<String> _real(String path) async {
    try {
      return await Directory(path).resolveSymbolicLinks();
    } on FileSystemException {
      return path;
    }
  }

  /// Steam finds the files, checks them and only gets what is newer.
  Future<Game?> _finishWithSteam(void Function() onProgress) async {
    final folder = await _folder();
    if (folder == null) {
      throw PlatformExceptionText('Open Steam and try again.');
    }
    final steam = _steam = SteamJob(
      game,
      destination,
      InstallJob(JobKind.install, folder: folder),
      apps: _apps,
      finished: finished,
    );
    if (_stopped) return null;
    final installed = await steam.run(() {
      progress.take(steam.progress);
      onProgress();
    });
    if (installed != null || !_keep) _handed.remove(_appid);
    return installed;
  }

  @override
  Future<void> stop({required bool pause}) async {
    if (_steam case final steam?) {
      _keep = pause;
      return steam.stop(pause: pause);
    }
    await super.stop(pause: pause);
  }

  @override
  Future<void> leave() async =>
      _steam == null ? super.leave() : _steam!.leave();

  @override
  Future<void> discard() async {
    // From here on it is an install of Steam, which cleans up by itself.
    if (_handed.remove(_appid)) return _apps.uninstall(_appid);
    await super.discard();
  }
}
