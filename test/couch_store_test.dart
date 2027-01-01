import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/couch_mode/couch_mode.dart' show PadHandler;
import 'package:tintcade/couch_mode/keyboard.dart';
import 'package:tintcade/couch_mode/pad.dart';
import 'package:tintcade/couch_mode/scale.dart';
import 'package:tintcade/couch_mode/store_page.dart';
import 'package:tintcade/pages/store_browse.dart';
import 'package:tintcade/pages/store_game.dart';
import 'package:tintcade/steam_wallet.dart';
import 'package:tintcade/widgets.dart';

import 'storefront_test.dart' show FakeStores;

void main() {
  late PadHandler handler;
  late BuildContext page;

  setUpAll(() async {
    final loader = FontLoader('Google Sans')
      ..addFont(rootBundle.load('assets/fonts/GoogleSans.ttf'));
    await loader.load();
  });

  setUp(() {
    couchMode.value = true;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
  });
  tearDown(() => couchMode.value = false);

  Future<void> rest(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<bool> press(WidgetTester tester, PadKey key) async {
    final used = steerPopup(page, key) || handler(key) || steer(key);
    await rest(tester);
    return used;
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          page = context;
          return BigStorePage(
            config: Config.defaultConfig.copyWith(stores: ['Steam']),
            onChange: (_) {},
            games: const [],
            wallet: SteamWalletModel(signedIn: () async => false),
            onOpenGame: (_, _) {},
            onAdded: () {},
            onHandler: (value) => handler = value,
            store: FakeStores().store,
          );
        }),
      ),
    ));
    await rest(tester);
  }

  BuildContext? at() => FocusManager.instance.primaryFocus?.context;
  String? label() =>
      at()?.findAncestorWidgetOfExactType<Pressable>()?.semanticLabel;
  bool inside<T extends Widget>() =>
      at()?.findAncestorWidgetOfExactType<T>() != null;

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
  }

  testWidgets('a game opens and closes, and the focus comes back',
      (tester) async {
    await open(tester);
    final card = label();
    expect(card, contains('Game'));
    expect(await press(tester, PadKey.back), isFalse);
    await press(tester, PadKey.accept);
    expect(find.byType(StoreGameView), findsOneWidget);
    expect(inside<StoreGameView>(), isTrue);
    expect(await press(tester, PadKey.back), isTrue);
    expect(find.byType(StoreGameView), findsNothing);
    expect(label(), card);
    await close(tester);
  });

  testWidgets('the store is searched with the keyboard on the screen',
      (tester) async {
    await open(tester);
    await press(tester, PadKey.north);
    expect(find.byType(TouchKeyboard), findsOneWidget);
    await press(tester, PadKey.accept);
    await press(tester, PadKey.menu);
    expect(find.byType(TouchKeyboard), findsNothing);
    expect(find.byType(StoreBrowse), findsOneWidget);
    expect(inside<StoreBrowse>(), isTrue);
    await press(tester, PadKey.back);
    expect(find.byType(StoreBrowse), findsNothing);
    await close(tester);
  });

  testWidgets('the menus of the store open and close', (tester) async {
    await open(tester);
    Finder button() => find.text('Categories');
    Focus.of(tester.element(button())).requestFocus();
    await rest(tester);
    await press(tester, PadKey.accept);
    expect(find.text('Free to play'), findsWidgets);
    expect(at()?.findAncestorWidgetOfExactType<FocusScope>()?.focusNode
        ?.debugLabel, 'Drop panel');
    await press(tester, PadKey.back);
    expect(find.text('Free to play'), findsNothing);
    expect(Focus.of(tester.element(button())).hasPrimaryFocus, isTrue);
    await press(tester, PadKey.accept);
    await press(tester, PadKey.accept);
    expect(find.byType(StoreBrowse), findsOneWidget);
    expect(label(), 'Sample & Game');
    await close(tester);
  });

  testWidgets('the triggers scroll and take the focus along', (tester) async {
    await open(tester);
    final scroll = Scrollable.of(tester.element(find.text('Categories')));
    await press(tester, PadKey.r2);
    expect(scroll.position.pixels, greaterThan(0));
    final focus = FocusManager.instance.primaryFocus!;
    expect(focus.rect.top, inInclusiveRange(0, 720));
    await press(tester, PadKey.l2);
    await press(tester, PadKey.l2);
    expect(scroll.position.pixels, 0);
    await close(tester);
  });
}
