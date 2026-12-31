import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/app/downloads_button.dart';
import 'package:tintcade/download_queue.dart';
import 'package:tintcade/store_install.dart';
import 'package:tintcade/app/shell.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/notifications.dart';
import 'package:tintcade/pages.dart';
import 'package:tintcade/steam_wallet.dart';
import 'package:tintcade/widgets.dart';

void main() {
  late List<String> done;
  int? detail;
  late StateSetter change;

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    notifications.enabled = false;
    addTearDown(() => notifications.enabled = true);
    done = [];
    detail = null;
    final games = [
      for (var i = 1; i <= 80; i++)
        Game(
          id: i,
          name: 'Game ${'$i'.padLeft(2, '0')}',
          store: 'Local',
          installed: true,
          favorite: false,
          art: GameArt(),
          description: '',
          genres: [],
        ),
    ];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(builder: (context, setState) {
          change = setState;
          return Shell(
            config: Config.defaultConfig.copyWith(soundNotifications: false),
            games: games,
            activeIndex: pageLabels.indexOf('Library'),
            previousPage: null,
            detailId: detail,
            detailOrigin: 'Library',
            detailTrigger: null,
            onOpenGame: (id, _) {
              done.add('open $id');
              setState(() => detail = id);
            },
            onBack: () {
              done.add('back');
              setState(() => detail = null);
            },
            onChange: (config) => done.add('kept ${config.library.filter}'),
            onNavigate: (_) {},
            onSelectDock: (page) => done.add(page),
            updateGames: (_) {},
            loaded: true,
            loadError: '',
            libraryVersion: 0,
            onReloadLibrary: () => done.add('reload'),
            wallet: SteamWalletModel(
              signedIn: () async => false,
              load: () async => null,
            ),
          );
        }),
      ),
    ));
    await tester.pump(const Duration(seconds: 2));
  }

  Future<void> control(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  testWidgets('the downloads have a corner of their own', (tester) async {
    await open(tester);
    final button = find.byType(DownloadsButton);
    expect(find.descendant(of: button, matching: find.byType(SymbolIcon)),
        findsOneWidget);
    final place = tester.getRect(button);
    expect(place.left, 24);
    expect(place.width, 48);
    await tester.tap(button);
    expect(done, ['Downloads']);
  });

  testWidgets('a download is told where it is, and how far', (tester) async {
    final queue = DownloadQueue(
      prepare: (_, _, _) => Completer<StoreInstall>().future,
      onInstalled: (_) {},
    );
    addTearDown(queue.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: DownloadsButton(
          queue: queue,
          updates: 2,
          active: false,
          onTap: () {},
        ),
      ),
    ));
    expect(find.text('2'), findsOneWidget);
    queue.install(
      Game(
        id: 1,
        name: 'Lantern Coast',
        store: 'Steam',
        installed: false,
        favorite: false,
        art: GameArt(),
        description: '',
        genres: const [],
        steamAppId: 5,
      ),
      'Steam',
    );
    queue.active!.progress.fraction = .43;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Lantern Coast'), findsOneWidget);
    expect(find.text('43%'), findsOneWidget);
    expect(tester.getSize(find.byType(DownloadsButton)).width, 238);
  });

  testWidgets('shortcuts work wherever the focus is', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await control(tester, LogicalKeyboardKey.digit3);
    expect(done, ['reload', 'Stores']);
    done.clear();
    await control(tester, LogicalKeyboardKey.keyF);
    tester.testTextInput.enterText('game 07');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(seconds: 1));
    expect(done, ['open 7']);
    await tester.tapAt(const Offset(800, 600), buttons: kBackMouseButton);
    await tester.pump(const Duration(seconds: 1));
    expect(done, ['open 7', 'back']);
    await tester.tap(find.text('Installed').first);
    await tester.pump();
    expect(done.last, 'kept Installed');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('the library is where it was left', (tester) async {
    await open(tester);
    double at() => tester
        .widget<LibraryView>(find.byType(LibraryView))
        .scrollController
        .offset;
    tester
        .widget<LibraryView>(find.byType(LibraryView))
        .scrollController
        .jumpTo(900);
    await tester.pump();
    change(() => detail = 30);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LibraryView), findsNothing);
    change(() => detail = null);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(at(), 900);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('a cover flies to the page of its game and back', (tester) async {
    await open(tester);
    Finder within(Type type) =>
        find.descendant(of: find.byType(type), matching: find.byType(Cover));
    Rect flying() => tester.getRect(within(CoverFlightLayer));
    double shown(CoverPlace place) => tester
        .widget<Opacity>(find
            .descendant(
              of: find.byWidgetPredicate((widget) =>
                  widget is CoverSpot &&
                  widget.place == place &&
                  widget.game.id == 8),
              matching: find.byType(Opacity),
            )
            .first)
        .opacity;
    tester
        .widget<LibraryView>(find.byType(LibraryView))
        .scrollController
        .jumpTo(200);
    await tester.pump();
    final tile = find.byWidgetPredicate(
        (widget) => widget is CoverSpot && widget.game.id == 8);
    final from = tester.getRect(tile);
    await tester.tap(tile);
    await tester.pump();
    // It begins where it was, without a gap.
    expect(flying().topLeft, offsetMoreOrLessEquals(from.topLeft, epsilon: 1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final to = tester.getRect(tile);
    expect(shown(CoverPlace.page), 0);
    expect(flying().left, inExclusiveRange(to.left, from.left));
    expect(flying().width, inExclusiveRange(from.width, to.width));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(within(CoverFlightLayer), findsNothing);

    change(() => detail = null);
    await tester.pump();
    expect(flying().topLeft, offsetMoreOrLessEquals(to.topLeft, epsilon: 1));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(flying().width, inExclusiveRange(from.width, to.width));
    expect(shown(CoverPlace.library), 0);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(within(CoverFlightLayer), findsNothing);
    expect(shown(CoverPlace.library), 1);
    expect(tester.getRect(tile).top, closeTo(from.top, 8));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
