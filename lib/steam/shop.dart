part of '../steam.dart';

// What Steam's store and community do for the account the running Steam is
// signed in to. Paying and trading stay on Steam's own pages.

/// The page where an offer to [friend] is put together.
String steamTradeUrl(String friend) =>
    'https://steamcommunity.com/tradeoffer/new/'
    '?partner=${steamAccountIdFromId64(friend) ?? ''}';

const steamTradeOffersUrl = 'https://steamcommunity.com/my/tradeoffers/';
const steamCartUrl = 'https://store.steampowered.com/cart';

/// A friend who could get a game as a gift.
typedef GiftFriend = ({String id, String name, bool owns, bool wishes});

/// The friends of [people] for a gift of [appid]: those who wish for it first,
/// those who have it last.
Future<List<GiftFriend>> steamGiftFriends(
  int appid,
  Iterable<SteamPerson> people, {
  SteamServiceCall call = SteamService.call,
}) async {
  final answer = await call('Checkout.GetFriendOwnershipForGifting', {
    1: {1: appid},
  });
  final known = {
    for (final info in answer.messages(1))
      for (final friend in info.messages(2)) '${friend.number(1)}': friend,
  };
  final friends = <GiftFriend>[
    for (final person in people)
      if (known[steamAccountIdFromId64(person.id)] case final friend?)
        (
          id: person.id,
          name: person.nickname.isEmpty ? person.name : person.nickname,
          owns: friend.number(2) == 1,
          wishes: friend.number(3) == 1,
        ),
  ];
  int order(GiftFriend friend) => friend.owns ? 2 : friend.wishes ? 0 : 1;
  return friends
    ..sort((a, b) {
      final kind = order(a) - order(b);
      return kind != 0
          ? kind
          : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
}

/// Puts [package] into the account's cart as a gift. Nothing is bought.
Future<void> addSteamGift({
  required int package,
  required GiftFriend friend,
  required String country,
  String message = '',
  DateTime? sendAt,
  SteamServiceCall call = SteamService.call,
}) async {
  await call('AccountCart.AddItemsToCart', {
    1: country,
    2: {1: package, ..._giftFields(friend, message, sendAt)},
  });
}

/// The most days Tintcade lets a gift wait.
const steamGiftDays = 365;

Map<int, Object> _giftFields(
  GiftFriend friend,
  String message,
  DateTime? sendAt, [
  SteamGift? had,
]) {
  final account = int.tryParse(steamAccountIdFromId64(friend.id) ?? '');
  if (account == null) throw PlatformExceptionText('Unknown friend.');
  return {
    10: {
      1: account,
      2: {
        1: friend.name,
        if (message.isNotEmpty) 2: message,
        if (had != null && had.sentiment.isNotEmpty) 3: had.sentiment,
        if (had != null && had.signature.isNotEmpty) 4: had.signature,
      },
      if (sendAt != null) 3: sendAt.millisecondsSinceEpoch ~/ 1000,
    },
    11: {1: 1, if (had?.private ?? false) 2: 1},
  };
}

/// Changes who gets a gift that waits in the cart, what it says and when it
/// is sent.
Future<SteamCart> changeSteamGift({
  required SteamCartItem item,
  required GiftFriend friend,
  required String country,
  String message = '',
  DateTime? sendAt,
  SteamServiceCall call = SteamService.call,
}) async =>
    _cart((await call('AccountCart.ModifyLineItem', {
      1: item.line,
      2: country,
      ..._giftFields(friend, message, sendAt, item.gift),
    }))
        .messages(1).firstOrNull);

/// What a gift in the cart says. [account] is the friend's number.
typedef SteamGift = ({
  String account,
  String name,
  String message,
  String sentiment,
  String signature,
  DateTime? sendAt,
  bool private,
});

SteamGift? _giftOf(ProtoFields item) {
  final flags = item.messages(13).firstOrNull;
  if (flags?.number(1) != 1) return null;
  final info = item.messages(12).firstOrNull;
  final words = info?.messages(2).firstOrNull;
  final at = info?.number(3) ?? 0;
  return (
    account: '${info?.number(1) ?? 0}',
    name: words?.text(1) ?? '',
    message: words?.text(2) ?? '',
    sentiment: words?.text(3) ?? '',
    signature: words?.text(4) ?? '',
    sendAt: at > 0 ? DateTime.fromMillisecondsSinceEpoch(at * 1000) : null,
    private: flags?.number(2) == 1,
  );
}

/// What waits to be paid for. [line] is the place of an item in it. A bundle
/// is a [package] below zero, as Steam counts the two on their own.
typedef SteamCartItem = ({int line, int package, String price, SteamGift? gift});
typedef SteamCart = ({List<SteamCartItem> items, String total});

SteamCart _cart(ProtoFields? cart) => (
      items: [
        for (final item in cart?.messages(1) ?? const <ProtoFields>[])
          if (item.number(3) > 0 || item.number(4) > 0)
            (
              line: item.number(1),
              package: item.number(3) > 0 ? item.number(3) : -item.number(4),
              price: item.messages(11).firstOrNull?.text(3) ?? '',
              gift: _giftOf(item),
            ),
      ],
      total: cart?.messages(2).firstOrNull?.text(3) ?? '',
    );

Future<SteamCart> steamCart(
  String country, {
  SteamServiceCall call = SteamService.call,
}) async =>
    _cart((await call('AccountCart.GetCart', {1: country})).messages(1).firstOrNull);

/// Puts [package] into the account's cart. Nothing is bought.
Future<SteamCart> addToSteamCart(
  int package,
  String country, {
  SteamServiceCall call = SteamService.call,
}) async =>
    _cart((await call('AccountCart.AddItemsToCart', {
      1: country,
      2: package < 0 ? {2: -package} : {1: package},
    }))
        .messages(2).firstOrNull);

Future<SteamCart> removeFromSteamCart(
  int line,
  String country, {
  SteamServiceCall call = SteamService.call,
}) async =>
    _cart((await call('AccountCart.RemoveItemFromCart', {
      1: line,
      2: country,
    }))
        .messages(1).firstOrNull);

/// The user's own review of a game.
class OwnReview {
  const OwnReview._(this._fields);

  final ProtoFields _fields;

  String get text => _fields.text(4);
  bool get recommended => _fields.number(12) == 1;

  /// Otherwise only friends see it.
  bool get public => _fields.number(13) == 1;
  bool get comments => _fields.number(34) != 1;

  /// Whether the user said that they did not pay for the game.
  bool get gotFree => _fields.number(25) == 1;
}

/// The Steam accounts of friends who recommend [appid], and who do not.
Future<({List<String> yes, List<String> no})> steamFriendVerdicts(
  int appid, {
  SteamServiceCall call = SteamService.call,
}) async {
  final answer =
      await call('UserReviews.GetFriendsRecommendedApp', {1: appid});
  return (
    yes: [for (final id in answer.numbers(1)) '$id'],
    no: [for (final id in answer.numbers(3)) '$id'],
  );
}

/// The user's review of [appid], or null, and whether they may write one.
Future<({OwnReview? review, bool allowed})> steamOwnReview(
  int appid,
  String country, {
  SteamServiceCall call = SteamService.call,
  Future<SteamAccount?> Function() account = steamAccount,
}) async {
  final user = await account();
  final id = int.tryParse(user?.id ?? '');
  if (id == null) return (review: null, allowed: false);
  try {
    final answer = await call('UserReviews.GetIndividualRecommendations', {
      1: {1: id, 2: appid},
    });
    final review = answer.messages(1).firstOrNull;
    if (review != null && review.number(1) != 0) {
      return (review: OwnReview._(review), allowed: true);
    }
  } on SteamServiceError catch (error) {
    // There is none.
    if (error.result != 42) rethrow;
  }
  final answer = await call('UserReviews.CheckCanUserWriteReview', {
    1: appid,
    2: country,
  });
  return (review: null, allowed: answer.number(1) == 1);
}

/// Changes [review]. What is not given stays as it is.
Future<void> updateSteamReview(
  OwnReview review, {
  required String text,
  required bool recommended,
  bool? public,
  bool? comments,
  bool? gotFree,
  SteamServiceCall call = SteamService.call,
}) async {
  final fields = review._fields;
  int flag(bool on) => on ? 1 : 0;
  await call('UserReviews.Update', {
    1: fields.number(1),
    2: text,
    3: flag(recommended),
    4: flag(public ?? review.public),
    5: fields.text(10),
    6: fields.number(23),
    7: flag(gotFree ?? review.gotFree),
    8: flag(!(comments ?? review.comments)),
  });
}

/// An award for something other players made, paid with Steam points.
typedef SteamAward = ({int id, String name, String about, int cost});

/// Steam's number for a review, among the things that can get one.
const _reviewAward = 1;

String steamAwardImage(int id) =>
    'https://store.fastly.steamstatic.com/public/images/loyalty/reactions/'
    'still/$id.png';

/// The awards a review can get now.
Future<List<SteamAward>> steamReviewAwards({
  SteamServiceCall call = SteamService.call,
}) async =>
    [
      for (final award
          in (await call('LoyaltyRewards.GetReactionConfig', const {}))
              .messages(3))
        // Those Steam no longer sells are still in the list.
        if (award.number(6) != 0 &&
            award.numbers(4).contains(_reviewAward) &&
            award.number(2) > 0)
          (
            id: award.number(1),
            name: award.text(7),
            about: award.text(8),
            cost: award.number(2),
          ),
    ];

/// The awards the user already gave to [review].
Future<Set<int>> steamAwardsGiven(
  String review, {
  SteamServiceCall call = SteamService.call,
}) async =>
    (await call('LoyaltyRewards.GetReactions', {
      1: _reviewAward,
      2: int.parse(review),
    }))
        .numbers(1)
        .toSet();

/// Gives [award] to [review]. This spends the user's points.
Future<void> giveSteamAward(
  String review,
  SteamAward award, {
  SteamServiceCall call = SteamService.call,
}) async {
  await call('LoyaltyRewards.AddReaction', {
    1: _reviewAward,
    2: int.parse(review),
    3: award.id,
  });
}
