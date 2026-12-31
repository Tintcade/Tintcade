import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/friends.dart';
import 'package:tintcade/pages/dialogs/activity_dialog.dart';
import 'package:tintcade/pages/dialogs/awards_dialog.dart';
import 'package:tintcade/pages/dialogs/cards_dialog.dart';
import 'package:tintcade/pages/dialogs/family_dialog.dart';
import 'package:tintcade/pages/dialogs/points_dialog.dart';
import 'package:tintcade/pages/dialogs/profile_look_dialog.dart';
import 'package:tintcade/pages/friends_of_game.dart';
import 'package:tintcade/pages/other_computers.dart';
import 'package:tintcade/pages/playtest_card.dart';
import 'package:tintcade/pages/steam_offline.dart';
import 'package:tintcade/pages/store_calendar.dart';
import 'package:tintcade/css.dart';
import 'package:tintcade/platform.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/storefront.dart';
import 'package:tintcade/widgets.dart';

const _me = '76561198000000001';
const _mira = '76561198000000002';
const _juno = '76561198000000003';

typedef _Asked = List<(String, Map<int, Object>)>;

SteamServiceCall _steam(
  Map<String, Map<int, Object>> answers, [
  _Asked? asked,
]) =>
    (method, fields) async {
      asked?.add((method, fields));
      return protoDecode(protoEncode(answers[method] ?? const {}));
    };

FriendsModel _model() => FriendsModel(
      loadPeople: () async => null,
      loadAccount: () async => null,
      loadNotices: () async => const [],
      loadProfiles: (ids) async => {
        for (final id in ids)
          id: (name: id == _mira ? 'Mira' : 'Juno', avatar: ''),
      },
    );

Future<void> _show(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: Scaffold(body: child),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Finder _labelled(String label) => find.byWidgetPredicate(
      (widget) => widget is Pressable && widget.semanticLabel == label,
    );

void main() {
  test('friends of a game are grouped, who played most first', () async {
    final asked = <(String, Map<int, Object>)>[];
    final friends = await steamFriendsOfGame(
      42,
      call: _steam({
        'Player.GetFriendsGameplayInfo': {
          2: [
            {1: SteamId(_mira)},
          ],
          3: [
            {1: SteamId(_juno), 2: 5, 3: 900},
            {1: SteamId(_mira), 2: 60, 3: 100},
          ],
          6: [
            {1: SteamId(_juno)},
          ],
        },
      }, asked),
    );
    expect(asked.single.$2, {1: 42});
    expect(friends.playing.single.id, _mira);
    expect([for (final one in friends.recent) one.id], [_mira, _juno]);
    expect(friends.recent.last.total, 900);
    expect(friends.own, isEmpty);
    expect(friends.wish.single.id, _juno);
  });

  test('achievements are compared by their key', () async {
    SteamServiceCall steam({bool any = true}) => (method, fields) async =>
        protoDecode(protoEncode(switch (method) {
          'Player.GetGameAchievements' => any
              ? {
                  1: [
                    {1: 'A', 2: 'First', 3: 'Do it', 4: 'a.jpg', 8: 1},
                    {1: 'B', 2: 'Second', 6: true, 8: 2},
                  ],
                }
              : const {},
          _ => {
              1: [
                {1: 1, 2: fields[1] == int.parse(_me)},
                {1: 2, 2: true},
              ],
            },
        }));
    final all = await compareSteamAchievements(42, _me, _mira, call: steam());
    expect([for (final one in all!) (one.name, one.mine, one.theirs)], [
      ('First', true, false),
      ('Second', true, true),
    ]);
    expect(all.first.icon, endsWith('/42/a.jpg'));
    expect(all.last.hidden, isTrue);
    expect(
      await compareSteamAchievements(42, _me, _mira, call: steam(any: false)),
      isNull,
    );
  });

  test('activity tells what is about a game', () async {
    final asked = <(String, Map<int, Object>)>[];
    final before = DateTime.fromMillisecondsSinceEpoch(5000000);
    final events = await steamFriendActivity(
      before: before,
      call: _steam({
        'UserNews.GetUserNews': {
          1: [
            {1: 2, 2: 4000, 3: SteamId(_mira), 5: 42, 8: ['A', 'gone']},
            {1: 3, 2: 3000, 3: SteamId(_juno), 13: [7, 8]},
            // Someone made a friend.
            {1: 1, 2: 2000, 3: SteamId(_juno), 4: SteamId(_mira)},
          ],
          2: [
            {
              1: 42,
              2: [
                {1: 'A', 2: 'First', 4: 'a.jpg'},
              ],
            },
          ],
        },
      }, asked),
    );
    expect(asked.single.$2[3], 4999);
    expect([for (final event in events) (event.friend, event.what, event.appid)], [
      (_mira, FriendDeed.achievements, 42),
      (_juno, FriendDeed.bought, 7),
    ]);
    expect(events.first.achievements.single.name, 'First');
  });

  test('notices are what was not read and says something', () async {
    final notices = await steamNotices(
      call: _steam({
        'SteamNotification.GetSteamNotifications': {
          1: [
            {1: 1, 3: 9, 4: '{}', 8: 10},
            {1: 2, 3: 9, 4: '{}', 7: true, 8: 20},
            {1: 3, 3: 10, 4: '{"title":"Hello","body":"News"}', 8: 30},
            {1: 4, 3: 10, 4: '{}', 8: 40},
            {1: 5, 3: 3, 4: 'broken', 8: 50},
            // A friend request is shown with the friends.
            {1: 6, 3: 5, 4: '{}', 8: 60},
          ],
        },
      }),
    );
    expect([for (final one in notices) (one.id, one.title)], [
      ('5', 'New comment'),
      ('3', 'Hello'),
      ('1', 'Steam'),
    ]);
    expect(notices.last.type, steamTradeNotice);
  });

  test('the look of a profile, and changing it', () async {
    final asked = <(String, Map<int, Object>)>[];
    final steam = _steam({
      'Player.GetProfileItemsOwned': {
        3: [
          {1: 11, 2: 'items/7/f.png', 5: 'Orbit', 7: 7},
        ],
      },
      'Player.GetProfileItemsEquipped': {
        3: {1: 11, 2: 'items/7/f.png'},
      },
      'Player.GetProfileThemesAvailable': {
        1: [
          {1: '', 2: ''},
          {1: 'Summer', 2: '#ProfileTheme_Summer'},
        ],
      },
    }, asked);
    final look = await steamProfileLook(_me, call: steam);
    expect(look.owned[ProfilePart.frame]!.single.name, 'Orbit');
    expect(look.owned[ProfilePart.frame]!.single.image,
        endsWith('/images/items/7/f.png'));
    expect(look.used[ProfilePart.frame], '11');
    expect(look.used[ProfilePart.avatar], '');
    expect([for (final theme in look.themes) theme.name], ['Default', 'Summer']);
    asked.clear();
    await setSteamProfilePart(ProfilePart.background, '9', call: steam);
    await setSteamProfilePart(ProfilePart.frame, '', call: steam);
    expect([for (final one in asked) one.$1], [
      'Player.SetProfileBackground',
      'Player.SetAvatarFrame',
    ]);
    expect([for (final one in asked) one.$2], [
      {1: 9},
      {1: 0},
    ]);
  });

  test('the points shop pays the price that was shown', () async {
    final asked = <(String, Map<int, Object>)>[];
    final steam = _steam({
      'LoyaltyRewards.GetSummary': {
        1: {1: 4175},
      },
      'LoyaltyRewards.QueryRewardItems': {
        1: [
          {
            1: 7,
            2: 99,
            6: 1000,
            12: true,
            13: {1: 'sticker', 2: 'Boat', 4: 's.png'},
          },
          // Not sold any more.
          {
            1: 7,
            2: 98,
            6: 1000,
            13: {2: 'Old', 4: 'o.png'},
          },
        ],
        4: 'next',
      },
    }, asked);
    expect(await steamPoints(_me, call: steam), 4175);
    final page = await steamPointsShop(11, term: 'bo', call: steam);
    expect(page.items.single.name, 'Boat');
    expect(page.next, 'next');
    // The same page again would never end.
    expect((await steamPointsShop(11, after: 'next', call: steam)).next, '');
    await buyWithPoints(page.items.single, call: steam);
    expect(asked.last.$2, {1: 99, 2: 1000});
  });

  test('trading cards make sets, foils apart', () async {
    Map<int, Object> card(int id, String name, {bool foil = false}) => {
          2: id,
          3: 0,
          14: name,
          26: [
            {2: 'item_class', 3: 'item_class_2'},
            {2: 'cardborder', 3: foil ? 'cardborder_1' : 'cardborder_0'},
            {2: 'Game', 3: 'app_42', 5: 'Boat Game'},
          ],
        };
    final sets = await steamCardSets(
      _me,
      call: _steam({
        'Econ.GetInventoryItemsWithDescriptions': {
          1: [
            {4: 1, 5: 0, 7: 1},
            {4: 1, 5: 0, 7: 1},
            {4: 2, 5: 0, 7: 1},
            {4: 3, 5: 0, 7: 1},
          ],
          2: [
            card(1, 'Oar'),
            card(2, 'Sail'),
            card(3, 'Sail', foil: true),
            {
              2: 4,
              26: [
                {2: 'item_class', 3: 'item_class_4'},
                {2: 'Game', 3: 'app_42', 5: 'Boat Game'},
              ],
            },
          ],
        },
      }),
    );
    expect(sets.single.game, 'Boat Game');
    expect(sets.single.cards, {'Oar': 2, 'Sail': 1});
    expect(sets.single.foils, 1);
    final badge = await steamBadgeState(
      42,
      call: _steam({
        'Player.GetGameBadgeLevels': {
          2: [
            {1: 3, 2: 1},
            {1: 1, 2: 1, 3: 1},
          ],
        },
        'Quest.GetCommunityItemDefinitions': {
          1: [
            {1: 1, 10: 2, 12: true},
            {1: 2, 10: 2, 12: true},
            {1: 3, 10: 4, 12: true},
          ],
        },
      }),
    );
    expect(badge, (level: 3, foilLevel: 1, cards: 2));
  });

  test('badges know their picture', () async {
    final badges = await steamOwnBadges(
      call: _steam({
        'Quest.GetCommunityInventory': {
          1: [
            {
              1: 5,
              2: 1,
              3: 42,
              5: [
                {1: 4, 2: 999},
              ],
            },
            {
              1: 6,
              2: 1,
              3: 7,
              5: [
                {1: 2, 2: 5},
              ],
            },
            {1: 7, 2: 3, 3: 42},
          ],
        },
      }),
    );
    expect(badges, [
      (item: '6', appid: 7, level: 5),
      (item: '5', appid: 42, level: 0),
    ]);
    final face = await steamBadgeFace(
      7,
      5,
      call: _steam({
        'Quest.GetCommunityItemDefinitions': {
          1: [
            {
              8: '{"level_images":{"1":"a.png","5":"e.png"},'
                  '"level_names":{"5":"Captain"}}',
            },
          ],
        },
      }),
    );
    expect(face!.name, 'Captain');
    expect(face.image, endsWith('/items/7/e.png'));
  });

  group('family', () {
    final answers = <String, Map<int, Object>>{
      'FamilyGroups.GetFamilyGroupForUser': {
        1: 77,
        6: 1,
        8: {
          1: 'The Boats',
          2: [
            {1: SteamId(_me), 2: 1},
            {1: SteamId(_juno), 2: 2},
          ],
          4: 3,
        },
      },
      'FamilyGroups.GetPlaytimeSummary': {
        1: [
          {1: SteamId(_juno), 2: 42, 5: 1800},
          {1: SteamId(_juno), 2: 43, 5: 1800},
        ],
      },
      'FamilyGroups.GetPurchaseRequests': {
        1: [
          {1: SteamId(_juno), 3: 100, 8: 5, 9: [1, 2]},
          {1: SteamId(_juno), 3: 90, 7: 95, 8: 4},
        ],
      },
      'Parental.GetRequests': {
        2: [
          {1: SteamId('6'), 3: SteamId(_juno), 6: 120},
        ],
      },
    };

    test('is read with what the children ask for', () async {
      final family = (await steamFamily(_me, call: _steam(answers)))!;
      expect((family.name, family.adult, family.freeSpots),
          ('The Boats', true, 3));
      expect(family.members.last, (id: _juno, child: true, secondsPlayed: 3600));
      expect([for (final one in family.requests) (one.ask, one.id)], [
        (FamilyAsk.game, '5'),
        (FamilyAsk.playtime, '6'),
      ]);
      expect(await steamFamily(_me, call: _steam(const {})), isNull);
    });

    test('a request is answered', () async {
      final family = (await steamFamily(_me, call: _steam(answers)))!;
      final asked = <(String, Map<int, Object>)>[];
      final steam = _steam({
        'Parental.GetParentalSettings': {
          1: {
            15: {
              2: true,
              15: [
                for (var day = 0; day < 7; day++) {1: 1, 2: 90},
              ],
            },
          },
        },
      }, asked);
      await answerFamilyRequest(family, family.requests.first, false,
          call: steam);
      expect(asked.single.$1, 'FamilyGroups.RespondToRequestedPurchase');
      expect(asked.single.$2, {1: 77, 3: 1, 4: 5});
      // Yes to a game would have to pay.
      await expectLater(
        answerFamilyRequest(family, family.requests.first, true, call: steam),
        throwsArgumentError,
      );
      asked.clear();
      await answerFamilyRequest(family, family.requests.last, true,
          call: steam, now: DateTime(2027, 1, 1, 15));
      expect(asked.last.$1, 'Parental.ApprovePlaytime');
      final more = asked.last.$2[3]! as Map<int, Object>;
      expect((more[1]! as Map)[2], 150);
      expect(more[2], DateTime(2027, 1, 2).millisecondsSinceEpoch ~/ 1000);
    });

    test('a new limit leaves every other setting alone', () async {
      Uint8List sent = Uint8List(0);
      Future<ProtoFields> steam(String method, Map<int, Object> fields) async {
        if (method == 'Parental.SetParentalSettings') {
          sent = fields[2]! as Uint8List;
          return const {};
        }
        return protoDecode(protoEncode({
          1: {
            1: SteamId(_juno),
            9: true,
            12: 'secret',
            15: {
              2: true,
              15: [
                for (var day = 0; day < 7; day++) {1: 100 + day, 2: 60},
              ],
            },
            20: 3,
          },
        }));
      }

      expect(await steamChildLimit(_juno, call: steam), 60);
      await setSteamChildLimit(_juno, 120, call: steam);
      final settings = protoDecode(sent);
      expect(settings.keys, unorderedEquals([1, 9, 12, 15, 20]));
      expect(utf8.decode(settings[12]!.single as List<int>), 'secret');
      final rules = protoDecode(settings[15]!.single as Uint8List);
      expect(rules[2], [1]);
      final days = [
        for (final day in rules[15]!) protoDecode(day as Uint8List),
      ];
      expect(days, hasLength(7));
      expect(days[3], {
        1: [103],
        2: [120],
      });
      await setSteamChildLimit(_juno, null, call: steam);
      final free =
          protoDecode(protoDecode(sent)[15]!.single as Uint8List);
      expect(free[2] ?? [0], [0]);
    });
  });

  test('other computers and their downloads', () async {
    final asked = <(String, Map<int, Object>)>[];
    final steam = _steam({
      'ClientComm.GetAllClientLogonInfo': {
        1: [
          {1: 5, 3: 'Linux', 4: 'here'},
          {1: 6, 3: 'Windows', 4: 'there'},
        ],
      },
      'ClientComm.GetClientAppList': {
        1: 1000,
        2: [
          {1: 42, 2: 'Boat Game', 12: 25, 13: 100, 22: true},
          {1: 43, 2: 'Done', 20: true},
        ],
      },
    }, asked);
    final computers = await otherSteamComputers(call: steam, here: 'here');
    expect(computers.single, (id: '6', name: 'there', system: 'Windows'));
    final games = await remoteSteamGames('6', call: steam);
    expect(games.installed, {43});
    expect(games.downloads.single.progress, .25);
    asked.clear();
    await installOnComputer('6', 42, call: steam);
    await setComputerDownloads('6', false, call: steam);
    expect(asked[0].$2, {1: 42, 2: 6});
    expect(asked[1].$2, {1: 6, 2: false});
  });

  test('awards are only there while they can be voted for', () async {
    final now = DateTime(2026, 12, 30);
    final seconds = now.millisecondsSinceEpoch ~/ 1000;
    final asked = <(String, Map<int, Object>)>[];
    final steam = _steam({
      'StoreSales.GetVoteDefinitions': {
        1: [
          {
            1: 150,
            2: true,
            3: seconds - 10,
            4: seconds + 100,
            5: [
              {1: 42},
              {1: 43},
            ],
            9: {1: 'Best boat', 4: 'It floats'},
          },
          {1: 151, 2: true, 3: seconds - 10, 4: seconds - 5},
        ],
      },
      'StoreSales.GetUserVotes': {
        1: [
          {1: 150, 2: 43},
        ],
      },
    }, asked);
    Future<String> page() async => '&quot;x&quot;,"unSaleAppID":777,';
    final awards = (await steamAwards(call: steam, page: page, now: now))!;
    expect(awards.sale, 777);
    expect(awards.votes.single.title, 'Best boat');
    expect((awards.votes.single.games, awards.votes.single.picked).$2, 43);
    expect(
      await steamAwards(call: steam, page: page, now: DateTime(2026, 7)),
      isNull,
    );
    await voteForAward(777, 150, 42, call: steam);
    expect(asked.last.$2, {1: 150, 2: 42, 3: 777});
  });

  test('a playtest is asked for the other way when Steam refuses', () async {
    final asked = <Object?>[];
    Future<ProtoFields> steam(String method, Map<int, Object> fields) async {
      asked.add(fields[1]);
      if (fields[1] == 43) throw SteamServiceError(8);
      return const {};
    }

    await askForPlaytest(42, 43, call: steam);
    expect(asked, [43, 42]);
    await expectLater(
      askForPlaytest(42, 43, call: (_, _) async => throw SteamServiceError(84)),
      throwsA(isA<SteamServiceError>()),
    );
  });

  test('what everybody has says little about taste', () {
    final likes = likesOf(
      {1: 6000, 2: 60, 3: 30, 4: 0},
      {
        1: const SteamFacts(tags: {10, 20}),
        2: const SteamFacts(tags: {10, 30}),
        3: const SteamFacts(tags: {10}),
        4: const SteamFacts(tags: {40}),
      },
    );
    expect(likes[20], 1);
    expect(likes[10]!, lessThan(1));
    expect(likes[30]!, lessThan(likes[20]!));
    expect(likes, isNot(contains(40)));
    expect(likesOf(const {}, const {}), isEmpty);
  });

  test('the calendar has days, wishes and what fits', () async {
    final now = DateTime(2027, 1, 1);
    int at(int days) =>
        now.add(Duration(days: days)).millisecondsSinceEpoch ~/ 1000;
    Map<String, Object> item(int id, int days, List<int> tags,
            {String display = 'date_full'}) =>
        {
          'appid': id,
          'success': 1,
          'name': 'Game $id',
          'is_coming_soon': days > 0,
          'tagids': tags,
          'release': {
            'steam_release_date': at(days),
            if (days > 0) 'is_coming_soon': true,
            if (days > 0) 'coming_soon_display': display,
          },
        };
    final store = Storefront(fetch: (url, {json}) async => (
          status: 200,
          body: switch (url.path) {
            '/search/results/' =>
              '{"total_count":0,"results_html":"<a href= data-ds-appid=\\"1\\" '
                  '<span class=\\"title\\">x</span>"}',
            final path when path.contains('GetItems') => jsonEncode({
                'response': {
                  'store_items': [
                    item(1, 20, [10]),
                    item(2, 5, [99]),
                    item(3, 9, [99]),
                    item(4, 30, [10], display: 'date_year'),
                    item(5, -3, [10]),
                    item(6, -40, [10]),
                  ],
                },
              }),
            _ => jsonEncode([
                {'tagid': 10, 'name': 'Boats'},
              ]),
          },
        ));
    final days = await store.calendar({10: 1}, {2}, 'TR', now: now);
    expect([for (final one in days) one.game.offer.id], ['5', '2', '1']);
    expect(days[1].wished, isTrue);
    expect(days[2].wished, isFalse);
  });

  test('offline is written for the one account only', () async {
    final root = Directory.systemTemp.createTempSync('tintcade-offline-');
    addTearDown(() => root.deleteSync(recursive: true));
    final file = File('${root.path}/config/loginusers.vdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('"users"\n{\n'
          '\t"$_me"\n\t{\n\t\t"PersonaName"\t\t"Me {x}"\n'
          '\t\t"WantsOfflineMode"\t\t"0"\n\t}\n'
          '\t"$_mira"\n\t{\n\t\t"WantsOfflineMode"\t\t"0"\n\t}\n}\n');
    await writeSteamOffline(root.path, _me, true);
    final text = file.readAsStringSync();
    expect(text, contains('"PersonaName"\t\t"Me {x}"'));
    expect('"WantsOfflineMode"\t\t"1"'.allMatches(text), hasLength(1));
    expect(text, contains('"SkipOfflineModeWarning"\t\t"1"'));
    expect(text.indexOf('"1"'), lessThan(text.indexOf(_mira)));
    await writeSteamOffline(root.path, _me, false);
    expect(file.readAsStringSync(), isNot(contains('"WantsOfflineMode"\t\t"1"')));
  });

  test('a language is only changed when Steam says so', () async {
    var current = 'english';
    final asked = <String>[];
    final apps = SteamApps((command) async {
      asked.add(command);
      if (command == 'language 42 21') current = 'turkish';
      return {'all': 'english,turkish,german', 'current': current};
    });
    expect((await apps.languages(42))!.all, ['english', 'turkish', 'german']);
    await apps.setLanguage(42, 'turkish');
    expect(asked, contains('language 42 21'));
    await expectLater(
      apps.setLanguage(42, 'german'),
      throwsA(isA<PlatformExceptionText>()),
    );
    expect(languageName('schinese'), 'Chinese (Simplified)');
    expect(languageName('turkish'), 'Turkish');
  });

  testWidgets('what differs comes first when comparing', (tester) async {
    await _show(
      tester,
      CompareDialog(
        appid: 42,
        title: 'Boat Game',
        user: _me,
        friend: _mira,
        name: 'Mira',
        load: (_, _, _) async => [
          (name: 'Both', about: '', icon: '', hidden: false, mine: true, theirs: true),
          (name: 'Secret', about: '', icon: '', hidden: true, mine: false, theirs: false),
          (name: 'Hers', about: '', icon: '', hidden: false, mine: false, theirs: true),
        ],
      ),
    );
    expect(find.text('You · 1 of 3'), findsOneWidget);
    expect(find.text('Mira · 2 of 3'), findsOneWidget);
    expect(find.text('Secret'), findsNothing);
    expect(tester.getTopLeft(find.text('Hers')).dy,
        lessThan(tester.getTopLeft(find.text('Both')).dy));
  });

  testWidgets('activity names people and loads older', (tester) async {
    final model = _model();
    final asked = <DateTime?>[];
    await _show(
      tester,
      ActivityDialog(
        model: model,
        names: (_) async => {42: 'Boat Game'},
        load: ({before}) async {
          asked.add(before);
          return before != null
              ? const []
              : [
                  FriendEvent(
                    friend: _mira,
                    at: DateTime(2027),
                    what: FriendDeed.started,
                    appid: 42,
                  ),
                ];
        },
      ),
    );
    expect(find.text('Mira played for the first time: Boat Game'),
        findsOneWidget);
    await tester.tap(find.text('Show older'));
    await tester.pump();
    await tester.pump();
    expect(asked, [null, DateTime(2027)]);
    expect(find.text('Show older'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    model.dispose();
  });

  testWidgets('a part of the profile is chosen, or stays when refused',
      (tester) async {
    final set = <(ProfilePart, String)>[];
    var changed = 0;
    await _show(
      tester,
      ProfileLookDialog(
        user: _me,
        load: (_) async => (
          owned: {
            for (final part in ProfilePart.values)
              part: [
                if (part == ProfilePart.frame)
                  (id: '11', name: 'Orbit', image: '', appid: 7),
              ],
          },
          used: {for (final part in ProfilePart.values) part: ''},
          themes: [(id: '', name: 'Default')],
        ),
        set: (part, id) async {
          set.add((part, id));
          if (id.isEmpty) throw SteamServiceError(8);
        },
        onChanged: () => changed++,
      ),
    );
    expect(find.textContaining('You have none yet'), findsOneWidget);
    await tester.tap(find.text('Avatar frame'));
    await tester.pump();
    await tester.tap(find.byTooltip('Orbit'));
    await tester.pump();
    await tester.pump();
    expect(set, [(ProfilePart.frame, '11')]);
    expect(changed, 1);
    await tester.tap(find.byTooltip('None'));
    await tester.pump();
    await tester.pump();
    expect(set, hasLength(2));
    expect(changed, 1);
  });

  testWidgets('points are only spent after a question', (tester) async {
    final bought = <int>[];
    PointsItem item(int id, int cost) =>
        (id: id, name: 'Item $id', about: '', image: '', cost: cost);
    await _show(
      tester,
      PointsDialog(
        user: _me,
        points: (_) async => 1500,
        load: (kind, {term = '', after = ''}) async =>
            (items: [item(1, 1000), item(2, 9000)], next: ''),
        buy: (item) async => bought.add(item.id),
      ),
    );
    expect(find.text('1,500 points'), findsOneWidget);
    await tester.tap(find.text('Item 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Get it'));
    await tester.pumpAndSettle();
    expect(bought, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Item 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Get it'));
    await tester.pumpAndSettle();
    expect(bought, [1]);
  });

  testWidgets('cards show how much of a set is there', (tester) async {
    await _show(
      tester,
      CardsDialog(
        user: _me,
        load: (_) async => [
          (appid: 42, game: 'Boat Game', cards: {'Oar': 2, 'Sail': 1}, foils: 0),
        ],
        badge: (_) async => (level: 2, foilLevel: 0, cards: 2),
      ),
    );
    await tester.pump();
    expect(find.text('2 of 2 cards · 1 spare · Ready for a badge'),
        findsOneWidget);
    expect(find.text('Level 2'), findsOneWidget);
  });

  testWidgets('a vote is shown, and taken back when refused', (tester) async {
    final votes = <int>[];
    await _show(
      tester,
      AwardsDialog(
        load: () async => (
          sale: 777,
          ends: DateTime(2027, 1, 2),
          votes: [
            (id: 1, title: 'Best boat', about: '', games: [42, 43], picked: 0),
          ],
        ),
        names: (_) async => {42: 'Boat Game', 43: 'Ship Game'},
        vote: (sale, vote, appid) async {
          votes.add(appid);
          if (appid == 43) throw SteamServiceError(8);
        },
      ),
    );
    bool picked(String name) => tester
        .widget<CssBox>(find.descendant(
          of: _labelled(name),
          matching: find.byWidgetPredicate(
              (box) => box is CssBox && box.name == 'award-game'),
        ))
        .checked;
    await tester.tap(_labelled('Boat Game'));
    await tester.pump();
    await tester.pump();
    expect((picked('Boat Game'), picked('Ship Game')), (true, false));
    await tester.tap(_labelled('Ship Game'));
    await tester.pump();
    await tester.pump();
    expect(votes, [42, 43]);
    expect((picked('Boat Game'), picked('Ship Game')), (true, false));
  });

  testWidgets('a parent answers requests and sets a limit', (tester) async {
    final model = _model();
    final answered = <(FamilyAsk, bool)>[];
    final limits = <int?>[];
    FamilyRequest request(FamilyAsk ask) => (
          ask: ask,
          id: '1',
          from: _juno,
          at: DateTime(2027),
          packages: const [1],
          features: 0,
        );
    await _show(
      tester,
      FamilyDialog(
        model: model,
        load: (_) async => SteamFamily(
          id: '77',
          name: 'The Boats',
          adult: true,
          freeSpots: 1,
          members: const [
            (id: _mira, child: false, secondsPlayed: 0),
            (id: _juno, child: true, secondsPlayed: 5400),
          ],
          requests: [request(FamilyAsk.game), request(FamilyAsk.playtime)],
        ),
        limit: (_) async => 60,
        setLimit: (_, minutes) async => limits.add(minutes),
        answer: (_, request, yes) async => answered.add((request.ask, yes)),
      ),
    );
    await tester.pump();
    expect(find.textContaining('played 1 h 30 min'), findsOneWidget);
    expect(find.text('Pay on Steam'), findsOneWidget);
    await tester.tap(find.text('One more hour'));
    await tester.pump();
    await tester.pump();
    expect(answered, [(FamilyAsk.playtime, true)]);
    await tester.tap(find.text('1 hour'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 hours').last);
    await tester.pumpAndSettle();
    expect(limits, [120]);
    await tester.pumpWidget(const SizedBox());
    model.dispose();
  });

  testWidgets('another computer is paused', (tester) async {
    final switched = <bool>[];
    await _show(
      tester,
      OtherComputers(
        load: () async => [(id: '6', name: 'there', system: 'Windows')],
        games: (_) async => (
          installed: <int>{},
          free: 0,
          downloads: [
            (
              appid: 42,
              name: 'Boat Game',
              progress: .25,
              paused: switched.isNotEmpty,
              secondsLeft: 0,
            ),
          ],
        ),
        switchDownloads: (_, on) async => switched.add(on),
      ),
    );
    await tester.pump();
    expect(find.text('25%'), findsOneWidget);
    await tester.tap(find.text('Pause'));
    await tester.pump();
    await tester.pump();
    expect(switched, [false]);
    expect(find.text('Resume'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a playtest is asked for once', (tester) async {
    var asked = 0;
    await _show(
      tester,
      PlaytestCard(
        appid: 42,
        playtest: 43,
        title: 'Boat Game',
        asked: (_, _) async => false,
        ask: (_, _) async => asked++,
      ),
    );
    await tester.tap(find.text('Ask to join'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Asked'), findsOneWidget);
    await tester.tap(find.text('Asked'));
    expect(asked, 1);
  });

  testWidgets('going offline shows what Steam really does', (tester) async {
    var offline = false;
    await _show(
      tester,
      SteamOfflineRow(
        load: () async => offline,
        set: (value) async {
          if (value) throw PlatformExceptionText('Close your game first.');
          offline = value;
        },
      ),
    );
    await tester.tap(find.text('Go offline'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Steam restarts…'), findsNothing);
    expect(offline, isFalse);
  });

  testWidgets('the calendar says why a game is there', (tester) async {
    CalendarGame game(int id, int days, {bool wished = false}) => (
          game: FoundGame(StoreOffer(
            store: 'Steam',
            id: '$id',
            title: 'Game $id',
            url: '',
          )),
          day: DateTime.now().add(Duration(days: days)),
          wished: wished,
          why: const ['Boats'],
        );
    final opened = <String>[];
    await _show(
      tester,
      SingleChildScrollView(
        child: StoreCalendarView(
          load: () async => [game(1, -2), game(2, 0, wished: true), game(3, 1)],
          owned: (_) => false,
          onOpen: (offer) => opened.add(offer.id),
        ),
      ),
    );
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Tomorrow'), findsOneWidget);
    expect(find.text('New lately'), findsOneWidget);
    expect(find.text('On your wishlist'), findsOneWidget);
    expect(find.text('You like Boats'), findsNWidgets(2));
    await tester.tap(find.text('Game 3'));
    expect(opened, ['3']);
  });
}
