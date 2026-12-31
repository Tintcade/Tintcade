part of '../epic.dart';

/// Where the saves of a game are, what the user decided about them and how
/// they were left by the last sync. Times are in seconds since 1970.
class EpicSaveSetup {
  const EpicSaveSetup({
    this.path = '',
    this.on = false,
    this.syncedAt = 0,
    this.here = 0,
    this.cloud = 0,
  });

  final String path;
  final bool on;
  final int syncedAt;

  /// How old the newest save was on this computer and in the cloud then.
  final int here;
  final int cloud;

  EpicSaveSetup copyWith({
    String? path,
    bool? on,
    int? syncedAt,
    int? here,
    int? cloud,
  }) =>
      EpicSaveSetup(
        path: path ?? this.path,
        on: on ?? this.on,
        syncedAt: syncedAt ?? this.syncedAt,
        here: here ?? this.here,
        cloud: cloud ?? this.cloud,
      );

  factory EpicSaveSetup.fromJson(Object? raw) {
    final map = raw is Map ? raw : const {};
    return EpicSaveSetup(
      path: _text(map['path']) ?? '',
      on: map['on'] == true,
      syncedAt: _int(map['syncedAt']) ?? 0,
      here: _int(map['here']) ?? 0,
      cloud: _int(map['cloud']) ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'path': path,
        'on': on,
        'syncedAt': syncedAt,
        'here': here,
        'cloud': cloud,
      };
}

enum EpicSaveState { none, same, hereNewer, cloudNewer, conflict }

/// How the saves compare. The times are 0 where there are none.
class EpicSaveCheck {
  const EpicSaveCheck(
    this.state, {
    this.here = 0,
    this.cloud = 0,
    this.stamp = 0,
  });

  final EpicSaveState state;
  final int here;
  final int cloud;

  /// The time the cloud would give the saves that are here. It is not always
  /// [here], since Legendary is an hour off where clocks change in summer.
  final int stamp;
}

/// Saves that were replaced, kept on this computer.
typedef EpicSaveBackup = ({Directory folder, DateTime at});

typedef LegendaryRun = Future<({int code, String out, String err})> Function(
  List<String> args,
);

Future<({int code, String out, String err})> _legendaryWith(
  List<String> args,
) =>
    _runLegendary(args, timeout: const Duration(minutes: 10));

/// Keeps the saves of Epic's games the same on all of the user's computers.
/// Nothing is replaced before there is a copy of it here.
class EpicSaves {
  EpicSaves({
    this.run = _legendaryWith,
    String Function()? root,
    DateTime Function()? now,
  })  : _root = root ?? legendaryRoot,
        _now = now ?? DateTime.now;

  static const _keptBackups = 3;
  static const _mostToCopy = 1 << 30;

  /// Epic keeps times to the second, and writing saves takes a moment.
  static const _same = 60;

  final LegendaryRun run;
  final String Function() _root;
  final DateTime Function() _now;

  static File setupFile() => File('${configDir().path}/epic-saves.json');
  static Directory backupDir(String app) =>
      Directory('${configDir().path}/epic-save-backups/$app');

  Future<Map<String, dynamic>> _setups() async {
    try {
      final all = jsonDecode(await setupFile().readAsString());
      return all is Map ? all.cast<String, dynamic>() : {};
    } on FileSystemException {
      return {};
    } on FormatException {
      return {};
    }
  }

  Future<EpicSaveSetup> setup(String app) async =>
      EpicSaveSetup.fromJson((await _setups())[app]);

  Future<EpicSaveSetup> _change(
    String app,
    EpicSaveSetup Function(EpicSaveSetup) work,
  ) =>
      inTurn(setupFile().path, () async {
        final all = await _setups();
        final next = work(EpicSaveSetup.fromJson(all[app]));
        all[app] = next.toJson();
        await replaceFile(setupFile(), jsonEncode(all));
        return next;
      });

  /// Another folder starts anew: nothing is known about its saves.
  Future<EpicSaveSetup> usePath(String app, String path) async {
    final folder = Directory(path);
    if (!folder.isAbsolute || path.contains(RegExp(r'[%{}]'))) {
      throw PlatformExceptionText('This is not a folder.');
    }
    return _change(
      app,
      (setup) => setup.path == path ? setup : EpicSaveSetup(path: path),
    );
  }

  Future<EpicSaveSetup> turn(String app, bool on) => _change(app, (setup) {
        if (on && setup.path.isEmpty) {
          throw PlatformExceptionText('Choose the folder of the saves first.');
        }
        return setup.copyWith(on: on);
      });

  Future<String> _legendary(
    List<String> args, {
    bool Function(String said)? enough,
  }) async {
    final result = await run(args);
    final said = '${result.err}\n${result.out}';
    if (enough?.call(said) ?? false) return said;
    if (result.code != 0 || said.contains(RegExp(r'\] (ERROR|CRITICAL):'))) {
      final line = RegExp(r'\] (?:ERROR|CRITICAL): (.*)').firstMatch(said)?[1];
      throw PlatformExceptionText(switch (line) {
        final line? when line.startsWith('Login failed') =>
          'Epic did not answer, or you have to log in to it again.',
        final line? => 'Epic saves: $line',
        _ => 'Epic did not answer.',
      });
    }
    return said;
  }

  /// Where the game keeps its saves, as far as it can be told. Empty when the
  /// user has to look for it. Only looks, and changes nothing.
  Future<String> findPath(String app) async {
    final installs = _json(File('${_root()}/installed.json'));
    final install = installs is Map ? installs[app] : null;
    final known = install is Map ? _text(install['save_path']) : null;
    if (known != null && !known.startsWith(backupDir(app).path)) return known;
    // Legendary tells its guess and asks whether it is right. It ends without
    // an answer, before it keeps anything.
    final guess = RegExp(r'Computed save path: "(.*)"');
    final said = await _legendary(
      ['sync-saves', app, '--skip-upload', '--skip-download'],
      enough: guess.hasMatch,
    );
    final path = guess.firstMatch(said)?[1] ?? '';
    return path.contains(RegExp(r'[%{]')) ? '' : path;
  }

  static int _utc(String text) {
    final time = DateTime.tryParse('${text.replaceFirst(' ', 'T')}Z');
    return time == null ? 0 : time.millisecondsSinceEpoch ~/ 1000;
  }

  /// Compares both, and moves nothing.
  Future<EpicSaveCheck> check(String app) async {
    final setup = await this.setup(app);
    if (setup.path.isEmpty) return const EpicSaveCheck(EpicSaveState.none);
    final said = await _legendary([
      'sync-saves',
      app,
      '--save-path',
      setup.path,
      '--skip-upload',
      '--skip-download',
    ]);
    int date(String of) => _utc(
        RegExp('- $of save date: ([\\d-]+ [\\d:]+)').firstMatch(said)?[1] ??
            '');
    final stamp = date('Local');
    final cloud = date('Cloud');
    final here = await _newest(setup.path);
    if (said.contains('is up to date')) {
      return EpicSaveCheck(EpicSaveState.same, here: here, cloud: here);
    }
    if (said.contains('No cloud or local savegame')) {
      return const EpicSaveCheck(EpicSaveState.none);
    }
    if (stamp == 0 && cloud == 0) {
      throw PlatformExceptionText('Epic did not say anything about the saves.');
    }
    if (here == 0) {
      // Saves that were here and are gone: maybe the folder is another one.
      return EpicSaveCheck(
        setup.here > 0 ? EpicSaveState.conflict : EpicSaveState.cloudNewer,
        cloud: cloud,
      );
    }
    if (cloud == 0) {
      return EpicSaveCheck(EpicSaveState.hereNewer, here: here, stamp: stamp);
    }
    final changedHere = (here - setup.here).abs() > _same;
    final changedThere = (cloud - setup.cloud).abs() > _same;
    return EpicSaveCheck(
      switch ((changedHere, changedThere)) {
        (true, true) => EpicSaveState.conflict,
        (true, false) => EpicSaveState.hereNewer,
        (false, true) => EpicSaveState.cloudNewer,
        (false, false) => EpicSaveState.same,
      },
      here: here,
      cloud: cloud,
      stamp: stamp,
    );
  }

  static Future<int> _newest(String path) async {
    var newest = 0;
    try {
      await for (final file
          in Directory(path).list(recursive: true, followLinks: false)) {
        if (file is! File) continue;
        final time = (await file.stat()).modified.millisecondsSinceEpoch;
        if (time ~/ 1000 > newest) newest = time ~/ 1000;
      }
    } on FileSystemException {
      // There is no folder yet.
    }
    return newest;
  }

  Future<EpicSaveSetup> _synced(String app, {int? here, int? cloud}) async {
    final setup = await this.setup(app);
    final newest = here ?? await _newest(setup.path);
    return _change(
      app,
      (setup) => setup.copyWith(
        syncedAt: _now().millisecondsSinceEpoch ~/ 1000,
        here: newest,
        cloud: cloud ?? newest,
      ),
    );
  }

  /// Does what cannot lose anything. A conflict is returned untouched: only
  /// the user can tell which saves to [keep].
  Future<EpicSaveCheck> sync(String app) async {
    final found = await check(app);
    switch (found.state) {
      case EpicSaveState.none:
      case EpicSaveState.conflict:
        break;
      case EpicSaveState.same:
        await _synced(app, here: found.here, cloud: found.cloud);
      case EpicSaveState.hereNewer:
        await _upload(app, found);
      case EpicSaveState.cloudNewer:
        await _download(app, found);
    }
    return found;
  }

  /// Settles a conflict. What is replaced is copied first.
  Future<void> keep(String app, EpicSaveCheck found, {required bool here}) =>
      here
          ? _upload(app, found, over: true)
          : _download(app, found);

  Future<void> _upload(
    String app,
    EpicSaveCheck found, {
    bool over = false,
  }) async {
    final path = (await setup(app)).path;
    if (over && found.cloud > 0) {
      final folder = await _newBackup(app, 'cloud');
      try {
        await _fetch(app, folder.path);
        if (await _newest(folder.path) == 0) {
          throw PlatformExceptionText('The saves in the cloud are empty.');
        }
      } catch (_) {
        await folder.delete(recursive: true);
        // Legendary remembers the folder it was given last.
        await check(app).then((_) {}, onError: (_) {});
        rethrow;
      }
    }
    final said = await _legendary(
      ['sync-saves', app, '--save-path', path, '--force-upload'],
    );
    if (!said.contains('Finished uploading')) {
      throw PlatformExceptionText(
        said.contains('No files to upload')
            ? 'There are no saves in this folder.'
            : 'The saves were not uploaded.',
      );
    }
    // Legendary does not notice when Epic turned them down.
    final kept = await check(app);
    if (kept.state != EpicSaveState.same && kept.cloud < found.stamp - _same) {
      throw PlatformExceptionText('The cloud did not keep the saves.');
    }
    // The cloud's copy has the time of the newest file.
    await _synced(app, here: found.here, cloud: found.stamp);
    await _dropOldBackups(app);
  }

  Future<void> _fetch(String app, String path) async {
    final said = await _legendary(
      ['sync-saves', app, '--save-path', path, '--force-download'],
    );
    if (!said.contains('Successfully completed savegame download') ||
        said.contains('may be incomplete')) {
      throw PlatformExceptionText('The saves in the cloud did not arrive.');
    }
  }

  Future<void> _download(String app, EpicSaveCheck found) async {
    final path = (await setup(app)).path;
    final backup = found.here > 0 ? await _copyHere(app, path) : null;
    final started = DateTime.now();
    try {
      await _fetch(app, path);
    } catch (_) {
      // Legendary deletes the old files before it has the new ones.
      if (backup != null) {
        await _dropNew(Directory(path), backup, started);
        await _copy(backup, Directory(path));
      }
      rethrow;
    }
    await _synced(app, cloud: found.cloud);
    await _dropOldBackups(app);
  }

  Future<Directory> _newBackup(String app, String of) async {
    final time = _now().toUtc().toIso8601String().substring(0, 23);
    final folder = Directory(
      '${backupDir(app).path}/${time.replaceAll(':', '-')} $of',
    );
    return folder.create(recursive: true);
  }

  Future<Directory> _copyHere(String app, String path) async {
    var size = 0;
    await for (final file
        in Directory(path).list(recursive: true, followLinks: false)) {
      if (file is File) size += await file.length();
      if (size > _mostToCopy) {
        throw PlatformExceptionText(
          'The folder of the saves is too big to keep a copy of, '
          'so nothing was replaced.',
        );
      }
    }
    final folder = await _newBackup(app, 'here');
    try {
      await _copy(Directory(path), folder);
    } catch (_) {
      await folder.delete(recursive: true);
      rethrow;
    }
    return folder;
  }

  /// Removes what half a download left, so that it does not mix with the
  /// saves that were there.
  static Future<void> _dropNew(
    Directory folder,
    Directory backup,
    DateTime since,
  ) async {
    final second = since.subtract(const Duration(seconds: 1));
    if (!await folder.exists()) return;
    await for (final file in folder.list(recursive: true, followLinks: false)) {
      if (file is! File) continue;
      final old = '${backup.path}${file.path.substring(folder.path.length)}';
      if ((await file.stat()).changed.isAfter(second) &&
          !await File(old).exists()) {
        await file.delete();
      }
    }
  }

  static Future<void> _copy(Directory from, Directory to) async {
    await for (final item in from.list(recursive: true, followLinks: false)) {
      final path = '${to.path}${item.path.substring(from.path.length)}';
      if (item is Directory) {
        await Directory(path).create(recursive: true);
      } else if (item is File) {
        await File(path).parent.create(recursive: true);
        final copy = await item.copy(path);
        await copy.setLastModified(await item.lastModified());
      }
    }
  }

  /// The latest first.
  Future<List<EpicSaveBackup>> backups(String app) async {
    final found = <EpicSaveBackup>[];
    try {
      await for (final folder in backupDir(app).list(followLinks: false)) {
        if (folder is! Directory) continue;
        final name = folder.path.split('/').last;
        final time = RegExp(r'^(\d{4}-\d\d-\d\d)T(\d\d)-(\d\d)-([\d.]+) ')
            .firstMatch(name);
        if (time == null) continue;
        found.add((
          folder: folder,
          at: DateTime.parse('${time[1]}T${time[2]}:${time[3]}:${time[4]}Z')
              .toLocal(),
        ));
      }
    } on FileSystemException {
      return const [];
    }
    return found..sort((a, b) => b.at.compareTo(a.at));
  }

  Future<void> _dropOldBackups(String app) async {
    for (final old in (await backups(app)).skip(_keptBackups)) {
      await old.folder.delete(recursive: true);
    }
  }

  /// Puts old saves back in place of those that are here now, which are kept
  /// as well. The next sync asks before it uploads them.
  Future<void> restore(String app, EpicSaveBackup backup) async {
    final path = (await setup(app)).path;
    if (path.isEmpty) return;
    if (await _newest(path) > 0) await _copyHere(app, path);
    await _copy(backup.folder, Directory(path));
    await _change(app, (setup) => setup.copyWith(here: 0, cloud: 0));
  }
}

final epicSaves = EpicSaves();
