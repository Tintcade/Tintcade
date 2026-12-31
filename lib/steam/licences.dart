part of '../steam.dart';

// What the account the running Steam is signed in to owns, follows and hides.

/// What Steam says about a key, EPurchaseResultDetail.
const _keyProblems = {
  4: 'Steam took too long. Try again in a few minutes.',
  9: 'You already have this.',
  13: 'This key cannot be used in your country.',
  14: 'This key is not valid. Look for letters that are easy to mix up.',
  15: 'This key was already used by another account.',
  24: 'This key needs the game it belongs to first.',
  36: 'This key needs the game to be played on a PlayStation 3 first.',
  50: 'This is a code for the Steam Wallet, not for a game.',
  53: 'Too many keys did not work. Try again in an hour.',
};

final _keyForm = RegExp(r'^[A-Z0-9]{4,8}(-[A-Z0-9]{4,8}){2,5}$');

/// Whether [text] looks like a key Steam could take.
bool isSteamKey(String text) => _keyForm.hasMatch(text.trim().toUpperCase());

/// Adds what [key] stands for to the account. Answers with its names.
Future<List<String>> activateSteamKey(
  String key, {
  SteamServiceCall call = SteamService.call,
}) async {
  Never refuse(ProtoFields answer, int result) {
    final receipt = answer.messages(2).firstOrNull;
    final detail = answer.number(1) != 0
        ? answer.number(1)
        : receipt?.number(4) ?? 0;
    logOverlay('steam key: result $result, detail $detail');
    throw PlatformExceptionText(
      _keyProblems[detail] ??
          (result == 84
              ? 'Steam wants you to wait a moment.'
              : 'Steam did not take this key.'),
    );
  }

  final ProtoFields answer;
  try {
    answer = await call('Store.RegisterCDKey', {
      1: key.trim().toUpperCase(),
      3: true,
    });
  } on SteamServiceError catch (error) {
    refuse(error.answer, error.result);
  }
  if (answer.number(1) != 0) refuse(answer, 1);
  return [
    for (final item
        in answer.messages(2).firstOrNull?.messages(18) ?? <ProtoFields>[])
      if (item.text(3) case final name when name.isNotEmpty) name,
  ];
}

/// Adds a game that costs nothing to the account, without a purchase.
Future<void> addFreeSteamGame(
  int appid,
  String title, {
  SteamServiceCall call = SteamService.call,
  SteamAsk ask = SteamService.ask,
  Duration wait = const Duration(milliseconds: 500),
}) async {
  var result = 1;
  ProtoFields answer;
  try {
    answer = await call('Checkout.AddFreeLicense', {
      1: {1: appid},
    });
  } on SteamServiceError catch (error) {
    result = error.result;
    answer = error.answer;
  }
  // Already in the account is fine as well.
  final detail = answer.number(3);
  if (detail != 9 && (result != 1 || detail != 0)) {
    logOverlay('free licence: result $result, detail $detail');
    throw PlatformExceptionText(switch ((result, detail)) {
      (84, _) || (_, 53) => 'Steam wants you to wait a moment. Try again later.',
      (_, 13) => 'This game is not available in your country.',
      (_, 24) => 'This needs the game it belongs to first.',
      _ => 'Steam did not add it to your library.',
    });
  }
  // The licence reaches Steam a moment later.
  for (var tries = 0; tries < 8; tries++) {
    if ((await steamOwned([appid], ask: ask)).contains(appid)) break;
    await Future<void>.delayed(wait);
  }
  await _rememberSteamGame(appid, title);
}

/// The games nobody else sees the user has or plays.
Future<Set<int>> steamPrivateGames({
  SteamServiceCall call = SteamService.call,
}) async =>
    (await call('AccountPrivateApps.GetPrivateAppList', const {}))
        .messages(1)
        .expand((list) => list.numbers(1))
        .toSet();

Future<void> setSteamPrivate(
  Iterable<int> appids,
  bool private, {
  SteamServiceCall call = SteamService.call,
}) async {
  await call('AccountPrivateApps.ToggleAppPrivacy', {
    1: appids.toList(),
    2: private,
  });
}

/// The games [user] follows on Steam, and those they are not interested in.
Future<({Set<int> followed, Set<int> ignored})> steamInterests(
  String user, {
  SteamServiceCall call = SteamService.call,
}) async {
  final (followed, ignored) = await (
    call('Store.GetGamesFollowed', {1: SteamId(user)}),
    call('StorePreferences.GetIgnoreList', const {}),
  ).wait;
  return (
    followed: followed.numbers(1).toSet(),
    ignored: {
      for (final entry in ignored.messages(1))
        if (entry.number(1) > 0) entry.number(1),
    },
  );
}

/// How many players have each achievement of a game, in percent by its name.
Future<Map<String, double>> steamAchievementRates(int appid) async {
  final (status, body) = await _httpGetWithStatus(
    'https://api.steampowered.com/ISteamUserStats/'
    'GetGlobalAchievementPercentagesForApp/v2/?gameid=$appid&format=json',
  );
  return status == 200 ? parseAchievementRates(body) : const {};
}

/// A game's screenshots, newest first.
typedef GameScreenshots = ({int appid, List<OverlayScreenshot> shots});

/// The screenshots of the account Steam uses, the game with the latest first.
/// Only of [appid] when one is given.
Future<List<GameScreenshots>> steamScreenshots({int? appid}) async {
  final root = await _currentSteamRoot();
  if (root == null) return const [];
  final account = activeSteamLocalAccount(root).accountId;
  if (account == null) return const [];
  return Isolate.run(() => readAllScreenshots(root, account, appid: appid));
}

List<GameScreenshots> readAllScreenshots(
  String root,
  String account, {
  int? appid,
}) {
  final folder = '$root/userdata/$account/760';
  final String text;
  try {
    text = File('$folder/screenshots.vdf').readAsStringSync();
  } on IOException {
    return const [];
  }
  final games = [
    for (final id in _asMap(parseSteamVdf(text)['screenshots']).keys)
      if (int.tryParse(id) case final id?
          when id > 0 && (appid == null || id == appid))
        (
          appid: id,
          shots: parseSteamScreenshots(text, id, '$folder/remote')
              .where((shot) => File(shot.path).existsSync())
              .toList(),
        ),
  ].where((game) => game.shots.isNotEmpty).toList();
  return games
    ..sort((a, b) => b.shots.first.created.compareTo(a.shots.first.created));
}
