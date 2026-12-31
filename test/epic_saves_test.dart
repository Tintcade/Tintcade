import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/notifications.dart';
import 'package:tintcade/pages/epic_saves.dart';
import 'package:tintcade/platform.dart' show PlatformExceptionText;

const app = 'boats';

/// Answers like Legendary's `sync-saves`, with a folder for the cloud.
class FakeLegendary {
  FakeLegendary(this.root);

  final Directory root;
  Directory get cloud => Directory('${root.path}/cloud/u/savesync/$app');
  File get installed => File('${root.path}/installed.json');
  final calls = <List<String>>[];

  bool offline = false;

  /// The chunks of a save are missing.
  bool broken = false;

  static String _date(DateTime time) =>
      '${time.toUtc()}'.split('.').first.replaceFirst('Z', '');

  static DateTime? _newest(String path) {
    final folder = Directory(path);
    if (!folder.existsSync()) return null;
    final times = [
      for (final file in folder.listSync(recursive: true))
        if (file is File) file.lastModifiedSync(),
    ]..sort();
    return times.lastOrNull;
  }

  static void _copy(Directory from, String to, DateTime time) {
    for (final file in from.listSync(recursive: true).whereType<File>()) {
      final copy = File('$to${file.path.substring(from.path.length)}')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(file.readAsBytesSync());
      copy.setLastModifiedSync(time);
    }
  }

  Future<({int code, String out, String err})> run(List<String> args) async {
    calls.add(args);
    ({int code, String out, String err}) says(List<String> lines,
            [int code = 0]) =>
        (code: code, out: '', err: lines.map((l) => '[cli] $l').join('\n'));
    if (offline) {
      return says(
          ['ERROR: Login failed! Cannot continue with download process.'], 1);
    }
    final installs = jsonDecode(installed.readAsStringSync()) as Map;
    final game = installs[app] as Map;
    if (args.contains('--save-path')) {
      game['save_path'] = args[args.indexOf('--save-path') + 1];
      installed.writeAsStringSync(jsonEncode(installs));
    }
    final path = game['save_path'] as String?;
    if (path == null) {
      return says(
          ['INFO: Computed save path: "${root.path}/pfx/Saves"', 'EOFError'], 1);
    }
    final copies = cloud.existsSync()
        ? (cloud.listSync()..sort((a, b) => a.path.compareTo(b.path)))
        : <FileSystemEntity>[];
    final last = copies.lastOrNull as Directory?;
    final there = last == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            int.parse(last.path.split('/').last));
    final here = _newest(path);
    if (args.contains('--force-download')) {
      final folder = Directory(path);
      if (folder.existsSync()) folder.deleteSync(recursive: true);
      if (broken) {
        folder.createSync(recursive: true);
        File('$path/half.sav').writeAsStringSync('half');
        return says(['ERROR: Download failed, status code: 404']);
      }
      _copy(last!, path, there!);
      return says(['INFO: Successfully completed savegame download.']);
    }
    if (args.contains('--force-upload')) {
      if (here == null) return says(['INFO: No files to upload. If you']);
      final second = here.millisecondsSinceEpoch ~/ 1000 * 1000;
      _copy(Directory(path), '${cloud.path}/$second', here);
      return says(['INFO: Finished uploading savegame.']);
    }
    if (here == null && there == null) {
      return says(['INFO: No cloud or local savegame found.']);
    }
    if (here != null &&
        there != null &&
        here.difference(there).abs() < const Duration(minutes: 1)) {
      return says(['INFO: Save game for "Boats" is up to date, skipping...']);
    }
    return says([
      '- Cloud save date: ${there == null ? 'N/A' : _date(there)}',
      '- Local save date: ${here == null ? 'N/A' : _date(here)}',
    ]);
  }
}

void main() {
  late Directory root;
  late FakeLegendary epic;
  late EpicSaves saves;
  late String mine, other;

  final day = DateTime(2026, 3, 4, 12);

  void write(String folder, String text, int hours) => File('$folder/a/1.sav')
    ..createSync(recursive: true)
    ..writeAsStringSync(text)
    ..setLastModifiedSync(day.add(Duration(hours: hours)));

  String read(String folder) => File('$folder/a/1.sav').readAsStringSync();

  /// Another computer plays and uploads.
  Future<void> elsewhere(String text, int hours) async {
    write(other, text, hours);
    await saves.run(
        ['sync-saves', app, '--save-path', other, '--force-upload']);
    await saves
        .run(['sync-saves', app, '--save-path', mine, '--skip-upload', '--skip-download']);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('tintcade-saves-');
    addTearDown(() => root.deleteSync(recursive: true));
    mine = '${root.path}/mine';
    other = '${root.path}/other';
    Directory(mine).createSync();
    epic = FakeLegendary(root);
    epic.installed.writeAsStringSync(jsonEncode({
      app: {'app_name': app, 'title': 'Boats', 'install_path': '${root.path}/game'},
    }));
    saves = EpicSaves(run: epic.run, root: () => root.path);
    for (final file in [EpicSaves.setupFile()]) {
      if (file.existsSync()) file.deleteSync();
    }
    final old = EpicSaves.backupDir(app);
    if (old.existsSync()) old.deleteSync(recursive: true);
  });

  test('the folder is only found, and off until the user agrees', () async {
    final before = epic.installed.readAsStringSync();
    expect(await saves.findPath(app), endsWith('Saves'));
    expect(epic.installed.readAsStringSync(), before);
    expect((await saves.setup(app)).on, isFalse);
    await expectLater(
        saves.turn(app, true), throwsA(isA<PlatformExceptionText>()));
    await expectLater(saves.usePath(app, '/home/{EpicID}/x'),
        throwsA(isA<PlatformExceptionText>()));
    expect((await saves.check(app)).state, EpicSaveState.none);
  });

  test('saves go up, come down, and nothing is asked without a reason',
      () async {
    await saves.usePath(app, mine);
    expect((await saves.sync(app)).state, EpicSaveState.none);
    write(mine, 'one', 1);
    expect((await saves.sync(app)).state, EpicSaveState.hereNewer);
    expect((await saves.sync(app)).state, EpicSaveState.same);
    await elsewhere('two', 5);
    expect((await saves.sync(app)).state, EpicSaveState.cloudNewer);
    expect(read(mine), 'two');
    expect((await saves.backups(app)).length, 1);
    expect(read((await saves.backups(app)).single.folder.path), 'one');
    write(mine, 'three', 9);
    expect((await saves.sync(app)).state, EpicSaveState.hereNewer);
    expect((await saves.setup(app)).syncedAt, greaterThan(0));
  });

  test('two changes are a conflict, and what loses is kept', () async {
    await saves.usePath(app, mine);
    write(mine, 'one', 1);
    await saves.sync(app);
    write(mine, 'here', 4);
    await elsewhere('there', 6);
    for (var i = 0; i < 2; i++) {
      final found = await saves.sync(app);
      expect(found.state, EpicSaveState.conflict);
      expect(read(mine), 'here');
    }
    // The older one wins, over the newer cloud.
    await saves.keep(app, await saves.check(app), here: true);
    expect(read(mine), 'here');
    final kept = (await saves.backups(app)).single.folder;
    expect(read(kept.path), 'there');
    expect(jsonDecode(epic.installed.readAsStringSync())[app]['save_path'], mine);
    await elsewhere('again', 12);
    write(mine, 'mine again', 11);
    final found = await saves.check(app);
    expect(found.state, EpicSaveState.conflict);
    await saves.keep(app, found, here: false);
    expect(read(mine), 'again');
    expect(await saves.check(app).then((one) => one.state), EpicSaveState.same);
  });

  test('a first sync with saves on both sides asks', () async {
    write(mine, 'here', 4);
    await saves.usePath(app, mine);
    await elsewhere('there', 1);
    expect((await saves.sync(app)).state, EpicSaveState.conflict);
    expect(read(mine), 'here');
  });

  test('a download that fails puts everything back', () async {
    await saves.usePath(app, mine);
    write(mine, 'one', 1);
    await saves.sync(app);
    await elsewhere('two', 5);
    epic.broken = true;
    await expectLater(
        saves.sync(app), throwsA(isA<PlatformExceptionText>()));
    expect(read(mine), 'one');
    expect(File('$mine/half.sav').existsSync(), isFalse);
    // What the cloud has cannot be copied, so it is not replaced either.
    write(mine, 'three', 8);
    final uploads = epic.calls.length;
    await expectLater(saves.keep(app, await saves.check(app), here: true),
        throwsA(isA<PlatformExceptionText>()));
    expect(epic.calls.skip(uploads).any((c) => c.contains('--force-upload')),
        isFalse);
    expect(jsonDecode(epic.installed.readAsStringSync())[app]['save_path'], mine);
  });

  test('old saves come back and only the last few are kept', () async {
    await saves.usePath(app, mine);
    write(mine, 'one', 1);
    await saves.sync(app);
    await elsewhere('two', 5);
    await saves.sync(app);
    await saves.restore(app, (await saves.backups(app)).single);
    expect(read(mine), 'one');
    expect((await saves.check(app)).state, EpicSaveState.conflict);
    var second = 0;
    final later = EpicSaves(
      run: epic.run,
      root: () => root.path,
      now: () => DateTime.now().add(Duration(seconds: second += 5)),
    );
    for (var i = 0; i < 5; i++) {
      await later.keep(app, await later.check(app), here: false);
    }
    expect((await later.backups(app)).length, 3);
  });

  Game game({bool cloud = true}) => Game(
        id: 5,
        name: 'Boats',
        store: 'Epic',
        installed: true,
        favorite: false,
        art: GameArt(),
        description: '',
        genres: [],
        epic: EpicEntry(
          app,
          'Boats',
          installPath: '/games/boats',
          cloudSaves: cloud,
        ),
      );

  testWidgets('a conflict is asked about before the game starts',
      (tester) async {
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (c) {
        context = c;
        return const SizedBox();
      })),
    ));
    await tester.runAsync(() async {
      await saves.usePath(app, mine);
      write(mine, 'here', 4);
      await elsewhere('there', 1);
      // Off: nothing is even looked at.
      expect(await settleEpicSaves(context, game(), saves: saves), isTrue);
      await saves.turn(app, true);
      expect(await settleEpicSaves(context, game(cloud: false), saves: saves),
          isTrue);
    });
    Future<void> settle() async {
      for (var i = 0; i < 80; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 4)));
        await tester.pump(const Duration(milliseconds: 30));
      }
    }

    bool? started;
    void start() => settleEpicSaves(context, game(), saves: saves)
        .then((goes) => started = goes);
    start();
    await settle();
    expect(find.text('Which saves do you want?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle();
    expect(started, isFalse);
    expect(read(mine), 'here');

    start();
    await settle();
    await tester.tap(find.text('Epic’s cloud'));
    await settle();
    expect(started, isTrue);
    expect(read(mine), 'there');

    epic.offline = true;
    final said = notifications.items.length;
    await tester.runAsync(() async {
      expect(await settleEpicSaves(context, game(), saves: saves), isTrue);
      await uploadEpicSaves(game(), saves: saves, wait: Duration.zero);
    });
    expect(notifications.items.length, greaterThan(said));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the page shows the folder first and syncs when told to',
      (tester) async {
    write(mine, 'one', 1);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: EpicSavesDialog(
          game: game(),
          saves: saves,
          pick: () async => mine,
        ),
      ),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 80; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 4)));
        await tester.pump(const Duration(milliseconds: 30));
      }
    }

    await settle();
    expect(find.textContaining('pfx/Saves'), findsOneWidget);
    expect(find.text('Sync now'), findsNothing);
    await tester.tap(find.text('Change'));
    await settle();
    await tester.tap(find.text('Use this folder'));
    await settle();
    await tester.tap(find.text('Sync now'));
    await settle();
    expect(find.text('Uploaded the saves of this computer.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
