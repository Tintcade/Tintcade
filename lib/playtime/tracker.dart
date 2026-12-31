import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../game_library.dart';
import '../game_process.dart';
import '../steam.dart';
import 'log.dart';

/// The name a game has in the log.
String playtimeKey(Game game) => switch (game) {
      Game(:final epic?) when !startsThroughSteam(game) => 'epic:${epic.app}',
      Game(:final shortcut?) => 'shortcut:${shortcut.appid}',
      Game(store: 'Local') => 'local:${game.id}',
      Game(:final steamId?) when game.store == 'Steam' => 'steam:$steamId',
      _ => 'game:${game.id}',
    };

/// Under what other name a game that is in two stores was counted.
String? _countedKey(Game game) => switch (game) {
      Game(:final epic?) => 'epic:${epic.app}',
      Game(store: 'Steam') => null,
      _ => playtimeKey(game),
    };

int minutesPlayed(String? text) {
  if (text == null || text.isEmpty) return 0;
  int of(String unit) => int.tryParse(
          RegExp('(\\d+)\\s*$unit').firstMatch(text)?.group(1) ?? '') ??
      0;
  return of('h') * 60 + of('m');
}

/// Fills in what Tintcade counted. Steam counts its own games. With [live] the
/// games have it from before already, so only what is Tintcade's alone changes.
List<Game> withPlaytimes(
  List<Game> games,
  PlaytimeLog log, {
  bool live = false,
}) {
  if (log.games.isEmpty) return games;
  return [
    for (final game in games)
      if (log.games[_countedKey(game)] case final played?)
        game.copyWith(
          playtime: live && game.store == 'Steam'
              ? null
              : formatPlaytime(played.seconds ~/ 60 +
                  (game.store == 'Steam' ? minutesPlayed(game.playtime) : 0)),
          lastPlayedAt: max(game.lastPlayedAt, played.lastAt),
          lastPlayed: formatLastPlayed(max(game.lastPlayedAt, played.lastAt)),
        )
      else
        game,
  ];
}

/// Tells one process from a later one with the same number.
Future<String> processBorn(int pid) async {
  try {
    final stat = await File('/proc/$pid/stat').readAsString();
    final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
    return fields.first == 'Z' ? '' : fields[19];
  } catch (_) {
    return '';
  }
}

/// Counts how long a game runs. The log hears of it every few minutes, so
/// little is lost when Tintcade or the computer goes down.
class PlaySession {
  PlaySession(
    this.key,
    this.name, {
    this.pid,
    PlaytimeStore? store,
    this.born = processBorn,
  }) : _store = store ?? playtimeStore {
    unawaited(_begin());
    _beat = Timer.periodic(_every, (_) => unawaited(_tell()));
  }

  static const _every = Duration(minutes: 5);

  final String key;
  final String name;
  final int? pid;
  final PlaytimeStore _store;
  final Future<String> Function(int pid) born;

  /// Stands still while the computer sleeps.
  final _watch = Stopwatch()..start();
  late final Timer _beat;
  int _told = 0;
  bool _over = false;

  Future<void> _begin() async {
    final pid = this.pid;
    final mark = pid == null ? '' : await born(pid);
    if (_over) return;
    await _store.change((log) {
      // It may be over by the time it is this one's turn.
      if (_over) return;
      log.running[key] = (
        name: name,
        seenAt: _store.now().millisecondsSinceEpoch ~/ 1000,
        pid: mark.isEmpty ? null : pid,
        born: mark,
      );
    });
  }

  Future<void> _tell() {
    final now = _watch.elapsed.inSeconds;
    final played = now - _told;
    _told = now;
    return _store.change((log) {
      log.add(key, name, played, _store.now());
      final running = log.running[key];
      if (_over) {
        log.running.remove(key);
      } else if (running != null) {
        log.running[key] = (
          name: name,
          seenAt: _store.now().millisecondsSinceEpoch ~/ 1000,
          pid: running.pid,
          born: running.born,
        );
      }
    }, tell: _over);
  }

  Future<void> end() async {
    if (_over) return;
    _over = true;
    _beat.cancel();
    _watch.stop();
    await _tell();
  }
}

/// Null for games Steam counts itself.
PlaySession? countPlaytime(Game game, GameProcess process) =>
    startsThroughSteam(game)
        ? null
        : PlaySession(playtimeKey(game), game.name, pid: process.pid);

bool _resumed = false;

/// Goes on counting games that outlived the Tintcade that started them.
Future<void> resumePlaytime({
  PlaytimeStore? store,
  Future<String> Function(int pid) born = processBorn,
  Duration look = const Duration(seconds: 30),
}) async {
  final log = store ?? playtimeStore;
  final running = (await log.read()).running;
  for (final MapEntry(:key, value: game) in running.entries) {
    final pid = game.pid;
    final alive =
        pid != null && game.born.isNotEmpty && await born(pid) == game.born;
    if (!alive) {
      await log.change((log) {
        if (log.running[key] == game) log.running.remove(key);
      });
      continue;
    }
    final now = log.now();
    await log.change((log) => log.add(key, game.name,
        now.millisecondsSinceEpoch ~/ 1000 - game.seenAt, now));
    final session = PlaySession(key, game.name,
        pid: pid, store: log, born: born);
    unawaited(() async {
      while (await born(pid) == game.born) {
        await Future<void>.delayed(look);
      }
      await session.end();
    }());
  }
}

/// Notes what is new in the library and what was played on Steam since the
/// last time, and fills in the playtime of the games Steam does not count.
/// [complete] when Steam itself just told which games there are.
Future<List<Game>> notePlaytimes(
  List<Game> games, {
  String? account,
  bool complete = false,
  PlaytimeStore? store,
}) async {
  final log = store ?? playtimeStore;
  if (!_resumed) {
    _resumed = true;
    unawaited(resumePlaytime(store: log));
  }
  final steam = <int, ({int minutes, int lastPlayedAt})>{};
  final epic = <String>[], local = <String>[], owned = <String>[];
  for (final game in games) {
    if (game.epic case final entry?) epic.add('epic:${entry.app}');
    if (game.store == 'Local') local.add(playtimeKey(game));
    if (game.store != 'Steam' || game.steamOwner != null) continue;
    if (game.steamId case final id?) {
      owned.add('steam:$id');
      final minutes = minutesPlayed(game.playtime);
      if (minutes > 0) {
        steam[id] = (minutes: minutes, lastPlayedAt: game.lastPlayedAt);
      }
    }
  }
  await log.change((log) {
    final now = (store ?? playtimeStore).now();
    if (epic.isNotEmpty) log.addSeen('epic', epic, now);
    log.addSeen('local', local, now);
    if (account != null) {
      if (complete) log.addSeen('steam:$account', owned, now);
      if (steam.isNotEmpty) log.addSteam(account, steam, now);
    }
  });
  try {
    return withPlaytimes(games, await log.read());
  } on FileSystemException {
    return games;
  }
}

/// When achievements of Steam's games were unlocked on this computer's
/// account, in seconds since 1970, by game.
Future<Map<int, List<int>>> steamUnlockTimes() async {
  final root = await currentSteamRoot();
  return root == null ? const {} : readSteamUnlocks(root);
}
