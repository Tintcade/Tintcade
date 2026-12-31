import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/pages/dialogs/gift_dialog.dart';
import 'package:tintcade/pages/discover.dart';
import 'package:tintcade/pages/reader.dart';
import 'package:tintcade/pages/store_browse.dart';
import 'package:tintcade/pages/store_cart.dart';
import 'package:tintcade/pages/store_game.dart';
import 'package:tintcade/pages/store_offer_card.dart';
import 'package:tintcade/platform.dart' show PlatformExceptionText;
import 'package:tintcade/price_record.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/css.dart' show CssText;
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
      'coming_soon': {
        'items': [
          {'id': 50, 'type': 0, 'name': 'Not yet', 'final_price': 0,
            'currency': currency},
        ],
      },
    });

String steamSpotlight() => jsonEncode({
      'large_capsules': [],
      'featured_win': [
        {'id': 42, 'type': 0, 'name': 'Sample Game', 'original_price': 5999,
          'final_price': 1499, 'currency': 'USD',
          'large_capsule_image': 'https://example.com/large.jpg'},
        {'id': 44, 'type': 0, 'name': 'Second Game', 'original_price': 999,
          'final_price': 999, 'currency': 'USD'},
      ],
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

String steamTagNames() => jsonEncode({
      'response': {
        'tags': [
          {'tagid': 19, 'name': 'Action'},
          {'tagid': 21, 'name': 'Adventure'},
        ],
      },
    });

String steamItems() => jsonEncode({
      'response': {
        'store_items': [
          {
            'appid': 42,
            'success': 1,
            'name': 'Sample Game',
            // The store can use a tag before the list has its name.
            'tagids': [21, 5, 19],
            'reviews': {
              'summary_filtered': {
                'review_count': 28980,
                'percent_positive': 97,
                'review_score_label': 'Very Positive',
              },
            },
            'best_purchase_option': {
              'packageid': 7,
              'final_price_in_cents': '1839',
              'original_price_in_cents': '2299',
              'formatted_final_price': '18,39€',
              'formatted_original_price': '22,99€',
              'user_can_purchase_as_gift': true,
            },
            'assets': {
              'asset_url_format': r'steam/apps/42/${FILENAME}?t=1',
              'header': 'abc/header.jpg',
            },
            'basic_info': {'short_description': 'Boats &amp; more'},
            'screenshots': {
              'all_ages_screenshots': [
                {'filename': 'steam/apps/42/x/ss_x.jpg?t=1'},
              ],
            },
          },
          {'appid': 43, 'success': 15, 'name': 'Hidden here'},
        ],
      },
    });

String steamReviewReply() => jsonEncode({
      'response': {
        'reviews': [
          {
            'review': '[b]Great[/b] [url=https://x.example]boats[/url]',
            'voted_up': true,
            'votes_up': 1200,
            'timestamp_created': 1797066898,
            'author': {'playtime_at_review': 90},
          },
          {'review': '[h1][/h1]', 'voted_up': false},
        ],
      },
    });

String steamRow(int id, String title, {String price = '', String more = ''}) =>
    '''<a href="https://store.steampowered.com/app/$id/x/" data-ds-appid="$id" class="search_result_row">
<img src="https://example.com/$id.jpg" ><span class="title">$title</span>
<span class="platform_img win"></span>$more
<div class="search_released responsive_secondrow">
 10 Oct, 2007 </div>$price</a>''';

String steamResults(Uri url) => jsonEncode({
      'success': 1,
      'total_count': url.queryParameters['start'] == '0' ? 51 : 51,
      'results_html': url.queryParameters['start'] == '0'
          ? steamRow(42, 'Sample &amp; Game',
                  more: '<span class="platform_img linux"></span>'
                      '<span class="search_review_summary positive" '
                      'data-tooltip-html="Very Positive&lt;br&gt;98% of the '
                      '86,062 user reviews for this game are positive."></span>',
                  price: '<div class="search_price" data-price-final="193">'
                      '<div class="discount_block" data-discount="80">'
                      '<div class="discount_original_price">9,69€</div>'
                      '<div class="discount_final_price">1,93€</div></div>'
                      '</div>') +
              steamRow(43, 'Later')
          : steamRow(42, 'Sample &amp; Game') + steamRow(44, 'Last'),
    });

class FakeStores {
  final requests = <(Uri, Object?)>[];
  bool epicDown = false;

  late final store = Storefront(now: () => now, fetch: answer);

  Future<({int status, String body})> answer(Uri url, {Object? json}) async {
    requests.add((url, json));
    if (url.host.contains('epicgames')) {
      if (epicDown) return (status: 503, body: '');
      return (status: 200, body: epicReply([epicItem('Sample Game')]));
    }
    return (
      status: 200,
      body: switch (url.path) {
        '/api/featuredcategories/' => steamFeatured(),
        '/api/featured/' => steamSpotlight(),
        '/api/storesearch/' => steamSearch(),
        '/search/results/' => steamResults(url),
        '/IStoreService/GetTagList/v1/' => steamTagNames(),
        '/IStoreBrowseService/GetItems/v1/' => steamItems(),
        '/IStoreQueryService/Query/v1/' => steamItems(),
        '/IUserReviewsService/GetAppReviews/v1/' => steamReviewReply(),
        '/api/1.0/games' => url.queryParameters['id'] == '9'
            ? '{"cheapestPriceEver":{"price":"5.99","date":1577335021}}'
            : '[{"gameID":"9","steamAppID":"42"}]',
        _ => steamDetails(),
      },
    );
  }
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
      expect(sections.map((s) => s.offers.length), [1, 0, 0, 1]);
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
      await fake.store.discover('TR', 'Steam');
      expect(fake.requests, hasLength(2));
      await fake.store.discover('TR', 'Epic');
      expect(fake.requests, hasLength(7));
      for (final (url, json) in fake.requests) {
        final country = url.queryParameters['cc'] ??
            url.queryParameters['country'] ??
            ((json as Map)['variables'] as Map)['country'];
        expect(country, 'TR');
      }
      await fake.store.discover('TR', 'Epic');
      expect(fake.requests, hasLength(7));
      await fake.store.discover('DE', 'Steam');
      expect(fake.requests, hasLength(9));
    });

    test('one store failing keeps the other and is retried', () async {
      final fake = FakeStores()..epicDown = true;
      expect(await fake.store.search('sample', 'DE', 'Steam'), hasLength(2));
      await expectLater(fake.store.search('sample', 'DE', 'Epic'),
          throwsA(isA<PlatformExceptionText>()));
      // Every list fails for the same reason, which is told once.
      expect((await fake.store.discover('DE', 'Epic')).errors, hasLength(1));
      fake.epicDown = false;
      expect(await fake.store.search('sample', 'DE', 'Epic'), hasLength(1));
      expect((await fake.store.discover('DE', 'Epic')).errors, isEmpty);
    });

    test('what Epic has no price for yet is not free', () {
      final offers = parseEpicSearch(
        epicReply([
          {
            ...epicItem('Later', price: 0, original: 0),
            'releaseDate': '2027-02-01T00:00:00.000Z',
          },
          {
            ...epicItem('Now', price: 0, original: 0),
            'releaseDate': '2026-02-01T00:00:00.000Z',
          },
        ]),
        now: now,
      );
      expect([for (final offer in offers) offer.price?.label], [null, 'Free']);
    });

    test('what is not out yet has no price, and previews have pictures',
        () async {
      final store = FakeStores().store;
      final front = await store.discover('US', 'Steam');
      final soon = front.items
          .singleWhere((section) => section.list == StoreList.upcoming)
          .offers
          .single;
      expect((soon.soon, soon.price), (true, null));
      final preview = (await store.steamPreviews([42, 43], 'US').last)[42]!;
      expect(preview.screenshots, [
        'https://shared.fastly.steamstatic.com/store_item_assets/'
            'steam/apps/42/x/ss_x.600x338.jpg?t=1',
      ]);
      expect(preview.description, 'Boats & more');
      expect(preview.offer?.price?.percentOff, 20);
      expect(preview.info.tags.first.name, 'Adventure');
    });

    test('the last front page is there without asking, and is no longer kept '
        'in memory', () async {
      final folder = Directory.systemTemp.createTempSync('stores');
      addTearDown(() => folder.deleteSync(recursive: true));
      final fake = FakeStores();
      var asked = 0;
      var down = false;
      var time = now;
      Storefront open() => Storefront(
            now: () => time,
            folder: () => folder,
            fetch: (url, {json}) {
              asked++;
              if (down) throw const SocketException('down');
              return fake.answer(url, json: json);
            },
          );
      expect(await open().lastFront('DE', 'Steam'), isNull);
      expect(asked, 0);
      final front = await open().discover('DE', 'Steam');
      final first = asked;
      expect(first, 2);
      // Files are written after the answer is there.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final files = folder.listSync().whereType<File>().toList();
      expect(files, hasLength(2));
      for (final file in files) {
        file.setLastModifiedSync(now);
      }

      // Tintcade is started again.
      time = now.add(const Duration(minutes: 5));
      expect((await open().discover('DE', 'Steam')).errors, isEmpty);
      expect(asked, first);
      time = now.add(const Duration(hours: 5));
      final last = await open().lastFront('DE', 'Steam');
      expect(asked, first);
      expect(last!.items.map((section) => section.list),
          front.items.map((section) => section.list));
      down = true;
      expect((await open().discover('DE', 'Steam')).errors, hasLength(1));
      expect(asked, first + 2);
      expect(await open().lastFront('US', 'Steam'), isNull);
      time = now.add(const Duration(days: 3));
      expect(await open().lastFront('DE', 'Steam'), isNull);
    });

    test('Steam\'s own markup becomes text and pictures', () {
      final blocks = storeText(
        '[img src="{STEAM_APP_IMAGE}/extras/a.webp" width="6"][/img]'
        '[h2][b]Sail[/b][/h2][p]Find [url=https://x.y]islands[/url].[/p]'
        '[img src="{STEAM_APP_IMAGE}/extras/b.avif"][/img]\r\n\r\n'
        '[list][*]One &amp; only[*][p]Two[/p][/*][/list]',
        42,
      );
      expect([for (final block in blocks) (block.type, block.text)], [
        (
          'img',
          'https://shared.fastly.steamstatic.com/store_item_assets/'
              'steam/apps/42/extras/a.webp',
        ),
        ('h', 'Sail'),
        ('p', 'Find islands.'),
        ('li', 'One & only'),
        ('li', 'Two'),
      ]);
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

  group('the community', () {
    test('a game comes with its tags, reviews and gift', () async {
      final info = (await FakeStores().store.steamInfo(42, 'DE'))!;
      expect(info.tags.map((tag) => tag.name), ['Adventure', 'Action']);
      expect((info.rating, info.positive, info.reviews, info.giftPackage),
          ('Very Positive', 97, 28980, 7));
    });

    test('a search asks for what was chosen, and reads its rows', () async {
      final fake = FakeStores();
      final page = await fake.store.browse(
        const StoreQuery(
          term: 'boats',
          tags: [(id: 19, name: 'Action'), (id: 21, name: 'Adventure')],
          players: {9},
          features: {22, 28},
          sort: StoreSort.cheap,
          specials: true,
          maxPrice: 0,
          linux: true,
        ),
        'DE',
        start: 0,
      );
      final asked = fake.requests.single.$1.queryParameters;
      expect(
        [
          for (final key in const [
            'term', 'tags', 'category3', 'category2', 'sort_by', //
            'specials', 'maxprice', 'os', 'cc', 'filter',
          ])
            asked[key],
        ],
        ['boats', '19,21', '9', '22,28', 'Price_ASC', '1', 'free', 'linux',
          'DE', null],
      );
      expect(page.total, 51);
      final [game, later] = page.games;
      expect((game.offer.title, game.released, game.linux),
          ('Sample & Game', '10 Oct, 2007', true));
      expect((game.rating, game.positive, game.reviews),
          ('Very Positive', 98, 86062));
      expect((game.offer.price!.label, game.offer.price!.originalLabel,
          game.offer.price!.percentOff), ('1,93€', '9,69€', 80));
      expect((later.offer.price, later.offer.soon, later.rating),
          (null, true, ''));
    });

    test('a list goes on where it ended, and knows no game twice', () async {
      final fake = FakeStores();
      final model = BrowseModel(fake.store, const StoreQuery())..start('DE');
      await pumpEventQueue();
      expect((model.games.length, model.done), (2, false));
      await model.more();
      expect(model.games.map((game) => game.offer.id), ['42', '43', '44']);
      expect(model.done, isTrue);
      final asked = fake.requests.length;
      await model.more();
      model.start('DE');
      expect(fake.requests, hasLength(asked));
      model.start('TR');
      await pumpEventQueue();
      expect(fake.requests.last.$1.queryParameters['cc'], 'TR');
      model.dispose();
    });

    test('a list that is there at once is sorted here', () async {
      FoundGame game(String title, int cents, int before) => FoundGame(
            StoreOffer(
              store: 'Steam',
              id: title,
              title: title,
              url: '',
              price: StorePrice(
                  current: cents, original: before, currency: 'EUR'),
            ),
          );
      final model = BrowseModel.fixed(
        FakeStores().store,
        'Wishlist',
        (_) async => [game('b', 300, 300), game('a', 500, 900), game('c', 1, 1)],
      )..start('DE');
      await pumpEventQueue();
      String shown() => model.games.map((game) => game.offer.title).join();
      expect(shown(), 'bac');
      model.change(model.query.copyWith(sort: StoreSort.name));
      expect(shown(), 'abc');
      model.change(model.query.copyWith(sort: StoreSort.cheap));
      expect(shown(), 'cba');
      model.change(model.query.copyWith(specials: true));
      expect(shown(), 'a');
      model.dispose();
    });

    test('a share of good reviews has Steam\'s words', () {
      expect([
        for (final (good, all) in [
          (980, 1000), (90, 100), (9, 10), (75, 100), (50, 100), (30, 100), //
          (10, 1000), (3, 5),
        ])
          reviewWords(good, all),
      ], [
        'Overwhelmingly Positive', 'Very Positive', 'Positive', //
        'Mostly Positive', 'Mixed', 'Mostly Negative',
        'Overwhelmingly Negative', '',
      ]);
    });

    test('reviews lose their markup, and empty ones are left out', () async {
      final fake = FakeStores();
      final review = (await fake.store
              .steamReviews(42, reviewLanguages('tr')))
          .single;
      expect((review.text, review.hours, review.helpful),
          ('Great boats', 1.5, 1200));
      expect(fake.requests.single.$1.queryParameters['input_json'],
          contains('["turkish","english"]'));
      expect(reviewLanguages('xx'), ['english']);
    });
  });

  group('seen prices', () {
    var day = DateTime(2026, 12, 1);
    StoreOffer at(int amount, {String id = '42', String currency = 'EUR'}) =>
        StoreOffer(
          store: 'Steam',
          id: id,
          title: 'x',
          url: '',
          price: StorePrice(
              current: amount, original: amount, currency: currency),
        );
    tearDown(() {
      if (PriceRecord.file().existsSync()) PriceRecord.file().deleteSync();
    });

    test('only changes are kept, and they survive a restart', () async {
      final record = PriceRecord(now: () => day);
      for (final amount in [3000, 3000, 1000, 2000]) {
        await record.add([at(amount), at(5, currency: '')]);
        day = day.add(const Duration(days: 1));
      }
      final seen = await PriceRecord().of(at(2000));
      expect(seen.map((s) => s.price.current), [3000, 1000, 2000]);
      expect(lowestSeen(seen)!.day, DateTime(2026, 12, 3));
      expect(await PriceRecord().of(at(1, currency: 'TRY')), isEmpty);
    });

    test('the record stays small and never loses the lowest', () async {
      final record = PriceRecord(now: () => day);
      for (var i = 0; i < 40; i++) {
        await record.add([at(i == 3 ? 1 : 1000 + i)]);
      }
      final seen = await record.of(at(1));
      expect(seen, hasLength(PriceRecord.maxChanges));
      expect(lowestSeen(seen)!.price.current, 1);
      await record.add([for (var i = 0; i < 700; i++) at(5, id: 'g$i')]);
      expect(jsonDecode(PriceRecord.file().readAsStringSync()),
          hasLength(PriceRecord.maxGames));
    });

    test('a broken file starts again', () async {
      PriceRecord.file().writeAsStringSync('{"a": 1');
      final record = PriceRecord(now: () => day);
      await record.add([at(5)]);
      expect(await record.of(at(5)), hasLength(1));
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
      (true, false, '€12.34'),
      (true, true, 'Try again'),
      // The old account's balance must not outlive its session.
      (false, false, null),
    ]) {
      signedIn = login;
      broken = fails;
      await wallet.refresh();
      await tester.pump();
      expect(find.byType(CssText), label == null ? findsNothing : findsOneWidget);
      if (label != null) expect(find.text(label), findsOneWidget);
    }

    signedIn = true;
    broken = known = false;
    await wallet.refresh();
    await tester.pump();
    expect(find.byType(CssText), findsNothing);

    known = true;
    seenAt = DateTime.now().subtract(const Duration(hours: 3));
    await wallet.refresh();
    await tester.pump();
    expect(find.text('€12.34'), findsOneWidget);
    expect(find.byTooltip(RegExp('as of 3 h ago')), findsOneWidget);
  });

  test('a balance has the sign of its currency', () {
    for (final (balance, shown) in [
      ('12.34 USD', r'$12.34'),
      (r'$12.34 USD', r'$12.34'),
      ('₹1,234.50', '₹1,234.50'),
      ('12,34€', '12,34€'),
      (r'CDN$ 5.00', r'CDN$ 5.00'),
      ('5.00 CHF', '5.00 CHF'),
    ]) {
      expect(shortBalance(balance), shown);
    }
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

    Future<void> show(
      WidgetTester tester, {
      bool active = true,
      String shop = 'Steam',
    }) async {
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DiscoverView(
              shop: shop,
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

    testWidgets('searches the store it shows, and opens a game',
        (tester) async {
      await show(tester);
      await tester.enterText(find.byType(TextField), 'sample');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('See all results for “sample”'), findsOneWidget);
      await tester.tap(find.text('Sample Game™'));
      await tester.pumpAndSettle();
      expect(find.byType(StoreGameView), findsOneWidget);
      expect(find.text('Lowest price'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(StoreGameView), findsNothing);

      // The arrows choose, and what was chosen is not chosen the next time.
      await tester.enterText(find.byType(TextField), 'sample');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.byType(StoreGameView), findsOneWidget);
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Results for “sample”'), findsOneWidget);
      expect(find.text('Sample & Game'), findsOneWidget);
      // The rest of the list came with the end of the page.
      expect(find.text('Last'), findsOneWidget);
      // The same words in the other store.
      await show(tester, shop: 'Epic');
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Results for “sample”'), findsOneWidget);
      expect(find.text('Sample Game'), findsOneWidget);
    });

    testWidgets('a list is narrowed down, and is as it was after a game',
        (tester) async {
      await show(tester);
      await tester.tap(find.text('Browse more').first);
      await tester.pumpAndSettle();
      Map<String, String> asked() => fake.requests
          .lastWhere((request) => request.$1.path == '/search/results/')
          .$1
          .queryParameters;
      expect(asked()['specials'], '1');
      await tester.tap(find.text('Linux'));
      await tester.pumpAndSettle();
      expect(asked()['os'], 'linux');
      await tester.tap(find.text('Under 20'));
      await tester.pumpAndSettle();
      expect(asked()['maxprice'], '20');

      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(find.byType(StoreGameView), findsOneWidget);
      final before = fake.requests.length;
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Later'), findsOneWidget);
      expect(fake.requests, hasLength(before));
    });

    testWidgets('the discovery queue goes from game to game', (tester) async {
      await show(tester);
      await tester.ensureVisible(find.text('Explore'));
      await tester.tap(find.text('Explore'));
      await tester.pumpAndSettle();
      expect(find.text('Next in queue (1 of 2)'), findsOneWidget);
      await tester.tap(find.text('Next in queue (1 of 2)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finish the queue'));
      await tester.pumpAndSettle();
      expect(find.byType(StoreGameView), findsNothing);
      expect(find.text('Special offers'), findsWidgets);
    });

    testWidgets('browses a category and returns', (tester) async {
      await show(tester);
      await tester.tap(find.text('Categories'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Action').last);
      await tester.pumpAndSettle();
      expect(find.text('51 games'), findsOneWidget);

      // A tag on a game's page leads to the same place.
      await tester.tap(find.text('Sample & Game'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('97% of 28,980 reviews recommend it'), findsOneWidget);
      await tester.tap(find.text('Adventure'));
      await tester.pumpAndSettle();
      expect(find.byType(StoreGameView), findsNothing);
      expect(find.text('Adventure'), findsWidgets);
      expect(find.text('51 games'), findsOneWidget);
      await tester.tap(find.text('Your store'));
      await tester.pumpAndSettle();
      expect(find.text('Special offers'), findsWidgets);
    });

    testWidgets('reviews are only loaded once they are close', (tester) async {
      Iterable<Uri> asked() => fake.requests
          .map((request) => request.$1)
          .where((url) =>
              url.path.contains('Reviews') &&
              url.queryParameters['input_json']!.contains('languages'));
      await show(tester);
      await tester.tap(find.text('Sample Game').first);
      tester.view.physicalSize = const Size(1280, 500);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(asked(), isEmpty);
      // The page gets longer while its parts arrive.
      for (var i = 0; i < 3; i++) {
        await tester.drag(find.byType(SingleChildScrollView).first,
            const Offset(0, -4000));
        await tester.pumpAndSettle();
      }
      expect(asked(), hasLength(1));
      expect(find.text('Great boats'), findsOneWidget);
      await tester.ensureVisible(find.text('Negative'));
      await tester.tap(find.text('Negative'));
      await tester.pumpAndSettle();
      expect(asked().last.queryParameters['input_json'],
          contains('"review_type":2'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the cart lists what is in it and lets go of it',
        (tester) async {
      final cart = StoreCart(
        load: (_) async => (
          items: const [
            (line: 1, package: 7, price: '18,39€', gift: null),
            (
              line: 2,
              package: 8,
              price: '5,00€',
              gift: (
                account: '39734283',
                name: 'Juno',
                message: '',
                sentiment: '',
                signature: '',
                sendAt: null,
                private: false,
              ),
            ),
          ],
          total: '23,39€',
        ),
        remove: (line, _) async =>
            (items: const <SteamCartItem>[], total: ''),
      );
      await cart.load('DE');
      expect((cart.holds(7), cart.holds(8)), (true, false));
      final opened = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CartDialog(
            store: fake.store,
            country: 'DE',
            cart: cart,
            openUrl: (url) async {
              opened.add(url);
              return false;
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('23,39€'), findsOneWidget);
      expect(find.text('Gift for Juno'), findsOneWidget);
      await tester.tap(find.text('Check out on Steam'));
      await tester.pumpAndSettle();
      expect(opened, ['https://store.steampowered.com/cart']);
      await tester.tap(find.text('Remove').first);
      await tester.pumpAndSettle();
      expect(find.text('Your cart is empty.'), findsOneWidget);
    });

    testWidgets('a gift is put in the cart before the browser opens',
        (tester) async {
      final calls = <String>[];
      final opened = <String>[];
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: GiftDialog(
            appid: 42,
            package: 7,
            title: 'Sample Game',
            country: 'DE',
            people: () async => (
              me: null,
              friends: const [
                SteamPerson(id: '76561198000000011', name: 'Juno'),
                SteamPerson(id: '76561198000000012', name: 'Mira'),
              ],
              requests: const <SteamPerson>[],
              sent: const <SteamPerson>[],
              blocked: const <SteamPerson>[],
              recent: const <SteamPerson>[],
            ),
            call: (method, fields) async {
              calls.add(method);
              return protoDecode(protoEncode({
                1: {
                  2: {1: 39734283, 2: 0},
                },
              }));
            },
            openUrl: (url) async {
              opened.add(url);
              return true;
            },
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to Steam cart'));
      await tester.pumpAndSettle();
      expect(calls, hasLength(1));
      expect(find.text('Mira'), findsNothing);
      expect(find.text('Sent right after you pay'), findsOneWidget);
      await tester.tap(find.text('+1 week'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sent on '), findsOneWidget);
      for (var i = 0; i < 7; i++) {
        await tester.tap(find.text('−1 day'));
        await tester.pump();
      }
      expect(find.text('Sent right after you pay'), findsOneWidget);
      await tester.tap(find.text('Juno'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to Steam cart'));
      await tester.pump();
      expect(calls.last, 'AccountCart.AddItemsToCart');
      expect(opened, ['https://store.steampowered.com/cart']);
      await tester.pumpAndSettle();
    });

    testWidgets('says which store is down', (tester) async {
      fake.epicDown = true;
      await show(tester, shop: 'Epic');
      expect(find.textContaining('Epic Games could not load'), findsOneWidget);
      await show(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('could not load'), findsNothing);
      expect(find.text('Special offers'), findsWidgets);
    });

    testWidgets('the front page goes from one game to the next by itself',
        (tester) async {
      await show(tester);
      await tester.pump(const Duration(seconds: 1));
      final spotlight = find.bySemanticsLabel('Second Game');
      expect(find.text('Second Game'), findsNothing);
      expect(spotlight, findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Second Game'), findsOneWidget);
      // Not while nobody sees it.
      await show(tester, active: false);
      await tester.pump(const Duration(seconds: 8));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Second Game'), findsOneWidget);

      await tester.ensureVisible(find.text('Popular upcoming'));
      await tester.tap(find.text('Popular upcoming'));
      await tester.pumpAndSettle();
      expect(find.text('Not yet'), findsWidgets);
      expect(find.text('Coming soon'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Epic has a front page of its own', (tester) async {
      await show(tester, shop: 'Epic');
      await tester.pump(const Duration(seconds: 1));
      for (final title in ['Epic savings', 'New releases', 'Free to play']) {
        expect(find.text(title), findsOneWidget);
      }
      expect(find.text('Categories'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('the lowest price needs the right game and a real answer', () async {
      final lowest = (await fake.store.lowestPrice(42))!;
      expect(lowest.price.label, r'$5.99');
      expect(lowest.day, DateTime.utc(2019, 12, 26, 4, 37, 1));
      expect(await fake.store.lowestPrice(43), isNull);
      expect(parseLowestPrice(const {}), isNull);
      final other = Storefront(fetch: (_, {json}) async => (status: 429, body: ''));
      await expectLater(
          other.lowestPrice(42), throwsA(isA<PlatformExceptionText>()));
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
              onHome: () {},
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
      expect(find.text('Lowest price ever: \$5.99'), findsOneWidget);
      expect(find.textContaining('December 2019'), findsOneWidget);
      for (final label in [
        'Buy on Steam',
        'Buy on Epic Games',
      ]) {
        await tester.ensureVisible(find.widgetWithText(CssButton, label));
        await tester.tap(find.widgetWithText(CssButton, label));
      }
      expect(opened, [
        'https://store.steampowered.com/app/42/',
        'https://store.epicgames.com/p/sample-game',
      ]);
    });

    testWidgets('a free game is added without the browser', (tester) async {
      final opened = <String>[];
      final asked = <int>[];
      var added = 0;
      var refuse = true;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StoreGameView(
              offer: StoreOffer(
                store: 'Steam',
                id: '42',
                title: 'Sample Game',
                url: 'https://store.steampowered.com/app/42/',
                price: const StorePrice(current: 0, original: 0, currency: 'USD'),
              ),
              country: 'DE',
              store: fake.store,
              games: const [],
              wishes: true,
              onHome: () {},
              onOpenGame: (_, _) {},
              onAdded: () => added++,
              addFree: (appid, title) async {
                asked.add(appid);
                if (refuse) throw PlatformExceptionText('Not in your country.');
              },
              openUrl: (url) async {
                opened.add(url);
                return true;
              },
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final button = find.widgetWithText(CssButton, 'Add to library');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(asked, [42]);
      expect(added, 0);
      refuse = false;
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(added, 1);
      expect(find.widgetWithText(CssButton, 'In your library'), findsOneWidget);
      expect(opened, isEmpty);
      await tester.pump(const Duration(seconds: 10));
    });

    for (final width in [680.0, 1200.0]) {
      testWidgets('SteamDB fits a window of $width', (tester) async {
        tester.view.physicalSize = Size(width, 600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final read = <String>[];
        final page = readerLinks.page;
        addTearDown(() => readerLinks.page = page);
        readerLinks.page = (url, {country = ''}) async {
          read.add(url);
          return SteamWebPage(OverlayPage(title: 'Sample Game', url: url));
        };
        await tester.pumpWidget(const MaterialApp(
          home: Scaffold(
            body: Column(children: [
              SteamDbRow(appid: 42),
              SteamDbChip(appid: 42),
            ]),
          ),
        ));
        expect(tester.takeException(), isNull);
        await tester.tap(find.byType(SteamDbChip));
        await tester.pumpAndSettle();
        expect(read, ['https://steamdb.info/app/42/']);
        expect(find.text('Sample Game'), findsWidgets);
      });
    }
  });
}
