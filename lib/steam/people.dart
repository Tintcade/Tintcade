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

  /// Whether Steam knew the name already.
  bool get named => name != 'Steam user' && name != '[unknown]';

  bool get playing => app != null && met == 0;

  String get status => switch (state) {
        0 || 7 => 'Offline',
        2 => 'Busy',
        3 => 'Away',
        4 => 'Snooze',
        _ => 'Online',
      };
}

/// What the user can appear as to friends, as Steamworks' EPersonaState.
const steamOwnStates = {
  1: 'Online',
  3: 'Away',
  2: 'Do not disturb',
  7: 'Invisible',
  0: 'Offline',
};

typedef SteamPeople = ({
  /// The user's own EPersonaState, null when Steam did not tell.
  int? me,
  List<SteamPerson> friends,
  List<SteamPerson> requests,
  List<SteamPerson> sent,
  List<SteamPerson> blocked,
  List<SteamPerson> recent,
});

/// Reads the "friends" line of the overlay's helper.
SteamPeople parseSteamPeople(String text) =>
    steamPeopleOf(_asMap(_decodeJson(text)));

SteamPeople steamPeopleOf(Map<String, dynamic> raw) {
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
    me: _asInt(raw['me']),
    friends: friends,
    requests: people('requests'),
    sent: people('sent'),
    blocked: people('blocked'),
    recent: people('recent').where((met) => known.add(met.id)).toList()
      ..sort((a, b) => b.met.compareTo(a.met)),
  );
}

/// The people the running Steam knows, or null when it is closed. Needs no
/// sign-in.
Future<SteamPeople?> steamPeople() async {
  for (var again = false;; again = true) {
    final raw = await SteamService.ask('people');
    if (raw == null) return null;
    final people = steamPeopleOf(raw);
    // Steam looks names up when it is asked for them the first time.
    final named = [
      ...people.friends,
      ...people.requests,
      ...people.sent,
      ...people.recent,
    ].every((person) => person.named);
    if (named || again) return people;
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}

/// Changes how friends see the user, through the running Steam. Returns what it
/// is afterwards.
Future<int> setSteamState(int state) async {
  final executable = Platform.isLinux ? _overlayExecutable() : null;
  final root = await _currentSteamRoot();
  if (executable == null || root == null) {
    throw PlatformExceptionText('Steam is not running.');
  }
  final result = await runFor(
    const Duration(seconds: 10),
    executable,
    ['--steam-state', root, '$state'],
  );
  final now = RegExp(r'^state (\d+)$', multiLine: true)
      .firstMatch('${result.stdout}')
      ?.group(1);
  if (now == null) {
    throw PlatformExceptionText(
      result.exitCode == 2
          ? 'Steam is not running.'
          : 'This Steam cannot change your status from here.',
    );
  }
  if (int.parse(now) != state) {
    throw PlatformExceptionText('Steam did not change your status.');
  }
  return state;
}

File _stateFile(String account) =>
    File('${configDir().path}/steam-status-$account');

/// Like [setSteamState], for what the user picked: it is kept for the next time
/// Steam starts.
Future<int> pickSteamState(int state) async {
  final now = await setSteamState(state);
  final root = await _currentSteamRoot();
  final account = root == null ? null : activeSteamLocalAccount(root).accountId;
  if (account != null) {
    try {
      await _stateFile(account).writeAsString('$state');
    } on FileSystemException {
      // It only is not remembered.
    }
  }
  return now;
}

/// What the user wants to appear as: what they picked here last, else in Steam.
Future<int> steamStateWanted() async {
  final root = await _currentSteamRoot();
  final account = root == null ? null : activeSteamLocalAccount(root).accountId;
  if (account == null) return 0;
  try {
    final kept = int.tryParse((await _stateFile(account).readAsString()).trim());
    if (steamOwnStates.containsKey(kept)) return kept!;
  } on FileSystemException {
    // Nothing was picked here yet.
  }
  try {
    return steamStateInConfig(
      await File('$root/userdata/$account/config/localconfig.vdf').readAsString(),
      account,
    );
  } on FileSystemException {
    return 0;
  }
}

/// The status in Steam's own settings for its friends list.
int steamStateInConfig(String config, String account) {
  if (RegExp(r'"SignIntoFriends"\s+"0"').hasMatch(config)) return 0;
  final state = RegExp(
    '"FriendStoreLocalPrefs_$account"\\s+"[^\\n]*?ePersonaState\\\\?":(\\d)',
  ).firstMatch(config)?[1];
  final value = int.tryParse(state ?? '') ?? 1;
  return steamOwnStates.containsKey(value) ? value : 1;
}

/// Shows the user to friends when Steam did not. Its browser does that when it
/// signs in; without one they would stay offline, and friends could not invite
/// them. Returns what they appear as.
Future<int?> signInToSteamFriends(int? me) async {
  if (me != 0 || !await steamBrowserOff()) return me;
  try {
    final wanted = await steamStateWanted();
    return wanted == 0 ? me : await setSteamState(wanted);
  } catch (error) {
    // Steam may still be signing in.
    logOverlay('status: ${errorText(error)}');
    return me;
  }
}

final _personAvatars = <String, String>{};
bool _avatarsRead = false;

/// What was known of people the last time, for when there is no internet.
Future<void> _readAvatars() async {
  if (_avatarsRead) return;
  _avatarsRead = true;
  try {
    final saved = _asMap(jsonDecode(await avatarsFile().readAsString()));
    for (final MapEntry(key: id, :value) in saved.entries) {
      if (value case [final String url, final String name]) {
        _lastAvatars[id] = url;
        _personNames.putIfAbsent(id, () => name);
      }
    }
  } catch (_) {
    // The first time.
  }
}

final _lastAvatars = <String, String>{};
const _mostPeople = 2000;

/// [ids] with where their pictures are now. The pictures come along.
Future<void> _keepAvatars(Iterable<String> ids) async {
  var changed = false;
  for (final id in ids) {
    final url = _personAvatars[id] ?? '';
    if (url.isEmpty || _lastAvatars[id] == url) continue;
    // The latest are at the end.
    _lastAvatars
      ..remove(id)
      ..[id] = url;
    changed = true;
  }
  unawaited(ArtCache.preloadAll([for (final id in ids) _personAvatars[id]]));
  if (!changed) return;
  while (_lastAvatars.length > _mostPeople) {
    _lastAvatars.remove(_lastAvatars.keys.first);
  }
  final file = avatarsFile();
  final text = jsonEncode({
    for (final MapEntry(key: id, value: url) in _lastAvatars.entries)
      id: [url, _personNames[id] ?? ''],
  });
  try {
    await file.parent.create(recursive: true);
    await inTurn(file.path, () => replaceFile(file, text));
  } on FileSystemException {
    // They are only missing without the internet then.
  }
}

/// Pictures from Steam's public profile cards, for people its files say
/// nothing about.
Future<Map<String, String>> steamAvatars(Iterable<String> ids) async {
  await _readAvatars();
  final missing = [
    for (final id in ids.toSet())
      if (!_personAvatars.containsKey(id)) id,
  ].take(20).toList();
  await Future.wait([
    for (final id in missing)
      () async {
        try {
          final (status, body) = await _httpGetWithStatus(
            'https://steamcommunity.com/miniprofile/'
            '${steamAccountIdFromId64(id)}/json',
          );
          if (status != 200) return;
          final profile = _asMap(jsonDecode(body));
          _personNames[id] = '${profile['persona_name'] ?? ''}';
          final url = '${profile['avatar_url'] ?? ''}';
          _personAvatars[id] =
              Uri.tryParse(url)?.scheme == 'https' ? url : '';
        } catch (_) {
          // Asked again next time.
        }
      }(),
  ]);
  if (missing.isNotEmpty) await _keepAvatars(missing);
  return {
    for (final id in ids)
      id: ?_nonEmpty(_personAvatars[id]) ?? _lastAvatars[id],
  };
}

final _personNames = <String, String>{};

/// Name and picture of people who are no friends, as anyone can see them.
Future<Map<String, ({String name, String avatar})>> steamPublicProfiles(
  Iterable<String> ids,
) async {
  final avatars = await steamAvatars(ids);
  return {
    for (final id in ids)
      id: (name: _personNames[id] ?? '', avatar: avatars[id] ?? ''),
  };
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

/// Games nobody could name, and when they were last asked for.
final _unnamedApps = <int, DateTime>{};

/// The names of games, from Steam's files or else its store.
Future<Map<int, String>> steamAppNames(Iterable<int> appids) async {
  final missing = {
    for (final appid in appids)
      if (appid > 0 &&
          !_appNames.containsKey(appid) &&
          (_unnamedApps[appid]?.isBefore(
                DateTime.now().subtract(const Duration(minutes: 10)),
              ) ??
              true))
        appid,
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
    for (final appid in missing) {
      if (!_appNames.containsKey(appid)) _unnamedApps[appid] = DateTime.now();
    }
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
    return await steamLocalSocialIn(root);
  } catch (error) {
    logOverlay('friends: ${error.runtimeType}');
    return null;
  }
}

// Separate, so the isolate gets nothing but the path.
Future<SteamLocalSocial> steamLocalSocialIn(String root) =>
    Isolate.run(() => readSteamLocalSocial(root));

/// Takes the user to [friend]. Steam starts the game first when it is not
/// running, or shows the one that runs at the friend's.
Future<void> joinSteamInvite(SteamInvite invite, String friend) async {
  final url = steamInviteUrl(invite, friend);
  Future<void> open() => steamClient._openIn(null, url, invite.appid);
  final remote = invite.remotePlay.isNotEmpty;
  if (!remote && _steamGameRuns(invite.appid)) return open();
  if (!remote) {
    final name = (await steamAppNames([invite.appid]))[invite.appid];
    await launchSteamGame(
      invite.appid,
      gameInfo: name == null
          ? null
          : SteamOverlayGameInfo(appid: invite.appid, name: name),
      url: url,
    );
    return;
  }
  if (!await steamBrowserOff()) return open();
  // Steam's browser connects to the other computer.
  _browserUsers++;
  try {
    if (await _currentSteamRoot() case final root?) {
      await minimizeSteamNotices(root);
    }
    await setSteamWebHelperRunning(true);
    await open();
    for (var i = 0; i < 90 && !_processNamed('streaming_client'); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (!_processNamed('streaming_client')) {
      throw PlatformExceptionText('Steam could not connect to their game.');
    }
    await Future<void>.delayed(const Duration(seconds: 5));
  } finally {
    _browserUsers--;
    unawaited(setSteamWebHelperRunning(false));
  }
}

bool _processNamed(String name) => _processIds(name).isNotEmpty;

Iterable<int> _processIds(String name) sync* {
  try {
    for (final entry in Directory('/proc').listSync()) {
      final id = int.tryParse(entry.path.split('/').last);
      if (id == null) continue;
      try {
        if (File('${entry.path}/comm').readAsStringSync().trim() == name) {
          yield id;
        }
      } on FileSystemException {
        // It ended.
      }
    }
  } on FileSystemException {
    // There is no /proc.
  }
}

/// The running Steam, or null.
int? steamProcessId() => _processIds('steam').firstOrNull;

/// Whether a game on Steam runs, started by Steam or by Aurelia.
bool _steamGameRuns(int appid) {
  if (SteamOverlaySession._playing?._game.appid == appid) return true;
  final wanted = RegExp('(^|\\0)(AppId=$appid|play\\0$appid)(\\0|\$)');
  try {
    return Directory('/proc').listSync().any((entry) {
      try {
        return int.tryParse(entry.path.split('/').last) != null &&
            wanted.hasMatch(File('${entry.path}/cmdline').readAsStringSync());
      } on FileSystemException {
        return false;
      } on FormatException {
        return false;
      }
    });
  } on FileSystemException {
    return false;
  }
}

/// Direct messages through the running Steam, or null when it is closed.
Future<SteamChat?> runningSteamChat(String user) async =>
    await SteamService.available() ? ServiceChat(user) : null;
