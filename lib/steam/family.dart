part of '../steam.dart';

/// How long the family's games are taken as they are.
const _familyAge = Duration(hours: 12);

File _familyFile(String account) =>
    File('${configDir().path}/steam-family-$account.json');

/// The games others in the user's Steam family lend them, as last asked for.
Future<List<SteamGame>> steamFamilyGamesCached() async {
  final account = (await steamAccount())?.id;
  return account == null ? const [] : (await _readFamily(account)).games;
}

Future<({int at, List<SteamGame> games})> _readFamily(String account) async {
  try {
    final raw = _asMap(jsonDecode(await _familyFile(account).readAsString()));
    return (
      at: _asInt(raw['at']) ?? 0,
      games: [
        for (final game in _asList(raw['games']) ?? const [])
          SteamGame.fromJson(game),
      ],
    );
  } catch (_) {
    return (at: 0, games: const <SteamGame>[]);
  }
}

/// Asks the running Steam when that was a while ago. Keeps what is known when
/// Steam is closed.
Future<List<SteamGame>> steamFamilyGames({
  SteamServiceCall call = SteamService.call,
  String? user,
}) async {
  final account = user ?? (await steamAccount())?.id;
  if (account == null) return const [];
  final known = await _readFamily(account);
  if (_unixNow() - known.at < _familyAge.inSeconds) return known.games;
  final List<SteamGame> games;
  try {
    games = await loadSteamFamily(account, call: call);
  } catch (_) {
    return known.games;
  }
  final file = _familyFile(account);
  await inTurn(
    file.path,
    () => replaceFile(
      file,
      jsonEncode({
        'at': _unixNow(),
        'games': [for (final game in games) game.toJson()],
      }),
    ),
  );
  return games;
}

Future<List<SteamGame>> loadSteamFamily(
  String user, {
  SteamServiceCall call = SteamService.call,
}) async {
  final family = (await call('FamilyGroups.GetFamilyGroupForUser', {
    1: int.parse(user),
  }))
      .number(1);
  if (family == 0) return const [];
  final reply = await call('FamilyGroups.GetSharedLibraryApps', {
    1: SteamId('$family'),
    5: 'english',
    8: SteamId(user),
  });
  final self = int.parse(user);
  return [
    for (final app in reply.messages(1))
      // Some games are not for sharing, and the user's own are known already.
      if (app.number(10) == 0 && !(app[2]?.contains(self) ?? false))
        if ((app.number(1), app.text(6)) case (final appid, final name)
            when appid > 0 && name.isNotEmpty)
          SteamGame(
            appid: appid,
            name: name,
            playtimeMinutes: app.number(13),
            cover: coverUrl(appid),
            wide: wideUrl(appid),
            lastPlayedAt: app.number(12) > 0 ? app.number(12) : null,
          ),
  ];
}
