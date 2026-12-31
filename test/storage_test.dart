import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/download_queue.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/pages/storage.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/storage.dart';
import 'package:tintcade/store_install.dart';
import 'package:tintcade/uninstall_games.dart';

Game steam(int appid, String name, String root) => Game(
      id: -appid,
      name: name,
      store: 'Steam',
      steamAppId: appid,
      installed: true,
      installPath: '$root/steamapps/common/$name',
      favorite: false,
      art: GameArt(),
      description: '',
      genres: [],
    );

Game epic(String name, String path) => Game(
      id: name.hashCode,
      name: name,
      store: 'Epic',
      epic: EpicEntry(name, name, installPath: path),
      installed: true,
      favorite: false,
      art: GameArt(),
      description: '',
      genres: [],
    );

const gb = 1024 * 1024 * 1024;

void main() {
  final games = [
    steam(1, 'Small', '/a'),
    steam(2, 'Big', '/a'),
    steam(3, 'Far', '/b'),
    epic('Epic one', '/c/Epic one'),
  ];

  Future<List<StorageFolder>> read(List<Game> games) => readStorage(
        games,
        installed: () async => [
          for (final (appid, size) in [(1, 1 * gb), (2, 5 * gb), (3, 2 * gb)])
            InstalledSteamGame(
              appid: appid,
              name: '',
              installPath: '',
              sizeBytes: size,
            ),
        ],
        libraries: () => ['/a', '/b', '/empty'],
        space: (_) async => (total: 100 * gb, free: 40 * gb),
      );

  test('games are sorted by size in the folder they are in', () async {
    final folders = await read(games);
    expect(
      [for (final folder in folders) (folder.path, folder.steam)],
      [('/a', true), ('/b', true), ('/empty', true), ('/c', false)],
    );
    expect(folders.first.games.map((item) => item.game.name), ['Big', 'Small']);
    expect(folders.first.size, 6 * gb);
    expect(folders.last.games.single.size, isNull);
  });

  test('disks and folders are measured', () async {
    final temp = await Directory.systemTemp.createTemp('tintcade-storage');
    addTearDown(() => temp.delete(recursive: true));
    await File('${temp.path}/x').writeAsBytes(List.filled(300000, 1));
    final space = await diskSpace(temp.path);
    expect(space!.total, greaterThan(space.free));
    expect(await folderSize(temp.path), greaterThan(290000));
    expect(await diskSpace('${temp.path}/not there'), isNull);
  });

  testWidgets('several games are moved or uninstalled at once',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final queue = DownloadQueue(onInstalled: (_) {});
    addTearDown(queue.dispose);
    final jobs = <(List<String>, JobKind, int?, String?)>[];
    final removed = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StoragePage(
          games: () => games,
          queue: queue,
          onJobs: (games, job) => jobs.add((
            [for (final game in games) game.name],
            job.kind,
            job.folder,
            job.path,
          )),
          read: read,
          measure: (_) async => 3 * gb,
          space: (_) async => (total: 100 * gb, free: 50 * gb),
          places: ({required steam}) async => steam
              ? [
                  (folder: 0, path: '/a', free: 40 * gb),
                  (folder: 1, path: '/b', free: 1 * gb),
                  (folder: 2, path: '/empty', free: 40 * gb),
                ]
              : [(folder: null, path: '/d', free: 40 * gb)],
          uninstall: (context, games, {size = ''}) async {
            removed.addAll([for (final game in games) game.name, size]);
            return games;
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Restore a backup'), findsOneWidget);
    expect(find.text('40.0 GB free of 100.0 GB'), findsWidgets);
    for (final name in ['Big', 'Small', 'Epic one']) {
      await tester.scrollUntilVisible(find.text(name), 60,
          scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text(name));
      await tester.pump();
    }
    await tester.tap(find.text('Move'));
    await tester.pumpAndSettle();
    // They do not fit on the second one, and are in the first one already.
    expect(find.text('Not enough space'), findsOneWidget);
    await tester.tap(find.text('Not enough space'));
    await tester.tap(find.text('/empty').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('/d'));
    await tester.pumpAndSettle();
    expect(jobs.map((job) => job.$2), everyElement(JobKind.move));
    expect(jobs.first.$1, ['Big', 'Small']);
    expect((jobs.first.$3, jobs.first.$4), (2, null));
    expect((jobs.last.$1.single, jobs.last.$3, jobs.last.$4),
        ('Epic one', null, '/d'));

    await tester.tap(find.text('Uninstall'));
    await tester.pumpAndSettle();
    expect(removed, ['Big', 'Small', 'Epic one', '9.0 GB']);
    expect(find.text('Big'), findsNothing);
    expect(find.text('50.0 GB free of 100.0 GB'), findsWidgets);
    expect(find.text('Far'), findsOneWidget);
  });

  testWidgets('uninstalling asks once and goes on after a failure',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    final tried = <String>[];
    Future<List<Game>> start() => uninstallGames(
          context,
          games.take(3).toList(),
          size: '8 GB',
          browserOff: () async => true,
          ready: (_, {owner}) async => true,
          uninstall: (game) async {
            tried.add(game.name);
            if (game.name == 'Big') throw Exception('no');
            return true;
          },
        );
    var asked = start();
    await tester.pumpAndSettle();
    expect(find.textContaining('about 8 GB'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await asked, isEmpty);
    expect(tried, isEmpty);
    asked = start();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Uninstall'));
    await tester.pumpAndSettle();
    expect([for (final game in await asked) game.name], ['Small', 'Far']);
    expect(tried, ['Small', 'Big', 'Far']);
    await tester.pump(const Duration(seconds: 10));
  }, skip: !Platform.isLinux);
}
