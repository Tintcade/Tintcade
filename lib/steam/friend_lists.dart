part of '../steam.dart';

/// A category the user sorts friends into. The number is Steam's.
typedef SteamFriendGroup = ({int id, String name, Set<String> members});

/// Runs one change of linux/runner/steam_social.h. Throws what is wrong, in
/// words.
typedef SteamSocialRun = Future<void> Function(List<String> change);

/// Steam has no service for these; its own interfaces do them.
Future<void> runSteamSocial(List<String> change) async {
  final executable = Platform.isLinux ? _overlayExecutable() : null;
  final root = await _currentSteamRoot();
  if (executable == null || root == null) {
    throw PlatformExceptionText('Steam is not running.');
  }
  final result = await runFor(
    const Duration(seconds: 15),
    executable,
    ['--steam-social', root, ...change],
  );
  if ('${result.stdout}'.trim() == 'done') return;
  throw PlatformExceptionText(
    result.exitCode == 2 ? 'Steam is not running.' : 'Steam did not do it.',
  );
}

/// The favourite friends and the categories of Steam's friends list.
class SteamFriendLists {
  const SteamFriendLists([
    this._call = SteamService.call,
    this._run = runSteamSocial,
    this._pause = const Duration(milliseconds: 400),
  ]);

  final SteamServiceCall _call;
  final SteamSocialRun _run;
  final Duration _pause;

  Future<Set<String>> favorites() async => {
        for (final entry
            in (await _call('FriendsList.GetFavorites', const {})).messages(1))
          // Groups and chats can be favourites as well.
          if (entry.number(1) > 0) '${_steamId64Base + entry.number(1)}',
      };

  /// Steam takes the whole list at once, so it is read right before.
  Future<void> setFavorite(String id, bool on) =>
      inTurn('steam favourites', () async {
        final account = int.parse(steamAccountIdFromId64(id)!);
        final before = (await _call('FriendsList.GetFavorites', const {}))
            .messages(1)
            .toList();
        await _call('FriendsList.SetFavorites', {
          1: [
            for (final entry in before)
              if (entry.number(1) != account)
                {
                  for (final field in const [1, 2, 3])
                    if (entry.number(field) != 0) field: entry.number(field),
                },
            if (on) {1: account},
          ],
        });
      });

  Future<List<SteamFriendGroup>> groups() async => [
        for (final group
            in (await _call('FriendsList.GetCategories', const {})).messages(1))
          (
            id: group.number(1),
            name: group.text(2),
            members: {
              for (final account in group.numbers(3))
                '${_steamId64Base + account}',
            },
          ),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// Makes a category and puts [member] into it.
  Future<void> create(String name, {String? member}) async {
    final known = {for (final group in await groups()) group.id};
    await _run(['group-new', name]);
    if (member == null) return;
    // Steam gives it a number a moment later.
    for (var tries = 0; tries < 12; tries++) {
      await Future<void>.delayed(_pause);
      final made = (await groups())
          .where((group) => !known.contains(group.id) && group.name == name)
          .firstOrNull;
      if (made != null) return put(made, member, true);
    }
    throw PlatformExceptionText('Steam did not make the category.');
  }

  Future<void> rename(SteamFriendGroup group, String name) =>
      _run(['group-rename', '${group.id}', name]);

  Future<void> delete(SteamFriendGroup group) =>
      _run(['group-delete', '${group.id}']);

  Future<void> put(SteamFriendGroup group, String id, bool on) =>
      _run(['group-member', '${group.id}', id, on ? '1' : '0']);
}

/// A link that makes whoever opens it a friend.
typedef SteamQuickInvite = ({String token, DateTime created});

const _codeLetters = 'bcdfghjkmnpqrtvw';

/// The address of a quick invite of [user], as Steam writes it: their account
/// in letters, with a dash in the middle.
String steamQuickInviteUrl(String user, String token) {
  final account = int.parse(steamAccountIdFromId64(user)!);
  final code = [
    for (final digit in account.toRadixString(16).split(''))
      _codeLetters[int.parse(digit, radix: 16)],
  ].join();
  final half = code.length ~/ 2;
  return 'https://s.team/p/'
      '${code.length > 3 ? '${code.substring(0, half)}-${code.substring(half)}' : code}'
      '/$token';
}

/// Who a quick invite is from and its token. Null for anything else.
({String user, String token})? parseSteamQuickInvite(String text) {
  final found = RegExp(r's\.team/p/([a-z-]+)/([A-Za-z0-9]+)').firstMatch(text);
  if (found == null) return null;
  var account = 0;
  for (final letter in found[1]!.replaceAll('-', '').split('')) {
    final digit = _codeLetters.indexOf(letter);
    if (digit < 0 || account >= 1 << 28) return null;
    account = account * 16 + digit;
  }
  return account == 0
      ? null
      : (user: '${_steamId64Base + account}', token: found[2]!);
}

/// The quick invite links of the user, and those they were given.
class SteamQuickInvites {
  const SteamQuickInvites([this._call = SteamService.call]);

  final SteamServiceCall _call;

  static SteamQuickInvite _read(ProtoFields fields) => (
        token: fields.text(1),
        created: DateTime.fromMillisecondsSinceEpoch(fields.number(4) * 1000),
      );

  /// The ones that still work, the newest first.
  Future<List<SteamQuickInvite>> list() async => [
        for (final invite
            in (await _call('UserAccount.GetFriendInviteTokens', const {}))
                .messages(1))
          if (invite.number(5) != 0) _read(invite),
      ]..sort((a, b) => b.created.compareTo(a.created));

  Future<SteamQuickInvite> create() async {
    final made =
        _read(await _call('UserAccount.CreateFriendInviteToken', const {}));
    if (made.token.isEmpty) {
      throw PlatformExceptionText('Steam did not make a link.');
    }
    return made;
  }

  Future<void> revoke(SteamQuickInvite invite) async {
    await _call('UserAccount.RevokeFriendInviteToken', {1: invite.token});
  }

  /// Whether a link somebody gave the user still works.
  Future<bool> works(({String user, String token}) invite) async =>
      (await _call('UserAccount.ViewFriendInviteToken', {
        1: SteamId(invite.user),
        2: invite.token,
      }))
          .number(1) !=
      0;

  /// Makes the one who sent it a friend.
  Future<void> accept(({String user, String token}) invite) async {
    await _call('UserAccount.RedeemFriendInviteToken', {
      1: SteamId(invite.user),
      2: invite.token,
    });
  }
}

/// The game on Steam that runs now, started from here.
int? get steamPlayingApp => switch (SteamOverlaySession._playing?._game) {
      final game? when game.onSteam => game.appid,
      _ => null,
    };

/// Lets [friend] play along in the running game [appid], which only runs here:
/// Remote Play Together. Steam streams it, but its browser is what sends the
/// invite, so it runs for that moment.
Future<void> inviteToPlayTogether(
  int appid,
  String friend, {
  SteamSocialRun run = runSteamSocial,
}) async {
  Future<void> invite() async {
    try {
      await run(['together', '$appid', friend]);
    } on PlatformExceptionText {
      if (steamProcessId() == null) rethrow;
      throw PlatformExceptionText(
        'Steam did not start it. The game has to support Remote Play '
        'Together.',
      );
    }
  }

  if (!await steamBrowserOff()) return invite();
  _browserUsers++;
  try {
    if (await _currentSteamRoot() case final root?) {
      await minimizeSteamNotices(root);
    }
    await setSteamWebHelperRunning(true);
    for (var i = 0; i < 20 && !_steamBrowserRunning(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    // Its friends list has to be there, too.
    await Future<void>.delayed(const Duration(seconds: 8));
    await invite();
    await Future<void>.delayed(const Duration(seconds: 15));
  } finally {
    _browserUsers--;
    unawaited(setSteamWebHelperRunning(false));
  }
}
