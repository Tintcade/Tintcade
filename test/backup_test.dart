import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/download_queue.dart';
import 'package:tintcade/folder_copy.dart';
import 'package:tintcade/game_backup.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/pages/backup.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/store_install.dart';

Game sample({String? path, int appid = 42}) => Game(
      id: -appid,
      name: 'Half: a/b?',
      store: 'Steam',
      steamAppId: appid,
      installed: path != null,
      installPath: path,
      favorite: false,
      art: GameArt(),
      description: '',
      genres: [],
    );

String manifest({int state = 4, int build = 7}) => '"AppState"\n{\n'
    '\t"appid"\t\t"42"\n\t"name"\t\t"Half"\n\t"StateFlags"\t\t"$state"\n'
    '\t"installdir"\t\t"Half Game"\n\t"buildid"\t\t"$build"\n}\n';

Future<int?> plenty(String _) async => 1 << 50;

/// Lets files be read and written, which test time does not.
Future<void> files(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump();
  }
}

void main() {
  late Directory temp;
  late Directory library;
  late Directory content;
  late Directory disk;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('tintcade-backup-test');
    library = Directory('${temp.path}/library');
    content = Directory('${library.path}/steamapps/common/Half Game');
    disk = await Directory('${temp.path}/disk').create();
    await Directory('${content.path}/bin/empty').create(recursive: true);
    await File('${content.path}/bin/run.sh').writeAsString('#!/bin/sh\n');
    await Process.run('chmod', ['755', '${content.path}/bin/run.sh']);
    await File('${content.path}/data.pak')
        .writeAsBytes(List.generate(3 * 1024 * 1024 + 17, (i) => i & 255));
    await Link('${content.path}/lib.so').create('bin/run.sh');
    await Link('${content.path}/away').create('../../../../secret');
    await File('${library.path}/steamapps/appmanifest_42.acf')
        .writeAsString(manifest());
  });

  tearDown(() => temp.delete(recursive: true));

  Future<BackupJob> backup({bool replace = false}) => BackupJob.prepare(
        sample(path: content.path),
        InstallJob(JobKind.backup, path: disk.path, replace: replace),
        free: plenty,
      );
  final name = 'Half a b (42)';

  RestoreJob restore(GameBackup from, Directory to, SteamAsk steam) =>
      RestoreJob(
        sample(),
        to,
        InstallJob(JobKind.restore, path: to.path, from: from.folder.path),
        from,
        plenty,
        apps: SteamApps(steam),
        libraries: () => [to.path],
        finished: (appid, library) async => InstalledSteamGame(
          appid: appid,
          name: 'Half',
          installPath: '${library.path}/steamapps/common/Half Game',
        ),
      );

  test('a game is backed up and comes back the same', () async {
    final job = await backup();
    var told = 0;
    expect(await job.run(() => told++), isNotNull);
    expect(told, greaterThan(2));
    expect(job.progress.fraction, 1);
    expect(disk.listSync().single.path, '${disk.path}/$name');
    final made = (await GameBackup.find(disk)).single;
    expect((made.appid, made.name, made.files), (42, 'Half: a/b?', 2));
    expect(made.size, 3 * 1024 * 1024 + 17 + 10);
    expect(made.programs, ['bin/run.sh']);
    expect(await made.manifest.readAsString(), manifest());

    final other = Directory('${temp.path}/other');
    await Directory('${other.path}/steamapps').create(recursive: true);
    final back = restore(made, other, (_) async => null);
    final game = await back.run(() {});
    final folder = '${other.path}/steamapps/common/Half Game';
    expect((game!.installed, game.installPath), (true, folder));
    expect(
      await File('$folder/data.pak').readAsBytes(),
      await File('${content.path}/data.pak').readAsBytes(),
    );
    expect(Directory('$folder/bin/empty').existsSync(), isTrue);
    expect(File('$folder/bin/run.sh').statSync().mode & 0x49, isNot(0));
    expect(Link('$folder/lib.so').targetSync(), 'bin/run.sh');
    // It would lead out of the game.
    expect(Link('$folder/away').existsSync(), isFalse);
    expect(File('$folder/.made-by-tintcade').existsSync(), isFalse);
    expect(
      await File('${other.path}/steamapps/appmanifest_42.acf').readAsString(),
      manifest(),
    );
    // Never over an installed game.
    await expectLater(
      restore(made, other, (_) async => null).run(() {}),
      throwsA(isA<Exception>()),
    );
  });

  test('a running Steam finishes what was restored', () async {
    await (await backup()).run(() {});
    final made = (await GameBackup.find(disk)).single;
    final other = Directory('${temp.path}/other');
    await Directory('${other.path}/steamapps').create(recursive: true);
    final asked = <String>[];
    var state = 1;
    final job = restore(made, other, (command) async {
      asked.add(command.split(' ').first);
      if (command == 'overview') {
        return {
          'folders': [
            {'index': 3, 'path': other.path, 'free': 1},
          ],
        };
      }
      if (command == 'install 42 3') {
        state = 4;
        return {'ok': true};
      }
      return {
        'apps': [
          {'state': state, 'folder': 3},
        ],
      };
    });
    final run = job.run(() {});
    expect((await run.timeout(const Duration(seconds: 20)))!.installed, isTrue);
    expect(asked, contains('install'));
    // Steam writes that one itself.
    expect(
      File('${other.path}/steamapps/appmanifest_42.acf').existsSync(),
      isFalse,
    );
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('nothing is overwritten without being asked for', () async {
    final taken = await Directory('${disk.path}/$name').create();
    await File('${taken.path}/mine.txt').writeAsString('mine');
    await expectLater((await backup()).run(() {}), throwsA(isA<Exception>()));
    // Even then it has to be a backup.
    await expectLater(
      (await backup(replace: true)).run(() {}),
      throwsA(isA<Exception>()),
    );
    expect(File('${taken.path}/mine.txt').readAsStringSync(), 'mine');
    await taken.delete(recursive: true);

    await (await backup()).run(() {});
    await expectLater((await backup()).run(() {}), throwsA(isA<Exception>()));
    await File('${content.path}/new.txt').writeAsString('new');
    await (await backup(replace: true)).run(() {});
    expect((await GameBackup.find(disk)).single.files, 3);
    expect(disk.listSync(), hasLength(1));
  });

  test('stopping removes only what the backup made', () async {
    final other = await File('${disk.path}/keep.txt').create();
    final foreign =
        await Directory('${disk.path}/$name$partEnding').create();
    await expectLater((await backup()).run(() {}), throwsA(isA<Exception>()));
    expect(foreign.existsSync(), isTrue);
    await foreign.delete();

    final job = await backup();
    final run = job.run(() {});
    await job.stop(pause: true);
    expect(await run, isNull);
    await job.discard();
    expect(disk.listSync().single.path, other.path);

    // What was copied before it was paused is not copied again.
    final half = PartFolder(Directory('${disk.path}/$name'));
    await half.claim();
    final place =
        Directory('${half.folder.path}/steamapps/common/Half Game');
    await place.create(recursive: true);
    final data = File('${content.path}/data.pak');
    await data.copy('${place.path}/data.pak');
    await File('${place.path}/data.pak')
        .setLastModified(await data.lastModified());
    final copy = FolderCopy(content, place, await listFolder(content));
    expect(await copy.alreadyThere(), 3 * 1024 * 1024 + 17);
    await copy.run(() {});
    expect(copy.written, 10);
  });

  test('too little space and a busy Steam are told before copying', () async {
    final small = await BackupJob.prepare(
      sample(path: content.path),
      InstallJob(JobKind.backup, path: disk.path),
      free: (_) async => 1000,
    );
    await expectLater(
      small.run(() {}),
      throwsA(predicate((error) => '$error'.contains('Not enough space'))),
    );
    await small.discard();
    expect(disk.listSync(), isEmpty);
    await File('${library.path}/steamapps/appmanifest_42.acf')
        .writeAsString(manifest(state: 1024 | 4 | 256));
    await expectLater(
      (await backup()).run(() {}),
      throwsA(predicate((error) => '$error'.contains('Steam is changing'))),
    );
  });

  test('a damaged or made up backup is refused', () async {
    await (await backup()).run(() {});
    final made = (await GameBackup.find(disk)).single;
    final other = Directory('${temp.path}/other');
    await Directory('${other.path}/steamapps').create(recursive: true);
    await File('${made.content.path}/data.pak').writeAsString('short');
    await expectLater(
      restore(made, other, (_) async => null).run(() {}),
      throwsA(predicate((error) => '$error'.contains('missing or changed'))),
    );
    expect(Directory('${other.path}/steamapps/common').existsSync(), isFalse);
    final about = File('${made.folder.path}/tintcade-backup.json');
    await about.writeAsString(jsonEncode({
      ...jsonDecode(await about.readAsString()) as Map,
      'installDir': '../../elsewhere',
    }));
    expect(await GameBackup.read(made.folder), isNull);
    expect(staysInside('a/../../b'), isFalse);
    expect(staysInside('/etc/passwd'), isFalse);
  });

  test('the queue cleans up after a backup that was paused', () async {
    final queue = DownloadQueue(
      prepare: (game, store, job) => BackupJob.prepare(game, job, free: plenty),
      onInstalled: (_) {},
      // Copying does not wait for the hours for downloads.
      waitUntil: () => DateTime.now().add(const Duration(hours: 1)),
    );
    addTearDown(queue.dispose);
    final half = PartFolder(Directory('${disk.path}/$name'));
    await half.claim();
    await File('${library.path}/steamapps/appmanifest_42.acf').delete();
    queue.install(
      sample(path: content.path),
      'Steam',
      InstallJob(JobKind.backup, path: disk.path),
    );
    for (var i = 0; i < 200 && queue.active?.error == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(queue.active!.state, DownloadState.error);
    queue.remove(queue.active!);
    for (var i = 0; i < 200 && disk.listSync().isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(disk.listSync(), isEmpty);
  });

  testWidgets('an older backup is only replaced when the user says so',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    await tester.runAsync(() async => (await backup()).run(() {}));
    for (final (label, replaced) in [('Keep it', false), ('Replace', true)]) {
      final asked = askBackup(
        context,
        sample(path: content.path),
        pick: () async => disk.path,
      );
      await files(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect((await asked)?.replace ?? false, replaced);
    }
  });
}
