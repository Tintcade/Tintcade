import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/friends.dart';
import 'package:tintcade/pages/friends.dart';
import 'package:tintcade/steam.dart';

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
  friends: [
    SteamPerson(id: _mira, name: 'Mira', state: 1, app: 480, lobby: '12'),
    SteamPerson(id: _juno, name: 'Juno'),
  ],
  requests: [SteamPerson(id: _wren, name: 'Wren')],
  sent: [],
  recent: [SteamPerson(id: _quill, name: 'Quill', app: 480, met: 100)],
);

FriendsModel _model(_FakeChat chat, {SteamPeople? people = _people}) =>
    FriendsModel(
      loadPeople: () async => people,
      loadSocial: () async => null,
      loadNames: (_) async => {480: 'Lantern Coast'},
      loadAvatars: (_) async => const {},
      loadAccount: () async => const SteamAccount(id: _me, name: 'Me', avatar: ''),
      openChat: (_) async => chat,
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
