import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:tintcade/art_cache.dart';
import 'package:tintcade/shelves.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/pages/library_tile.dart';
import 'package:tintcade/pages/library_collections.dart';
import 'package:tintcade/library_filter.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/game_menu.dart';
import 'package:tintcade/pages/library.dart';
import 'package:tintcade/pages/library_sidebar.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/widgets.dart';

Game _game(int appid, {String? playtime, bool installed = false}) => Game(
      id: -appid,
      name: 'Game $appid',
      store: 'Steam',
      steamAppId: appid,
      installed: installed,
      favorite: false,
      art: GameArt(),
      playtime: playtime,
      description: '',
      genres: [],
    );

void main() {
  group('pictures', () {
    late Directory steam;
    late List<List<int>> asked;
    late SteamArt art;
    setUp(() {
      steam = Directory.systemTemp.createTempSync('tintcade-art-');
      asked = [];
      art = SteamArt(
        root: () async => steam.path,
        ask: (appids) async {
          asked.add(appids);
          return {
            7: {'library_capsule': 'https://example.com/7.jpg'},
          };
        },
      );
    });
    tearDown(() => steam.deleteSync(recursive: true));

    void put(String path) =>
        File('${steam.path}/appcache/librarycache/$path')
          ..createSync(recursive: true);

    test('are taken from where Steam keeps them', () async {
      final icon = 'a' * 40;
      put('1/library_600x900.jpg');
      put('1/$icon.jpg');
      put('2/abc/library_capsule.jpg');
      put('2/def/library_header.jpg');
      Future<String?> found(String url) async =>
          (await art.onDisk(url))?.path.split('/librarycache/').last;
      expect(await found(coverUrl(1)), '1/library_600x900.jpg');
      expect(await found(steamIconUrl(1)), '1/$icon.jpg');
      expect(await found(coverUrl(2)), '2/abc/library_capsule.jpg');
      expect(await found(wideUrl(2)), '2/def/library_header.jpg');
      expect(await found(heroUrl(2)), isNull);
      expect(await found(coverUrl(3)), isNull);
      expect(await found('https://example.com/1/header.jpg'), isNull);
    });

    test('are asked for together, and once', () async {
      expect(
        await Future.wait([
          art.elsewhere(coverUrl(7)),
          art.elsewhere(coverUrl(8)),
          art.elsewhere('https://example.com/a.jpg'),
        ]),
        ['https://example.com/7.jpg', null, null],
      );
      expect(await art.elsewhere(wideUrl(7)), isNull);
      expect(asked, [
        [7, 8],
      ]);
    });

    test('have the address Steam tells', () {
      final found = parseSteamArt(jsonEncode({
        'response': {
          'store_items': [
            {
              'appid': 9,
              'assets': {
                'asset_url_format': r'steam/apps/9/${FILENAME}?t=1',
                'library_capsule': 'portrait.png',
                'header': 'ab/header.jpg',
              },
            },
            {'id': 3, 'success': 15},
          ],
        },
      }));
      expect(found.keys, [9]);
      expect(found[9], {
        'header': 'https://shared.fastly.steamstatic.com/store_item_assets/'
            'steam/apps/9/ab/header.jpg?t=1',
      });
    });
  });

  test('how the library was left is kept', () {
    final config = Config.defaultConfig.copyWith(
      library: Config.defaultConfig.library.copyWith(
        filter: 'collection:Cozy',
        sort: 'Playtime',
        covers: 'Large',
        opened: ['Steam'],
        closed: ['Stores'],
        narrow: true,
      ),
    );
    final again = normalizeConfig(jsonDecode(jsonEncode(config))).library;
    expect(
      (again.filter, again.sort, again.covers, again.opened.single),
      ('collection:Cozy', 'Playtime', 'Large', 'Steam'),
    );
    expect((again.closed.single, again.narrow), ('Stores', true));
    final broken = normalizeConfig({
      'library': {'covers': 'Huge', 'filter': 3},
    }).library;
    expect((broken.filter, broken.covers), ('All', 'Medium'));
  });

  Widget page({
    String filter = 'All',
    ValueChanged<String>? setFilter,
    String sort = '',
    String covers = 'Medium',
    void Function(int id)? onOpen,
    List<String> opened = const [],
    void Function({
      String? sort,
      String? covers,
      List<String>? opened,
      List<String>? closed,
      bool? narrow,
    })? onLook,
    List<String> closed = const [],
    bool narrow = false,
    ValueChanged<Game>? onPlay,
    void Function(Game game, Offset at, VoidCallback? onSelect)? onMenu,
    LibraryFilter wanted = const LibraryFilter(),
    ValueChanged<LibraryFilter>? onWanted,
    void Function(List<Game> games, bool on)? onFavorite,
    void Function(List<Game> games, Offset at)? onManyMenu,
  }) =>
      MaterialApp(
        home: Scaffold(
          body: LibraryView(
            games: [
              _game(1, playtime: '2h'),
              _game(2, playtime: '9h'),
              _game(3)..favorite = true,
            ],
            loaded: true,
            filter: filter,
            setFilter: setFilter ?? (_) {},
            sort: sort,
            covers: covers,
            opened: opened,
            onLook: onLook,
            closed: closed,
            narrow: narrow,
            onPlay: onPlay,
            onOpen: (id, _) => onOpen?.call(id),
            onMenu: onMenu,
            wanted: wanted,
            onWanted: onWanted,
            onFavorite: onFavorite,
            onManyMenu: onManyMenu,
            scrollController: ScrollController(),
          ),
        ),
      );

  testWidgets('the library is shown as it was left', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(page(sort: 'Playtime'));
    expect(find.text('3 games'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Game 2')).dx,
      lessThan(tester.getTopLeft(find.text('Game 1')).dx),
    );
    // A collection that is gone.
    await tester.pumpWidget(page(filter: 'collection:Gone'));
    expect(find.text('3 games'), findsOneWidget);
    await tester.pumpWidget(page(filter: 'Not played'));
    expect(find.text('1 game'), findsOneWidget);
    expect(find.text('Game 3'), findsOneWidget);
    int? opened;
    await tester.pumpWidget(page(filter: 'Not played', onOpen: (id) => opened = id));
    await tester.tap(find.byTooltip('Random game'));
    expect(opened, -3);
    await tester.pumpAndSettle();
  });

  testWidgets('a category lists its games', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    List<String>? next;
    int? game;
    await tester.pumpWidget(page(
      onLook: ({sort, covers, opened, closed, narrow}) => next = opened,
    ));
    // Only those with games in them, but always these.
    expect(find.bySemanticsLabel(RegExp('^Not installed, 3')), findsOneWidget);
    expect(find.text('Favorites'), findsOneWidget);
    expect(find.text('Hidden'), findsNothing);
    expect(find.text('Stores'), findsNothing);
    // The large ones are only shown as covers.
    expect(find.bySemanticsLabel(RegExp('^List ')), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('List Favorites'));
    expect(next, ['Favorites']);
    await tester.pumpWidget(page(
      opened: ['Favorites'],
      onOpen: (id) => game = id,
      onLook: ({sort, covers, opened, closed, narrow}) => next = opened,
    ));
    await tester.pump(const Duration(seconds: 1));
    final row = find.descendant(
      of: find.byType(LibrarySidebar),
      matching: find.text('Game 3'),
    );
    await tester.tap(row);
    expect(game, -3);
    final before = tester.getTopLeft(row).dy;
    await tester.tap(find.bySemanticsLabel('Close Favorites'));
    expect(next, isEmpty);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(row, findsOneWidget);
    expect(tester.getTopLeft(row).dy, closeTo(before, 1));
    await tester.pumpAndSettle();
  });

  testWidgets('a collection unfolds, and covers follow the choice',
      (tester) async {
    tester.view.physicalSize = const Size(860, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var opened = <String>[];
    var filter = 'All';
    late StateSetter change;
    await tester.pumpWidget(StatefulBuilder(builder: (context, setState) {
      change = setState;
      return page(
        filter: filter,
        opened: opened,
      );
    }));
    await tester.pumpAndSettle();
    final row = find.descendant(
      of: find.byType(LibrarySidebar),
      matching: find.text('Game 3'),
    );
    expect(row, findsNothing);
    change(() => opened = ['Favorites']);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    double opacity() => tester
        .widgetList<Opacity>(find.ancestor(
          // The first one stands in for an icon in the sidebar.
          of: find.byType(Cover).last,
          matching: find.byType(Opacity),
        ))
        .last
        .opacity;
    expect(opacity(), 1);
    change(() => filter = 'Installed');
    change(() => filter = 'Favorites');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(opacity(), inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(opacity(), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('order and size are chosen', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chosen = <String?>[];
    void look({
      String? sort,
      String? covers,
      List<String>? opened,
      List<String>? closed,
      bool? narrow,
    }) =>
        chosen.addAll([sort, covers]);
    await tester.pumpWidget(page(onLook: look));
    final width = tester.getSize(find.byType(Cover).first).width;
    await tester.tap(find.byTooltip('Large covers'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name (A–Z)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Playtime'));
    await tester.pumpAndSettle();
    expect(chosen, [null, 'Large', 'Playtime', null]);
    await tester.pumpWidget(page(covers: 'Large'));
    expect(
      tester.getSize(find.byType(Cover).first).width,
      greaterThan(width * 1.4),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('several games are selected and dragged', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    int? opened;
    List<int>? liked;
    List<int>? many;
    await tester.pumpWidget(page(
      onOpen: (id) => opened = id,
      onFavorite: (games, on) => liked = [for (final game in games) game.id],
      onManyMenu: (games, _) => many = [for (final game in games) game.id],
    ));
    await tester.pumpAndSettle();
    final tiles = find.byType(LibraryTile);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.tap(tiles.at(0));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(tiles.at(2));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(find.text('3 selected'), findsOneWidget);
    await tester.tap(tiles.at(1));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    expect(opened, isNull);
    await tester.tap(tiles.at(0), buttons: kSecondaryButton);
    expect(many, [-1, -3]);

    final drag = await tester.startGesture(
      tester.getCenter(tiles.at(2)),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(find.text('2 games'), findsOneWidget);
    await drag.moveTo(tester.getCenter(find.text('Favorites')));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(liked, [-1, -3]);
    expect(find.text('3 games'), findsOneWidget);
    await tester.tap(tiles.at(1), buttons: kSecondaryButton);
    await tester.tap(tiles.at(1));
    expect(opened, -2);
  });

  testWidgets('collections are made, renamed and deleted in the library',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var filter = 'All';
    var wanted = const LibraryFilter();
    late StateSetter change;
    await tester.pumpWidget(StatefulBuilder(builder: (context, setState) {
      change = setState;
      return page(
        filter: filter,
        setFilter: (value) => setState(() => filter = value),
        wanted: wanted,
        onWanted: (value) => setState(() => wanted = value),
      );
    }));
    await tester.pumpAndSettle();
    // Writing the file takes real time.
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byTooltip('New collection'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Hidden');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('Steam uses this name itself.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Racing');
    await tester.tap(find.text('Create'));
    await settle();
    expect(shelves.names, ['Racing']);
    expect(filter, 'collection:Racing');

    Future<void> menu(String name, String entry) async {
      await tester.tap(
        find.descendant(
          of: find.byType(LibrarySidebar),
          matching: find.text(name),
        ),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry));
      await tester.pumpAndSettle();
    }

    await menu('Racing', 'Rename');
    await tester.enterText(find.byType(TextField).last, 'Cars');
    await tester.tap(find.text('Rename'));
    await settle();
    expect((shelves.names.single, filter), ('Cars', 'collection:Cars'));

    // From a filter.
    change(() => filter = 'All');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChipButton, 'Unplayed'));
    await tester.pumpAndSettle();
    expect(find.text('1 game'), findsOneWidget);
    await tester.tap(find.text('Save as collection'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), 'Later');
    await tester.tap(find.text('Create'));
    await settle();
    expect(shelves.isFilled('Later'), isTrue);
    expect((filter, wanted.isEmpty), ('collection:Later', true));
    expect(find.text('1 game'), findsOneWidget);

    // All of them together.
    await tester.tap(find.bySemanticsLabel(RegExp('^All collections')));
    await tester.pumpAndSettle();
    expect(find.byType(CollectionCard), findsNWidgets(3));
    for (final name in ['Cars', 'Later']) {
      await menu(name, 'Delete');
      await tester.tap(find.text('Delete'));
      await settle();
    }
    expect(shelves.names, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async => shelvesFile().delete());
  });

  testWidgets('the sidebar folds up', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var folded = <String>[];
    var icons = false;
    var size = 'Medium';
    int? played;
    await tester.pumpWidget(StatefulBuilder(
      builder: (context, setState) => page(
        closed: folded,
        narrow: icons,
        covers: size,
        opened: ['Favorites'],
        onPlay: (game) => played = game.id,
        onLook: ({sort, covers, opened, closed, narrow}) => setState(() {
          folded = closed ?? folded;
          icons = narrow ?? icons;
          size = covers ?? size;
        }),
      ),
    ));
    await tester.pumpAndSettle();
    final favorites = find.descendant(
      of: find.byType(LibrarySidebar),
      matching: find.text('Favorites'),
    );
    await tester.tap(find.byTooltip('Fold Collections'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(favorites, findsOneWidget);
    await tester.pumpAndSettle();
    expect(folded, ['Collections']);
    expect(favorites, findsNothing);
    await tester.tap(find.byTooltip('Unfold Collections'));
    await tester.pumpAndSettle();
    expect(favorites, findsOneWidget);

    final cover = tester.getTopLeft(find.byType(LibraryTile).first).dx;
    final icon = tester.getCenter(find
        .descendant(
          of: find.byType(LibrarySidebar),
          matching: find.byType(SymbolIcon),
        )
        .first);
    Future<void> control(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
    }

    await control(LogicalKeyboardKey.keyB);
    expect(icons, isTrue);
    expect(tester.getSize(find.byType(LibrarySidebar)).width, 60);
    expect(tester.getTopLeft(find.byType(LibraryTile).first).dx,
        lessThan(cover - 100));
    // Icons stay where they were, in the middle.
    expect(
      tester.getCenter(find
          .descendant(
            of: find.byType(LibrarySidebar),
            matching: find.byType(SymbolIcon),
          )
          .first),
      icon,
    );
    expect(icon.dx,
        closeTo(tester.getCenter(find.byType(LibrarySidebar)).dx, 1));
    expect(find.byTooltip('Favorites (1)'), findsOneWidget);
    await tester.tap(find.byTooltip('Show the names (Ctrl+B)'));
    await tester.pumpAndSettle();
    expect(icons, isFalse);

    final tile = find.byType(LibraryTile).first;
    await tester.tap(tile, buttons: kMiddleMouseButton);
    expect(played, -1);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendEventToBinding(PointerScrollEvent(
      position: tester.getCenter(tile),
      scrollDelta: const Offset(0, -40),
    ));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(size, 'Large');
    // Too small for names, whatever was chosen.
    tester.view.physicalSize = const Size(820, 700);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(LibrarySidebar)).width, 60);
    expect(tester.takeException(), isNull);
  });

  test('added dates and achievements are asked once, and kept', () async {
    var asked = 0;
    var open = true;
    Future<ProtoFields> steam(String method, Map<int, Object> fields) async {
      if (!open) throw StateError('closed');
      asked++;
      return protoDecode(protoEncode(switch (method) {
        'FamilyGroups.GetSharedLibraryApps' => {
            1: [
              {1: 5, 11: 1700000000},
              {1: 6},
            ],
          },
        'Player.GetAchievementsProgress' => {
            1: [
              {1: 5, 2: 3, 3: 12},
              {1: 6, 2: 0, 3: 0},
            ],
          },
        _ => {
            1: 1,
            2: [
              {1: 5},
            ],
          },
      }));
    }

    final extras =
        SteamExtras(call: steam, user: () async => '76561197960265729');
    addTearDown(() {
      for (final what in ['added', 'achievements']) {
        final file =
            File('${configDir().path}/steam-$what-76561197960265729.json');
        if (file.existsSync()) file.deleteSync();
      }
    });
    expect(await extras.added(), {5: 1700000000});
    expect(await extras.achievements({5, 6}), {5: (3, 12)});
    expect(await extras.gamesOf(7), {5});
    expect(asked, 3);
    open = false;
    expect(await extras.added(), {5: 1700000000});
    expect(await extras.achievements({5, 6}), {5: (3, 12)});

    final filter =
        const LibraryFilter().toggle(LibraryFilter.friends, 7);
    expect(filter.matches(_game(5), null, {7: {5}}), isTrue);
    expect(filter.matches(_game(6), null, {7: {5}}), isFalse);
    expect(filter.matches(_game(5), null), isFalse);
  });

  testWidgets('a right click offers what can be done', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Game? favorite;
    Game? installed;
    await tester.pumpWidget(page(
      onMenu: (game, at, _) => showGameMenu(
        tester.element(find.byType(LibraryView)),
        at,
        game,
        onOpen: () {},
        onInstall: (game) => installed = game,
        onUpdate: (_) {},
        onFavorite: (game) => favorite = game,
      ),
    ));
    Future<void> click(String name, String entry) async {
      await tester.tap(find.text(name), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Play'), findsNothing);
      await tester.tap(find.text(entry));
      await tester.pumpAndSettle();
    }

    await click('Game 1', 'Add to favorites');
    expect(favorite?.id, -1);
    await click('Game 2', 'Install');
    expect(installed?.id, -2);
  });

  testWidgets('a cover is not unpacked for every step of a new size',
      (tester) async {
    final file = File('${Directory.systemTemp.path}/tintcade-steady-$pid.png');
    late List<int> bytes;
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
          const Rect.fromLTWH(0, 0, 600, 900), Paint()..color = Colors.red);
      final picture = await recorder.endRecording().toImage(600, 900);
      final data = await picture.toByteData(format: ui.ImageByteFormat.png);
      bytes = data!.buffer.asUint8List();
    });
    file.writeAsBytesSync(bytes);
    addTearDown(file.deleteSync);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget at(double width) => MaterialApp(
          home: Center(
            child: SizedBox(
              width: width,
              height: width * 1.5,
              child: ArtImage(url: '${file.uri}'),
            ),
          ),
        );
    await tester.runAsync(() async {
      await tester.pumpWidget(at(100));
    });
    double? width() => switch (tester.widget<Image>(find.byType(Image)).image) {
          final ArtPicture image => image.width,
          _ => null,
        };
    final first = width();
    expect(first, isNotNull);
    for (final next in [110.0, 125.0, 160.0]) {
      await tester.pumpWidget(at(next));
      await tester.pump(const Duration(milliseconds: 50));
      expect(width(), first);
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(width(), greaterThan(first!));
  });

  testWidgets('a cover without a picture shows another one', (tester) async {
    final file = File('${Directory.systemTemp.path}/tintcade-cover-$pid.png');
    file.writeAsBytesSync(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    ));
    addTearDown(file.deleteSync);
    final game = _game(1)
      ..art = GameArt(cover: 'file:///nowhere.jpg', wide: '${file.uri}');
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(home: Cover(game: game)));
      BoxFit? fit() => tester.widget<Image>(find.byType(Image)).fit;
      for (var i = 0; i < 40 && fit() != BoxFit.contain; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
      }
    });
    expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.contain);
    expect(find.text('GA'), findsNothing);
    await tester.pumpAndSettle();
  });
}
