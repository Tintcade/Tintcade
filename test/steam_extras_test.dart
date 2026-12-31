import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/game_detail/achievements_dialog.dart';
import 'package:tintcade/achievements.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/interests.dart';
import 'package:tintcade/pages/dialogs/key_dialog.dart';
import 'package:tintcade/pages/dialogs/soundtracks_dialog.dart';
import 'package:tintcade/pages/screenshots.dart';
import 'package:tintcade/pages/store_extras.dart';
import 'package:tintcade/platform.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/storefront.dart';
import 'package:tintcade/wish_sales.dart';

Map<String, dynamic> _item(int id, String name, {int? cut, int cents = 1000}) =>
    {
      'appid': id,
      'success': 1,
      'visible': true,
      'type': 0,
      'name': name,
      'store_url_path': 'app/$id',
      'assets': {
        'asset_url_format': r'steam/apps/$id/${FILENAME}',
        'header': 'header.jpg',
      },
      'best_purchase_option': {
        'final_price_in_cents': '$cents',
        'formatted_final_price': '\$${cents / 100}',
        if (cut != null) ...{
          'original_price_in_cents': '2000',
          'formatted_original_price': r'$20',
          'discount_pct': cut,
        },
      },
    };

const _similarPage = '''
<div id="similar_grid_ctn">
<a data-ds-appid="42"></a><a data-ds-appid="7"></a><a data-ds-appid="8"></a>
<a data-ds-appid="7"></a></div>
<div class="morelike_section_divider">Upcoming Releases</div>
<a data-ds-appid="99"></a>''';

String _curatorPage() => jsonEncode({
      'success': 1,
      'results_html': '<script>g_rgTopCurators = ${jsonEncode([
            {
              'clanID': '5',
              'name': 'Harbour Reviews',
              'total_followers': 12000,
              'strAvatarHash': 'abc',
              'm_rgAppRecommendations': [
                {
                  'appid': 7,
                  'blurb': 'Boats &amp; more',
                  'recommendation_state': 0,
                  'link_url': '',
                },
                {'appid': 8, 'blurb': 'No boats', 'recommendation_state': 1},
                {'appid': 42, 'blurb': 'Calm', 'recommendation_state': 0},
              ],
            },
          ])};\r\n</script>',
    });

Storefront _store({List<Map<String, dynamic>>? items, List<String>? asked}) =>
    Storefront(fetch: (url, {json}) async {
      asked?.add(url.path);
      return (
        status: 200,
        body: switch (url.path) {
          '/api/appdetails' => jsonEncode({
              '42': {
                'success': true,
                'data': {
                  'pc_requirements': {
                    'minimum': '<strong>Minimum:</strong><br><ul>'
                        '<li><strong>OS *:</strong> Windows 10<br></li>'
                        '<li><strong>Memory:</strong> 8 GB RAM<br></li></ul>',
                  },
                  'linux_requirements': [],
                },
              },
            }),
          '/curators/ajaxgetcurators/render/' => _curatorPage(),
          final path when path.startsWith('/recommended/') => _similarPage,
          final path when path.contains('GetGamesByConcurrentPlayers') =>
            jsonEncode({
              'response': {
                'ranks': [
                  {
                    'rank': 1,
                    'appid': 7,
                    'item': _item(7, 'Boat Game'),
                    'concurrent_in_game': 12345,
                    'peak_in_game': 20000,
                  },
                ],
              },
            }),
          _ => jsonEncode({
              'response': {
                'store_items':
                    items ?? [_item(7, 'Boat Game'), _item(8, 'Ship Game')],
              },
            }),
        },
      );
    });

Game _game({int id = -42, String name = 'Harbour', List<GameAchievement>? done}) =>
    steamGame(SteamGame(
      appid: -id,
      name: name,
      playtimeMinutes: 0,
      cover: '',
      wide: '',
    )).copyWith(achievementSets: {
      if (done != null) 'Steam': AchievementSet(items: done),
    });

SteamServiceCall _steam(
  Map<String, Map<int, Object>> answers,
  List<(String, Map<int, Object>)> asked,
) =>
    (method, fields) async {
      asked.add((method, fields));
      return protoDecode(protoEncode(answers[method] ?? const {}));
    };

Widget _app(Widget child) => MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Scaffold(body: child),
      ),
    );

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tintcade-extras-'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('store', () {
    test('requirements lose their heading and marks', () async {
      final needs = await _store().requirements(42);
      expect(needs.single.system, 'Windows');
      expect(needs.single.minimum, [
        ('OS', 'Windows 10'),
        ('Memory', '8 GB RAM'),
      ]);
      expect(needs.single.recommended, isEmpty);
    });

    test('similar games leave out the game and what is not out yet', () async {
      expect(parseSimilar(_similarPage, 42), [7, 8]);
      expect(
        (await _store().similar(42, 'US')).map((offer) => offer.title),
        ['Boat Game', 'Ship Game'],
      );
    });

    test('only what curators recommend is picked', () async {
      final curator = (await _store().curators()).single;
      expect(curator.name, 'Harbour Reviews');
      expect(curator.picks.first.text, 'Boats & more');
      expect(curator.picks[1].verdict, CuratorVerdict.notRecommended);
      final pick = (await _store().curatorPicks('US')).single;
      expect(pick.offer.title, 'Boat Game');
      expect(pick.text, 'Boats & more');
    });

    test('the most played come with their players', () async {
      final game = (await _store().mostPlayed('US')).single;
      expect(game.offer.title, 'Boat Game');
      expect(game.now, 12345);
    });

    testWidgets('a game page shows all of it', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(_app(SingleChildScrollView(
        child: GameExtras(appid: 42, country: 'US', store: _store()),
      )));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining('8 GB RAM', findRichText: true),
          findsOneWidget);
      expect(find.text('Harbour Reviews'), findsOneWidget);
      expect(find.text('Boat Game'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('account', () {
    test('a key is sent once and what it gave is named', () async {
      final asked = <(String, Map<int, Object>)>[];
      final names = await activateSteamKey(
        ' aaaaa-bbbbb-ccccc ',
        call: _steam({
          'Store.RegisterCDKey': {
            2: {
              18: [
                {3: 'Boat Game'},
              ],
            },
          },
        }, asked),
      );
      expect(names, ['Boat Game']);
      expect(asked.single.$2, {1: 'AAAAA-BBBBB-CCCCC', 3: true});
    });

    test('a refused key says why', () async {
      expect(
        activateSteamKey(
          'AAAAA-BBBBB-CCCCC',
          call: _steam({
            'Store.RegisterCDKey': {1: 14},
          }, []),
        ),
        throwsA(isA<PlatformExceptionText>().having(
          errorText,
          'text',
          contains('not valid'),
        )),
      );
      expect(isSteamKey('hello'), isFalse);
      expect(isSteamKey('aaaaa-bbbbb-ccccc'), isTrue);
    });

    test('the helper lets every call through', () {
      final names = RegExp(r"'([A-Z][A-Za-z]+\.[A-Z][A-Za-z]+)'");
      final helper = File('linux/runner/steam_events.cc').readAsStringSync();
      final calls = {
        for (final file in Directory('lib').listSync(recursive: true))
          if (file is File && file.path.endsWith('.dart'))
            for (final match in names.allMatches(file.readAsStringSync()))
              match[1]!,
      };
      expect(calls, contains('Checkout.AddFreeLicense'));
      expect(calls.where((name) => !helper.contains('"$name#1"')), isEmpty);
    });

    test('a refused free game says why', () async {
      Future<void> add(int result, ProtoFields answer) => addFreeSteamGame(
            42,
            'Free',
            call: (_, _) async => throw SteamServiceError(result, answer),
            ask: (_) async => {
              'apps': [42],
            },
          );
      await expectLater(
        add(2, {
          3: [13],
        }),
        throwsA(isA<PlatformExceptionText>().having(
          errorText,
          'text',
          contains('your country'),
        )),
      );
      // Already owned.
      await add(2, {
        3: [9],
      });
    });

    test('Steam is asked which games are owned', () async {
      final asked = <String>[];
      expect(
        await steamOwned([1, 2, 3], ask: (command) async {
          asked.add(command);
          return {
            'apps': [2, 3],
          };
        }),
        {2, 3},
      );
      expect(asked, ['owned 1 2 3']);
      expect(await steamOwned([1], ask: (_) async => null), isEmpty);
    });

    test('free games and private games reach Steam', () async {
      final asked = <(String, Map<int, Object>)>[];
      final call = _steam({
        'AccountPrivateApps.GetPrivateAppList': {
          1: {
            1: [7, 8],
          },
        },
      }, asked);
      await addFreeSteamGame(
        42,
        'Free',
        call: call,
        ask: (_) async => {
          'apps': [42],
        },
      );
      expect(asked.last.$1, 'Checkout.AddFreeLicense');
      expect(asked.last.$2, {
        1: {1: 42},
      });
      final private = PrivateGames(
        load: () => steamPrivateGames(call: call),
        set: (appids, on) => setSteamPrivate(appids, on, call: call),
      );
      expect(private.has(7), isNull);
      await private.load();
      expect(private.has(7), isTrue);
      await private.set(7, false);
      expect(private.has(7), isFalse);
      expect(asked.last.$2, {
        1: [7],
        2: false,
      });
    });

    test('interests chosen here stay and count more', () async {
      final file = File('${dir.path}/interests.json');
      Interests open() => Interests(
            file: () => file,
            account: () async =>
                const SteamAccount(
                  id: '76561197960265729',
                  name: 'me',
                  avatar: '',
                ),
            load: (_) async => (followed: {1, 2}, ignored: {3}),
          );
      final first = open();
      await first.load();
      expect(first.follows(1), isTrue);
      await first.follow(1, false);
      await first.ignore(9, true);
      final again = open();
      await again.load();
      expect(again.followed, [2]);
      expect(again.ignores(9), isTrue);
      expect(again.ignores(3), isTrue);
    });

    test('a wishlist sale is told once, and again when it gets lower',
        () async {
      final told = <String>[];
      var items = [_item(7, 'Boat Game', cut: 50), _item(8, 'Ship Game')];
      Future<void> check() => (WishSales(
            wishes: () async => [7, 8],
            store: () => _store(items: items),
            file: () => File('${dir.path}/sales.json'),
            notify: (title, body) => told.add(body),
          )..follow('US'))
              .check();
      await check();
      expect(told.single, contains('Boat Game'));
      await check();
      expect(told, hasLength(1));
      items = [_item(7, 'Boat Game', cut: 75, cents: 500)];
      await check();
      expect(told, hasLength(2));
    });

    testWidgets('the key dialog closes with the names', (tester) async {
      List<String>? names;
      await tester.pumpWidget(_app(Builder(
        builder: (context) => TextButton(
          onPressed: () async => names = await showDialog<List<String>>(
            context: context,
            builder: (_) => KeyDialog(activate: (key) async => [key]),
          ),
          child: const Text('open'),
        ),
      )));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'AAAAA-BBBBB-CCCCC');
      await tester.pump();
      await tester.tap(find.text('Activate'));
      await tester.pumpAndSettle();
      expect(names, ['AAAAA-BBBBB-CCCCC']);
    });
  });

  group('market', () {
    test('knows its own pages', () {
      final url = marketUrl(730, 'A | B (C)');
      expect(marketItem(url), (appid: 730, item: 'A | B (C)'));
      expect(marketItem('https://steamcommunity.com/app/730'), isNull);
    });

    test('each price is asked for once and one can stop waiting', () async {
      final asked = <String>[];
      final prices = MarketPrices(
        pause: Duration.zero,
        refused: Duration.zero,
        get: (url) async {
          asked.add(url);
          if (asked.length == 1) return (429, '');
          return (200, '{"success":true,"lowest_price":"1,50€"}');
        },
      );
      final first = prices.ask(marketUrl(1, 'a'), 'DE');
      final left = prices.ask(marketUrl(1, 'b'), 'DE')..stop();
      expect(await left.price, isNull);
      expect((await first.price)?.lowest, '1,50€');
      expect((await prices.ask(marketUrl(1, 'a'), 'DE').price)?.lowest,
          '1,50€');
      expect(asked, hasLength(2));
      expect(asked.last, contains('currency=3'));
    });
  });

  group('files', () {
    test('screenshots of Steam and Tintcade are put together', () async {
      final own = Directory('${dir.path}/Harbour')..createSync();
      File('${own.path}/a.jpg').writeAsStringSync('x');
      File('${own.path}/notes.txt').writeAsStringSync('x');
      Directory('${dir.path}/Empty').createSync();
      final groups = await loadScreenshots(
        [_game(), _game(id: -7, name: 'Boat Game')],
        steam: ({appid}) async => [
          (
            appid: 7,
            shots: [(path: '/s/b.jpg', thumbnail: '/s/t.jpg', created: 5)],
          ),
        ],
        pictures: dir,
      );
      expect(groups.map((group) => group.name), ['Harbour', 'Boat Game']);
      expect(groups.first.shots.single.path, endsWith('a.jpg'));
      final one = await loadScreenshots(
        const [],
        only: _game(),
        steam: ({appid}) async => const [],
        pictures: dir,
      );
      expect(one.single.shots, hasLength(1));
    });

    test('the folder for pictures is the one of the desktop', () {
      File('${dir.path}/user-dirs.dirs')
          .writeAsStringSync('XDG_PICTURES_DIR="\$HOME/Resimler"\n');
      expect(
        tintcadePictures({'HOME': '/home/x', 'XDG_CONFIG_HOME': dir.path}).path,
        '/home/x/Resimler/Tintcade',
      );
    });

    test('songs are called by their name', () {
      expect(trackName('/m/03 - Some Song.mp3'), 'Some Song');
      expect(trackName('/m/1999.flac'), '1999');
    });

    testWidgets('a soundtrack opens its songs', (tester) async {
      await tester.pumpWidget(_app(SoundtracksDialog(
        load: () async => [
          (
            appid: 5,
            name: 'Harbour Soundtrack',
            folder: '/m',
            tracks: ['/m/01 - Waves.mp3', '/m/02 - Wind.mp3'],
          ),
          (appid: 6, name: 'Other', folder: '', tracks: <String>[]),
        ],
      )));
      await tester.pumpAndSettle();
      expect(find.text('Not installed'), findsOneWidget);
      await tester.tap(find.text('Harbour Soundtrack'));
      await tester.pumpAndSettle();
      expect(find.text('Waves'), findsOneWidget);
      expect(find.text('Wind'), findsOneWidget);
    });
  });

  testWidgets('achievements say how rare they are', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final game = ValueNotifier(_game(done: [
      for (final id in ['COMMON', 'RARE'])
        GameAchievement(
          id: id,
          title: id,
          store: 'Steam',
        ),
    ]));
    addTearDown(game.dispose);
    await tester.pumpWidget(_app(AchievementsDialog(
      game: game,
      rates: (_) async => {'COMMON': 80, 'RARE': 1.5},
    )));
    await tester.pumpAndSettle();
    expect(find.text('80.0% of players'), findsOneWidget);
    expect(find.text('1.5% of players · Rare'), findsOneWidget);
  });
}
