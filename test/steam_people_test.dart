import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/profile_sidebar/parts.dart';
import 'package:tintcade/steam.dart';

String id(int account) => '${76561197960265728 + account}';

void main() {
  test('people come from what the running Steam says', () {
    final people = parseSteamPeople(jsonEncode({
      'friends': [
        {'id': id(1), 'name': 'Mira', 'state': 1, 'level': 7, 'app': 480,
          'lobby': '109', 'nickname': 'Boss'},
        {'id': id(2), 'name': 'Juno', 'state': 0, 'level': 0},
        {'id': id(3), 'name': 'Ines', 'state': 3, 'app': 0},
        {'id': 'not an id', 'name': 'Nobody'},
      ],
      'requests': [
        {'id': id(4), 'name': 'Wren'},
      ],
      'sent': [
        {'id': id(5)},
      ],
      'recent': [
        {'id': id(6), 'name': 'Quill', 'app': 480, 'time': 100},
        {'id': id(7), 'name': 'Marlow', 'app': 480, 'time': 200},
        {'id': id(7), 'name': 'Marlow', 'app': 480, 'time': 200},
        {'id': id(1), 'name': 'Mira', 'app': 480, 'time': 300},
      ],
    }));
    const games = {480: 'Lantern Coast'};
    expect(
      [for (final friend in people.friends) steamPersonStatus(friend, games)],
      ['Playing Lantern Coast', 'Offline', 'Playing a game that is not on Steam'],
    );
    expect(people.friends.first.lobby, '109');
    expect(people.friends.first.nickname, 'Boss');
    expect(people.requests.single.name, 'Wren');
    expect(people.sent.single.name, 'Steam user');
    // Newest first, once each, and without friends.
    expect([for (final met in people.recent) met.name], ['Marlow', 'Quill']);
    expect(people.recent.first.playing, isFalse);
  });

  test('broken answers do not count as people', () {
    final people = parseSteamPeople('{"friends": 3}');
    expect(people.friends, isEmpty);
    expect(people.requests, isEmpty);
  });

  test('every request is new only once', () async {
    SteamPeople requests(List<int> from) => parseSteamPeople(jsonEncode({
          'requests': [
            for (final account in from) {'id': id(account), 'name': '$account'},
          ],
        }));
    Future<List<String>> fresh(List<int> from) async => [
          for (final person in await newSteamRequests(requests(from)))
            person.name,
        ];
    addTearDown(() async {
      if (await steamRequestsFile().exists()) await steamRequestsFile().delete();
    });
    expect(await fresh([1, 2]), ['1', '2']);
    expect(await fresh([1, 2]), isEmpty);
    expect(await fresh([2, 3]), ['3']);
    // Taken back and sent again.
    expect(await fresh([]), isEmpty);
    expect(await fresh([3]), ['3']);
  });

  testWidgets('a person can be clicked', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProfileFriendRow(
          name: 'Wren',
          status: 'Wants to be your friend',
          onTap: () => taps++,
        ),
      ),
    ));
    await tester.tap(find.text('Wren'));
    expect(taps, 1);
    expect(find.text('Wants to be your friend'), findsOneWidget);
  });
}
