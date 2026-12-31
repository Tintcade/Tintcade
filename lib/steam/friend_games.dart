part of '../steam.dart';

// What friends play, how achievements compare with theirs, and what they did.

/// A friend and a game: [recent] and [total] are minutes.
typedef FriendPlaytime = ({String id, int recent, int total});

typedef FriendsOfGame = ({
  List<FriendPlaytime> playing,
  List<FriendPlaytime> recent,
  List<FriendPlaytime> before,
  List<FriendPlaytime> own,
  List<FriendPlaytime> wish,
});

/// The friends who play, own or wish for [appid].
Future<FriendsOfGame> steamFriendsOfGame(
  int appid, {
  SteamServiceCall call = SteamService.call,
}) async {
  final answer = await call('Player.GetFriendsGameplayInfo', {1: appid});
  List<FriendPlaytime> people(int field) => [
        for (final person in answer.messages(field))
          if (person.number(1) > 0)
            (
              id: '${person.number(1)}',
              recent: person.number(2),
              total: person.number(3),
            ),
      ]..sort((a, b) => b.recent != a.recent
          ? b.recent.compareTo(a.recent)
          : b.total.compareTo(a.total));
  return (
    playing: people(2),
    recent: people(3),
    before: people(4),
    own: people(5),
    wish: people(6),
  );
}

/// One achievement of a game, and whether the user and a friend have it.
typedef SharedAchievement = ({
  String name,
  String about,
  String icon,
  bool hidden,
  bool mine,
  bool theirs,
});

/// The achievements of [appid] for the user and [friend]. Null when the game
/// has none.
Future<List<SharedAchievement>?> compareSteamAchievements(
  int appid,
  String user,
  String friend, {
  SteamServiceCall call = SteamService.call,
}) async {
  Future<Set<int>> unlocked(String id) async => {
        for (final item in (await call('Player.GetUserAchievements', {
          1: int.parse(id),
          2: appid,
        }))
            .messages(1))
          if (item.number(2) != 0) item.number(1),
      };
  final (game, mine, theirs) = await (
    call('Player.GetGameAchievements', {1: appid, 2: 'english'}),
    unlocked(user),
    unlocked(friend),
  ).wait;
  final all = [
    for (final item in game.messages(1))
      (
        name: item.text(2),
        about: item.text(3),
        icon: item.text(4).isEmpty
            ? ''
            : '$steamAchievementIcons/$appid/${item.text(4)}',
        hidden: item.number(6) != 0,
        mine: mine.contains(item.number(8)),
        theirs: theirs.contains(item.number(8)),
      ),
  ];
  return all.isEmpty ? null : all;
}

/// What a friend did.
class FriendEvent {
  const FriendEvent({
    required this.friend,
    required this.at,
    required this.what,
    required this.appid,
    this.achievements = const [],
  });

  final String friend;
  final DateTime at;
  final FriendDeed what;
  final int appid;
  final List<({String name, String icon})> achievements;
}

enum FriendDeed {
  achievements(2, 'unlocked achievements in'),
  bought(3, 'now owns'),
  wished(9, 'wishes for'),
  recommended(10, 'reviewed'),
  shared(13, 'shared something for'),
  started(30, 'played for the first time:');

  const FriendDeed(this.number, this.words);

  final int number;
  final String words;
}

/// What friends did lately, the latest first. [before] continues a list.
Future<List<FriendEvent>> steamFriendActivity({
  DateTime? before,
  SteamServiceCall call = SteamService.call,
}) async {
  final answer = await call('UserNews.GetUserNews', {
    1: 100,
    if (before != null) 3: before.millisecondsSinceEpoch ~/ 1000 - 1,
    4: 'english',
  });
  final known = <(int, String), ({String name, String icon})>{};
  for (final game in answer.messages(2)) {
    final appid = game.number(1);
    for (final item in game.messages(2)) {
      known[(appid, item.text(1))] = (
        name: item.text(2),
        icon: item.text(4).isEmpty
            ? ''
            : '$steamAchievementIcons/$appid/${item.text(4)}',
      );
    }
  }
  return [
    for (final event in answer.messages(1))
      if (FriendDeed.values
              .where((deed) => deed.number == event.number(1))
              .firstOrNull
          case final what?)
        // A game that was bought comes in a list. The upper half of a game's
        // number says what kind it is.
        if (event.number(5) & 0xffffff != 0
                ? event.number(5) & 0xffffff
                : event.numbers(13).firstOrNull ?? 0
            case final appid when appid > 0)
          FriendEvent(
            friend: '${event.number(3)}',
            at: DateTime.fromMillisecondsSinceEpoch(event.number(2) * 1000),
            what: what,
            appid: appid,
            achievements: [
              for (final name in event.texts(8)) ?known[(appid, name)],
            ],
          ),
  ];
}
