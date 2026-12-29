part of '../steam.dart';

/// What the running Steam knows about someone.
class SteamPerson {
  const SteamPerson({
    required this.id,
    required this.name,
    this.nickname = '',
    this.state = 0,
    this.level = 0,
    this.app,
    this.lobby = '',
    this.connect = '',
    this.met = 0,
  });

  final String id;
  final String name;
  final String nickname;

  /// Steamworks' EPersonaState.
  final int state;
  final int level;

  /// The game being played, 0 when it is not on Steam, or for someone met in a
  /// game that one.
  final int? app;

  /// How to join, when that is possible.
  final String lobby;
  final String connect;

  /// When they were met, in Unix time.
  final int met;

  bool get playing => app != null && met == 0;

  String get status => switch (state) {
        0 || 7 => 'Offline',
        2 => 'Busy',
        3 => 'Away',
        4 => 'Snooze',
        _ => 'Online',
      };
}

typedef SteamPeople = ({
  List<SteamPerson> friends,
  List<SteamPerson> requests,
  List<SteamPerson> sent,
  List<SteamPerson> recent,
});

/// Reads the "friends" line of the overlay's helper.
SteamPeople parseSteamPeople(String text) {
  final raw = _asMap(_decodeJson(text));
  List<SteamPerson> people(String key) => [
        for (final item in _asList(raw[key]) ?? const [])
          if (_asMap(item) case final person)
            if (steamAccountIdFromId64('${person['id']}') != null)
              SteamPerson(
                id: '${person['id']}',
                name: _nonEmpty(person['name']) ?? 'Steam user',
                nickname: '${person['nickname'] ?? ''}',
                state: _asInt(person['state']) ?? 0,
                level: _asInt(person['level']) ?? 0,
                app: _asInt(person['app']),
                lobby: '${person['lobby'] ?? ''}',
                connect: '${person['connect'] ?? ''}',
                met: _asInt(person['time']) ?? 0,
              ),
      ];
  final friends = people('friends');
  final known = {for (final friend in friends) friend.id};
  return (
    friends: friends,
    requests: people('requests'),
    sent: people('sent'),
    recent: people('recent').where((met) => known.add(met.id)).toList()
      ..sort((a, b) => b.met.compareTo(a.met)),
  );
}

/// The people the running Steam knows, or null when it is closed. Needs no
/// sign-in.
Future<SteamPeople?> steamPeople() async {
  final executable = Platform.isLinux ? _overlayExecutable() : null;
  final root = await _currentSteamRoot();
  if (executable == null || root == null) return null;
  try {
    final result = await Process.run(
      executable,
      ['--steam-friends', root],
      stdoutEncoding: utf8,
    ).timeout(const Duration(seconds: 10));
    const start = 'friends ';
    final line = const LineSplitter()
        .convert('${result.stdout}')
        .where((line) => line.startsWith(start))
        .firstOrNull;
    return line == null ? null : parseSteamPeople(line.substring(start.length));
  } catch (error) {
    logOverlay('friends: ${error.runtimeType}');
    return null;
  }
}

final _personAvatars = <String, String>{};

/// Pictures from Steam's public profile cards, for people its files say
/// nothing about.
Future<Map<String, String>> steamAvatars(Iterable<String> ids) async {
  final missing = [
    for (final id in ids.toSet())
      if (!_personAvatars.containsKey(id)) id,
  ].take(20);
  await Future.wait([
    for (final id in missing)
      () async {
        try {
          final (status, body) = await _httpGetWithStatus(
            'https://steamcommunity.com/miniprofile/'
            '${steamAccountIdFromId64(id)}/json',
          );
          if (status != 200) return;
          final url = '${_asMap(jsonDecode(body))['avatar_url'] ?? ''}';
          _personAvatars[id] =
              Uri.tryParse(url)?.scheme == 'https' ? url : '';
        } catch (_) {
          // Asked again next time.
        }
      }(),
  ]);
  return {for (final id in ids) id: ?_nonEmpty(_personAvatars[id])};
}

/// Requests that were not there the last time, which this remembers.
Future<List<SteamPerson>> newSteamRequests(SteamPeople people) async {
  final file = steamRequestsFile();
  var known = const <Object?>[];
  try {
    known = _asList(jsonDecode(await file.readAsString())) ?? const [];
  } catch (_) {
    // The first time.
  }
  final ids = [for (final person in people.requests) person.id];
  if (!listEquals(known, ids)) {
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(ids), flush: true);
  }
  return [
    for (final person in people.requests)
      if (!known.contains(person.id)) person,
  ];
}

final _appNames = <int, String>{};

/// The names of games, from Steam's files or else its store.
Future<Map<int, String>> steamAppNames(Iterable<int> appids) async {
  final missing = {
    for (final appid in appids)
      if (appid > 0 && !_appNames.containsKey(appid)) appid,
  };
  if (missing.isNotEmpty) {
    final root = await _currentSteamRoot();
    if (root != null) {
      _appNames.addAll(await _localAppNames(root, missing));
      missing.removeAll(_appNames.keys);
    }
    await Future.wait([
      for (final appid in missing.take(20))
        () async {
          try {
            final (status, body) = await _httpGetWithStatus(
              'https://store.steampowered.com/api/appdetails'
              '?appids=$appid&filters=basic&l=english',
            );
            if (status != 200) return;
            final data = _asMap(_asMap(_asMap(jsonDecode(body))['$appid'])['data']);
            // Not every app has a page; those are not asked for again.
            _appNames[appid] = _nonEmpty(data['name']) ?? '';
          } catch (_) {
            // Asked again next time.
          }
        }(),
    ]);
  }
  return {
    for (final appid in appids)
      appid: ?_nonEmpty(_appNames[appid]),
  };
}

// Separate, so the isolate gets nothing but these two values.
Future<Map<int, String>> _localAppNames(String root, Set<int> appids) =>
    Isolate.run(() {
      final apps = _readSteamApps(root);
      return {
        for (final appid in appids)
          if (apps[appid] case final app?) appid: app.name,
      };
    });

String steamPersonStatus(SteamPerson person, Map<int, String> games) =>
    !person.playing
        ? person.status
        : person.app == 0
            ? 'Playing a game that is not on Steam'
            : 'Playing ${games[person.app] ?? 'a game'}';

/// The user, friends and groups as Steam's files have them, with pictures.
Future<SteamLocalSocial?> steamLocalSocial() async {
  final root = await _currentSteamRoot();
  if (root == null) return null;
  try {
    return await _readSocial(root);
  } catch (error) {
    logOverlay('friends: ${error.runtimeType}');
    return null;
  }
}

// Separate, so the isolate gets nothing but the path.
Future<SteamLocalSocial> _readSocial(String root) =>
    Isolate.run(() => readSteamLocalSocial(root));

/// Has Steam start the game of [invite] and take the user to [friend].
Future<void> joinSteamInvite(SteamInvite invite, String friend) =>
    steamClient._openIn(null, steamInviteUrl(invite, friend), invite.appid);

/// Direct messages through the running Steam, or null when it is closed.
Future<SteamChat?> runningSteamChat(String user) async =>
    await SteamService.available() ? ServiceChat(user) : null;
