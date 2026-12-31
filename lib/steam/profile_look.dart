part of '../steam.dart';

// How the user's own profile looks, what Steam points buy for it, and badges.

const _communityItems =
    'https://shared.akamai.steamstatic.com/community_assets/images';

/// A part of the profile that can be picked from what the user owns.
enum ProfilePart {
  avatar('Animated avatar', 'Player.SetAnimatedAvatar', 4, 4, 15),
  frame('Avatar frame', 'Player.SetAvatarFrame', 3, 3, 14),
  background('Background', 'Player.SetProfileBackground', 1, 1, 3),
  miniBackground('Mini profile', 'Player.SetMiniProfileBackground', 2, 2, 13);

  const ProfilePart(
    this.label,
    this.method,
    this._owned,
    this._equipped,
    this.itemClass,
  );

  final String label;
  final String method;

  /// Where Steam's answers list them.
  final int _owned;
  final int _equipped;
  final int itemClass;
}

typedef ProfileItem = ({String id, String name, String image, int appid});

typedef ProfileLook = ({
  Map<ProfilePart, List<ProfileItem>> owned,

  /// The number of the item in use, or empty.
  Map<ProfilePart, String> used,
  List<({String id, String name})> themes,
});

ProfileItem? _profileItem(ProtoFields item) {
  final id = item.number(1);
  if (id == 0) return null;
  final image = item.text(2).isEmpty ? item.text(3) : item.text(2);
  return (
    id: '$id',
    name: item.text(5).isEmpty ? item.text(4) : item.text(5),
    image: image.isEmpty ? '' : '$_communityItems/$image',
    appid: item.number(7),
  );
}

Future<ProfileLook> steamProfileLook(
  String user, {
  SteamServiceCall call = SteamService.call,
}) async {
  final (owned, used, themes) = await (
    call('Player.GetProfileItemsOwned', {1: 'english'}),
    call('Player.GetProfileItemsEquipped', {1: SteamId(user), 2: 'english'}),
    call('Player.GetProfileThemesAvailable', const {}),
  ).wait;
  return (
    owned: {
      for (final part in ProfilePart.values)
        part: [
          for (final item in owned.messages(part._owned)) ?_profileItem(item),
        ],
    },
    used: {
      for (final part in ProfilePart.values)
        part: used.messages(part._equipped).map(_profileItem).firstOrNull?.id ??
            '',
    },
    themes: [
      for (final theme in themes.messages(1))
        (
          id: theme.text(1),
          name: theme.text(1).isEmpty ? 'Default' : theme.text(1),
        ),
    ],
  );
}

/// Puts the item called [id] on the profile, or none when it is empty.
Future<void> setSteamProfilePart(
  ProfilePart part,
  String id, {
  SteamServiceCall call = SteamService.call,
}) async {
  await call(part.method, {1: int.tryParse(id) ?? 0});
}

Future<void> setSteamProfileTheme(
  String id, {
  SteamServiceCall call = SteamService.call,
}) async {
  await call('Player.SetProfileTheme', {1: id});
}

/// The Steam points of [user].
Future<int> steamPoints(
  String user, {
  SteamServiceCall call = SteamService.call,
}) async =>
    (await call('LoyaltyRewards.GetSummary', {1: SteamId(user)}))
        .messages(1)
        .firstOrNull
        ?.number(1) ??
    0;

/// What the Points Shop sells, by Steam's number for the kind.
const pointsKinds = {
  11: 'Stickers',
  4: 'Emoticons',
  15: 'Animated avatars',
  14: 'Avatar frames',
  3: 'Backgrounds',
  13: 'Mini profiles',
  12: 'Chat effects',
};

typedef PointsItem = ({
  int id,
  String name,
  String about,
  String image,
  int cost,
});

typedef PointsPage = ({List<PointsItem> items, String next});

Future<PointsPage> steamPointsShop(
  int kind, {
  String term = '',
  String after = '',
  SteamServiceCall call = SteamService.call,
}) async {
  final answer = await call('LoyaltyRewards.QueryRewardItems', {
    3: kind,
    4: 'english',
    5: 48,
    if (after.isNotEmpty) 6: after,
    if (term.isNotEmpty) 21: term,
  });
  final items = <PointsItem>[];
  for (final item in answer.messages(1)) {
    final data = item.messages(13).firstOrNull;
    if (data == null || item.number(12) == 0) continue;
    final image = data.text(4).isEmpty ? data.text(5) : data.text(4);
    if (image.isEmpty) continue;
    items.add((
      id: item.number(2),
      name: data.text(2).isEmpty ? data.text(1) : data.text(2),
      about: data.text(3),
      image: '$_communityItems/items/${item.number(1)}/$image',
      cost: item.number(6),
    ));
  }
  final next = answer.text(4);
  return (items: items, next: items.isEmpty || next == after ? '' : next);
}

/// Pays with Steam points. Steam refuses when the price is not [PointsItem.cost]
/// any more.
Future<void> buyWithPoints(
  PointsItem item, {
  SteamServiceCall call = SteamService.call,
}) async {
  await call('LoyaltyRewards.RedeemPoints', {1: item.id, 2: item.cost});
}

/// The trading cards of a game the user has.
typedef CardSet = ({int appid, String game, Map<String, int> cards, int foils});

/// How far a badge is: its level, and how many cards a set has.
typedef BadgeState = ({int level, int foilLevel, int cards});

/// The trading cards in the user's inventory, the fullest set first.
Future<List<CardSet>> steamCardSets(
  String user, {
  SteamServiceCall call = SteamService.call,
}) async {
  final games = <int, String>{};
  final cards = <int, Map<String, int>>{};
  final foils = <int, int>{};
  var start = 0;
  for (var page = 0; page < 5; page++) {
    final answer = await call('Econ.GetInventoryItemsWithDescriptions', {
      1: SteamId(user),
      2: 753, // Steam's own items.
      3: 6,
      4: 1,
      if (start != 0) 8: start,
      9: 1000,
    });
    final amounts = <(int, int), int>{};
    for (final asset in answer.messages(1)) {
      final key = (asset.number(4), asset.number(5));
      amounts[key] = (amounts[key] ?? 0) + math.max(1, asset.number(7));
    }
    for (final item in answer.messages(2)) {
      final tags = {
        for (final tag in item.messages(26)) tag.text(2): tag,
      };
      if (tags['item_class']?.text(3) != 'item_class_2') continue;
      final game = tags['Game'];
      final appid = int.tryParse(game?.text(3).replaceAll('app_', '') ?? '');
      if (appid == null) continue;
      final amount = amounts[(item.number(2), item.number(3))] ?? 1;
      games[appid] = game!.text(5);
      if (tags['cardborder']?.text(3) == 'cardborder_1') {
        foils[appid] = (foils[appid] ?? 0) + amount;
        continue;
      }
      final set = cards[appid] ??= {};
      set[item.text(14)] = (set[item.text(14)] ?? 0) + amount;
    }
    start = answer.number(5);
    if (answer.number(4) == 0 || start == 0) break;
  }
  return [
    for (final MapEntry(key: appid, value: game) in games.entries)
      (
        appid: appid,
        game: game,
        cards: cards[appid] ?? const {},
        foils: foils[appid] ?? 0,
      ),
  ]..sort((a, b) => b.cards.length != a.cards.length
      ? b.cards.length.compareTo(a.cards.length)
      : a.game.compareTo(b.game));
}

Future<BadgeState> steamBadgeState(
  int appid, {
  SteamServiceCall call = SteamService.call,
}) async {
  final (levels, items) = await (
    call('Player.GetGameBadgeLevels', {1: appid}),
    call('Quest.GetCommunityItemDefinitions', {1: appid, 4: 'english'}),
  ).wait;
  int level({required bool foil}) => [
        for (final badge in levels.messages(2))
          if ((badge.number(3) != 0) == foil) badge.number(1),
      ].fold(0, math.max);
  return (
    level: level(foil: false),
    foilLevel: level(foil: true),
    cards: items
        .messages(1)
        .where((item) => item.number(10) == 2 && item.number(12) != 0)
        .length,
  );
}

typedef OwnBadge = ({String item, int appid, int level});

/// The badges the user has, the highest level first.
Future<List<OwnBadge>> steamOwnBadges({
  SteamServiceCall call = SteamService.call,
}) async {
  const badge = 1;
  const level = 2;
  final answer = await call('Quest.GetCommunityInventory', const {});
  return [
    for (final item in answer.messages(1))
      if (item.number(2) == badge)
        (
          item: '${item.number(1)}',
          appid: item.number(3),
          level: [
            for (final attribute in item.messages(5))
              if (attribute.number(1) == level) attribute.number(2),
          ].fold(0, math.max),
        ),
  ]..sort((a, b) => b.level.compareTo(a.level));
}

/// How the badge of [appid] looks at [level]. Null when Steam does not say.
Future<({String name, String image})?> steamBadgeFace(
  int appid,
  int level, {
  SteamServiceCall call = SteamService.call,
}) async {
  final answer = await call('Quest.GetCommunityItemDefinitions', {
    1: appid,
    3: 1,
    4: 'english',
    6: true,
  });
  final values = answer.messages(1).firstOrNull?.text(8) ?? '';
  if (values.isEmpty) return null;
  final Map<String, dynamic> about;
  try {
    about = _asMap(jsonDecode(values));
  } on FormatException {
    return null;
  }
  final images = _asMap(about['level_images']);
  final names = _asMap(about['level_names']);
  final image = images['$level'] ?? images.values.firstOrNull;
  return image == null
      ? null
      : (
          name: '${names['$level'] ?? ''}',
          image: '$_communityItems/items/$appid/$image',
        );
}

/// Shows the badge [item] on the profile, or none when it is empty.
Future<void> setSteamFavoriteBadge(
  String item, {
  SteamServiceCall call = SteamService.call,
}) async {
  await call('Player.SetFavoriteBadge', {1: int.tryParse(item) ?? 0});
}
