part of '../steam.dart';

/// Something Steam wants the user to know.
typedef SteamNotice = ({
  String id,
  int type,
  String title,
  String body,
  String icon,
  DateTime at,
});

const steamTradeNotice = 9;

/// Friend requests come with the friends already.
const _friendNotice = 5;

/// ESteamNotificationType, in words.
const _noticeWords = <int, (String title, String body, String icon)>{
  2: ('Steam gift', 'Someone sent you a gift.', 'redeem'),
  3: ('New comment', 'Someone answered you on Steam.', 'chat'),
  4: ('New item', 'There is something new in your inventory.', 'inventory_2'),
  6: ('Steam sale', 'A big sale has started.', 'sell'),
  7: ('Preload', 'A game you own can be downloaded early.', 'download'),
  8: ('Wishlist', 'A game on your wishlist is on sale.', 'favorite'),
  steamTradeNotice: ('Steam', 'You have a new trade offer.', 'swap_horiz'),
  10: ('Steam', '', 'notifications'),
  11: ('Steam Support', 'Your help request has an answer.', 'info'),
  12: ('Your turn', 'A game is waiting for your move.', 'sports_esports'),
  15: ('Steam family', 'A child asks to use a feature.', 'group'),
  16: ('Steam family', 'You are invited to a family.', 'group'),
  17: ('Steam family', 'A child asks for a game.', 'group'),
  18: ('Steam family', 'A child asks for more playtime.', 'group'),
  19: ('Steam family', 'Your purchase request has an answer.', 'group'),
  20: ('Steam family', 'Your feature request has an answer.', 'group'),
  21: ('Steam family', 'Your playtime request has an answer.', 'group'),
  22: ('Steam family', 'A game you asked for is yours now.', 'group'),
  28: ('Playtest', 'You are invited to a playtest.', 'sports_esports'),
};

/// What Steam has to say that was not read yet, the latest first.
Future<List<SteamNotice>> steamNotices({
  SteamServiceCall call = SteamService.call,
}) async {
  final answer = await call('SteamNotification.GetSteamNotifications', {5: 0});
  final notices = <SteamNotice>[];
  for (final item in answer.messages(1)) {
    final type = item.number(3);
    final words = _noticeWords[type];
    if (item.number(7) != 0 || item.number(9) != 0 || words == null) continue;
    var data = const <String, dynamic>{};
    try {
      data = _asMap(jsonDecode(item.text(4)));
    } on FormatException {
      // The words alone will do.
    }
    String own(String key) => switch (data[key]) {
          final String text => text.trim(),
          _ => '',
        };
    final title = own('title');
    final body = own('body');
    // Without words of its own there is nothing to say.
    if (type == 10 && title.isEmpty && body.isEmpty) continue;
    notices.add((
      id: '${item.number(1)}',
      type: type,
      title: title.isEmpty || type != 10 ? words.$1 : title,
      body: body.isEmpty || type != 10 ? words.$2 : body,
      icon: words.$3,
      at: DateTime.fromMillisecondsSinceEpoch(item.number(8) * 1000),
    ));
  }
  return notices
    ..removeWhere((notice) => notice.type == _friendNotice)
    ..sort((a, b) => b.at.compareTo(a.at));
}
