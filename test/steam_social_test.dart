import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/friends.dart';
import 'package:tintcade/game_detail/workshop_dialog.dart';
import 'package:tintcade/notifications.dart';
import 'package:tintcade/pages/friends.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/pages/news_strip.dart';
import 'package:tintcade/pages/wish_button.dart';
import 'package:tintcade/steam.dart';

const _me = '76561198000000001';
const _mira = '76561198000000011';
const _juno = '76561198000000012';

int _account(String id) => int.parse(steamAccountIdFromId64(id)!);

class _SteamOrder extends WishOrder {
  const _SteamOrder();

  @override
  Future<List<int>> of(String user, List<int> games) async => games;
}

void main() {
  late List<(String, Map<int, Object>)> asked;
  late Map<String, Map<int, Object>> answers;
  Future<ProtoFields> steam(String method, Map<int, Object> fields) async {
    asked.add((method, fields));
    return protoDecode(protoEncode(answers[method] ?? const {}));
  }

  setUp(() {
    asked = [];
    answers = {};
  });

  test('the wishlist is in the order the user gave it', () async {
    answers['Wishlist.GetWishlist'] = {
      1: [
        {1: 10, 2: 2, 3: 100},
        {1: 20, 3: 100},
        {1: 30, 3: 200},
        {1: 40, 2: 1, 3: 50},
      ],
    };
    expect(await steamWishlist(_me, call: steam), [40, 10, 30, 20]);
    await setSteamWish(7, true, call: steam);
    await setSteamWish(7, false, call: steam);
    expect([for (final (method, _) in asked.skip(1)) method],
        ['Wishlist.AddToWishlist', 'Wishlist.RemoveFromWishlist']);
  });

  test('games the family lends', () async {
    expect(await loadSteamFamily(_me, call: steam), isEmpty);
    answers['FamilyGroups.GetFamilyGroupForUser'] = {1: 77};
    answers['FamilyGroups.GetSharedLibraryApps'] = {
      1: [
        {1: 10, 2: const SteamId(_mira), 6: 'Lent'},
        {1: 20, 2: [const SteamId(_mira), const SteamId(_me)], 6: 'Own'},
        {1: 30, 2: const SteamId(_mira), 6: 'Kept', 10: 3},
      ],
    };
    final games = await loadSteamFamily(_me, call: steam);
    expect([for (final game in games) (game.appid, game.name)], [(10, 'Lent')]);
  });

  test('Workshop items and which of them the user has', () async {
    answers['PublishedFile.QueryFiles'] = {
      1: 60,
      2: [
        {1: 1, 2: 501, 8: 2048, 16: 'Better boats', 18: 'Boats', 36: 1200},
        {1: 1, 2: 502, 16: 'More gulls'},
        {1: 9, 2: 503, 16: 'Gone'},
      ],
    };
    answers['PublishedFile.AreFilesInSubscriptionList'] = {
      1: [
        {1: const SteamId('501'), 2: true},
        {1: const SteamId('502')},
      ],
    };
    final found = await SteamWorkshop(steam).items(42, user: _me);
    expect(found.total, 60);
    expect([for (final item in found.items) (item.id, item.subscribed)],
        [('501', true), ('502', false)]);
    expect((asked.last.$2[2]! as List).length, 2);
    await SteamWorkshop(steam).subscribe(42, '502', true);
    expect(asked.last.$1, 'PublishedFile.Subscribe');
    expect(asked.last.$2[1], 502);
  });

  testWidgets('subscribing in the Workshop', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    answers['PublishedFile.QueryFiles'] = {
      1: 1,
      2: [
        {1: 1, 2: 502, 16: 'More gulls'},
      ],
    };
    await tester.pumpWidget(MaterialApp(
      home: WorkshopDialog(
        appid: 42,
        title: 'Lantern Coast',
        workshop: SteamWorkshop(steam),
        account: () async => const SteamAccount(id: _me, name: 'Me', avatar: ''),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Subscribe'));
    await tester.pumpAndSettle();
    expect(find.text('Unsubscribe'), findsOneWidget);
    expect(asked.last.$1, 'PublishedFile.Subscribe');
  });

  group('a picture for a chat', () {
    final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 1, 2, 3]);
    const url = 'https://images.steamusercontent.com/ugc/9/AB/';
    setUp(() {
      answers['Cloud.BeginUGCUpload'] = {
        2: const SteamId('99'),
        4: 'upload.example.com',
        5: '/put?sig=1',
        7: [
          {1: 'x-kind', 2: 'image'},
          {1: 'Content-Length', 2: '7'},
        ],
      };
      answers['Cloud.CommitUGCUpload'] = {1: true};
      answers['Cloud.GetFileDetails'] = {
        1: {6: url},
      };
    });

    test('is given to Steam', () async {
      final sent = <Object>[];
      expect(
        await uploadSteamPicture(png, call: steam, put: (to, headers, bytes) async {
          sent.addAll(['$to', headers, bytes.length]);
          return 201;
        }),
        url,
      );
      expect(sent, [
        'https://upload.example.com/put?sig=1',
        {'x-kind': 'image'},
        7,
      ]);
      expect([for (final (method, _) in asked) method], [
        'Cloud.BeginUGCUpload',
        'Cloud.CommitUGCUpload',
        'Cloud.GetFileDetails',
      ]);
      expect(asked[0].$2[3], endsWith('.png'));
      expect(asked[1].$2[1], true);
    });

    test('that does not arrive is said so', () async {
      await expectLater(
        uploadSteamPicture(png, call: steam, put: (_, _, _) async => 500),
        throwsA(anything),
      );
      expect(asked.last.$1, 'Cloud.CommitUGCUpload');
      expect(asked.last.$2[1], false);
      asked.clear();
      await expectLater(
        uploadSteamPicture(Uint8List.fromList([1, 2, 3]), call: steam),
        throwsA(anything),
      );
      expect(asked, isEmpty);
    });
  });

  test('pictures only from where Steam keeps them', () {
    expect(
      steamChatPictures(
        'https://images.steamusercontent.com/ugc/12/AB/ '
        'https://media.tenor.com/x/cat.gif '
        'https://example.com/a.png https://notgiphy.com/a.gif '
        'http://media.giphy.com/a.gif https://steamstatic.com.evil.org/a.png',
      ),
      [
        'https://images.steamusercontent.com/ugc/12/AB/',
        'https://media.tenor.com/x/cat.gif',
      ],
    );
  });

  SteamPeople people({
    List<SteamPerson> friends = const [],
    List<SteamPerson> blocked = const [],
    int me = 1,
  }) =>
      (
        me: me,
        friends: friends,
        requests: const [],
        sent: const [],
        blocked: blocked,
        recent: const [],
      );

  FriendsModel model(Future<SteamPeople?> Function() load) => FriendsModel(
        loadPeople: load,
        loadSocial: () async => null,
        loadNames: (_) async => {480: 'Lantern Coast'},
        loadAvatars: (_) async => const {},
        loadAccount: () async =>
            const SteamAccount(id: _me, name: 'Me', avatar: ''),
        openChat: (_) async => null,
        loadNotices: () async => const [],
        changeState: (state) async => state,
        signIn: (me) async => me,
        groupChats: SteamGroups(steam),
        loadProfiles: (ids) async =>
            {for (final id in ids) id: (name: 'Stranger', avatar: '')},
      );

  testWidgets('group chats show who wrote', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    answers['ChatRoom.GetMyChatRoomGroups'] = {
      1: [
        {
          1: {
            1: 5,
            3: {1: 6, 3: 100},
          },
          2: {
            1: 5,
            2: 'Boat club',
            3: 12,
            6: {1: 6, 2: 'Harbour', 5: 200},
          },
        },
      ],
    };
    answers['ChatRoom.GetMessageHistory'] = {
      1: [
        {1: _account(_me), 2: 200, 3: 'mine'},
        {1: _account(_mira), 2: 150, 3: 'ahoy'},
        {1: _account(_juno), 2: 160, 3: 'hi there'},
        {1: _account(_juno), 2: 170, 3: 'deleted', 6: 1},
      ],
    };
    final friends = model(() async => people(friends: const [
          SteamPerson(id: _mira, name: 'Mira', nickname: 'Captain', state: 1),
        ]));
    friends.watch(shown: true, connected: true);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FriendsView(
          model: friends,
          connected: true,
          steamSource: 'existing',
          onStores: () {},
          activity: (_) => const SizedBox(),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(friends.isUnread('room:5:6'), isTrue);
    await tester.tap(find.text('Harbour'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Captain'), findsWidgets);
    expect(find.text('Stranger'), findsOneWidget);
    expect(find.textContaining('deleted', findRichText: true), findsNothing);
    expect(friends.lines!.map((line) => line.text), ['ahoy', 'hi there', 'mine']);
    expect(friends.isUnread('room:5:6'), isFalse);
    expect(await friends.send('room:5:6', '[b] hello'), isTrue);
    final sent = asked.lastWhere((call) => call.$1 == 'ChatRoom.SendChatMessage');
    expect(sent.$2, {1: 5, 2: 6, 3: r'\[b] hello', 4: 1});
    await tester.pumpWidget(const SizedBox());
    friends.dispose();
  });

  testWidgets('removing asks first, and nicknames go to Steam', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final told = <String>[];
    steamApps = SteamApps((command) async {
      told.add(command);
      return {'ok': true};
    });
    addTearDown(() => steamApps = SteamApps((_) async => null));
    final friends = model(() async => people(friends: const [
          SteamPerson(id: _mira, name: 'Mira', state: 1),
        ]));
    friends.watch(shown: true, connected: true);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FriendsView(
          model: friends,
          connected: true,
          steamSource: 'existing',
          onStores: () {},
          activity: (_) => const SizedBox(),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    Future<void> pick(String item) async {
      await tester.tap(find.text('Mira'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    await pick('Remove friend');
    expect(find.text('Remove Mira?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await pick('Change nickname');
    await tester.enterText(find.byType(TextField).last, 'Captain');
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(seconds: 2));
    expect(told, ['nickname $_mira Q2FwdGFpbg==']);
    await tester.pumpWidget(const SizedBox());
    friends.dispose();
  });

  testWidgets('tells once who came online', (tester) async {
    final told = <String>[];
    void listen() {
      for (final item in notifications.items) {
        told.add('${item.title}: ${item.body}');
      }
    }

    var now = people(friends: const [
      SteamPerson(id: _mira, name: 'Mira', state: 1),
      SteamPerson(id: _juno, name: 'Juno'),
    ]);
    final friends = model(() async => now);
    friends.watch(
        shown: false, connected: true, notify: true, friendNotices: true);
    notifications.addListener(listen);
    addTearDown(() => notifications.removeListener(listen));
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();
    expect(told, isEmpty);
    now = people(friends: const [
      SteamPerson(id: _mira, name: 'Mira', state: 1, app: 480),
      SteamPerson(id: _juno, name: 'Juno', state: 1),
    ]);
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();
    await tester.pump(const Duration(minutes: 1));
    await tester.pump();
    expect(told.toSet(), {
      'Friends online: Juno came online.',
      'Mira: Playing Lantern Coast.',
    });
    friends.dispose();
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('the wishlist button follows Steam', (tester) async {
    final list = Wishlist(
      load: (_) async => [1],
      set: (appid, on) async => asked.add(('$appid $on', const {})),
      account: () async => const SteamAccount(id: _me, name: 'Me', avatar: ''),
      order: const _SteamOrder(),
    );
    expect(list.contains(1), isNull);
    await list.load();
    await list.put(2, true);
    await list.put(1, false);
    expect((list.contains(1), list.contains(2)), (false, true));
    expect([for (final (what, _) in asked) what], ['2 true', '1 false']);
  });

  test('news are read once and sorted', () async {
    var loads = 0;
    Future<String> get(String url) async {
      loads++;
      final appid = Uri.parse(url).queryParameters['appid'];
      return '{"appnews":{"newsitems":[{"title":"News $appid",'
          '"url":"https://example.com/$appid","date":${100 + loads},'
          '"contents":"hello"}]}}';
    }

    final first = await steamNews([1, 2], get: get);
    expect([for (final item in first) item.title], ['News 2', 'News 1']);
    await steamNews([1, 2], get: get);
    expect(loads, 2);
  });

  testWidgets('news are only asked for once they are opened', (tester) async {
    var asked = 0;
    var open = false;
    Widget strip(List<Game> games) => MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => NewsStrip(
                games: games,
                open: open,
                onOpen: (next) => setState(() => open = next),
                load: (appids) async {
                  asked++;
                  return [
                    for (final appid in appids)
                      (
                        appid: appid,
                        title: 'News $appid',
                        url: 'https://example.com',
                        date: 1,
                        image: '',
                      ),
                  ];
                },
              ),
            ),
          ),
        );
    await tester.pumpWidget(strip(const []));
    expect(find.text('What\'s new'), findsNothing);
    await tester.pumpWidget(strip([
      Game(
        id: 1,
        name: 'One',
        store: 'Steam',
        installed: true,
        favorite: false,
        art: GameArt(),
        description: '',
        genres: const [],
        steamAppId: 5,
        lastPlayedAt: 9,
      ),
    ]));
    await tester.pumpAndSettle();
    expect((asked, find.text('News 5').evaluate().length), (0, 0));
    for (final shown in [1, 0, 1]) {
      await tester.tap(find.text('What\'s new'));
      await tester.pumpAndSettle();
      expect((asked, find.text('News 5').evaluate().length), (1, shown));
    }
  });
}
