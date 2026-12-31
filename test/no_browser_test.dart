import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/platform.dart' show PlatformExceptionText;
import 'package:tintcade/steam.dart';
import 'package:tintcade/store_install.dart';

Game _game() => Game(
      id: -570,
      store: 'Steam',
      name: 'Dota',
      description: '',
      art: GameArt(),
      steamAppId: 570,
      genres: const [],
      installed: false,
      favorite: false,
    );

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('no-browser-'));
  tearDown(() => dir.delete(recursive: true));

  Future<String> script(String name, String body) async {
    final file = File('${dir.path}/$name');
    await file.writeAsString('#!/bin/sh\n$body\n');
    await Process.run('chmod', ['755', file.path]);
    return file.path;
  }

  test('only a newer Aurelia starts games without a sign-in', () async {
    final newer = await script('newer', '[ "\$1 \$2" = "accounts --help" ]');
    final older = await script('older', 'echo unrecognized >&2; exit 2');
    expect(await aureliaUsesSteamAccount(newer), isTrue);
    expect(await aureliaUsesSteamAccount(older), isFalse);
    expect(await aureliaUsesSteamAccount('${dir.path}/missing'), isFalse);
  });

  test('reads the compatibility tools picked in Steam', () {
    const config = '''
"InstallConfigStore"
{
	"Software"
	{
		"Valve"
		{
			"Steam"
			{
				"CompatToolMapping"
				{
					"0"
					{
						"name"		"proton_experimental"
						"priority"		"75"
					}
					"570"
					{
						"name"		"GE-Proton10-4"
						"priority"		"250"
					}
				}
			}
		}
	}
}
''';
    expect(
      steamCompatTools(config, 570),
      (game: 'GE-Proton10-4', all: 'proton_experimental'),
    );
    expect(steamCompatTools(config, 10).game, isNull);
    expect(steamCompatTools('', 10), (game: null, all: null));
  });

  test('shows the progress Aurelia reports', () {
    final progress = InstallProgress();
    expect(progress.aurelia('Downloading'), isFalse);
    expect(progress.aurelia('{"event":"message","message":"x"}'), isFalse);
    expect(progress.aurelia('{broken'), isFalse);
    expect(
      progress.aurelia(jsonEncode({
        'event': 'progress',
        'state': 'downloading',
        'bytes_downloaded': 256,
        'total_bytes': 1024,
        'speed_bps': 2 * 1024 * 1024,
        'eta_seconds': 9,
      })),
      isTrue,
    );
    expect(progress.fraction, 0.25);
    expect(progress.speed, 2);
    expect(progress.seconds, 9);
    expect(progress.phase, 'Downloading');
  });

  group('A game started by Aurelia', () {
    test('reports why it did not start', () async {
      final process = await Process.start(await script(
        'aurelia',
        'echo \'{"error":"no license for app 10","type":"x"}\' >&2; exit 3',
      ), const []);
      await expectLater(
        aureliaGameProcess(process, 10).exited,
        throwsA(isA<PlatformExceptionText>()
            .having((e) => '$e', 'text', contains('no license'))),
      );
    });

    test('is stopped without stopping Aurelia', () async {
      final process = await Process.start(await script(
        'aurelia',
        'sleep 60 & wait \$!; echo saved > "${dir.path}/saved"; exit 1',
      ), const []);
      final game = aureliaGameProcess(process, 10);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await game.signal(false), isTrue);
      await game.exited.timeout(const Duration(seconds: 5));
      expect(await File('${dir.path}/saved').exists(), isTrue);
    });
  }, skip: !Platform.isLinux);

  group('An install by Aurelia', () {
    AureliaInstall install(String binary, {List<int>? finished}) =>
        AureliaInstall(
          _game(),
          dir,
          aurelia: (binary: binary, configDir: dir, environment: const {}),
          linux: true,
          finished: () async => finished?.add(1),
        );

    test('asks for the Linux build and records the game', () async {
      final game = Directory('${dir.path}/steamapps/common/dota');
      final binary = await script('aurelia', '''
echo "\$@" > "${dir.path}/args"
echo '{"event":"progress","state":"downloading","bytes_downloaded":5,"total_bytes":10}' >&2
mkdir -p "${game.path}"
printf '"AppState"\\n{\\n"appid" "570"\\n"name" "Dota"\\n"installdir" "dota"\\n"StateFlags" "4"\\n}\\n' > "${dir.path}/steamapps/appmanifest_570.acf"
''');
      final finished = <int>[];
      var updates = 0;
      final done =
          await install(binary, finished: finished).run(() => updates++);
      expect(done?.installPath, game.path);
      expect(updates, 1);
      expect(finished, hasLength(1));
      expect(
        (await File('${dir.path}/args').readAsString()).trim(),
        'install 570 --json --restart-steam --library ${dir.path} '
        '--platform linux',
      );
    });

    test('says what went wrong, and still starts Steam again', () async {
      final finished = <int>[];
      final failing = install(
        await script('aurelia', 'echo \'{"error":"disk full"}\'; exit 1'),
        finished: finished,
      );
      await expectLater(
        failing.run(() {}),
        throwsA(isA<PlatformExceptionText>()
            .having((e) => '$e', 'text', contains('disk full'))),
      );
      expect(finished, hasLength(1));
    });

    test('forgets its files when it is cancelled, not when paused', () async {
      final binary = await script('aurelia', '''
echo "\$@" >> "${dir.path}/args"
[ "\$2" = forget ] && exit 0
trap 'exit 130' INT
while :; do sleep 0.05; done
''');
      Future<String> args() => File('${dir.path}/args').readAsString();
      for (final pause in [true, false]) {
        final running = install(binary);
        final result = running.run(() {});
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await running.stop(pause: pause);
        expect(await result, isNull);
        expect(
          await args(),
          pause
              ? isNot(contains('forget'))
              : contains('install forget 570 --delete-files'),
        );
      }
    });
  }, skip: !Platform.isLinux);

  group('An install by Steam itself', () {
    late List<String> steps;
    late File manifest;
    setUp(() {
      steps = [];
      manifest = File('${dir.path}/steamapps/appmanifest_570.acf');
    });

    Future<Map<String, String>> saved() async =>
        parseSteamManifest(await manifest.readAsString());

    SteamQueueInstall install({Future<void> Function()? close}) =>
        SteamQueueInstall(
          _game(),
          dir,
          folder: 'dota',
          interval: const Duration(milliseconds: 5),
          closeSteam: close ?? () async => steps.add('close'),
          startSteam: () async => steps.add(
            manifest.existsSync() ? 'start ${(await saved())['StateFlags']}' : 'start',
          ),
        );

    Future<void> steamWrites(String from, String to) async =>
        manifest.writeAsString(
          (await manifest.readAsString()).replaceFirst(from, to),
        );

    test('puts the game on its list while Steam is closed', () async {
      final running = install();
      final result = running.run(() {});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(steps, ['close', 'start 1026']);
      expect((await saved())['installdir'], 'dota');
      expect((await saved())['appid'], '570');
      await steamWrites(
        '"AutoUpdateBehavior"',
        '"BytesToDownload" "100"\n"BytesDownloaded" "25"\n"AutoUpdateBehavior"',
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(running.progress.fraction, 0.25);
      expect(running.progress.phase, 'Downloading');
      await Directory('${dir.path}/steamapps/common/dota').create(recursive: true);
      await steamWrites('1026', '4');
      expect((await result)?.installPath, endsWith('/common/dota'));
    });

    test('is paused, resumed and cancelled in that list', () async {
      final first = install();
      final paused = first.run(() {});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await first.stop(pause: true);
      expect(await paused, isNull);
      expect((await saved())['StateFlags'], '2');
      expect((await saved())['AutoUpdateBehavior'], '1');

      final second = install();
      final cancelled = second.run(() {});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect((await saved())['StateFlags'], '1026');
      expect((await saved())['AutoUpdateBehavior'], '0');
      final partial = Directory('${dir.path}/steamapps/downloading/570');
      await partial.create(recursive: true);
      final mine = File('${dir.path}/steamapps/common/dota/mine.txt');
      await mine.create(recursive: true);
      await second.stop(pause: false);
      expect(await cancelled, isNull);
      expect(await manifest.exists(), isFalse);
      expect(await partial.exists(), isFalse);
      expect(await mine.exists(), isTrue);
      expect(steps.last, 'start');
    });

    test('keeps when the user wants it updated through a pause', () async {
      final first = install();
      final paused = first.run(() {});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await steamWrites(
        RegExp('"AutoUpdateBehavior"\\s+"0"')
            .firstMatch(await manifest.readAsString())![0]!,
        '"AutoUpdateBehavior" "2"',
      );
      await first.stop(pause: true);
      await paused;
      expect((await saved())['AutoUpdateBehavior'], '1');
      final second = install();
      final resumed = second.run(() {});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect((await saved())['AutoUpdateBehavior'], '2');
      await second.stop(pause: false);
      await resumed;
    });

    test('changes nothing when Steam cannot be closed', () async {
      final failing = install(
        close: () async => throw PlatformExceptionText('Close your game.'),
      );
      await expectLater(
        failing.run(() {}),
        throwsA(isA<PlatformExceptionText>()),
      );
      expect(await manifest.exists(), isFalse);
    });
  }, skip: !Platform.isLinux);

  test('Steam windows stay closed while the browser is off', () async {
    await script('steam.sh', 'echo started > "${dir.path}/started"');
    final client = SteamClient(
      home: dir,
      installer: (_, _, _, _) async {},
      processRunning: () => true,
      browserOff: () async => true,
    );
    await expectLater(
      client.openWindow(source: steamSourceIntegrated),
      throwsA(isA<PlatformExceptionText>()),
    );
    expect(await File('${dir.path}/started').exists(), isFalse);
  }, skip: !Platform.isLinux);
}
