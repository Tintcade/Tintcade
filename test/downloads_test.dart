import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/download_queue.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/pages.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/store_install.dart';
import 'package:tintcade/tokens.dart';

Game sample({String store = 'Steam', bool epic = false, int id = -42}) => Game(
  id: id,
  name: 'Sample game',
  store: store,
  steamAppId: 42,
  epic: epic ? const EpicEntry('Example', 'Sample game') : null,
  installed: false,
  favorite: false,
  art: GameArt(),
  description: '',
  genres: [],
);

Future<void> until(DownloadQueue queue, bool Function() condition) async {
  if (condition()) return;
  final ready = Completer<void>();
  void check() {
    if (condition() && !ready.isCompleted) ready.complete();
  }

  queue.addListener(check);
  try {
    await ready.future.timeout(const Duration(seconds: 6));
  } finally {
    queue.removeListener(check);
  }
}

void main() {
  test('Steam art alone never offers a Steam install', () {
    expect(installStores(sample(store: 'Epic', epic: true)), ['Epic']);
    expect(installStores(sample(epic: true)), ['Steam', 'Epic']);
    expect(installStores(sample()), ['Steam']);
  });

  testWidgets('the store picker returns the selected launcher', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    for (final (label, store) in [
      ('Steam', 'Steam'),
      ('Epic Games', 'Epic'),
      ('Cancel', null),
    ]) {
      final result = chooseInstallStore(context, sample(epic: true));
      await tester.pumpAndSettle();
      final dialog = tester.widget<Dialog>(find.byType(Dialog));
      expect(dialog.backgroundColor, C.surfaceContainer);
      expect(dialog.elevation, 0);
      if (store == 'Steam') {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      } else {
        await tester.tap(find.text(label));
      }
      await tester.pumpAndSettle();
      expect(await result, store);
    }
  });

  test('Steam progress is worded for people', () {
    SteamInstallProgress at({
      bool active = true,
      bool paused = false,
      int received = 0,
      int total = 0,
      bool needsUser = false,
    }) =>
        (
          active: active,
          paused: paused,
          received: received,
          total: total,
          bytesPerSecond: 2.0 * 1024 * 1024,
          seconds: 90,
          state: '',
          needsUser: needsUser,
        );
    final progress = InstallProgress();
    for (final (now, phase, fraction) in [
      (at(active: false), 'Queued in Steam', null),
      (at(), 'Preparing', null),
      (at(received: 128, total: 512), 'Downloading', .25),
      (at(received: 128, total: 512, paused: true), 'Paused in Steam', .25),
      (at(received: 512, total: 512), 'Installing', 1.0),
      (at(needsUser: true), 'Waiting for you in Steam', null),
    ]) {
      progress.steam(now);
      expect((progress.phase, progress.fraction), (phase, fraction));
    }
    expect((progress.speed, progress.seconds), (2, 90));
  });

  testWidgets('empty queue and keyboard retry', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var attempts = 0;
    final queue = DownloadQueue(
      onInstalled: (_) => fail('Unexpected install'),
      prepare: (_, _, _) async {
        attempts++;
        throw Exception('Sign in first.');
      },
    );
    addTearDown(queue.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DownloadsView(queue: queue)),
      ),
    );
    expect(find.text('No downloads yet.'), findsOneWidget);
    queue.install(sample(), 'Steam');
    await tester.pump();
    await tester.pump();
    expect(find.text('Sign in first.'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(attempts, 2);
    await tester.tap(find.bySemanticsLabel('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel download'));
    await tester.pumpAndSettle();
    expect(queue.active, isNull);
  });

  group('local launcher fixtures', () {
    late Directory folder;
    late File launcher;
    late DownloadQueue queue;
    final installed = <Game>[];
    setUp(() async {
      installed.clear();
      folder = await Directory.systemTemp.createTemp('tintcade-download-');
      launcher = File('${folder.path}/launcher');
      await launcher.create();
      await Process.run('chmod', ['700', launcher.path]);
      queue = DownloadQueue(
        onInstalled: (item) => installed.add(item.game),
        prepare: (game, store, _) async =>
            EpicInstall(game, launcher.path, folder, folder),
      );
    });
    tearDown(() async {
      queue.dispose();
      await folder.delete(recursive: true);
    });

    group('Steam', () {
      late File manifest;
      late List<String> asked;
      late Map<String, Object?> answer, start;
      setUp(() async {
        manifest = File('${folder.path}/steamapps/appmanifest_42.acf');
        await manifest.parent.create();
        asked = [];
        start = {'result': 'started'};
        answer = {'active': true, 'received': 256, 'total': 512};
        final steam = SteamInstaller((body, {arguments = const {}}) async {
          expect(arguments, {'appid': 42});
          for (final (call, name) in [
            ('OpenInstallWizard', 'start'),
            ('ResumeAppUpdate', 'resume'),
            ('PauseAppUpdate', 'pause'),
            ('OpenUninstallWizard', 'cancel'),
          ]) {
            if (!body.contains(call)) continue;
            asked.add(name);
            if (name == 'start') {
              if (start['result'] == 'started') {
                await manifest.writeAsString('"StateFlags" "1026"');
              }
              return start;
            }
            return null;
          }
          return answer;
        });
        queue = DownloadQueue(
          onInstalled: (item) => installed.add(item.game),
          prepare: (game, _, _) async => SteamInstall(
            game,
            folder,
            connect: () async => steam,
            libraries: () => [folder.path],
            interval: const Duration(milliseconds: 10),
          ),
        );
      });

      test('pauses, resumes and cancels from Tintcade', () async {
        queue.install(sample(), 'Steam');
        await until(queue, () => queue.active?.progress.fraction == .5);
        queue.toggle();
        await until(queue, () => queue.active?.state == DownloadState.paused);
        queue.toggle();
        await until(
          queue,
          () =>
              queue.active?.state == DownloadState.running &&
              queue.active?.progress.fraction == .5,
        );
        queue.remove(queue.active!);
        await until(queue, () => queue.active == null);
        expect(asked, ['start', 'pause', 'resume', 'cancel']);
        expect(installed, isEmpty);
      });

      test('a full disk is explained', () async {
        const gb = 1024 * 1024 * 1024;
        start = {'result': 'space', 'required': 20 * gb, 'available': 5 * gb};
        queue.install(sample(), 'Steam');
        await until(queue, () => queue.active?.state == DownloadState.error);
        expect(queue.active!.error, startsWith('Not enough space: 20'));
      });

      test('cancelling in Steam ends it here too', () async {
        queue.install(sample(), 'Steam');
        await until(queue, () => queue.active?.progress.fraction == .5);
        await manifest.delete();
        await until(queue, () => queue.active?.state == DownloadState.error);
        expect(queue.active!.error, 'The install was cancelled in Steam.');
      });
    });

    test('Epic interrupts workers and verifies the resumed install', () async {
      await launcher.writeAsString(r'''#!/bin/sh
set -eu
cd "$LEGENDARY_CONFIG_PATH"
test "$*" = "-y install Example --base-path $PWD --skip-dlcs"
if test ! -f interrupted; then
  trap 'touch interrupted; exit 130' INT
  echo 'Download size: 12.00 MiB' >&2
  echo 'Progress: 50.00% (1/2), Running for 00:00:10, ETA: 00:00:10' >&2
  echo 'Downloaded: 6.00 MiB, Written: 6.00 MiB' >&2
  echo 'Download - 1.50 MiB/s (raw) / 2.00 MiB/s (decompressed)' >&2
  while :; do sleep .05; done
fi
printf '{"Example":{"title":"Sample game","install_path":"%s","executable":"game.exe"}}' "$PWD" > installed.json
''');
      queue.install(sample(epic: true), 'Epic');
      await until(queue, () => queue.active?.progress.speed == 1.5);
      expect(queue.active!.progress.received, 6 * 1024 * 1024);
      expect(queue.active!.progress.fraction, .5);
      expect(queue.active!.progress.seconds, 10);
      queue.toggle();
      await until(queue, () => queue.active?.state == DownloadState.paused);
      queue.toggle();
      await until(queue, () => queue.active == null);
      expect(installed.single.epic?.installPath, folder.path);
      expect(queue.completed.single.game.installed, isTrue);
    });

    test('a zero exit without Epic registration fails', () async {
      await launcher.writeAsString('#!/bin/sh\nexit 0\n');
      queue.install(sample(epic: true), 'Epic');
      await until(queue, () => queue.active?.state == DownloadState.error);
      expect(installed, isEmpty);
      expect(queue.completed, isEmpty);
    });
  }, skip: !Platform.isLinux);
}
