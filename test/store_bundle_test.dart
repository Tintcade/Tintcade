import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/pages/reader.dart';
import 'package:tintcade/pages/store_browse.dart';
import 'package:tintcade/pages/store_bundle.dart';
import 'package:tintcade/pages/store_cart.dart';
import 'package:tintcade/storefront.dart';

Map<String, Object?> _app(int id, String name) => {
      'appid': id,
      'success': 1,
      'name': name,
      'best_purchase_option': {
        'final_price_in_cents': '500',
        'formatted_final_price': r'$5.00',
      },
    };

FoundGame _found(int id) => FoundGame(
      StoreOffer(
        store: 'Steam',
        id: '$id',
        title: 'Game $id',
        url: 'https://store.steampowered.com/app/$id/',
      ),
    );

void main() {
  final requests = <String>[];
  var sold = true;
  Storefront open() => Storefront(fetch: (url, {json}) async {
    requests.add(Uri.decodeComponent('$url'));
    return (
      status: 200,
      body: jsonEncode({
        'response': {
          'store_items': [
            sold
                ? {
                    'id': 232,
                    'success': 1,
                    'item_type': 2,
                    'name': 'Harbour Pack',
                    'best_purchase_option': {
                      'bundleid': 232,
                      'final_price_in_cents': '900',
                      'original_price_in_cents': '1000',
                      'formatted_final_price': r'$9.00',
                      'formatted_original_price': r'$10.00',
                      'discount_pct': 10,
                      'bundle_discount_pct': 10,
                    },
                    'included_items': {
                      'included_apps': [
                        _app(1, 'Lantern Coast'),
                        _app(2, 'Gull Trouble'),
                      ],
                    },
                  }
                : {'id': 232, 'success': 15, 'name': ''},
          ],
        },
      }),
    );
  });

  late Storefront store;
  setUp(() {
    store = open();
    requests.clear();
    sold = true;
  });

  Future<void> show(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  test('links to bundles and packages', () {
    expect(storeLinkBundle('https://store.steampowered.com/bundle/232/Valve/'),
        (id: 232, package: false));
    expect(storeLinkBundle('https://store.steampowered.com/sub/469'),
        (id: 469, package: true));
    expect(storeLinkBundle('https://store.steampowered.com/app/469'), isNull);
  });

  testWidgets('a bundle shows its games and goes into the cart', (tester) async {
    final added = <int>[];
    final cart = StoreCart(add: (package, country) async {
      added.add(package);
      return (
        items: [(line: 1, package: package, price: r'$9.00', gift: null)],
        total: r'$9.00',
      );
    });
    await show(
      tester,
      StoreBundleView(
        id: 232,
        package: false,
        country: 'US',
        games: const [],
        store: store,
        cart: cart,
      ),
    );
    expect(requests.first, contains('"bundleid":232'));
    expect(find.text('Lantern Coast'), findsOneWidget);
    expect(find.text('Gull Trouble'), findsOneWidget);
    expect(find.text('10% off for buying all of it together'), findsOneWidget);
    await tester.tap(find.text('Add to cart'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // Bundles are counted below zero.
    expect(added, [-232]);
    expect(find.text('Your Steam cart'), findsOneWidget);
    expect(find.text('Item -232'), findsNothing);
  });

  testWidgets('a bundle that is gone says so', (tester) async {
    sold = false;
    await show(
      tester,
      StoreBundleView(
        id: 232,
        package: false,
        country: 'US',
        games: const [],
        store: store,
      ),
    );
    expect(find.text('Steam does not sell this here.'), findsOneWidget);
  });

  testWidgets('a demo is added and then installed', (tester) async {
    final added = <int>[];
    final installed = <Game>[];
    readerLinks.install = installed.add;
    addTearDown(() => readerLinks.install = null);
    await show(
      tester,
      DemoCard(
        demo: 77,
        title: 'Lantern Coast',
        games: const [],
        onOpenGame: (_, _) {},
        add: (appid, _) async => added.add(appid),
      ),
    );
    await tester.tap(find.text('Install demo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(added, [77]);
    expect((installed.single.id, installed.single.name),
        (-77, 'Lantern Coast Demo'));
  });

  testWidgets('a game is dragged down the wishlist and put on top of it',
      (tester) async {
    final orders = <List<int>?>[];
    final model = BrowseModel.fixed(
      store,
      'Your wishlist',
      (_) async => [for (final id in [1, 2, 3]) _found(id)],
      arrange: (order) async => orders.add(order),
    );
    await show(
      tester,
      SingleChildScrollView(
        child: StoreBrowse(
          model: model,
          country: 'US',
          games: const [],
          onOpen: (_) {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final handles = find.byType(Draggable<FoundGame>);
    expect(handles, findsNWidgets(3));
    final drag = await tester.startGesture(tester.getCenter(handles.first));
    await drag.moveBy(const Offset(0, 30));
    await tester.pump();
    await drag.moveTo(tester.getCenter(find.text('Game 3')));
    await tester.pump();
    await drag.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(orders.last, [2, 3, 1]);
    // The first one is there already.
    expect(find.byTooltip('To the top'), findsNWidgets(2));
    await tester.tap(find.byTooltip('To the top').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(orders.last, [1, 2, 3]);
  });

  test('a list is put into the order of the user', () async {
    final orders = <List<int>?>[];
    final model = BrowseModel.fixed(
      store,
      'Your wishlist',
      (_) async => [
        for (final id in [1, 2, 3]) _found(id),
      ],
      arrange: (order) async => orders.add(order),
    );
    model.start('US');
    await pumpEventQueue();
    final [first, _, last] = model.games;
    await model.move(last);
    await model.move(first, model.games.last);
    expect(orders, [
      [3, 1, 2],
      [3, 2, 1],
    ]);
    model.change(model.query.copyWith(sort: StoreSort.name));
    expect(model.arranges, isFalse);
  });
}
