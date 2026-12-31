import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../files.dart';
import '../paths.dart';

File playtimeFile() => File('${configDir().path}/playtime.json');

/// The name of a day, which also sorts by date.
String dayOf(DateTime time) => '${time.year.toString().padLeft(4, '0')}-'
    '${time.month.toString().padLeft(2, '0')}-'
    '${time.day.toString().padLeft(2, '0')}';

int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

/// What Tintcade counted of a game itself, in seconds.
typedef Played = ({String name, int seconds, int lastAt});

/// A game that is being played. [born] tells its process from a later one
/// with the same number.
typedef RunningGame = ({String name, int seenAt, int? pid, String born});

/// How much was played on which day, small enough to be read as a whole.
class PlaytimeLog {
  PlaytimeLog();

  /// Two years and a bit, for a look back at the last one.
  static const _keptDays = 800;

  /// By day, then by game, in seconds.
  final days = <String, Map<String, int>>{};
  final games = <String, Played>{};

  /// The day a game came to the library, or '' when it always was there.
  final seen = <String, String>{};
  final running = <String, RunningGame>{};

  /// What Steam said last, in minutes by game, and when, for each account.
  final steam = <String, ({int at, Map<String, int> minutes})>{};

  factory PlaytimeLog.fromJson(Object? raw) {
    final log = PlaytimeLog();
    Map<String, dynamic> map(Object? value) =>
        value is Map ? value.cast<String, dynamic>() : const {};
    int number(Object? value) => value is num ? value.toInt() : 0;
    String text(Object? value) => value is String ? value : '';
    final all = map(raw);
    map(all['days']).forEach((day, played) => log.days[day] = {
          for (final MapEntry(:key, :value) in map(played).entries)
            if (number(value) > 0) key: number(value),
        });
    map(all['games']).forEach((key, value) {
      final game = map(value);
      log.games[key] = (
        name: text(game['name']),
        seconds: number(game['s']),
        lastAt: number(game['at']),
      );
    });
    map(all['seen']).forEach((key, day) => log.seen[key] = text(day));
    map(all['running']).forEach((key, value) {
      final game = map(value);
      log.running[key] = (
        name: text(game['name']),
        seenAt: number(game['at']),
        pid: game['pid'] is int ? game['pid'] as int : null,
        born: text(game['born']),
      );
    });
    map(all['steam']).forEach((account, value) {
      final known = map(value);
      log.steam[account] = (
        at: number(known['at']),
        minutes: {
          for (final MapEntry(:key, :value) in map(known['minutes']).entries)
            key: number(value),
        },
      );
    });
    return log;
  }

  Map<String, dynamic> toJson() => {
        'days': days,
        'games': {
          for (final MapEntry(:key, :value) in games.entries)
            key: {'name': value.name, 's': value.seconds, 'at': value.lastAt},
        },
        'seen': seen,
        'running': {
          for (final MapEntry(:key, :value) in running.entries)
            key: {
              'name': value.name,
              'at': value.seenAt,
              if (value.pid != null) 'pid': value.pid,
              'born': value.born,
            },
        },
        'steam': {
          for (final MapEntry(:key, :value) in steam.entries)
            key: {'at': value.at, 'minutes': value.minutes},
        },
      };

  void _addToDay(String day, String key, int seconds) {
    if (seconds <= 0) return;
    (days[day] ??= {}).update(key, (had) => had + seconds,
        ifAbsent: () => seconds);
  }

  /// Counts [seconds] that ended at [end], each part on its own day.
  void addDays(String key, int seconds, DateTime end, {DateTime? notBefore}) {
    var left = seconds;
    var until = end;
    while (left > 0) {
      final midnight = DateTime(until.year, until.month, until.day);
      final first = notBefore != null && !midnight.isAfter(notBefore);
      final here =
          first ? left : min(left, until.difference(midnight).inSeconds);
      _addToDay(dayOf(until), key, here);
      left -= here;
      // One second earlier is the day before, also when a clock changed.
      until = midnight.subtract(const Duration(seconds: 1));
      if (here == 0 && left > 0 && midnight.year < 2000) return;
    }
  }

  /// Counts time Tintcade saw itself.
  void add(String key, String name, int seconds, DateTime now) {
    final had = games[key];
    games[key] = (
      name: name,
      seconds: (had?.seconds ?? 0) + max(0, seconds),
      lastAt: _seconds(now),
    );
    addDays(key, seconds, now);
  }

  /// Counts what Steam's own numbers grew by since they were looked at last.
  /// Only what can have been played since then counts: numbers of a game that
  /// turns up late are not from today.
  void addSteam(
    String account,
    Map<int, ({int minutes, int lastPlayedAt})> now,
    DateTime time,
  ) {
    final before = steam[account];
    final minutes = {...?before?.minutes};
    for (final MapEntry(:key, :value) in now.entries) {
      if (value.minutes <= 0) continue;
      final had = minutes['$key'] ?? 0;
      if (value.minutes <= had) continue;
      minutes['$key'] = value.minutes;
      if (before == null || value.lastPlayedAt < before.at - 60) continue;
      final passed = _seconds(time) - before.at;
      final played = min((value.minutes - had) * 60, passed);
      final last = DateTime.fromMillisecondsSinceEpoch(
        min(max(value.lastPlayedAt, before.at), _seconds(time)) * 1000,
      );
      // Steam writes down when a game was started or closed. What does not
      // fit before that was played after it.
      addDays(
        'steam:$key',
        played,
        last,
        notBefore: DateTime.fromMillisecondsSinceEpoch(before.at * 1000),
      );
    }
    steam[account] = (at: _seconds(time), minutes: minutes);
  }

  /// Remembers when games came to the library. Those of a store or an account
  /// that is new itself, and many at once, were there before.
  void addSeen(String group, Iterable<String> keys, DateTime now) {
    final mark = 'group:$group';
    final fresh = keys.where((key) => !seen.containsKey(key)).toSet();
    final known = seen.containsKey(mark) && fresh.length <= 25;
    for (final key in fresh) {
      seen[key] = known ? dayOf(now) : '';
    }
    seen[mark] ??= '';
  }

  void _prune(DateTime now) {
    final first =
        dayOf(DateTime(now.year, now.month, now.day - _keptDays));
    days.removeWhere((day, _) => day.compareTo(first) < 0);
  }
}

/// Keeps the log in its file. Nothing of it stays in memory.
class PlaytimeStore extends ChangeNotifier {
  PlaytimeStore({DateTime Function()? now}) : now = now ?? DateTime.now;

  final DateTime Function() now;

  Future<PlaytimeLog> _read() async {
    final file = playtimeFile();
    try {
      return PlaytimeLog.fromJson(jsonDecode(await file.readAsString()));
    } on FileSystemException {
      return PlaytimeLog();
    } on FormatException {
      // Kept beside the new one, instead of being lost.
      try {
        await file.rename('${file.path}.invalid');
      } on FileSystemException {
        // Then it is replaced.
      }
      return PlaytimeLog();
    }
  }

  Future<PlaytimeLog> read() => inTurn(playtimeFile().path, _read);

  /// [tell] is for changes the pages show.
  Future<void> change(
    void Function(PlaytimeLog log) work, {
    bool tell = false,
  }) async {
    try {
      await inTurn(playtimeFile().path, () async {
        final log = await _read();
        final before = jsonEncode(log);
        work(log);
        log._prune(now());
        final after = jsonEncode(log);
        if (after != before) await replaceFile(playtimeFile(), after);
      });
    } on FileSystemException {
      // The disk is full or gone. Playing goes on.
    }
    if (tell) notifyListeners();
  }
}

final playtimeStore = PlaytimeStore();
