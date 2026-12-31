import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/achievements.dart';
import 'package:tintcade/app/command_palette.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/pages/home_sections.dart';
import 'package:tintcade/pages/inside_game.dart';
import 'package:tintcade/pages/speed_graph.dart';
import 'package:tintcade/steam.dart';

Game _game(int id, String name, {int? appid}) => Game(
      id: id,
      name: name,
      store: 'Steam',
      installed: true,
      favorite: false,
      art: GameArt(),
      description: '',
      genres: const [],
      steamAppId: appid,
    );

void main() {
  test('a command is found by the start, a word or its first letters', () {
    final all = [
      Command('Counter Strike', () {}, detail: 'Game'),
      Command('Encounter', () {}, detail: 'Game'),
      Command('Library', () {}, detail: 'Page', always: true),
    ];
    List<String> found(String text) =>
        [for (final command in findCommands(all, text)) command.label];
    expect(found(''), ['Library']);
    expect(found('count'), ['Counter Strike', 'Encounter']);
    expect(found('strike'), ['Counter Strike']);
    expect(found('cs'), ['Counter Strike']);
    expect(found('game enc'), ['Encounter']);
    expect(found('nothing'), isEmpty);
  });

  testWidgets('the palette is used with the keyboard alone', (tester) async {
    final done = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showCommandPalette(context, [
            Command('Boat Game', () => done.add('boat')),
            Command('Boat Builder', () => done.add('builder')),
          ]),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'boat');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(done, ['builder']);
    expect(find.byType(CommandPalette), findsNothing);
  });

  test('the newest achievements come first', () async {
    GameAchievement got(String title, String? at) => GameAchievement(
          id: title,
          title: title,
          description: '',
          unlocked: at != null,
          unlockedAt: at,
          store: 'Steam',
        );
    final found = await freshAchievements(
      [_game(1, 'Boat Game', appid: 5), _game(2, 'Gulls', appid: 6)],
      load: (appid) async => SteamAchievementData(
        unlocked: 1,
        total: 2,
        items: appid == 5
            ? [got('Old', '2026-01-02'), got('Locked', null)]
            : [got('New', '2026-12-02')],
      ),
    );
    expect(found.map((item) => item.achievement.title), ['New', 'Old']);
    expect(found.first.game.name, 'Gulls');
  });

  test('hidden parts of the home page are kept', () {
    final config = normalizeConfig({
      'home': {
        'hidden': ['news', 3, 'sales'],
      },
    });
    expect(config.home.hidden, ['news', 'sales']);
    expect(normalizeConfig(config.toJson()).home.hidden, ['news', 'sales']);
  });

  test('links to the store are known by their game', () {
    expect(storeLinkApp('https://store.steampowered.com/app/42/Boat/'), 42);
    expect(storeLinkApp('https://store.steampowered.com/app/42'), 42);
    expect(storeLinkApp('https://store.steampowered.com/news/app/42'), isNull);
    expect(storeLinkApp('https://steamcommunity.com/app/42'), isNull);
  });

  testWidgets('the speed graph tells the peak', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: SpeedGraph(speeds: [1, 12.34, 8])),
    ));
    expect(find.text('Peak 12.3 MB/s'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
