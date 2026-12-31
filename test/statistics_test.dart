import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/pages/statistics.dart';
import 'package:tintcade/playtime/log.dart';
import 'package:tintcade/playtime/stats.dart';

class _Store extends PlaytimeStore {
  _Store(this.log);

  final PlaytimeLog log;

  @override
  Future<PlaytimeLog> read() async => log;
}

Game game(int id, String store, {EpicEntry? epic}) => Game(
      id: id,
      name: 'Game ${id.abs()}',
      store: store,
      installed: true,
      favorite: false,
      art: GameArt(),
      description: '',
      genres: [],
      epic: epic,
    );

void main() {
  // A Wednesday.
  final now = DateTime(2026, 3, 4, 20);
  final games = [
    game(-10, 'Steam', epic: const EpicEntry('ten', 'Game 10')),
    game(20, 'Local'),
  ];

  PlaytimeLog filled() => PlaytimeLog()
    ..days.addAll({
      '2025-12-31': {'steam:10': 3600},
      '2026-02-27': {'steam:10': 7200},
      '2026-03-01': {'local:20': 1800},
      '2026-03-02': {'steam:10': 3600, 'epic:ten': 1800},
      '2026-03-03': {'steam:10': 3600, 'local:20': 7200},
      '2026-03-04': {'local:20': 30},
    })
    ..seen.addAll({'steam:10': '', 'local:20': '2026-03-01', 'group:epic': ''});

  int at(int month, int day) =>
      DateTime(2026, month, day, 12).millisecondsSinceEpoch ~/ 1000;

  test('weeks, months and years add up', () {
    PlayStats of(StatsSpan span) => PlayStats.of(filled(), games,
        span: span,
        now: now,
        unlocks: {
          10: [at(3, 3), at(2, 1), 5],
        });
    final week = of(StatsSpan.week);
    expect(week.from, DateTime(2026, 3, 2));
    expect(week.slots.map((slot) => slot.seconds),
        [5400, 10800, 30, 0, 0, 0, 0]);
    // Two stores, one game.
    expect(week.games.map((one) => (one.name, one.seconds)),
        [('Game 10', 9000), ('Game 20', 7230)]);
    expect(week.achievements, 1);
    expect(week.fresh, isEmpty);
    // Half a minute today does not count, and does not end it either.
    expect(week.streak, 3);
    final month = of(StatsSpan.month);
    expect(month.slots, hasLength(31));
    expect(month.fresh.single.name, 'Game 20');
    final year = of(StatsSpan.year);
    expect(year.slots[1].seconds, 7200);
    expect(year.seconds, 7200 + 1800 + 5400 + 10800 + 30);
    expect(year.achievements, 2);
    expect(year.longestStreak, 3);
    expect(year.longestDay!.key, DateTime(2026, 3, 3));
    expect(year.weekday, DateTime.tuesday);
    expect(year.since, isNull);
  });

  test('a chart has lines above its highest bar', () {
    for (final most in [0.0, .3, 2.0, 7.5, 24.0, 130.0, 700.0, 2900.0]) {
      expect(chartSteps(most).last, greaterThanOrEqualTo(most));
    }
  });

  Future<void> show(WidgetTester tester, PlaytimeLog log, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatisticsPage(
          games: games,
          store: _Store(log),
          unlocks: () async => const {},
          now: () => now,
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('every view shows its numbers', (tester) async {
    for (final size in const [Size(1280, 900), Size(520, 700)]) {
      await show(tester, filled(), size);
      expect(find.text('4.5 h'), findsWidgets);
      // The bar under the pointer tells its number instead.
      final chart = find.byType(PlayedChart);
      await tester.dragUntilVisible(
          chart, find.byType(ListView), const Offset(0, -60));
      await tester.pumpAndSettle();
      expect(find.text('Tuesday, 3 March: 3.0 h'), findsOneWidget);
      final box = tester.getRect(chart);
      await tester.tapAt(Offset(box.left + 34 + (box.width - 34) / 14, box.bottom - 60));
      await tester.pumpAndSettle();
      expect(find.text('Monday, 2 March: 1.5 h'), findsOneWidget);
      for (final view in ['This month', 'This year', 'Year in review']) {
        await tester.tap(find.text(view));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$view $size');
      }
      expect(find.text('Your 2026 in games'), findsOneWidget);
      expect(find.text('7.0 h'), findsWidgets);
      await tester.tap(find.text('2025'));
      await tester.pumpAndSettle();
      expect(find.text('Your 2025 in games'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('nothing played says so', (tester) async {
    await show(tester, PlaytimeLog(), const Size(1000, 800));
    expect(find.text('Nothing played'), findsOneWidget);
    await tester.tap(find.text('Year in review'));
    await tester.pumpAndSettle();
    expect(find.textContaining('counts from now on'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
