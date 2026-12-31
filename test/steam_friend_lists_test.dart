import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/friends.dart';
import 'package:tintcade/game_detail/workshop_dialog.dart';
import 'package:tintcade/pages/dialogs/add_friend_dialog.dart';
import 'package:tintcade/pages/dialogs/friend_lists_dialog.dart';
import 'package:tintcade/pages/dialogs/review_award_dialog.dart';
import 'package:tintcade/pages/wish_button.dart';
import 'package:tintcade/steam.dart';

const _me = '76561198000000001';
const _juno = '76561198000000002';
const _wren = '76561198000000003';
int _account(String id) => int.parse(steamAccountIdFromId64(id)!);

void main() {
  final asked = <(String, Map<int, Object>)>[];
  final answers = <String, Map<int, Object>>{};
  final changes = <List<String>>[];
  Future<ProtoFields> steam(String method, Map<int, Object> fields) async {
    asked.add((method, fields));
    return protoDecode(protoEncode(answers[method] ?? const {}));
  }

  Map<int, Object> sent(String method) =>
      asked.lastWhere((call) => call.$1 == method).$2;
  Future<void> change(List<String> words) async => changes.add(words);
  final lists = SteamFriendLists(steam, change, Duration.zero);

  setUp(() {
    asked.clear();
    answers.clear();
    changes.clear();
  });

  Future<void> show(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
    await tester.pumpAndSettle();
  }

  group('favourites', () {
    setUp(() => answers['FriendsList.GetFavorites'] = {
          1: [
            {1: _account(_juno)},
            {2: 77},
            {3: 88},
          ],
        });

    test('are only the friends among them', () async {
      expect(await lists.favorites(), {_juno});
    });

    test('keep groups and chats when a friend is added', () async {
      await lists.setFavorite(_wren, true);
      expect(asked.last.$1, 'FriendsList.SetFavorites');
      expect(asked.last.$2[1], [
        {1: _account(_juno)},
        {2: 77},
        {3: 88},
        {1: _account(_wren)},
      ]);
      await lists.setFavorite(_juno, false);
      expect(asked.last.$2[1], [
        {2: 77},
        {3: 88},
      ]);
    });
  });

  test('a new category gets its friend once Steam numbered it', () async {
    var reads = 0;
    final slow = SteamFriendLists(
      (method, fields) async {
        reads++;
        return protoDecode(protoEncode({
          1: [
            {1: 4, 2: 'Raids', 3: _account(_juno)},
            if (reads > 2) {1: 5, 2: 'Raids'},
          ],
        }));
      },
      change,
      Duration.zero,
    );
    expect((await slow.groups()).single.members, {_juno});
    reads = 0;
    await slow.create('Raids', member: _wren);
    expect(changes, [
      ['group-new', 'Raids'],
      ['group-member', '5', _wren, '1'],
    ]);
  });

  group('quick invites', () {
    test('the address leads back to who sent it', () {
      final url = steamQuickInviteUrl(_me, 'ABCDEFGH');
      expect(url, startsWith('https://s.team/p/'));
      expect(url, endsWith('/ABCDEFGH'));
      expect(parseSteamQuickInvite('Add me: $url'),
          (user: _me, token: 'ABCDEFGH'));
      expect(parseSteamQuickInvite('https://s.team/p/aeiou/ABC'), isNull);
      expect(parseSteamQuickInvite('Juno'), isNull);
    });

    test('only those that work are listed', () async {
      answers['UserAccount.GetFriendInviteTokens'] = {
        1: [
          {1: 'OLD', 5: false},
          {1: 'GOOD', 5: true},
        ],
      };
      final invites = await SteamQuickInvites(steam).list();
      expect([for (final invite in invites) invite.token], ['GOOD']);
    });

    testWidgets('one is revoked, and one that was given is asked about first',
        (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform, (_) async => null);
      answers['UserAccount.GetFriendInviteTokens'] = {
        1: [
          {1: 'GOOD', 5: true},
        ],
      };
      answers['UserAccount.ViewFriendInviteToken'] = {1: true};
      await show(
        tester,
        AddFriendDialog(
          ownId: _me,
          invites: SteamQuickInvites(steam),
          profiles: (_) async => {_juno: (name: 'Juno', avatar: '')},
        ),
      );
      await tester.tap(find.text('Revoke'));
      await tester.pumpAndSettle();
      expect(sent('UserAccount.RevokeFriendInviteToken'), {1: 'GOOD'});
      expect(find.text('Revoke'), findsNothing);

      await tester.enterText(
          find.byType(EditableText), steamQuickInviteUrl(_juno, 'THEIRS'));
      await tester.pump();
      await tester.tap(find.text('Find'));
      await tester.pumpAndSettle();
      expect(find.text('Add Juno as a friend?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(asked.map((call) => call.$1),
          isNot(contains('UserAccount.RedeemFriendInviteToken')));
    });
  });

  test('a group chat is made with its friends', () async {
    answers['ChatRoom.CreateChatRoomGroup'] = {
      1: 900,
      2: {4: 901},
    };
    expect(await SteamGroups(steam).create('Boats', [_juno]), 'room:900:901');
    expect(asked.single.$2[3], 'Boats');
    expect((asked.single.$2[4]! as List).length, 1);
  });

  testWidgets('friends are chosen for a new group chat', (tester) async {
    final model = FriendsModel(
      loadPeople: () async => (
        me: 1,
        friends: const [SteamPerson(id: _juno, name: 'Juno')],
        requests: const <SteamPerson>[],
        sent: const <SteamPerson>[],
        blocked: const <SteamPerson>[],
        recent: const <SteamPerson>[],
      ),
      loadSocial: () async => null,
      loadNames: (_) async => const {},
      loadAvatars: (_) async => const {},
      loadAccount: () async => null,
      openChat: (_) async => null,
      loadNotices: () async => const [],
      signIn: (me) async => me,
      groupChats: SteamGroups(steam),
      lists: lists,
    );
    await model.refresh(people: true);
    addTearDown(model.dispose);
    model.watch(shown: true, connected: true);
    await tester.pump();
    await show(tester, GroupChatDialog(model: model));
    expect(find.text('Juno'), findsOneWidget);
    await tester.tap(find.text('Juno'));
    await tester.enterText(find.byType(EditableText).first, 'Boats');
    await tester.pump();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    final made = asked.firstWhere(
        (call) => call.$1 == 'ChatRoom.CreateChatRoomGroup');
    expect(made.$2[3], 'Boats');
    expect((made.$2[4]! as List).length, 1);
    await tester.pump(const Duration(seconds: 2));
    model.watch(shown: false, connected: false);
  });

  group('awards', () {
    setUp(() {
      answers['LoyaltyRewards.GetReactionConfig'] = {
        3: [
          {1: 24, 2: 500, 4: 1, 6: true, 7: 'Winner', 8: 'Well done'},
          {1: 3, 2: 300, 4: 1, 7: 'Gone'},
          {1: 30, 2: 500, 4: 3, 6: true, 7: 'Profiles only'},
        ],
      };
      answers['LoyaltyRewards.GetSummary'] = {
        1: {1: 1200},
      };
    });
    final dialog = ReviewAwardDialog(
      review: '4711',
      call: steam,
      account: () async => const SteamAccount(id: _me, name: 'Me', avatar: ''),
    );

    testWidgets('are only given after asking with the price', (tester) async {
      await show(tester, dialog);
      expect(find.text('Gone'), findsNothing);
      expect(find.text('Profiles only'), findsNothing);
      await tester.tap(find.text('Winner'));
      await tester.pumpAndSettle();
      expect(find.textContaining('This costs 500 of your 1,200'),
          findsOneWidget);
      expect(asked.map((call) => call.$1),
          isNot(contains('LoyaltyRewards.AddReaction')));
      await tester.tap(find.text('Give for 500 points'));
      await tester.pumpAndSettle();
      expect(sent('LoyaltyRewards.AddReaction'), {1: 1, 2: 4711, 3: 24});
    });

    testWidgets('are not given without the points', (tester) async {
      answers['LoyaltyRewards.GetSummary'] = {
        1: {1: 20},
      };
      await show(tester, dialog);
      await tester.tap(find.text('Winner'));
      await tester.pumpAndSettle();
      expect(find.text('Give Winner?'), findsNothing);
    });
  });

  group('Workshop', () {
    setUp(() {
      answers['PublishedFile.QueryFiles'] = {
        1: 1,
        2: [
          {1: 1, 2: 600, 16: 'Harbour pack', 34: 2, 49: 2},
        ],
      };
      answers['PublishedFile.GetDetails'] = {
        1: [
          {
            1: 1,
            2: 501,
            16: 'Better boats',
            53: [
              {1: 501},
              {1: 700, 3: 2},
            ],
            55: {2: 40},
          },
        ],
      };
      answers['PublishedFile.GetUserVoteSummary'] = {
        1: [
          {1: 501, 2: true},
        ],
      };
    });

    test('votes and favourites come with the items', () async {
      final item = (await SteamWorkshop(steam).items(42, user: _me)).items;
      expect((item.single.parts, item.single.vote), (2, null));
      final part =
          (await SteamWorkshop(steam).parts(42, item.single)).single;
      expect((part.vote, part.likes, part.parts), (true, 40, null));
      final details = asked.lastWhere(
          (call) => call.$1 == 'PublishedFile.GetDetails');
      // The collection within the collection is left out.
      expect((details.$2[1]! as List).length, 1);
    });

    testWidgets('all of a collection is subscribed to after asking',
        (tester) async {
      await show(
        tester,
        WorkshopDialog(
          appid: 42,
          title: 'Lantern Coast',
          workshop: SteamWorkshop(steam),
          account: () async =>
              const SteamAccount(id: _me, name: 'Me', avatar: ''),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Better boats'), findsOneWidget);
      await tester.tap(find.text('Subscribe to all'));
      await tester.pumpAndSettle();
      expect(find.textContaining('the 2 items'), findsOneWidget);
      await tester.tap(find.text('Subscribe to all').last);
      await tester.pumpAndSettle();
      expect(
        sent('PublishedFile.SetSubscriptionListFromCollection'),
        {1: 42, 2: 1, 3: 600, 4: true},
      );
    });
  });

  test('the wishlist keeps the order given here', () async {
    final folder = Directory.systemTemp.createTempSync('wish');
    addTearDown(() => folder.deleteSync(recursive: true));
    final order = WishOrder(() => File('${folder.path}/order.json'));
    var steamHas = [1, 2, 3];
    Wishlist open() => Wishlist(
          load: (_) async => steamHas,
          account: () async =>
              const SteamAccount(id: _me, name: 'Me', avatar: ''),
          order: order,
        );
    final first = open();
    expect(await first.load(), [1, 2, 3]);
    // The third is not sold here, so the page did not show it.
    await first.arrange([2, 1]);
    expect(first.contains(3), isTrue);
    steamHas = [1, 2, 3, 9];
    expect(await open().load(), [3, 9, 2, 1]);
    await first.arrange(null);
    expect(await first.load(), [1, 2, 3, 9]);
  });
}
