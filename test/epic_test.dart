import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tintcade/pages.dart';
import 'package:tintcade/widgets.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_library.dart';

Game steam(int id, String name) => Game(
  id: id,
  name: name,
  store: 'Steam',
  installed: false,
  favorite: false,
  art: GameArt(cover: 'steam-cover'),
  description: '',
  genres: [],
);

void main() {
  testWidgets('one cover and both store badges under either filter', (
    tester,
  ) async {
    final games = combineStores(
      [steam(-42, 'Rocket League')],
      [const EpicEntry('Sugar', 'Rocket League®')],
    );
    games.single.art = GameArt();
    final controller = ScrollController();
    addTearDown(controller.dispose);
    for (final filter in ['All', 'Steam', 'Epic Games']) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LibraryView(
              games: games,
              loaded: true,
              filter: filter,
              setFilter: (_) {},
              onOpen: (_, _) {},
              scrollController: controller,
            ),
          ),
        ),
      );
      expect(find.byType(Cover), findsOneWidget);
      final badge = find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(StoreIcon),
      );
      final icons = tester.widgetList<StoreIcon>(badge);
      expect(icons.map((icon) => icon.store), ['Steam', 'Epic']);
      final cover = tester.getRect(find.byType(Cover));
      final badges = tester.getRect(badge.last);
      expect(badges.right, closeTo(cover.right, 10));
      expect(badges.top, closeTo(cover.top, 10));
    }
  });

  test('shared title keeps both stores and installation', () {
    final game = combineStores(
      [steam(-42, 'Rocket League')],
      [
        const EpicEntry(
          'Sugar',
          'Rocket League®',
          installPath: '/game',
          logo: 'epic-logo',
        ),
      ],
    ).single.copyWith(favorite: true);
    expect(game.id, -42);
    expect(game.stores, ['Steam', 'Epic']);
    expect(game.installed, isTrue);
    expect(game.art.cover, 'steam-cover');
    expect(game.art.background, isNull);
    expect(game.art.logo, isNull);
    expect(game.epic?.app, 'Sugar');
  });

  test('Steam art can be turned off for shared games', () {
    final game = combineStores(
      [steam(-42, 'Rocket League')],
      [
        const EpicEntry(
          'Sugar',
          'Rocket League®',
          cover: 'epic-cover',
          wide: 'epic-wide',
          background: 'epic-featured',
          logo: 'epic-logo',
        ),
      ],
      useSteamArtForEpic: false,
    ).single;
    expect(game.art.cover, 'epic-cover');
    expect(game.art.wide, 'epic-wide');
    expect(game.art.background, 'epic-featured');
    expect(game.art.logo, 'epic-logo');
  });

  test('ambiguous matches and different editions stay separate', () {
    final steamGames = [steam(-1, 'Control'), steam(-2, 'Control')];
    final epic = [
      const EpicEntry('one', 'Control'),
      const EpicEntry('two', 'Control Ultimate Edition'),
    ];
    expect(combineStores(steamGames, epic), hasLength(4));
    expect(combineStores([steamGames.first], [epic.last]), hasLength(2));
  });

  test('imports owned and installed games and skips DLC', () async {
    final root = await Directory.systemTemp.createTemp();
    addTearDown(() => root.delete(recursive: true));
    await Directory('${root.path}/metadata').create();
    Future<void> write(String path, Object data) =>
        File('${root.path}/$path').writeAsString(jsonEncode(data));
    await write('installed.json', {
      'one': {'install_path': '/games/one', 'title': 'One'},
    });
    await write('assets.json', {
      'Windows': [
        for (final app in ['one', 'two', 'dlc']) {'app_name': app},
      ],
    });
    await write('metadata/dlc.json', {
      'metadata': {
        'title': 'Extra',
        'mainGameItem': {'id': 'two'},
      },
    });
    await write('metadata/two.json', {
      'metadata': {
        'title': 'Two',
        'keyImages': [
          {'type': 'DieselGameBoxTall', 'url': 'https://example.com/cover'},
          {'type': 'DieselGameBoxLogo', 'url': 'https://example.com/logo'},
        ],
      },
    });
    final games = await legendaryLibrary(root, launcher: 'legendary');
    expect(games.map((game) => game.title), ['One', 'Two']);
    expect(games.first.installPath, '/games/one');
    expect(games.last.installPath, isNull);
    expect(games.last.cover, 'https://example.com/cover');
    expect(games.last.logo, 'https://example.com/logo');
  });
}
