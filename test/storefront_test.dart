import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/pages/discover.dart';
import 'package:tintcade/pages/store_game.dart';
import 'package:tintcade/pages/store_offer_card.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/steam_wallet.dart';
import 'package:tintcade/storefront.dart';
import 'package:tintcade/widgets.dart';

final now = DateTime.utc(2026, 12, 28, 18);

String steamFeatured({String currency = 'USD'}) => jsonEncode({
      'specials': {
        'items': [
          {
            'id': 42,
            'type': 0,
            'name': 'Sample Game',
            'original_price': 5999,
            'final_price': 1499,
            'currency': currency,
          },
          {'id': 7, 'type': 2, 'name': 'A bundle', 'final_price': 100},
          'broken',
        ],
      },
      'top_sellers': {'items': []},
    });

String steamSearch() => jsonEncode({
      'items': [
        {
          'type': 'app',
          'id': 42,
          'name': 'Sample Game™',
          'price': {'currency': 'EUR', 'initial': 3000, 'final': 3000},
        },
        {'type': 'app', 'id': 43, 'name': 'Sample Game 2'},
      ],
    });

String steamDetails({bool success = true}) => jsonEncode({
      '42': {
        'success': success,
        if (success)
          'data': {
            'name': 'Sample Game',
            'short_description': 'Fish &amp; <b>chips</b>',
            'price_overview': {
              'currency': 'EUR',
              'initial': 3000,
              'final': 3000,
            },
            'genres': [
              {'description': 'RPG'},
            ],
            'developers': ['Studio'],
            'release_date': {'date': 'Dec 9, 2020'},
            'metacritic': {'score': 86},
          },
      },
    });

Map<String, dynamic> epicItem(
  String title, {
  int price = 1000,
  int original = 2000,
  String currency = 'EUR',
  int decimals = 2,
  Object? promotions,
}) =>
    {
      'id': 'offer-$title-$price',
      'title': title,
      'productSlug': '[]',
      'urlSlug': 'hash',
      'catalogNs': {
        'mappings': [
          {'pageSlug': 'sample-game'},
        ],
      },
      'price': {
        'totalPrice': {
          'discountPrice': price,
          'originalPrice': original,
          'currencyCode': currency,
          'currencyInfo': {'decimals': decimals},
        },
      },
      'promotions': promotions,
    };

String epicReply(List<Object?> items) => jsonEncode({
      'data': {
        'Catalog': {
          'searchStore': {'elements': items},
        },
      },
    });

Map<String, dynamic> promotion(String start, String end, {int pays = 0}) => {
      'promotionalOffers': [
        {
          'promotionalOffers': [
            {
              'startDate': start,
              'endDate': end,
              'discountSetting': {'discountPercentage': pays},
            },
          ],
        },
      ],
    };

class FakeStores {
  final requests = <(Uri, Object?)>[];
  bool epicDown = false;

  late final store = Storefront(now: () => now, fetch: (url, {json}) async {
    requests.add((url, json));
    if (url.host.contains('epicgames')) {
      if (epicDown) return (status: 503, body: '');
      return (status: 200, body: epicReply([epicItem('Sample Game')]));
    }
    return (
      status: 200,
      body: switch (url.path) {
        '/api/featuredcategories/' => steamFeatured(),
        '/api/storesearch/' => steamSearch(),
        _ => steamDetails(),
      },
    );
  });
}

Game owned({String store = 'Steam', int id = -42, EpicEntry? epic}) => Game(
      id: id,
      name: 'Sample Game',
      store: store,
      steamAppId: 42,
      epic: epic,
      installed: false,
      favorite: false,
      art: GameArt(),
      description: '',
      genres: [],
    );

const offer = StoreOffer(
  store: 'Steam',
  id: '42',
  title: 'Sample Game',
  url: 'https://store.steampowered.com/app/42/',
  price: StorePrice(current: 3000, original: 3000, currency: 'EUR'),
);

void main() {
  group('prices', () {
    test('format each currency from its minor units', () {
      const usd = StorePrice(current: 1499, original: 5999, currency: 'USD');
      expect(usd.label, r'$14.99');
      expect(usd.originalLabel, r'$59.99');
      expect(usd.percentOff, 75);
      // Steam sends yen in hundredths, Epic in whole yen.
      expect(
        const StorePrice(current: 698000, original: 698000, currency: 'JPY')
            .label,
        '¥6,980',
      );
      expect(
        const StorePrice(
                current: 6980, original: 6980, currency: 'JPY', decimals: 0)
            .label,
        '¥6,980',
      );
      expect(
        const StorePrice(current: 123456789, original: 0, currency: 'PLN')
            .label,
        '1,234,567.89 PLN',
      );
      expect(
        const StorePrice(current: 0, original: 900, currency: 'EUR').label,
        'Free',
      );
    });

    test('only prices in one currency are compared', () {
      StoreOffer at(int amount, String currency) => StoreOffer(
            store: 'Epic',
            id: '$amount$currency',
            title: 'x',
            url: '',
            price: StorePrice(
                current: amount, original: amount, currency: currency),
          );
      expect(cheapestOffer([at(300, 'EUR'), at(200, 'EUR')])?.id, '200EUR');
      expect(cheapestOffer([at(300, 'EUR'), at(200, 'TRY')]), isNull);
      expect(cheapestOffer([at(300, 'EUR'), at(300, 'EUR')]), isNull);
      expect(cheapestOffer([at(300, 'EUR')]), isNull);
      // Steam sends no currency for free games.
      expect(cheapestOffer([at(0, ''), at(200, 'TRY')])?.id, '0');
    });
  });

  test('the region follows the wallet, then the system', () {
    expect(resolveStoreCountry(wallet: 'de', system: 'TR'), 'DE');
    expect(resolveStoreCountry(wallet: '', system: 'TR'), 'TR');
    expect(resolveStoreCountry(system: '419'), 'US');
    expect(resolveStoreCountry(), 'US');
    // The account's region wins over where the computer is.
    for (final (balance, system, country) in [
      ('₹86.95', 'TR', 'IN'),
      ('86,95€', 'TR', 'DE'),
      ('86,95€', 'FR', 'FR'),
      (r'$3.99 USD', 'TR', 'TR'),
      (r'$3.99', 'GB', 'US'),
      (r'$3.99', null, 'US'),
      (r'R$ 12,00', 'TR', 'BR'),
      (r'CDN$ 12.00', 'US', 'CA'),
      ('¥ 1,200', 'TR', 'JP'),
      ('¥ 12.00', 'TR', 'CN'),
      ('?', 'TR', 'TR'),
    ]) {
      expect(
        resolveStoreCountry(wallet: '', balance: balance, system: system),
        country,
        reason: '$balance in $system',
      );
    }
    expect(
      resolveStoreCountry(wallet: 'AT', balance: '1€', system: 'TR'),
      'AT',
    );
  });

  test('the chosen region is saved and checked', () {
    Config read(Object? country) => normalizeConfig({
          'accounts': {'country': country},
        });
    expect(read('TR').storeCountry, 'TR');
    expect(normalizeConfig(read('TR').toJson()).storeCountry, 'TR');
    for (final bad in ['tr', 'TUR', 5, null]) {
      expect(read(bad).storeCountry, '');
    }
  });

  test('the wallet reply needs a balance', () {
    final wallet = parseAureliaWallet(
      '{"balance_cents":1234,"currency":3,"country":"DE",'
      '"formatted":"12.34 EUR"}',
    );
    expect(wallet.balance, '12.34 EUR');
    expect(wallet.country, 'DE');
    expect(() => parseAureliaWallet('{}'), throwsException);
  });

  group('parsing', () {
    test('Steam sections skip bundles and broken entries', () {
      final sections = parseSteamFeatured(steamFeatured());
      expect(sections.map((s) => s.offers.length), [1, 0, 0]);
      expect(sections.first.offers.single.price!.percentOff, 75);
      expect(() => parseSteamFeatured('<html>'), throwsException);
    });

    test('Steam details are cleaned, and absent outside the region', () {
      final details = parseSteamGame(42, steamDetails())!;
      expect(details.offer.description, 'Fish & chips');
      expect(details.metacritic, 86);
      expect(parseSteamGame(42, steamDetails(success: false)), isNull);
    });

    test('Epic offers use the first real page slug', () {
      final found = parseEpicSearch(epicReply([
        epicItem('A'),
        epicItem('B')
          ..['catalogNs'] = null
          ..['urlSlug'] = '../evil?x',
        {'title': 'No id'},
      ]));
      expect(found.map((o) => o.url), [
        'https://store.epicgames.com/p/sample-game',
        'https://store.epicgames.com/',
      ]);
      expect(() => parseEpicSearch('{"errors":[]}'), throwsException);
    });

    test('giveaways are split into running and announced', () {
      final free = parseEpicFreeGames(
        epicReply([
          epicItem('Later',
              promotions: promotion(
                  '2026-12-29T16:00:00.000Z', '2026-12-30T16:00:00.000Z')),
          epicItem('Now',
              price: 0,
              promotions: promotion(
                  '2026-12-28T16:00:00.000Z', '2026-12-29T16:00:00.000Z')),
          epicItem('Over',
              promotions: promotion(
                  '2026-12-01T16:00:00.000Z', '2026-12-02T16:00:00.000Z')),
          epicItem('Discount',
              promotions: promotion(
                  '2026-12-28T16:00:00.000Z', '2026-12-29T16:00:00.000Z',
                  pays: 50)),
          epicItem('Nothing'),
        ]),
        now,
      );
      expect(free.map((o) => o.title), ['Now', 'Later']);
      expect(free.first.freeUntil, DateTime.utc(2026, 12, 29, 16));
      expect(free.last.freeFrom, DateTime.utc(2026, 12, 29, 16));
    });
  });

  group('client', () {
    test('sends the region to both stores and reuses fresh replies', () async {
      final fake = FakeStores();
      await fake.store.discover('TR');
      expect(fake.requests, hasLength(3));
      for (final (url, json) in fake.requests) {
        final country = url.queryParameters['cc'] ??
            url.queryParameters['country'] ??
            ((json as Map)['variables'] as Map)['country'];
        expect(country, 'TR');
      }
      await fake.store.discover('TR');
      expect(fake.requests, hasLength(3));
      await fake.store.discover('DE');
      expect(fake.requests, hasLength(6));
    });

    test('one store failing keeps the other and is retried', () async {
      final fake = FakeStores()..epicDown = true;
      final result = await fake.store.search('sample', 'DE');
      expect(result.items.map((o) => o.store).toSet(), {'Steam'});
      expect(result.errors.keys, ['Epic']);
      fake.epicDown = false;
      expect((await fake.store.search('sample', 'DE')).errors, isEmpty);
    });

    test('the other store matches on the exact title only', () async {
      final epic = StoreOffer(
          store: 'Epic', id: 'e', title: 'SAMPLE GAME', url: '');
      expect((await FakeStores().store.counterpart(epic, 'DE'))?.id, '42');
      final sequel =
          StoreOffer(store: 'Steam', id: '9', title: 'Sample Game 3', url: '');
      expect(await FakeStores().store.counterpart(sequel, 'DE'), isNull);
    });

    test('a paid edition wins over a free trial of the same name', () async {
      final store = Storefront(fetch: (url, {json}) async => (
            status: 200,
            body: epicReply([
              epicItem('Sample Game', price: 0, original: 0),
              epicItem('Sample Game', price: 500),
            ]),
          ));
      expect((await store.counterpart(offer, 'DE'))?.price?.current, 500);
    });
  });

  test('owned games are matched per store', () {
    const epic = StoreOffer(
        store: 'Epic', id: 'e', title: 'Sample Game', url: '');
    const entry = EpicEntry('app', 'Sample Game');
    expect(ownedGame(offer, [owned()])?.id, -42);
    expect(ownedGame(epic, [owned()]), isNull);
    // Steam art on an Epic game does not mean it is owned on Steam.
    final onEpic = owned(store: 'Epic', id: 5, epic: entry);
    expect(ownedGame(offer, [onEpic]), isNull);
    expect(ownedGame(epic, [onEpic])?.id, 5);
    expect(ownedGame(epic, [owned(epic: entry)])?.id, -42);
  });

  testWidgets('the header wallet shows the balance or stays out of the way',
      (tester) async {
    var signedIn = false;
    var broken = false;
    var known = true;
    DateTime? seenAt;
    final wallet = SteamWalletModel(
      signedIn: () async => signedIn,
      load: () async => broken
          ? throw Exception('offline')
          : known
              ? SteamWallet(balance: '12.34 EUR', country: 'DE', seenAt: seenAt)
              : null,
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: WalletLabel(wallet: wallet, onTap: () {})),
    ));
    for (final (login, fails, label) in [
      (false, false, null),
      (true, false, '12.34 EUR'),
      (true, true, 'Try again'),
      // The old account's balance must not outlive its session.
      (false, false, null),
    ]) {
      signedIn = login;
      broken = fails;
      await wallet.refresh();
      await tester.pump();
      expect(find.byType(Text), label == null ? findsNothing : findsOneWidget);
      if (label != null) expect(find.text(label), findsOneWidget);
    }

    signedIn = true;
    broken = known = false;
    await wallet.refresh();
    await tester.pump();
    expect(find.byType(Text), findsNothing);

    known = true;
    seenAt = DateTime.now().subtract(const Duration(hours: 3));
    await wallet.refresh();
    await tester.pump();
    expect(find.text('12.34 EUR'), findsOneWidget);
    expect(find.byTooltip(RegExp('as of 3 h ago')), findsOneWidget);
  });

  group('page', () {
    late FakeStores fake;
    late Config config;
    late List<Config> changes;
    late SteamWalletModel wallet;
    setUp(() {
      fake = FakeStores();
      config = Config.defaultConfig.copyWith(stores: ['Steam']);
      changes = [];
      wallet = SteamWalletModel(
        signedIn: () async => true,
        load: () async =>
            const SteamWallet(balance: '12.34 EUR', country: 'DE'),
      );
    });

    Future<void> show(WidgetTester tester, {bool active = true}) async {
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DiscoverView(
              active: active,
              config: config,
              onChange: changes.add,
              games: const [],
              wallet: wallet,
              onOpenGame: (_, _) {},
              store: fake.store,
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('asks for nothing until it is shown', (tester) async {
      await show(tester, active: false);
      expect(fake.requests, isEmpty);
      await show(tester);
      expect(fake.requests, isNotEmpty);
    });

    testWidgets('uses the wallet region until one is chosen', (tester) async {
      await show(tester);
      expect(find.text('Germany'), findsNothing);
      await wallet.refresh();
      await tester.pump();
      await tester.pump();
      expect(find.text('Germany'), findsOneWidget);
      expect(fake.requests.last.$1.toString() + jsonEncode(fake.requests.last.$2),
          contains('DE'));

      await tester.tap(find.text('Germany'));
      await tester.pumpAndSettle();
      expect(find.text('Automatic (Germany)'), findsOneWidget);
      await tester.ensureVisible(find.text('Türkiye'));
      await tester.tap(find.text('Türkiye'));
      await tester.pumpAndSettle();
      expect(changes.single.storeCountry, 'TR');

      config = changes.single;
      await show(tester);
      expect(find.text('Türkiye'), findsOneWidget);
    });

    testWidgets('searches both stores and opens a game', (tester) async {
      await show(tester);
      await tester.enterText(find.byType(TextField), 'sample');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(StoreOfferCard), findsNWidgets(3));

      await tester.tap(find.text('Sample Game™'));
      await tester.pumpAndSettle();
      expect(find.byType(StoreGameView), findsOneWidget);
      expect(find.text('Lowest price'), findsOneWidget);
      await tester.tap(find.text('Back to stores'));
      await tester.pumpAndSettle();
      expect(find.byType(StoreOfferCard), findsNWidgets(3));
    });

    testWidgets('says which store is down', (tester) async {
      fake.epicDown = true;
      await show(tester);
      expect(find.textContaining('Epic Games could not load'), findsOneWidget);
      expect(find.text('Steam specials'), findsOneWidget);
    });

    testWidgets('buying opens the store page of that offer', (tester) async {
      final opened = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StoreGameView(
              offer: offer,
              country: 'DE',
              store: fake.store,
              games: const [],
              onBack: () {},
              onOpenGame: (_, _) {},
              openUrl: (url) async {
                opened.add(url);
                return true;
              },
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      for (final label in ['Buy on Steam', 'Buy on Epic Games']) {
        await tester.ensureVisible(find.widgetWithText(CssButton, label));
        await tester.tap(find.widgetWithText(CssButton, label));
      }
      expect(opened, [
        'https://store.steampowered.com/app/42/',
        'https://store.epicgames.com/p/sample-game',
      ]);
    });
  });
}
