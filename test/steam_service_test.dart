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
}
