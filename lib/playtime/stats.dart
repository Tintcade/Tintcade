import 'dart:math';

import '../game_library.dart';
import 'log.dart';
import 'tracker.dart';

enum StatsSpan { week, month, year }

/// One bar: a day, or a month of a year.
typedef PlayedSlot = ({DateTime from, int seconds});

typedef PlayedGame = ({String name, Game? game, int seconds, int days});

/// What was played from [from] until [to], which is not part of it.
class PlayStats {
  PlayStats._({
    required this.from,
    required this.to,
    required this.slots,
    required this.byDay,
    required this.games,
    required this.fresh,
    required this.achievements,
    required this.streak,
    required this.longestStreak,
    required this.since,
  });

  final DateTime from;
  final DateTime to;
  final List<PlayedSlot> slots;

  /// In seconds, only days with something.
  final Map<DateTime, int> byDay;

  /// The most played first.
  final List<PlayedGame> games;

  /// What came to the library.
  final List<PlayedGame> fresh;
  final int achievements;

  /// How many days in a row until now.
  final int streak;

  /// The same within this time, wherever it was.
  final int longestStreak;

  /// The first day anything is known of, when that is after [from].
  final DateTime? since;

  int get seconds => byDay.values.fold(0, (all, one) => all + one);

  MapEntry<DateTime, int>? get longestDay => byDay.isEmpty
      ? null
      : byDay.entries.reduce((a, b) => b.value > a.value ? b : a);

  /// From 1 for Monday, or null when nothing was played.
  int? get weekday {
    if (byDay.isEmpty) return null;
    final sums = List.filled(8, 0);
    byDay.forEach((day, seconds) => sums[day.weekday] += seconds);
    return sums.indexOf(sums.reduce(max));
  }

  /// Under a minute is no day of playing.
  static const _least = 60;

  static DateTime _next(DateTime day) =>
      DateTime(day.year, day.month, day.day + 1);

  static (DateTime, DateTime) bounds(StatsSpan span, DateTime now) =>
      switch (span) {
        StatsSpan.week => (
            DateTime(now.year, now.month, now.day - now.weekday + 1),
            DateTime(now.year, now.month, now.day - now.weekday + 8),
          ),
        StatsSpan.month => (
            DateTime(now.year, now.month),
            DateTime(now.year, now.month + 1),
          ),
        StatsSpan.year => (DateTime(now.year), DateTime(now.year + 1)),
      };

  factory PlayStats.of(
    PlaytimeLog log,
    List<Game> games, {
    required StatsSpan span,
    required DateTime now,
    Map<int, List<int>> unlocks = const {},
  }) {
    final (from, to) = bounds(span, now);
    final known = <String, Game>{};
    for (final game in games) {
      known[playtimeKey(game)] ??= game;
      if (game.epic case final epic?) known['epic:${epic.app}'] ??= game;
      if (game.store == 'Steam' && game.steamId != null) {
        known['steam:${game.steamId}'] ??= game;
      }
    }
    bool within(DateTime day) => !day.isBefore(from) && day.isBefore(to);

    final byDay = <DateTime, int>{};
    final everyDay = <DateTime>{};
    final played = <Object, PlayedGame>{};
    DateTime? first;
    log.days.forEach((name, entries) {
      final day = DateTime.tryParse(name);
      if (day == null) return;
      if (first == null || day.isBefore(first!)) first = day;
      final sum = entries.values.fold(0, (all, one) => all + one);
      if (sum >= _least) everyDay.add(day);
      if (!within(day)) return;
      byDay[day] = sum;
      entries.forEach((key, seconds) {
        // A game that is in two stores is still one.
        final game = known[key];
        final had = played[game ?? key];
        played[game ?? key] = (
          name: game?.name ?? log.games[key]?.name ?? 'Another game',
          game: game,
          seconds: (had?.seconds ?? 0) + seconds,
          days: (had?.days ?? 0) + 1,
        );
      });
    });

    var streak = 0;
    var day = DateTime(now.year, now.month, now.day);
    // Today is not over yet.
    if (!everyDay.contains(day)) day = DateTime(day.year, day.month, day.day - 1);
    while (everyDay.contains(day)) {
      streak++;
      day = DateTime(day.year, day.month, day.day - 1);
    }
    var longest = 0, run = 0;
    for (var day = from; day.isBefore(to); day = _next(day)) {
      run = everyDay.contains(day) ? run + 1 : 0;
      longest = max(longest, run);
    }

    final slots = <PlayedSlot>[];
    if (span == StatsSpan.year) {
      for (var month = 1; month <= 12; month++) {
        slots.add((
          from: DateTime(from.year, month),
          seconds: byDay.entries
              .where((one) => one.key.month == month)
              .fold(0, (all, one) => all + one.value),
        ));
      }
    } else {
      for (var day = from; day.isBefore(to); day = _next(day)) {
        slots.add((from: day, seconds: byDay[day] ?? 0));
      }
    }

    final start = from.millisecondsSinceEpoch ~/ 1000;
    final end = to.millisecondsSinceEpoch ~/ 1000;
    return PlayStats._(
      from: from,
      to: to,
      slots: slots,
      byDay: byDay,
      games: played.values.toList()
        ..sort((a, b) => b.seconds.compareTo(a.seconds)),
      fresh: [
        for (final MapEntry(:key, :value) in log.seen.entries)
          if (DateTime.tryParse(value) case final day? when within(day))
            if (known[key] case final game?)
              (name: game.name, game: game, seconds: 0, days: 0),
      ],
      achievements: unlocks.values
          .expand((times) => times)
          .where((time) => time >= start && time < end)
          .length,
      streak: streak,
      longestStreak: longest,
      since: first == null || !first!.isAfter(from) ? null : first,
    );
  }
}
