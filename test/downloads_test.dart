import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/download_queue.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/pages.dart';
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

  test('Aurelia reports bytes, speed, time and errors', () {
    final progress = InstallProgress();
    progress.aurelia(
      '{"event":"progress","state":"downloading","bytes_downloaded":128,"total_bytes":512,"speed_bps":1048576,"eta_seconds":90}',
    );
    expect(progress.fraction, .25);
    expect(progress.speed, 1);
    expect(progress.seconds, 90);
    progress.aurelia(
      '{"event":"error","error":"Steam is open","hint":"Close Steam."}',
    );
    expect(progress.failure, 'Steam is open Close Steam.');
    progress.aurelia('{"event":"result","status":"installed","app_id":42}');
    expect(progress.installedApp, 42);
  });

  testWidgets('empty queue and keyboard retry', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var attempts = 0;
    final queue = DownloadQueue(
      onInstalled: (_) => fail('Unexpected install'),
      prepare: (_, _) async {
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
        onInstalled: installed.add,
        prepare: (game, store) async =>
            StoreInstall(game, store, launcher.path, folder, folder),
      );
    });
    tearDown(() async {
      queue.dispose();
      await folder.delete(recursive: true);
    });

    test('Steam pause, resume and stop use the same account', () async {
      await launcher.writeAsString(r'''#!/bin/sh
set -eu
cd "$AURELIA_CONFIG_DIR"
echo "$*" >> calls
case "$2" in
  list) if test -f paused; then echo '[{"app_id":42,"state":"paused"}]'; else echo '[]'; fi ;;
  pause) echo '{"event":"pausing","app_id":42}'; touch paused signal ;;
  stop) echo '{"event":"stopping","app_id":42}'; touch signal ;;
  42|resume)
    echo '{"event":"progress","bytes_downloaded":256,"total_bytes":512}' >&2
    while ! test -f signal; do sleep .02; done
    mv signal received
    exit 83 ;;
  *) exit 1 ;;
esac
''');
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
      expect(installed, isEmpty);
      expect(await File('${folder.path}/calls').readAsLines(), [
        'install list --json',
        'install 42 --json',
        'install pause 42 --json',
        'install list --json',
        'install resume 42 --json',
        'install stop 42 --json',
      ]);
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
