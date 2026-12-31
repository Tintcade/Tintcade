part of '../steam.dart';

/// What only Steam itself knows about the user's games. It is asked when the
/// library is sorted or filtered by it, and kept for when Steam is closed.
class SteamExtras {
  const SteamExtras({
    this._call = SteamService.call,
    this._user = _currentUser,
    this._people = steamPeople,
  });

  final SteamServiceCall _call;
  final Future<String?> Function() _user;
  final Future<SteamPeople?> Function() _people;

  static Future<String?> _currentUser() async => (await steamAccount())?.id;

  File _file(String user, String what) =>
      File('${configDir().path}/steam-$what-$user.json');

  /// What is kept as [what], asked again once it is older than [age].
  Future<Map<int, List<int>>> _kept(
    String what,
    Duration age,
    Future<Map<int, List<int>>> Function(int user) ask,
  ) async {
    final user = await _user();
    if (user == null) return const {};
    final file = _file(user, what);
    var known = const <int, List<int>>{};
    var at = 0;
    try {
      final raw = _asMap(jsonDecode(await file.readAsString()));
      at = _asInt(raw['at']) ?? 0;
      known = {
        for (final MapEntry(:key, :value) in _asMap(raw['games']).entries)
          ?int.tryParse(key): [for (final it in _asList(value) ?? []) ?_asInt(it)],
      };
    } catch (_) {
      // Nothing was asked yet.
    }
    if (_unixNow() - at < age.inSeconds) return known;
    final Map<int, List<int>> fresh;
    try {
      fresh = await ask(int.parse(user));
    } catch (_) {
      return known;
    }
    if (fresh.isEmpty) return known;
    await inTurn(
      file.path,
      () => replaceFile(
        file,
        jsonEncode({
          'at': _unixNow(),
          'games': {
            for (final MapEntry(:key, :value) in fresh.entries) '$key': value,
          },
        }),
      ),
    );
    return fresh;
  }

  /// When the user got each of their games.
  Future<Map<int, int>> added() async {
    final kept = await _kept('added', const Duration(hours: 6), (user) async {
      // Steam also tells it to those who are in no family.
      final reply = await _call('FamilyGroups.GetSharedLibraryApps', {
        1: const SteamId('0'),
        2: true,
        3: true,
        4: true,
        5: 'english',
        7: true,
        8: SteamId('$user'),
      });
      return {
        for (final app in reply.messages(1))
          if (app.number(11) > 0) app.number(1): [app.number(11)],
      };
    });
    return {
      for (final MapEntry(:key, :value) in kept.entries)
        if (value.isNotEmpty) key: value[0],
    };
  }

  /// How many achievements are unlocked, and of how many.
  Future<Map<int, (int, int)>> achievements(Set<int> appids) async {
    final kept =
        await _kept('achievements', const Duration(hours: 1), (user) async {
      final games = <int, List<int>>{};
      final all = appids.toList();
      for (var from = 0; from < all.length; from += 200) {
        final reply = await _call('Player.GetAchievementsProgress', {
          1: user,
          2: 'english',
          3: all.sublist(from, math.min(from + 200, all.length)),
        });
        for (final game in reply.messages(1)) {
          if (game.number(3) > 0) {
            games[game.number(1)] = [game.number(2), game.number(3)];
          }
        }
      }
      return games;
    });
    return {
      for (final MapEntry(:key, :value) in kept.entries)
        if (value.length == 2) key: (value[0], value[1]),
    };
  }

  /// Between the number of an account and its Steam id.
  static const _firstUser = 76561197960265728;

  /// The user's friends by the number of their account, which is how Steam's
  /// library names them. Null when Steam is closed.
  Future<Map<int, String>?> friends() async {
    final people = await _people();
    if (people == null) return null;
    return {
      for (final person in people.friends)
        if (int.tryParse(person.id) case final id? when id > _firstUser)
          id - _firstUser:
              person.nickname.isEmpty ? person.name : person.nickname,
    };
  }

  /// The games of a friend, or null when they do not show them.
  Future<Set<int>?> gamesOf(int friend) async {
    final reply = await _call('Player.GetOwnedGames', {
      1: friend + _firstUser,
      2: false,
      3: true,
    });
    final games = {for (final game in reply.messages(2)) game.number(1)};
    return games.isEmpty ? null : games;
  }
}
