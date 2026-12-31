import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/app/library_merge.dart';
import 'package:tintcade/files.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/paths.dart';

Game _game(int id, {String store = 'Steam', bool installed = false, int at = 0,
        String description = ''}) =>
    Game(
      id: id,
      name: 'Game $id',
      store: store,
      installed: installed,
      favorite: false,
      art: GameArt(),
      description: description,
      genres: const [],
      lastPlayedAt: at,
    );

void main() {
  setUp(() {
    configDir().createSync(recursive: true);
    for (final entry in configDir().listSync()) {
      entry.deleteSync(recursive: true);
    }
  });

  test('changes made together are all kept', () async {
    await Future.wait([
      for (var i = 1; i <= 12; i++) saveGame(_game(-i)..favorite = true),
    ]);
    final saved = await loadSaved();
    expect({for (final game in saved) game.id}, {for (var i = 1; i <= 12; i++) -i});
  });

  test('a file that cannot be read is kept', () async {
    await savedGamesFile().writeAsString('{"games": [');
    await saveGame(_game(-1));
    expect(
      await File('${savedGamesFile().path}.invalid').readAsString(),
      '{"games": [',
    );
    expect((await loadSaved()).single.id, -1);
  });

  test('pictures move out of the list and go when nobody uses them', () async {
    final picture = base64Encode([1, 2, 3, 4]);
    await savedGamesFile().writeAsString(jsonEncode({
      'games': [
        for (final id in [-1, -2])
          {
            'id': id,
            'name': 'Game',
            'favorite': true,
            'art': {'cover': 'data:image/png;base64,$picture'},
          },
      ],
    }));
    await loadGames(ownedSteamGames: false);
    final saved = await loadSaved();
    final cover = saved.first.art.cover!;
    expect(cover, startsWith('file://'));
    final file = File.fromUri(Uri.parse(cover));
    expect(await file.readAsBytes(), [1, 2, 3, 4]);
    expect(saved.every((game) => game.favorite), isTrue);

    await saveGame(_game(-1));
    expect(await file.exists(), isTrue);
    await saveGame(_game(-2));
    expect(await file.exists(), isFalse);
  });

  test('work on one file waits for its turn, also after a failure', () async {
    final order = <int>[];
    final first = inTurn('x', () async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      order.add(1);
      throw StateError('no');
    });
    final second = inTurn('x', () async => order.add(2));
    await expectLater(first, throwsStateError);
    await second;
    expect(order, [1, 2]);
  });

  test('a program that takes too long does not stay', () async {
    final watch = Stopwatch()..start();
    await expectLater(
      runFor(const Duration(milliseconds: 200), 'sleep', ['30']),
      throwsA(isA<Exception>()),
    );
    expect(watch.elapsedMilliseconds, lessThan(5000));
    expect((await runFor(const Duration(seconds: 5), 'echo', ['ö'])).stdout, 'ö\n');
  });

  test('merging keeps own games and believes Steam about installs', () {
    final merged = mergeFresh(
      [
        _game(1000, store: 'Local', installed: true),
        _game(-5, installed: true, description: 'known'),
        _game(-6),
      ],
      [
        _game(1001, store: 'Local', installed: true),
        _game(-5),
        _game(-6, installed: true),
      ],
    );
    expect([for (final game in merged) game.id], [1000, -5, -6]);
    expect([for (final game in merged) game.installed], [true, false, true]);
    expect(merged[1].description, 'known');
  });

  test('recent games are the ones played last', () {
    final games = [_game(-1, at: 5), _game(-2), _game(-3, at: 9), _game(-4, at: 7)];
    expect([for (final game in recentGames(games, 2)) game.id], [-3, -4]);
  });
}
