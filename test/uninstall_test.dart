import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/steam.dart';

Game _game(String store, {String? path, EpicEntry? epic, int? steamAppId}) =>
    Game(
      id: 1000,
      name: 'Game',
      store: store,
      installed: true,
      favorite: false,
      art: GameArt(),
      description: '',
      genres: [],
      installPath: path,
      epic: epic,
      steamAppId: steamAppId,
    );

void main() {
  test('every kind of game is removed its own way', () {
    expect(uninstallMethod(_game('Local')), UninstallMethod.local);
    expect(
      uninstallMethod(_game('Steam', path: '/x', steamAppId: 570)),
      Platform.isLinux ? UninstallMethod.steam : null,
    );
    expect(uninstallMethod(_game('Steam', steamAppId: 570)), isNull);
    expect(
      uninstallMethod(
        _game('Epic', epic: const EpicEntry('a', 'A', installPath: '/x')),
      ),
      UninstallMethod.epic,
    );
    expect(
      uninstallMethod(_game('Epic', epic: const EpicEntry('a', 'A'))),
      isNull,
    );
  });

  group('Steam', () {
    late Directory root;
    late String game;
    late File manifest;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('uninstall-');
      game = '${root.path}/steamapps/common/dota';
      await Directory(game).create(recursive: true);
      manifest = File('${root.path}/steamapps/appmanifest_570.acf');
      await manifest.writeAsString('"AppState" {}');
      await File('${root.path}/steamapps/appmanifest_730.acf').writeAsString('');
    });
    tearDown(() => root.delete(recursive: true));

    test('is finished once Steam has removed its record', () async {
      var scans = 0;
      final done = await uninstallSteamGame(
        570,
        game,
        open: (appid) async {
          expect(appid, 570);
          Future<void>.delayed(const Duration(milliseconds: 50), () async {
            await File('${root.path}/steamapps/appmanifest_730.acf').delete();
            await Future<void>.delayed(const Duration(milliseconds: 100));
            expect(scans, 0);
            await manifest.delete();
          });
          return true;
        },
        rescan: () async => scans++,
        timeout: const Duration(seconds: 5),
      );
      expect(done, isTrue);
      expect(scans, 1);
    });

    test('changes nothing when it is cancelled in Steam', () async {
      final done = await uninstallSteamGame(
        570,
        game,
        open: (_) async => true,
        rescan: () async => fail('nothing changed'),
        timeout: const Duration(milliseconds: 100),
      );
      expect(done, isFalse);
      expect(await manifest.exists(), isTrue);
      expect(await Directory(game).exists(), isTrue);
    });
  }, skip: !Platform.isLinux);
}
