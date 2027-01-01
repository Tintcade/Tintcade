import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/widgets.dart';
import 'package:tintcade/couch_mode/pad.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/download_queue.dart';
import 'package:tintcade/game_action.dart';
import 'package:tintcade/game_detail/manage_dialog.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/game_process.dart';
import 'package:tintcade/pages/dialogs/install_dialog.dart';
import 'package:tintcade/pages/downloads.dart';
import 'package:tintcade/platform.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/store_install.dart';

const _gb = 1024 * 1024 * 1024;

Game _game({bool installed = false, bool outdated = false}) => steamGame(
      SteamGame(appid: 42, name: 'Lantern Coast', playtimeMinutes: 0, cover: '', wide: ''),
    ).copyWith(installed: installed, outdated: outdated);

/// A Steam that remembers what it was told, and says what [states] has next.
class _Steam {
  final asked = <String>[];
  final states = <Map<String, Object?>>[];
  Map<String, Object?> app = {};
  Map<String, Object?> Function(String command) reply = (_) => {'ok': true};

  Future<Map<String, dynamic>?> ask(String command) async {
    final verb = command.split(' ').first;
    if (verb == 'status') {
      final now = states.length > 1 ? states.removeAt(0) : states.single;
      return {
        'apps': [
          {'app': 42, 'folder': 0, ...now},
        ],
      };
    }
    if (verb == 'overview') {
      return {
        'folders': [
          {'index': 0, 'path': '/games/one', 'free': 5 * _gb},
          {'index': 1, 'path': '/games/two', 'free': 90 * _gb},
        ],
        'enabled': true,
        'limit': 0,
      };
    }
    if (verb == 'app') return {'state': 4, 'folder': 0, ...app};
    asked.add(command);
    return reply(command);
  }
}

void main() {
  late _Steam steam;
  setUp(() {
    steam = _Steam();
    steamApps = SteamApps(steam.ask);
  });
  tearDown(() => steamApps = SteamApps((_) async => null));

  SteamJob job(InstallJob what, {Duration settle = Duration.zero}) => SteamJob(
        _game(installed: what.kind != JobKind.install, outdated: true),
        Directory('/games/one'),
        what,
        interval: const Duration(milliseconds: 1),
        settle: settle,
        patience: const Duration(milliseconds: 50),
        finished: (appid, library) async => InstalledSteamGame(
          appid: appid,
          name: 'Lantern Coast',
          installPath: '${library.path}/steamapps/common/Lantern Coast',
        ),
      );

  test('Steam installs into the chosen folder', () async {
    steam.states.addAll([
      {'state': 1},
      {'state': 1026},
      {
        'state': 1026 | 0x100000,
        'downloadDone': 50,
        'downloadTotal': 200,
        'stagingTotal': 400,
      },
      {
        'state': 1026 | 0x200000,
        'downloadDone': 200,
        'downloadTotal': 200,
        'stagingDone': 100,
        'stagingTotal': 400,
      },
      {'state': 4, 'folder': 1},
    ]);
    final install = job(const InstallJob(JobKind.install, folder: 1));
    final seen = <(String, double?)>{};
    final done = await install.run(
      () => seen.add((install.progress.phase, install.progress.fraction)),
    );
    expect(steam.asked, ['install 42 1']);
    expect(seen, {
      ('Queued in Steam', null),
      ('Downloading', .25),
      ('Installing', .25),
    });
    expect((done!.installed, done.outdated), (true, false));
  });

  test('an update waits until Steam began with it', () async {
    steam.states.addAll([
      {'state': 4},
      {'state': 4},
      {'state': 6 | 0x100000, 'downloadDone': 1, 'downloadTotal': 2},
      {'state': 4},
    ]);
    final done =
        await job(InstallJob.update, settle: const Duration(seconds: 5))
            .run(() {});
    expect(steam.asked, ['update 42']);
    expect(done!.outdated, isFalse);
  });

  test('a move ends in the other folder', () async {
    steam.states.addAll([
      {'state': 4},
      {'state': 4, 'moved': 1, 'moveTotal': 4},
      {'state': 4, 'folder': 1},
    ]);
    final fractions = <double?>[];
    final move = job(const InstallJob(JobKind.move, folder: 1));
    expect(await move.run(() => fractions.add(move.progress.fraction)),
        isNotNull);
    expect(steam.asked, ['move 42 1']);
    expect(fractions, [.25]);
  });

  test('what Steam refuses or drops is explained', () async {
    steam.reply = (_) => {'ok': false, 'result': 12};
    steam.states.add({'state': 1});
    await expectLater(
      job(const InstallJob(JobKind.install, folder: 0)).run(() {}),
      throwsA(isA<PlatformExceptionText>().having(
          (e) => '$e', 'text', contains('not enough space'))),
    );
    steam.reply = (_) => {'ok': true};
    steam.states
      ..clear()
      ..addAll([
        {'state': 1},
        {'state': 1026},
        {'state': 1},
      ]);
    await expectLater(
      job(const InstallJob(JobKind.install, folder: 0)).run(() {}),
      throwsA(isA<PlatformExceptionText>()
          .having((e) => '$e', 'text', contains('cancelled'))),
    );
  });

  test('stopping asks for the opposite', () async {
    for (final (kind, pause, command) in [
      (JobKind.install, false, 'uninstall 42'),
      (JobKind.install, true, 'downloading 0'),
      (JobKind.update, false, 'downloading 0'),
      (JobKind.verify, false, 'stop-validate 42'),
      (JobKind.move, false, 'stop-move 42'),
    ]) {
      steam.asked.clear();
      await job(InstallJob(kind, folder: 1)).stop(pause: pause);
      expect(steam.asked, [command]);
    }
  });

  test('an outdated manifest', () {
    bool outdated(Map<String, String> manifest) =>
        steamManifestOutdated(manifest);
    expect(outdated({'StateFlags': '4', 'buildid': '7', 'TargetBuildID': '0'}),
        isFalse);
    expect(outdated({'StateFlags': '4', 'buildid': '7', 'TargetBuildID': '7'}),
        isFalse);
    expect(outdated({'StateFlags': '6', 'buildid': '7'}), isTrue);
    expect(outdated({'StateFlags': '4', 'buildid': '7', 'TargetBuildID': '8'}),
        isTrue);
    // Not there yet, so there is nothing to update.
    expect(outdated({'StateFlags': '1026'}), isFalse);
  });

  test('downloads wait for their hours', () {
    DateTime at(int hour) => DateTime(2026, 5, 4, hour, 30);
    const night = DownloadHours(on: true, from: 22, to: 6);
    expect(night.wait(at(23)), isNull);
    expect(night.wait(at(3)), isNull);
    expect(night.wait(at(12)), DateTime(2026, 5, 4, 22));
    const morning = DownloadHours(on: true, from: 2, to: 8);
    expect(morning.wait(at(5)), isNull);
    expect(morning.wait(at(8)), DateTime(2026, 5, 5, 2));
    expect(const DownloadHours().wait(at(12)), isNull);
    expect(normalizeConfig({
      'downloadHours': {'on': true, 'from': 40, 'to': 'x'},
    }).downloadHours.toJson(), {'on': true, 'from': 23, 'to': 8});
  });

  testWidgets('the queue waits, and starts when told to', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var started = 0;
    final updated = <int>[];
    final queue = DownloadQueue(
      onInstalled: (_) {},
      waitUntil: () => DateTime(2026, 5, 4, 22),
      prepare: (_, _, job) async {
        expect(job.kind, JobKind.update);
        started++;
        throw Exception('Stopped here.');
      },
    );
    addTearDown(queue.dispose);
    final game = _game(installed: true, outdated: true);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DownloadsView(
          queue: queue,
          updates: [game],
          onUpdate: (games) => updated.addAll(games.map((game) => game.id)),
        ),
      ),
    ));
    await tester.tap(find.text('Update'));
    expect(updated, [-42]);
    queue.install(game, 'Steam', InstallJob.update);
    await tester.pump();
    expect(find.textContaining('Waiting until'), findsOneWidget);
    expect(find.text('Updates available'), findsNothing);
    expect(started, 0);
    queue.startNow();
    await tester.pump();
    await tester.pump();
    expect(started, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('a folder has to have room for the game', (tester) async {
    steam.app = {'size': 20 * _gb};
    InstallJob? chosen;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async =>
              chosen = await chooseInstallPlace(context, _game(), 'Steam'),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('It takes 20.0 GB on the disk.'), findsOneWidget);
    expect(find.text('It does not fit there.'), findsOneWidget);
    await tester.tap(find.text('/games/two'));
    await tester.pumpAndSettle();
    expect(find.text('It does not fit there.'), findsNothing);
    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect((chosen!.kind, chosen!.folder), (JobKind.install, 1));
  });

  testWidgets('a controller turns DLC off', (tester) async {
    steam.app = {
      'movable': true,
      'dlc': [
        {'app': 43, 'name': 'Harbour', 'available': true, 'enabled': true},
      ],
    };
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) =>
                ManageDialog(game: _game(installed: true), onJob: (_) {}),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    steer(PadKey.accept);
    await tester.pumpAndSettle();
    for (var i = 0; i < 10; i++) {
      if (FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<MdSwitch>() !=
          null) {
        break;
      }
      steer(PadKey.down);
      await tester.pumpAndSettle();
    }
    steer(PadKey.accept);
    await tester.pumpAndSettle();
    expect(steam.asked, contains('dlc 42 43 0'));
  });

  testWidgets('versions, DLC and the cloud are changed', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    steam.app = {
      'movable': true,
      'beta': '',
      'betas': [
        {'name': 'public', 'about': '', 'flags': 1},
        {'name': 'next', 'about': 'Early changes', 'flags': 2},
      ],
      'lockedBetas': 1,
      'dlc': [
        {'app': 43, 'name': 'Harbour', 'available': true, 'enabled': true},
      ],
      'cloud': {
        'account': true,
        'enabled': true,
        'state': 2,
        'files': 3,
        'total': 100,
        'free': 40,
      },
    };
    final jobs = <JobKind>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => ManageDialog(
                game: _game(installed: true),
                onJob: (job) => jobs.add(job.kind),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Harbour'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Steam Cloud'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('None'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('next').last);
    await tester.pumpAndSettle();
    expect(steam.asked.where((command) => !command.startsWith('languages')), [
      'dlc 42 43 0',
      'cloud 42 0',
      'beta 42 ${base64Encode(utf8.encode('next'))}',
    ]);
    await tester.tap(find.text('Verify files'));
    await tester.pumpAndSettle();
    expect(jobs, [JobKind.verify]);
  });

  testWidgets('a cloud conflict is settled before the game starts',
      (tester) async {
    steam.app = {
      'cloud': {
        'account': true,
        'enabled': true,
        'state': 7,
        'total': 100,
        'free': 40,
        'here': 1000,
        'there': 2000,
      },
    };
    var launched = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GameAction(
          game: _game(installed: true),
          launch: (_) async {
            launched++;
            return GameProcess(Future.value(), (_) async => true);
          },
        ),
      ),
    ));
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(launched, 0);
    expect(steam.asked, isEmpty);
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('This computer'));
    await tester.pumpAndSettle();
    expect(steam.asked, ['keep 42 1']);
    expect(launched, 1);
    await tester.pump(const Duration(seconds: 10));
  });
}
