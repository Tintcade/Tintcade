import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/platform.dart' show PlatformExceptionText;
import 'package:tintcade/steam.dart';

const me = '76561198000000001';
const friend = '76561198000000011';

void main() {
  late List<(String, Map<int, Object>)> asked;
  setUp(() => asked = []);

  /// Answers every method with the message given for it.
  SteamServiceCall steam(Map<String, List<int>> answers) =>
      (method, fields) async {
        asked.add((method, fields));
        return protoDecode(Uint8List.fromList(answers[method]!));
      };

  List<int> message(int field, List<int> body) =>
      [field << 3 | 2, body.length, ...body];

  test('messages are written and read the way Steam does', () {
    final bytes = protoEncode({1: const SteamId(me), 3: 300, 4: 'hé'});
    expect(bytes, [
      0x09, 0x01, 0x4c, 0x5e, 0x02, 0x01, 0x00, 0x10, 0x01, //
      0x18, 0xac, 0x02, 0x22, 0x03, 0x68, 0xc3, 0xa9,
    ]);
    final read = protoDecode(bytes);
    expect(read[1], [int.parse(me)]);
    expect(read[3], [300]);
    expect(read[4], [
      [0x68, 0xc3, 0xa9],
    ]);
    expect(() => protoDecode(Uint8List.fromList([0x0a, 9, 1])), throwsA(anything));
  });

  test('a comment is written on a profile', () async {
    final page = {
      'comments': [
        {'name': 'Ines', 'time': 100},
      ],
    };
    final fresh = {
      'comments': [
        {'name': 'Me', 'time': 200},
        {'name': 'Ines', 'time': 100},
      ],
    };
    final call = steam({'Community.PostCommentToThread': []});
    expect(
      await sendSteamComment(friend, ' +rep ',
          known: page, call: call, load: (_) async => fresh),
      fresh['comments'],
    );
    expect(asked.single.$1, 'Community.PostCommentToThread');
    final sent = protoDecode(protoEncode(asked.single.$2));
    expect(sent[1], [int.parse(friend)]);
    expect(sent[2], [10]);
    expect(sent[3], [-1]);
    expect(sent[4], [-1]);
    expect(String.fromCharCodes(sent[6]!.single as List<int>), '+rep');

    // The page is still the old one, or not to be had.
    for (final load in <Future<Map<String, dynamic>?> Function(String)>[
      (_) async => page,
      (_) async => throw Exception(),
    ]) {
      final shown =
          await sendSteamComment(friend, '+rep', known: page, call: call, load: load);
      expect(shown.map((comment) => comment['name']), ['You', 'Ines']);
      expect(shown.first['text'], '+rep');
      // Steam gave it no number, so there is nothing to delete it by.
      expect(shown.first['canDelete'], isFalse);
    }
    final numbered = await sendSteamComment(friend, '+rep',
        call: steam({
          'Community.PostCommentToThread': [0x09, 7, 0, 0, 0, 0, 0, 0, 0],
        }),
        load: (_) async => null);
    expect(numbered.single['gid'], '7');
    expect(numbered.single['canDelete'], isTrue);

    for (final (result, words) in [(15, 'let you'), (84, 'wait'), (2, 'did not take')]) {
      await expectLater(
        sendSteamComment(friend, 'x',
            call: (_, _) async => throw SteamServiceError(result),
            load: (_) async => fail('nothing was sent')),
        throwsA(isA<PlatformExceptionText>()
            .having((error) => error.message, 'message', contains(words))),
      );
    }
  });

  test('a comment is deleted by its number', () async {
    final page = {
      'comments': [
        {'gid': '846954921901323573', 'id': me},
        {'gid': '5', 'id': friend},
      ],
    };
    final left = await deleteSteamComment(friend, '846954921901323573',
        known: page, call: steam({'Community.DeleteCommentFromThread': []}));
    expect(left.map((comment) => comment['gid']), ['5']);
    final sent = protoDecode(protoEncode(asked.single.$2));
    expect(sent[1], [int.parse(friend)]);
    expect(sent[5], [846954921901323573]);
    await expectLater(
      deleteSteamComment(friend, '5',
          call: (_, _) async => throw SteamServiceError(15)),
      throwsA(isA<PlatformExceptionText>()),
    );

    // Their own ones, and everything on their own profile.
    final [mine, other] = page['comments']!;
    expect(steamCommentIsMine(mine, friend, me), isTrue);
    expect(steamCommentIsMine(other, friend, me), isFalse);
    expect(steamCommentIsMine(other, me, me), isTrue);
    expect(steamCommentIsMine(other, friend, ''), isFalse);
  });

  test('Steam says who may comment', () async {
    Future<String> ask(List<int> answer) => steamCommentRefusal(friend,
        call: steam({'Community.GetCommentThread': answer}));
    expect(await ask([0x78, 1]), isEmpty);
    expect(await ask([0x78, 0]), contains('cannot'));
    expect(
      await steamCommentRefusal(friend,
          call: (_, _) async => throw SteamServiceError(15)),
      contains('cannot'),
    );
    expect(
      await steamCommentRefusal(friend,
          call: (_, _) async =>
              throw PlatformExceptionText('Steam is not running.')),
      contains('running'),
    );
  });

  test('a request is accepted, or sent when there is none', () async {
    expect(
      await addSteamFriend(
        friend,
        call: steam({
          'Player.AddFriend': [0x08, 1, 0x10, 3, 0x18, 1],
        }),
      ),
      isTrue,
    );
    expect(asked.single.$1, 'Player.AddFriend');
    expect((asked.single.$2[1]! as SteamId).value, friend);
    expect(
      await addSteamFriend(
        friend,
        call: steam({
          'Player.AddFriend': [0x08, 1, 0x10, 4],
        }),
      ),
      isFalse,
    );
    await expectLater(
      addSteamFriend(
        friend,
        call: steam({
          'Player.AddFriend': [0x18, 25],
        }),
      ),
      throwsA(isA<PlatformExceptionText>()),
    );
  });

  test('ignoring a request only takes that one away', () async {
    await ignoreSteamRequest(
      friend,
      call: steam({
        'Player.RemoveFriend': [0x08, 1],
      }),
    );
    expect(asked.single.$1, 'Player.RemoveFriend');
    expect((asked.single.$2[1]! as SteamId).value, friend);
  });

  test('conversations come oldest first and know who wrote', () async {
    final mine = protoEncode({1: 39734273, 2: 20, 3: 'later'});
    final theirs = protoEncode({
      1: int.parse(steamAccountIdFromId64(friend)!),
      2: 10,
      3: '[sticker type="Rest Stop" limit="0"][/sticker]',
    });
    final chat = ServiceChat(
      me,
      call: steam({
        'FriendMessages.GetRecentMessages': [
          ...message(1, mine),
          ...message(1, theirs),
        ],
        'FriendMessages.SendMessage': [],
        'FriendMessages.GetActiveMessageSessions': message(1, [
          ...protoEncode({
            1: int.parse(steamAccountIdFromId64(friend)!),
            2: 30,
            4: 2,
          }),
        ]),
      }),
    );
    final lines = await chat.history(friend);
    expect([for (final line in lines) (line.mine, line.time)], [
      (false, 10),
      (true, 20),
    ]);
    expect(steamChatContent(lines.first.text).sticker, 'Rest Stop');
    expect(await chat.sessions(5), [(friend: friend, last: 30, unread: true)]);

    asked.clear();
    await chat.send(friend, r'/sticker Rest Stop');
    await chat.send(friend, r'a [b] \ c');
    expect([for (final call in asked) call.$2[3]], [
      '/sticker Rest Stop',
      r'a \[b] \\ c',
    ]);
  });

  test('stickers are told apart from other items', () async {
    List<int> item(String name, String kind) => message(2, [
          ...protoEncode({14: name}),
          // Field 26 needs two bytes for its key.
          0xd2, 0x01, kind.length + 2, 0x1a, kind.length, ...kind.codeUnits,
        ]);
    final owned = await ServiceChat(
      me,
      call: steam({
        'Player.GetEmoticonList': [
          ...message(1, protoEncode({1: ':old:', 3: 5})),
          ...message(1, protoEncode({1: ':new:', 3: 9})),
        ],
        'Econ.GetInventoryItemsWithDescriptions': [
          ...item('Rest Stop', 'item_class_11'),
          ...item('A card', 'item_class_2'),
          ...item('Rest Stop', 'item_class_11'),
        ],
      }),
    ).stickers();
    expect(owned.stickers, ['Rest Stop']);
    expect(owned.emoticons, ['new', 'old']);
  });

  test('the wallet comes with its currency', () async {
    final wallet = await steamServiceWallet(
      call: steam({
        'UserAccount.GetClientWalletDetails':
            protoEncode({3: 'TR', 14: r'$1.23'}),
      }),
    );
    expect((wallet.balance, wallet.country), (r'$1.23', 'TR'));
  });

  test('a message can hold another one', () {
    expect(protoEncode({2: {1: 5, 3: 'a'}}), [0x12, 5, 8, 5, 0x1a, 1, 0x61]);
  });

  group('the shop', () {
    const people = [
      SteamPerson(id: friend, name: 'Juno'),
      SteamPerson(id: '76561198000000012', name: 'Mira', nickname: 'mi'),
      SteamPerson(id: '76561198000000013', name: 'Ada'),
      SteamPerson(id: '76561198000000014', name: 'Unknown to Steam'),
    ];
    int account(String id) => int.parse(steamAccountIdFromId64(id)!);

    test('friends who wish for a gift come first, owners last', () async {
      final friends = await steamGiftFriends(
        42,
        people,
        call: steam({
          'Checkout.GetFriendOwnershipForGifting': protoEncode({
            1: {
              1: {1: 42},
            },
          }),
        }),
      );
      expect(friends, isEmpty);
      expect(asked.single.$2, {
        1: {1: 42},
      });

      List<int> owner(SteamPerson person, {int owns = 0, int wishes = 0}) =>
          message(2, protoEncode({1: account(person.id), 2: owns, 3: wishes}));
      final sorted = await steamGiftFriends(
        42,
        people,
        call: steam({
          'Checkout.GetFriendOwnershipForGifting': message(1, [
            ...owner(people[2], owns: 1),
            ...owner(people[0]),
            ...owner(people[1], wishes: 1),
          ]),
        }),
      );
      expect(sorted.map((f) => f.name), ['mi', 'Juno', 'Ada']);
      expect(sorted.last.owns, isTrue);
    });

    test('a gift goes into the cart for that friend', () async {
      await addSteamGift(
        package: 7,
        friend: (id: friend, name: 'Juno', owns: false, wishes: false),
        country: 'TR',
        message: 'Enjoy',
        call: steam({'AccountCart.AddItemsToCart': []}),
      );
      expect(asked.single.$1, 'AccountCart.AddItemsToCart');
      expect(asked.single.$2, {
        1: 'TR',
        2: {
          1: 7,
          10: {
            1: account(friend),
            2: {1: 'Juno', 2: 'Enjoy'},
          },
          11: {1: 1},
        },
      });
    });

    test('only trade offers that were not read count', () async {
      final notices = await steamNotices(
        call: steam({
          'SteamNotification.GetSteamNotifications': [
            ...message(1, protoEncode({1: 1, 3: 9})),
            ...message(1, protoEncode({1: 2, 3: 9, 7: 1})),
            ...message(1, protoEncode({1: 3, 3: 8})),
          ],
        }),
      );
      expect(notices.where((one) => one.type == steamTradeNotice), hasLength(1));
      expect(steamTradeUrl(friend), endsWith('?partner=${account(friend)}'));
    });

    Future<SteamAccount?> user() async =>
        const SteamAccount(id: me, name: 'Me', avatar: '');

    test('a review keeps its settings when the text changes', () async {
      final own = await steamOwnReview(
        42,
        'TR',
        account: user,
        call: steam({
          'UserReviews.GetIndividualRecommendations': message(
            1,
            protoEncode({1: 99, 4: 'Good', 10: 'turkish', 12: 1, 13: 1, 34: 1}),
          ),
        }),
      );
      expect((own.allowed, own.review!.text, own.review!.recommended),
          (true, 'Good', true));
      await updateSteamReview(
        own.review!,
        text: 'Bad',
        recommended: false,
        call: steam({'UserReviews.Update': []}),
      );
      expect(asked.last.$2, {
        1: 99, 2: 'Bad', 3: 0, 4: 1, 5: 'turkish', 6: 0, 7: 0, 8: 1, //
      });
    });

    test('a review can be for friends only and without comments', () async {
      final own = await steamOwnReview(
        42,
        'TR',
        account: user,
        call: steam({
          'UserReviews.GetIndividualRecommendations': message(
            1,
            protoEncode({1: 99, 4: 'Good', 10: 'turkish', 12: 1, 13: 1}),
          ),
        }),
      );
      final review = own.review!;
      expect((review.public, review.comments, review.gotFree),
          (true, true, false));
      await updateSteamReview(
        review,
        text: 'Good',
        recommended: true,
        public: false,
        comments: false,
        gotFree: true,
        call: steam({'UserReviews.Update': []}),
      );
      expect(asked.last.$2, {
        1: 99, 2: 'Good', 3: 1, 4: 0, 5: 'turkish', 6: 0, 7: 1, 8: 1, //
      });
      final verdicts = await steamFriendVerdicts(
        42,
        call: steam({
          'UserReviews.GetFriendsRecommendedApp': [8, 11, 8, 12, 24, 13],
        }),
      );
      expect((verdicts.yes.join(' '), verdicts.no.join(' ')), ('11 12', '13'));
    });

    test('a gift in the cart is changed and keeps the rest', () async {
      final at = DateTime(2026, 12, 24, 12);
      List<int> line(int friend, String text) => protoEncode({
            1: {
              1: 5,
              3: 7,
              12: {
                1: friend,
                2: {1: 'Juno', 2: text, 4: 'Me'},
              },
              13: {1: 1, 2: 1},
            },
          });
      final cart = await steamCart(
        'TR',
        call: steam({'AccountCart.GetCart': message(1, line(11, 'Hi'))}),
      );
      final gift = cart.items.single.gift!;
      expect((gift.account, gift.name, gift.message, gift.sendAt),
          ('11', 'Juno', 'Hi', null));
      final changed = await changeSteamGift(
        item: cart.items.single,
        friend: (id: friend, name: 'Mira', owns: false, wishes: false),
        country: 'TR',
        message: 'Enjoy',
        sendAt: at,
        call: steam({'AccountCart.ModifyLineItem': message(1, line(12, 'Enjoy'))}),
      );
      expect(changed.items.single.gift!.message, 'Enjoy');
      expect(asked.last.$2, {
        1: 5,
        2: 'TR',
        10: {
          1: account(friend),
          2: {1: 'Mira', 2: 'Enjoy', 4: 'Me'},
          3: at.millisecondsSinceEpoch ~/ 1000,
        },
        11: {1: 1, 2: 1},
      });
    });

    test('without a review Steam says whether one can be written', () async {
      for (final (eligible, allowed) in [(1, true), (10, false)]) {
        final own = await steamOwnReview(
          42,
          'TR',
          account: user,
          call: (method, fields) async =>
              method == 'UserReviews.CheckCanUserWriteReview'
                  ? protoDecode(protoEncode({1: eligible}))
                  : throw SteamServiceError(42),
        );
        expect((own.review, own.allowed), (null, allowed));
      }
      await expectLater(
        steamOwnReview(42, 'TR',
            account: user, call: (_, _) async => throw SteamServiceError(2)),
        throwsA(isA<SteamServiceError>()),
      );
    });
  });
}
