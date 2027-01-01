import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/achievements.dart';
import 'package:tintcade/couch_mode/game_extras.dart';
import 'package:tintcade/couch_mode/game_page.dart';
import 'package:tintcade/couch_mode/keyboard.dart';
import 'package:tintcade/couch_mode/pad.dart';
import 'package:tintcade/couch_mode/scale.dart';
import 'package:tintcade/game_detail/achievements_dialog.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/pages/news_strip.dart';
import 'package:tintcade/pages/reader.dart';
import 'package:tintcade/pages/screenshots.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/trailer.dart';
import 'package:tintcade/widgets.dart';
import 'package:tintcade/widgets/trailer_view.dart';

final _game = Game(
  id: 1,
  name: 'Lantern Coast',
  store: 'Steam',
  steamAppId: 42,
  installed: true,
  favorite: false,
  art: GameArt(),
  description: 'A quiet game about a lighthouse.',
  genres: const ['Adventure'],
  achievementSets: {
    'Steam': AchievementSet(
      items: [
        for (var i = 1; i <= 30; i++)
          GameAchievement(
            id: 'a$i',
            title: 'Light $i',
            description: 'Lit the lamp $i times.',
            unlocked: i < 5,
            store: 'Steam',
          ),
      ],
      unlocked: 4,
      total: 30,
    ),
  },
);

class _Player extends TrailerPlayer {
  _Player()
      : super.file(
          path: '/nowhere.mp4',
          width: 1280,
          height: 720,
          length: 60000,
          program: '/nowhere',
        );

  final jumps = <int>[];
  int toggles = 0;

  @override
  void fit(Size place) {}

  @override
  void seek(int to) => jumps.add(to);

  @override
  void toggle() => toggles++;
}

void main() {
  late BuildContext page;

  setUpAll(() => (FontLoader('Google Sans')
        ..addFont(rootBundle.load('assets/fonts/GoogleSans.ttf')))
      .load());
  setUp(() {
    couchMode.value = true;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
  });
  tearDown(() => couchMode.value = false);

  Future<void> rest(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> press(WidgetTester tester, PadKey key) async {
    if (!steerPopup(page, key)) steer(key);
    await rest(tester);
  }

  Future<void> open(WidgetTester tester, [Widget? child]) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          page = context;
          return child ?? const SizedBox();
        }),
      ),
    ));
    await rest(tester);
  }

  String? label() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<Pressable>()
      ?.semanticLabel;

  testWidgets('achievements open from the game and scroll', (tester) async {
    await open(
      tester,
      GamePage(
        game: _game,
        onInstall: () {},
        onUpdate: () {},
        onFavorite: () {},
        onOptions: () {},
      ),
    );
    for (final name in ['Achievements', 'Screenshots', 'Recordings', 'News']) {
      expect(find.text(name), findsOneWidget);
    }
    Focus.of(tester.element(find.text('Achievements'))).requestFocus();
    await tester.pump();
    await press(tester, PadKey.accept);
    expect(find.byType(AchievementsDialog), findsOneWidget);
    expect(find.text('Light 1'), findsOneWidget);
    for (var i = 0; i < 30 && find.text('Light 30').evaluate().isEmpty; i++) {
      await press(tester, PadKey.down);
    }
    expect(find.text('Light 30'), findsOneWidget);
    for (var i = 0; i < 30 && find.text('Light 1').evaluate().isEmpty; i++) {
      await press(tester, PadKey.up);
    }
    expect(find.text('Light 1'), findsOneWidget);
    await press(tester, PadKey.back);
    expect(find.byType(AchievementsDialog), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('news are read to the end, and links lead on and back',
      (tester) async {
    final before = readerLinks.page;
    addTearDown(() => readerLinks.page = before);
    readerLinks.page = (url, {country = ''}) async => SteamWebPage(
          OverlayPage(
            title: 'Page $url',
            url: url,
            blocks: [
              for (var i = 0; i < 40; i++)
                OverlayBlock('p', 'Line $i of the story.'),
              const OverlayBlock('row', 'More', url: 'https://b.example/'),
              for (var i = 40; i < 80; i++)
                OverlayBlock('p', 'Line $i of the story.'),
            ],
          ),
        );
    await open(tester);
    showDialog<void>(
      context: page,
      builder: (_) => NewsDialog(
        games: [_game],
        load: (_) async => [
          (
            appid: 42,
            title: 'The lamp update',
            url: 'https://a.example/',
            date: 1,
            image: '',
          ),
        ],
      ),
    );
    await rest(tester);
    expect(find.byType(NewsItem), findsOneWidget);
    await press(tester, PadKey.accept);
    expect(label(), 'The lamp update');
    await press(tester, PadKey.accept);
    expect(find.text('Page https://a.example/'), findsWidgets);
    for (var i = 0; i < 20 && label() != 'More'; i++) {
      await press(tester, PadKey.down);
    }
    expect(label(), 'More');
    await press(tester, PadKey.accept);
    expect(find.text('Page https://b.example/'), findsWidgets);
    for (var i = 0; i < 20; i++) {
      await press(tester, PadKey.r2);
    }
    expect(find.text('Line 79 of the story.'), findsOneWidget);
    await press(tester, PadKey.back);
    expect(find.text('Page https://a.example/'), findsWidgets);
    await press(tester, PadKey.back);
    expect(find.text('Page https://a.example/'), findsNothing);
    expect(label(), 'The lamp update');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('screenshots are looked through', (tester) async {
    final folder = Directory.systemTemp.createTempSync('tintcade-shots');
    addTearDown(() => folder.deleteSync(recursive: true));
    await open(tester);
    showScreenshots(
      page,
      () async => [
        (
          name: 'Lantern Coast',
          shots: [
            for (var i = 0; i < 3; i++)
              (
                path: '${folder.path}/$i.png',
                thumbnail: '${folder.path}/$i.png',
                created: 100 + i,
              ),
          ],
        ),
      ],
    );
    await rest(tester);
    await press(tester, PadKey.accept);
    expect(label(), startsWith('Screenshot of'));
    await press(tester, PadKey.accept);
    expect(find.text('1 / 3'), findsOneWidget);
    await press(tester, PadKey.right);
    await press(tester, PadKey.right);
    expect(find.text('3 / 3'), findsOneWidget);
    await press(tester, PadKey.left);
    expect(find.text('2 / 3'), findsOneWidget);
    await press(tester, PadKey.back);
    expect(find.text('2 / 3'), findsNothing);
    expect(find.byType(ScreenshotsDialog), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a video is skipped and paused', (tester) async {
    final player = _Player();
    await open(tester);
    showTrailer(page, player);
    await rest(tester);
    await press(tester, PadKey.right);
    expect(player.jumps, [5000]);
    await press(tester, PadKey.r2);
    expect(player.jumps, [5000, 30000]);
    await press(tester, PadKey.accept);
    expect(player.toggles, 1);
    await press(tester, PadKey.back);
    expect(find.byType(TrailerView), findsNothing);
    await tester.pumpWidget(const SizedBox());
    player.dispose();
    await tester.pump(const Duration(seconds: 3));
  });
}
