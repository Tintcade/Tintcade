import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/couch_mode/friends_page.dart';
import 'package:tintcade/couch_mode/keyboard.dart';
import 'package:tintcade/couch_mode/pad.dart';
import 'package:tintcade/couch_mode/scale.dart';
import 'package:tintcade/friends.dart';
import 'package:tintcade/pages/friends.dart';
import 'package:tintcade/pages/reader.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/steam_deck.dart';
import 'package:tintcade/widgets.dart';

const _me = '76561190000000001';
const _mira = '76561190000000002';
const _juno = '76561190000000003';
const _wren = '76561190000000004';
const _quill = '76561190000000005';

class _FakeChat implements SteamChat {
  final lines = <String, List<SteamChatLine>>{
    _mira: [
      (text: 'hello', mine: true, time: 100),
      (text: r'see https://example.com/a. \[b]', mine: false, time: 160),
    ],
  };
  var sessionList = <SteamChatSession>[
    (friend: _mira, last: 160, unread: false),
  ];
  final read_ = <String>[];
  final sent = <String>[];
  bool fail = false;

  @override
  Future<bool> get extended async => true;

  @override
  Future<List<SteamChatLine>> history(String friend, {int count = 50}) async =>
      List.of(lines[friend] ?? const []);

  @override
  Future<void> send(String friend, String text) async {
    if (fail) throw StateError('no');
    sent.add(text);
    (lines[friend] ??= []).add((text: text, mine: true, time: 200));
  }

  @override
  Future<List<SteamChatSession>> sessions(int since) async =>
      [for (final session in sessionList) if (session.last > since) session];

  @override
  Future<void> read(String friend, int time) async =>
      read_.add('$friend $time');

  @override
  Future<SteamStickers> stickers() async =>
      (stickers: const <String>[], emoticons: const <String>[]);
}

const SteamPeople _people = (
  me: 1,
  friends: [
    SteamPerson(id: _mira, name: 'Mira', state: 1, app: 480, lobby: '12'),
    SteamPerson(id: _juno, name: 'Juno'),
  ],
  requests: [SteamPerson(id: _wren, name: 'Wren')],
  sent: [],
  blocked: [],
  recent: [SteamPerson(id: _quill, name: 'Quill', app: 480, met: 100)],
);

SteamNotice notice(int type, String id) => (
      id: id,
      type: type,
      title: 'Steam',
      body: 'Notice $id',
      icon: 'info',
      at: DateTime(2027),
    );

FriendsModel _model(
  _FakeChat chat, {
  SteamPeople? people = _people,
  int trades = 0,
  Future<int> Function(int state)? changeState,
  SteamServiceCall? groups,
  SteamServiceCall? lists,
  SteamSocialRun? change,
}) =>
    FriendsModel(
      loadPeople: () async => people,
      loadSocial: () async => null,
      loadNames: (_) async => {480: 'Lantern Coast'},
      loadAvatars: (_) async => const {},
      loadAccount: () async => const SteamAccount(id: _me, name: 'Me', avatar: ''),
      openChat: (_) async => chat,
      loadNotices: () async => [
        for (var i = 0; i < trades; i++) notice(steamTradeNotice, 'trade-$i'),
      ],
      changeState: changeState ?? (state) async => state,
      signIn: (me) async => me,
      groupChats: SteamGroups(groups ?? (_, _) async => protoDecode(protoEncode(const {}))),
      lists: SteamFriendLists(
        lists ?? (_, _) async => protoDecode(protoEncode(const {})),
        change ?? (_) async {},
        Duration.zero,
      ),
      loadProfiles: (ids) async =>
          {for (final id in ids) id: (name: 'Stranger', avatar: '')},
    );

Future<void> _show(
  WidgetTester tester,
  FriendsModel model, {
  bool connected = true,
}) async {
  tester.view.physicalSize = const Size(1280, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  model.watch(shown: true, connected: connected);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: FriendsView(
        model: model,
        connected: connected,
        steamSource: 'existing',
        onStores: () {},
        activity: (_) => const SizedBox(),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _done(WidgetTester tester, FriendsModel model) async {
  await tester.pumpWidget(const SizedBox());
  model.dispose();
}

Future<void> _rightClick(WidgetTester tester, Finder finder) async {
  await tester.tap(finder, buttons: kSecondaryButton);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => readerLinks.profile = (_) async => const {});

  testWidgets('favourites and categories have a place of their own',
      (tester) async {
    const mira = '76561198000000002';
    const juno = '76561198000000003';
    int account(String id) => int.parse(steamAccountIdFromId64(id)!);
    final asked = <(String, Map<int, Object>)>[];
    final changes = <List<String>>[];
    final model = _model(
      _FakeChat(),
      people: (
        me: 1,
        friends: const [
          SteamPerson(id: mira, name: 'Mira', state: 1, app: 480),
          SteamPerson(id: juno, name: 'Juno'),
        ],
        requests: const <SteamPerson>[],
        sent: const <SteamPerson>[],
        blocked: const <SteamPerson>[],
        recent: const <SteamPerson>[],
      ),
      lists: (method, fields) async {
        asked.add((method, fields));
        return protoDecode(protoEncode(switch (method) {
          'FriendsList.GetCategories' => {
              1: [
                // Named like a part of the list that is there anyway.
                {1: 7, 2: 'Playing', 3: account(juno)},
              ],
            },
          _ => const {},
        }));
      },
      change: (words) async => changes.add(words),
    );
    await _show(tester, model);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Playing · 1'), findsNWidgets(2));
    expect(find.text('Juno'), findsOneWidget);

    await _rightClick(tester, find.text('Mira'));
    await tester.tap(find.text('Add to favourites'));
    await tester.pumpAndSettle();
    expect(asked.last.$1, 'FriendsList.SetFavorites');
    expect(asked.last.$2[1], [
      {1: account(mira)},
    ]);
    expect(find.text('Favourites · 1'), findsOneWidget);
    expect(find.text('Playing · 1'), findsOneWidget);

    await _rightClick(tester, find.text('Mira'));
    await tester.tap(find.text('Categories'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Playing'));
    await tester.pumpAndSettle();
    expect(changes.single, ['group-member', '7', mira, '1']);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await _done(tester, model);
  });

  testWidgets('changes how friends see the user', (tester) async {
    final chosen = <int>[];
    final model = _model(_FakeChat(), changeState: (state) async {
      chosen.add(state);
      return state;
    });
    await _show(tester, model);
    await tester.tap(find.text('Online').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Do not disturb'));
    await tester.pumpAndSettle();
    expect(chosen, [2]);
    expect(model.ownState, 2);
    expect(find.text('Do not disturb'), findsOneWidget);
    await _done(tester, model);
  });

  testWidgets('lists friends in groups and opens a conversation',
      (tester) async {
    final chat = _FakeChat();
    final model = _model(chat);
    await _show(tester, model);

    expect(find.text('Friend requests · 1'), findsOneWidget);
    expect(find.text('Playing · 1'), findsOneWidget);
    expect(find.text('Playing Lantern Coast'), findsWidgets);
    // Folded until it is asked for.
    expect(find.text('Offline · 1'), findsOneWidget);
    expect(find.text('Juno'), findsNothing);
    await tester.tap(find.text('Offline · 1'));
    await tester.pump();
    expect(find.text('Juno'), findsOneWidget);

    await tester.tap(find.text('Mira').first);
    await tester.pump();
    await tester.pump();
    expect(find.text('hello'), findsOneWidget);
    expect(
      find.textContaining('see https://example.com/a. [b]', findRichText: true),
      findsOneWidget,
    );
    expect(chat.read_, ['$_mira 160']);

    await tester.enterText(find.byType(TextField).last, 'on my way');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump();
    expect(chat.sent, ['on my way']);
    expect(find.text('on my way'), findsOneWidget);
    await _done(tester, model);
  });

  testWidgets('a message that was not sent stays in the field', (tester) async {
    final chat = _FakeChat()..fail = true;
    final model = _model(chat);
    await _show(tester, model);
    model.open(_mira);
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'keep me');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump();
    expect(find.text('keep me'), findsOneWidget);
    expect(find.text('Steam is closed.'), findsOneWidget);
    await _done(tester, model);
  });

  testWidgets('a right click offers what fits the person', (tester) async {
    final model = _model(_FakeChat());
    await _show(tester, model);

    await _rightClick(tester, find.text('Mira').last);
    expect(find.text('Message'), findsOneWidget);
    expect(find.text('Join game'), findsOneWidget);
    expect(find.text('Add as friend'), findsNothing);
    await tester.tap(find.text('Message'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(model.chatWith, _mira);

    await _rightClick(tester, find.text('Wren'));
    expect(find.text('Accept request'), findsOneWidget);
    expect(find.text('Ignore request'), findsOneWidget);
    expect(find.text('Message'), findsNothing);
    await tester.tapAt(const Offset(1200, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Recently played with · 1'));
    await tester.pump();
    await _rightClick(tester, find.text('Quill'));
    expect(find.text('Add as friend'), findsOneWidget);
    await tester.tapAt(const Offset(1200, 10));
    await tester.pumpAndSettle();
    await _done(tester, model);
  });

  testWidgets('friends can be traded with, and new offers are shown',
      (tester) async {
    final model = _model(_FakeChat(), trades: 2);
    await _show(tester, model);
    expect(find.text('2 trade offers'), findsOneWidget);
    await tester.tap(find.text('Mira').first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Trade items in the browser'), findsOneWidget);
    // No game runs that Steam could invite to.
    expect(find.text('Invite to game'), findsNothing);
    model.dispose();
  });

  testWidgets('a new message is marked until it is read', (tester) async {
    final chat = _FakeChat();
    final model = _model(chat);
    await _show(tester, model);
    expect(model.hasUnread, isFalse);
    chat.sessionList = [(friend: _juno, last: 300, unread: true)];
    chat.lines[_juno] = [(text: 'you there?', mine: false, time: 300)];
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(model.isUnread(_juno), isTrue);
    model.open(_juno);
    await tester.pump();
    await tester.pump();
    expect(model.hasUnread, isFalse);
    expect(chat.read_, contains('$_juno 300'));
    await _done(tester, model);
  });

  testWidgets('says so when Steam is closed or not connected', (tester) async {
    final closed = _model(_FakeChat(), people: null);
    await _show(tester, closed);
    expect(find.text('Open Steam'), findsOneWidget);
    await _done(tester, closed);

    final apart = _model(_FakeChat());
    await _show(tester, apart, connected: false);
    expect(find.text('Open Stores'), findsOneWidget);
    await _done(tester, apart);
  });

  group('in couch mode', () {
    late BuildContext page;

    setUpAll(() => (FontLoader('Google Sans')
          ..addFont(rootBundle.load('assets/fonts/GoogleSans.ttf')))
        .load());

    setUp(() {
      couchMode.value = true;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
    });
    tearDown(() => couchMode.value = false);

    Future<void> press(WidgetTester tester, PadKey key) async {
      if (!steerPopup(page, key)) steer(key);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    String? label() => FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<Pressable>()
        ?.semanticLabel;

    Future<void> goTo(WidgetTester tester, String name) async {
      for (var i = 0; i < 12 && label() != name; i++) {
        await press(tester, PadKey.down);
      }
      expect(label(), name);
    }

    Future<void> open(WidgetTester tester, FriendsModel model) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      model.watch(shown: true, connected: true);
      final first = FocusNode();
      addTearDown(first.dispose);
      await tester.pumpWidget(MaterialApp(
        builder: (_, child) => TapToType(child: child!),
        home: Scaffold(
          body: Builder(builder: (context) {
            page = context;
            return FriendsPage(
              model: model,
              games: const [],
              onOpen: (_) {},
              first: first,
            );
          }),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 50));
      first.requestFocus();
      await tester.pump();
    }

    testWidgets('a friend is written to with a controller', (tester) async {
      final chat = _FakeChat()
        ..lines[_mira]!.add((
          text: '[lobbyinvite appid="480" lobbyid="12"][/lobbyinvite]',
          mine: false,
          time: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ));
      final model = _model(chat);
      await open(tester, model);
      await goTo(tester, 'Mira');
      await press(tester, PadKey.accept);
      expect(find.text('Join game'), findsOneWidget);
      expect(label(), 'Message');
      await press(tester, PadKey.accept);
      expect(find.byType(FriendChat), findsOneWidget);
      expect(model.chatWith, _mira);

      await press(tester, PadKey.accept);
      expect(find.byType(TouchKeyboard), findsOneWidget);
      await press(tester, PadKey.accept);
      await press(tester, PadKey.menu);
      expect(find.byType(TouchKeyboard), findsNothing);
      expect(chat.sent, hasLength(1));
      expect(chat.sent.single, isNotEmpty);

      bool onJoin() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<CssButton>()
              ?.label ==
          'Join';
      for (var i = 0; i < 4 && !onJoin(); i++) {
        await press(tester, PadKey.up);
      }
      expect(find.text('Join'), findsOneWidget);
      expect(onJoin(), isTrue);

      await press(tester, PadKey.back);
      expect(find.byType(FriendChat), findsNothing);
      expect(model.chatWith, isEmpty);
      expect(label(), 'Mira');
      await _done(tester, model);
    });

    testWidgets('every chat opens the keyboard', (tester) async {
      final model = _model(_FakeChat());
      await open(tester, model);
      await press(tester, PadKey.up);
      onSteamDeck = true;
      addTearDown(() => onSteamDeck = false);
      for (final id in [_mira, _juno, _mira]) {
        unawaited(showChat(page, model, id));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await press(tester, PadKey.accept);
        expect(find.byType(TouchKeyboard), findsOneWidget);
        await press(tester, PadKey.back);
        expect(find.byType(TouchKeyboard), findsNothing);
        final field = tester.getRect(find.byType(TextField));
        for (final at in [field.center, field.topLeft - const Offset(8, 6)]) {
          await tester.tapAt(at);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(find.byType(TouchKeyboard), findsOneWidget);
          await press(tester, PadKey.back);
          expect(find.byType(TouchKeyboard), findsNothing);
        }
        await press(tester, PadKey.back);
        expect(find.byType(FriendChat), findsNothing);
      }
      await _done(tester, model);
    });

    testWidgets('a request is answered with a controller', (tester) async {
      final model = _model(_FakeChat());
      await open(tester, model);
      await press(tester, PadKey.down);
      expect(label(), 'Wren');
      await press(tester, PadKey.accept);
      expect(label(), 'Accept request');
      await goTo(tester, 'Ignore request');
      await press(tester, PadKey.back);
      expect(model.requests, hasLength(1));
      await _done(tester, model);
    });

    testWidgets('the own status is changed with a controller', (tester) async {
      final states = <int>[];
      final model = _model(_FakeChat(), changeState: (state) async {
        states.add(state);
        return state;
      });
      await open(tester, model);
      await press(tester, PadKey.accept);
      expect(label(), 'Online');
      await goTo(tester, 'Invisible');
      await press(tester, PadKey.accept);
      expect(states, [7]);
      expect(find.text('Invisible'), findsOneWidget);
      await _done(tester, model);
    });
  });

  test('previews and days', () {
    expect(steamChatPreview('[sticker type="Rest Stop"][/sticker]'),
        'Sent a sticker');
    expect(steamChatPreview('hi [emoticon]steamhappy[/emoticon]'),
        'hi :steamhappy:');
    final now = DateTime(2026, 1, 1, 12);
    expect(chatDay(DateTime(2026, 1, 1), now), 'Today');
    expect(chatDay(DateTime(2025, 12, 31, 23), now), 'Yesterday');
    expect(chatDay(DateTime(2025, 12, 3), now), '3 December 2025');
  });
}
