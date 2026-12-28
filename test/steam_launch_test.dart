import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/steam.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('steam-launch-');
  });
  tearDown(() => root.delete(recursive: true));

  test('only fresh launch failures for this app end the wait', () async {
    final log = File('${root.path}/console_log.txt');
    const failed =
        'GameAction [AppID 945360, ActionID 1] : LaunchApp failed with AppError_18 with ""\r\n';
    await log.writeAsString(failed);
    final launch = SteamLaunchLog(log);
    await log.writeAsString(
      failed.replaceFirst('945360', '9453601'),
      mode: FileMode.append,
    );
    await launch.check(945360);
    await log.writeAsString(failed, mode: FileMode.append);
    await expectLater(
      followSteamGame(945360, log: launch, startTimeout: Duration.zero),
      throwsA(predicate((e) => e.toString().contains('AppError_18'))),
    );
  }, skip: !Platform.isLinux);

  test('a fresh manifest missing from Steam prompts before handoff', () async {
    final apps = Directory('${root.path}/steamapps')..createSync();
    final index = File('${apps.path}/libraryfolders.vdf');
    String library(String entries) =>
        '"libraryfolders" { "0" { "path" "${root.path}" "apps" { $entries } } }';
    await index.writeAsString(library('"123" "456"'));
    await File(
      '${apps.path}/appmanifest_945360.acf',
    ).writeAsString('"AppState"\n{\n"appid" "945360"\n"StateFlags" "4"\n}\n');
    final script = File('${root.path}/steam.sh');
    final calls = File('${root.path}/calls');
    final stopped = File('${root.path}/stopped');
    await script.writeAsString(r'''#!/bin/sh
echo "$*" >> calls
if [ "$1" = "-shutdown" ]; then touch stopped; fi
''');
    await Process.run('chmod', ['700', script.path]);
    final client = SteamClient(
      existingRoot: () => root.path,
      processRunning: () => !stopped.existsSync(),
      stateDir: root,
    );
    addTearDown(client.dispose);
    try {
      await client.launchGame(945360, source: steamSourceExisting);
      fail('The running client has not indexed the manifest.');
    } on SteamRestartRequired catch (request) {
      expect(calls.existsSync(), isFalse);
      await request.closeSteam();
    }
    expect(await calls.readAsLines(), ['-shutdown']);
    await client.launchGame(945360, source: steamSourceExisting);
    for (var i = 0; i < 100 && calls.readAsLinesSync().length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(calls.readAsLinesSync().last, endsWith('steam://rungameid/945360'));
    await stopped.delete();
    await index.writeAsString(library('"945360" "1171334782"'));
    expect(
      await client.launchGame(945360, source: steamSourceExisting),
      isTrue,
    );
    for (var i = 0; i < 100 && calls.readAsLinesSync().length < 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(calls.readAsLinesSync().last, 'steam://rungameid/945360');
  }, skip: !Platform.isLinux);
}
