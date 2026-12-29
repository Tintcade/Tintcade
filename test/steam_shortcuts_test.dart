import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/platform.dart' show PlatformExceptionText;
import 'package:tintcade/steam.dart';

List<int> _text(String text) => [...utf8.encode(text), 0];

Uint8List _shortcuts(List<Map<String, Object>> games) => Uint8List.fromList([
      0, ..._text('shortcuts'),
      for (final (i, game) in games.indexed) ...[
        0, ..._text('$i'),
        for (final MapEntry(:key, :value) in game.entries)
          if (value is int) ...[
            2, ..._text(key),
            for (var shift = 0; shift < 32; shift += 8) value >> shift & 0xff,
          ] else ...[1, ..._text(key), ..._text('$value')],
        0, ..._text('tags'), 8,
        8,
      ],
      8,
      8,
    ]);

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('shortcuts-'));
  tearDown(() => dir.delete(recursive: true));

  Future<String> script(String body) async {
    final file = File('${dir.path}/my game.sh');
    await file.writeAsString('#!/bin/sh\n$body\n');
    await Process.run('chmod', ['755', file.path]);
    return file.path;
  }

  test('reads what was added to Steam', () {
    final list = parseSteamShortcuts(_shortcuts([
      {
        'appid': 4080363208,
        'AppName': 'Mine',
        'exe': '"/opt/my game/run.sh"',
        'StartDir': '',
        'LaunchOptions': '-x',
        'LastPlayTime': 1798495899,
      },
      {'appid': 4080363209, 'appname': 'Hidden', 'Exe': 'a', 'IsHidden': 1},
      {'AppName': 'No number yet', 'exe': 'a'},
    ]));
    final game = list.single;
    expect(game.appid, 4080363208);
    expect(game.target, '/opt/my game/run.sh');
    expect(game.folder, '/opt/my game');
    expect(game.lastPlayedAt, 1798495899);
    expect(game.command(), '"/opt/my game/run.sh" -x');
    expect(parseSteamShortcuts(Uint8List(0)), isEmpty);
    expect(parseSteamShortcuts(Uint8List.fromList([0, 65])), isEmpty);
  });

  test('launch options wrap the game like in Steam', () {
    SteamShortcut game(String options) => SteamShortcut(
          appid: 1,
          name: 'a',
          executable: '"/g/a.exe"',
          options: options,
        );
    expect(game('').command('wine'), 'wine "/g/a.exe"');
    expect(
      game('FOO=1 mangohud %command% -y').command('wine'),
      'FOO=1 mangohud wine "/g/a.exe" -y',
    );
  });

  test('the same game of two accounts is listed once, with its art', () async {
    await Directory('${dir.path}/config').create();
    await File('${dir.path}/config/loginusers.vdf').writeAsString('''
"users"
{
	"76561197960265729"
	{
		"AccountName"		"one"
	}
	"76561197960265730"
	{
		"AccountName"		"two"
	}
}
''');
    for (final (account, appid, exe) in [
      (1, 3000000001, '"/opt/run"'),
      (2, 3000000002, '/opt/run'),
    ]) {
      final config = Directory('${dir.path}/userdata/$account/config/grid');
      await config.create(recursive: true);
      await File('${config.parent.path}/shortcuts.vdf').writeAsBytes(
        _shortcuts([
          {
            'appid': appid,
            'AppName': 'Mine',
            'exe': exe,
            'LastPlayTime': account * 100,
          },
        ]),
      );
    }
    final grid = '${dir.path}/userdata/2/config/grid';
    for (final name in ['3000000002p.png', '3000000002_hero.jpg', '7p.png']) {
      await File('$grid/$name').writeAsString('');
    }
    final game = readSteamShortcuts(dir.path).single;
    expect(game.appid, 3000000001);
    expect(game.lastPlayedAt, 200);
    expect(game.art, {
      'cover': '$grid/3000000002p.png',
      'background': '$grid/3000000002_hero.jpg',
    });
    final shown = shortcutGame(game);
    expect(shown.art.cover, startsWith('file:///'));
    expect(shown.steamId, isNull);
    expect(shown.copyWith(name: 'x').shortcut, same(game));
    expect(uninstallMethod(shown), isNull);
  });

  test('has an overlay of its own', () {
    final shortcut = steamOverlayGameInfo(shortcutGame(const SteamShortcut(
      appid: 3000000002,
      name: 'Runner',
      executable: '/a',
      lastPlayedAt: 1700000000,
    )));
    expect(shortcut.appid, 3000000002);
    expect(shortcut.onSteam, isFalse);
    expect(shortcut.toJson(), containsPair('steam', false));
    expect(shortcut.lastPlayedAt, 1700000000);
    // Numbers of games added by hand start at 1, like those of Steam's games.
    final local = steamOverlayGameInfo(
      localGame(LocalEntry(
        id: 4,
        name: 'Mine',
        executable: '/b',
        favorite: false,
        art: GameArt(),
      )),
    );
    expect(local.appid, 0x40000004);
    expect(local.onSteam, isFalse);
  });

  group('Starting', () {
    test('tells the overlay which game it is', () async {
      final path = await script('echo "\$TINTCADE_GAME_ID" > id');
      final game = await launchSteamShortcut(
        SteamShortcut(appid: 7, name: 'a', executable: '"$path"'),
        extra: const {'TINTCADE_GAME_ID': '7'},
      );
      await game.exited;
      expect((await File('${dir.path}/id').readAsString()).trim(), '7');
    });

    test('runs a script in its folder with its options', () async {
      final path = await script('echo "\$PWD|\$FOO|\$1" > out');
      final game = await launchSteamShortcut(SteamShortcut(
        appid: 1,
        name: 'a',
        executable: path,
        options: 'FOO=bar %command% "two words"',
      ));
      await game.exited;
      expect(
        (await File('${dir.path}/out').readAsString()).trim(),
        '${dir.path}|bar|two words',
      );
    });

    test('says why the game closed right away', () async {
      final path = await script('echo "the disk is not mounted" >&2; exit 1');
      final game = await launchSteamShortcut(
        SteamShortcut(appid: 1, name: 'a', executable: '"$path"'),
      );
      await expectLater(
        game.exited,
        throwsA(isA<PlatformExceptionText>()
            .having((e) => '$e', 'text', contains('disk is not mounted'))),
      );
      await expectLater(
        launchSteamShortcut(const SteamShortcut(
          appid: 1,
          name: 'a',
          executable: '"/nowhere/a"',
        )),
        throwsA(isA<PlatformExceptionText>()),
      );
    });

    test('stops everything the game started', () async {
      final path = await script('sleep 60 & echo \$! > child; wait');
      final game = await launchSteamShortcut(
        SteamShortcut(appid: 1, name: 'a', executable: '"$path"'),
      );
      final child = File('${dir.path}/child');
      for (var i = 0; i < 100 && !child.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final pid = (await child.readAsString()).trim();
      expect(await game.signal(false), isTrue);
      await game.exited.timeout(const Duration(seconds: 5));
      for (var i = 0; i < 100 && Directory('/proc/$pid').existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(Directory('/proc/$pid').existsSync(), isFalse);
    });
  }, skip: !Platform.isLinux);
}
