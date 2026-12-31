import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_action.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/game_process.dart';
import 'package:tintcade/playtime/log.dart';
import 'package:tintcade/playtime/tracker.dart';
import 'package:tintcade/steam.dart';

Game game(
  int id, {
  String store = 'Local',
  EpicEntry? epic,
  String? playtime,
  int lastPlayedAt = 0,
  SteamShortcut? shortcut,
}) =>
    Game(
      id: id,
      name: 'Game $id',
      store: store,
      installed: true,
      favorite: false,
      art: GameArt(),
      description: '',
      genres: [],
      epic: epic,
      playtime: playtime,
      lastPlayedAt: lastPlayedAt,
      shortcut: shortcut,
    );

int seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

void main() {
  var now = DateTime(2026, 3, 4, 20);
  final store = PlaytimeStore(now: () => now);

  setUp(() {
    now = DateTime(2026, 3, 4, 20);
    final file = playtimeFile();
    if (file.existsSync()) file.deleteSync();
  });

  test('time is put on the days it was played on', () {
    final log = PlaytimeLog()
      ..add('local:1', 'Boats', 3 * 3600, DateTime(2026, 3, 5, 1));
    expect(log.days, {
      '2026-03-05': {'local:1': 3600},
      '2026-03-04': {'local:1': 7200},
    });
    log.add('local:1', 'Boats', 60, DateTime(2026, 3, 5, 9));
    expect(log.games['local:1']!.seconds, 3 * 3600 + 60);
    expect(PlaytimeLog.fromJson(jsonDecode(jsonEncode(log))).toJson(),
        log.toJson());
  });

  test('what Steam counted before is not from today', () {
    final log = PlaytimeLog();
    final start = DateTime(2026, 3, 1, 12);
    log.addSteam('me', {
      10: (minutes: 600, lastPlayedAt: seconds(start)),
    }, start);
    expect(log.days, isEmpty);
    final later = DateTime(2026, 3, 4, 20);
    log.addSteam('me', {
      10: (minutes: 690, lastPlayedAt: seconds(DateTime(2026, 3, 3, 18))),
      // Turns up late, and was played long ago.
      20: (minutes: 5000, lastPlayedAt: seconds(DateTime(2025, 1, 1))),
      // New, and played for the first time.
      30: (minutes: 30, lastPlayedAt: seconds(DateTime(2026, 3, 4, 19))),
    }, later);
    expect(log.days, {
      '2026-03-03': {'steam:10': 5400},
      '2026-03-04': {'steam:30': 1800},
    });
    // The same numbers again, and older ones, change nothing.
    final before = jsonEncode(log.days);
    log.addSteam('me', {
      10: (minutes: 650, lastPlayedAt: seconds(later)),
    }, later);
    expect(jsonEncode(log.days), before);
    // Another account starts anew.
    log.addSteam('other', {
      10: (minutes: 9000, lastPlayedAt: seconds(later)),
    }, later);
    expect(jsonEncode(log.days), before);
  });

  test('games that come later are new, those of a new store are not', () {
    final day = DateTime(2026, 3, 4);
    final log = PlaytimeLog()
      ..addSeen('epic', ['epic:a', 'epic:b'], day)
      ..addSeen('epic', ['epic:a', 'epic:b', 'epic:c'], day);
    expect(log.seen['epic:a'], '');
    expect(log.seen['epic:c'], '2026-03-04');
    log.addSeen('epic', [for (var i = 0; i < 40; i++) 'epic:x$i'], day);
    expect(log.seen['epic:x3'], '');
  });

  test('a session is counted, and the log knows it while it lasts', () async {
    final session = PlaySession('epic:boats', 'Boats',
        pid: 77, store: store, born: (_) async => 'then');
    while ((await store.read()).running.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect((await store.read()).running['epic:boats']!.pid, 77);
    var told = 0;
    store.addListener(() => told++);
    await session.end();
    await session.end();
    final log = await store.read();
    expect(log.running, isEmpty);
    expect(log.games['epic:boats']!.lastAt, seconds(now));
    expect(told, 1);
  });

  test('a game that outlived Tintcade goes on, others are over', () async {
    await store.change((log) {
      log.running['epic:alive'] =
          (name: 'Alive', seenAt: seconds(now) - 1800, pid: 5, born: 'x');
      log.running['epic:other'] =
          (name: 'Other', seenAt: seconds(now) - 1800, pid: 6, born: 'x');
      log.running['epic:gone'] =
          (name: 'Gone', seenAt: seconds(now) - 1800, pid: null, born: '');
    });
    var alive = true;
    await resumePlaytime(
      store: store,
      // The number of the second one belongs to another program now.
      born: (pid) async => pid == 5 && alive ? 'x' : 'y',
      look: const Duration(milliseconds: 10),
    );
    var log = await store.read();
    expect(log.games['epic:alive']!.seconds, 1800);
    expect(log.games.keys, ['epic:alive']);
    alive = false;
    await Future<void>.delayed(const Duration(milliseconds: 150));
    log = await store.read();
    expect(log.running, isEmpty);
    expect(await processBorn(pid), isNotEmpty);
    expect(await processBorn(1 << 30), isEmpty);
  });

  test('games show what was counted, and Steam keeps its own', () async {
    final at = seconds(now);
    await store.change((log) => log
      ..add('local:1', 'Game 1', 5400, now)
      ..add('epic:a', 'Game 2', 3600, now)
      ..add('epic:b', 'Game 3', 1800, now));
    const a = EpicEntry('a', 'Game 2', installPath: '/a');
    const b = EpicEntry('b', 'Game 3', installPath: '/b');
    final games = [
      game(1),
      game(2, store: 'Epic', epic: a),
      game(-3, store: 'Steam', epic: b, playtime: '2 h', lastPlayedAt: 50),
      game(-4, store: 'Steam', playtime: '7 h', lastPlayedAt: 60),
    ];
    final shown = await notePlaytimes(games, account: 'me', store: store);
    expect(shown.map((g) => g.playtime), ['1 h 30 m', '1 h', '2 h 30 m', '7 h']);
    expect(shown.map((g) => g.lastPlayedAt), [at, at, at, 60]);
    // Once more over what was filled in already.
    final again = withPlaytimes(shown, await store.read(), live: true);
    expect(again.map((g) => g.playtime), shown.map((g) => g.playtime));
    expect((await store.read()).steam['me']!.minutes, {'3': 120, '4': 420});
  });

  test('a broken log is put aside', () async {
    playtimeFile()
      ..createSync(recursive: true)
      ..writeAsStringSync('{"days": ');
    await store.change((log) => log.add('local:1', 'Boats', 60, now));
    expect((await store.read()).games['local:1']!.seconds, 60);
    final aside = File('${playtimeFile().path}.invalid');
    expect(aside.readAsStringSync(), '{"days": ');
    aside.deleteSync();
  });

  testWidgets('playing through the button is counted', (tester) async {
    final exit = Completer<void>();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GameAction(
          game: game(9),
          compact: true,
          launch: (_) async => GameProcess(exit.future, (_) async => true),
        ),
      ),
    ));
    await tester.tap(find.bySemanticsLabel('Play Game 9'));
    Future<void> settle() async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 4)));
        await tester.pump(const Duration(milliseconds: 30));
      }
    }

    await settle();
    expect(playtimeFile().readAsStringSync(), contains('"running":{"local:9"'));
    exit.complete();
    await settle();
    final log = jsonDecode(playtimeFile().readAsStringSync()) as Map;
    expect(log['running'], isEmpty);
    expect((log['games'] as Map).keys, ['local:9']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
