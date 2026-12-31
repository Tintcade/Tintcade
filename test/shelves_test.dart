import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/library_filter.dart';
import 'package:tintcade/pages/library.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/platform.dart' show PlatformExceptionText;
import 'package:tintcade/shelves.dart';
import 'package:tintcade/steam.dart';

Game _game(int appid, {bool outdated = false}) => steamGame(
      SteamGame(appid: appid, name: 'Game $appid', playtimeMinutes: 0, cover: '', wide: ''),
    ).copyWith(installed: true, outdated: outdated);

void main() {
  test('collections of Steam', () {
    List<Object> entry(String key, Object value) => [
          'user-collections.$key',
          {'key': 'user-collections.$key', 'value': value},
        ];
    final read = parseSteamCollections(jsonEncode([
      entry('uc-1', jsonEncode({'id': 'uc-1', 'name': 'Cozy', 'added': [1, 2]})),
      entry('uc-2', jsonEncode({'id': 'uc-2', 'name': 'Rule', 'added': [], 'filterSpec': {}})),
      entry('uc-3', 'false'),
      entry('uc-4', 'not json'),
      [
        'user-collections.uc-5',
        {
          'is_deleted': true,
          'value': jsonEncode({'id': 'uc-5', 'name': 'Old', 'added': [1]}),
        },
      ],
      entry('hidden', jsonEncode({'id': 'hidden', 'name': 'Hidden', 'added': [3]})),
      entry('favorite', jsonEncode({'id': 'favorite', 'name': 'F', 'added': [1]})),
      ['something-else', {'value': '{}'}],
    ]));
    expect(read.named, {
      'Cozy': {1, 2},
      'Rule': <int>{},
    });
    expect(read.rules.keys, ['Rule']);
    expect(read.hidden, {3});
    expect(read.favorites, {1});
  });

  test('hidden games and collections are kept', () async {
    Future<SteamCollections> steam() async =>
        const SteamCollections(named: {'Cozy': {1}}, hidden: {3});
    // Steam takes no changes here.
    final store = SteamCollectionStore((_, _) async => throw StateError(''));
    final first = Shelves(steam: steam, store: store);
    await first.load(steam: true);
    expect(first.isHidden(_game(3)), isTrue);
    await first.setHidden(_game(3), false);
    await first.setHidden(_game(1), true);
    await first.put('Racing', _game(2), true);
    expect(first.names, ['Cozy', 'Racing']);
    expect(first.own, ['Racing']);

    final again = Shelves(steam: steam, store: store);
    await again.load(steam: true);
    expect([for (final id in [1, 2, 3]) again.isHidden(_game(id))],
        [true, false, false]);
    expect(again.contains('Racing', _game(2)), isTrue);
    expect(again.contains('Cozy', _game(1)), isTrue);
    await again.delete('Racing');
    expect(again.names, ['Cozy']);
    await shelvesFile().delete();
  });

  test('rules read as Steam does', () {
    final spec = {
      'nFormatVersion': 2,
      'strSearchText': 'game',
      'filterGroups': [
        for (var i = 0; i < 10; i++)
          {
            'rgOptions': switch (i) { 2 => [9, 2], 4 => [1, 2], _ => <int>[] },
            'bAcceptUnion': i == 4,
          },
      ],
      'setSuggestions': <String, dynamic>{},
      'later': 'kept',
    };
    final filter = LibraryFilter.fromSteam(spec)!;
    expect(filter.toSteam(), {
      ...spec,
      'filterGroups': [
        for (final (i, group) in (spec['filterGroups']! as List).indexed)
          {...group as Map, 'bAcceptUnion': i == 4 || i == 0},
      ],
    });
    const right = SteamFacts(tags: {2}, categories: {38}, controller: 1);
    expect(filter.matches(_game(1), right), isTrue);
    expect(filter.matches(_game(1), null), isFalse);
    expect(filter.accept(4, false).matches(_game(1), right), isFalse);
    expect(filter.named('other').matches(_game(1), right), isFalse);
    // What friends own is not known here, so nothing is pretended.
    expect(filter.toggle(6, 5).matches(_game(1), right), isFalse);
    expect(filter.toggle(2, 12).toggle(2, 13).options[2], [9, 2, 13]);
    expect(LibraryFilter.fromSteam({...spec, 'nFormatVersion': 3}), isNull);
    expect(const LibraryFilter().isEmpty, isTrue);
  });

  group('Steam', () {
    late Map<String, String> cloud;
    late bool open;
    Future<ProtoFields> steam(String method, Map<int, Object> fields) async {
      if (!open) throw PlatformExceptionText('Steam is not running.');
      if (method == 'CloudConfigStore.Download') {
        return protoDecode(protoEncode({
          1: [
            {
              1: 1,
              2: 7,
              3: [
                for (final MapEntry(:key, :value) in cloud.entries)
                  {1: key, 3: value, 4: 10, 5: 7},
                {1: 'user-collections.gone', 2: true},
                {1: 'showcases', 3: '{"id":"x","name":"x","added":[]}'},
              ],
            },
          ],
        }));
      }
      expect(method, 'CloudConfigStore.Upload');
      final space = (fields[1]! as List).single as Map<int, Object>;
      expect((space[1], space[2]), (1, 7));
      final entry = space[3]! as Map<int, Object>;
      if (entry[2] == true) {
        expect(entry[3], isNull);
        cloud.remove(entry[1]);
      } else {
        cloud[entry[1]! as String] = entry[3]! as String;
      }
      return const {};
    }

    Map<String, dynamic> value(String key) =>
        jsonDecode(cloud['user-collections.$key']!) as Map<String, dynamic>;

    late Shelves kept;
    setUp(() async {
      open = true;
      cloud = {
        'user-collections.uc-1': jsonEncode({
          'id': 'uc-1',
          'name': 'Cozy',
          'added': [1, 2],
          'removed': [],
          'later': 'kept',
        }),
        'user-collections.uc-2': jsonEncode({
          'id': 'uc-2',
          'name': 'Rule',
          'added': [1],
          'removed': [],
          'filterSpec': {'nFormatVersion': 2},
        }),
      };
      final store = SteamCollectionStore(steam);
      kept = Shelves(
        steam: store.read,
        store: store,
        read: (appids) async => {
          for (final appid in appids)
            appid: SteamFacts(tags: {if (appid == 9) 699}),
        },
      );
      await kept.load(steam: true);
    });
    tearDown(() async {
      if (await shelvesFile().exists()) await shelvesFile().delete();
    });

    test('its collections change there', () async {
      expect(kept.names, ['Cozy', 'Rule']);
      await Future.wait([
        kept.put('Cozy', _game(3), true),
        kept.put('Cozy', _game(1), false),
      ]);
      expect(value('uc-1'), {
        'id': 'uc-1',
        'name': 'Cozy',
        'added': [2, 3],
        'removed': [],
        'later': 'kept',
      });
      await kept.put('Rule', _game(1), false);
      expect(value('uc-2')['removed'], [1]);
      expect(value('uc-2')['filterSpec'], isNotNull);
      await kept.put('New', _game(5), true);
      final made = cloud.entries.singleWhere((e) => e.value.contains('"New"'));
      final id = (jsonDecode(made.value) as Map)['id'] as String;
      expect(id, matches(RegExp(r'^uc-.{12}$')));
      expect(made.key, 'user-collections.${id.replaceAll('/', '*+')}');
      await kept.delete('Cozy');
      expect(cloud.keys, isNot(contains('user-collections.uc-1')));
      expect(kept.names, ['New', 'Rule']);
      expect(await shelvesFile().exists(), isFalse);
    });

    test('hiding goes there as well', () async {
      await kept.setHidden(_game(4), true);
      expect(value('hidden')['added'], [4]);
      expect(kept.isHidden(_game(4)), isTrue);
      await kept.setHidden(_game(4), false);
      expect(value('hidden')['added'], isEmpty);
      expect(kept.isHidden(_game(4)), isFalse);
      expect(await shelvesFile().exists(), isFalse);
    });

    test('favorites are those of Steam too', () async {
      final saved = <(int, bool)>[];
      Future<void> save(Game game) async => saved.add((game.id, game.favorite));
      await kept.favor([_game(4), _game(5)], true, save);
      expect(value('favorite')['added'], [4, 5]);
      expect(kept.isFavorite(_game(4)), isTrue);
      expect(saved, isEmpty);
      await kept.favor([_game(4)], false, save);
      expect(value('favorite')['added'], [5]);
      expect(kept.isFavorite(_game(4)), isFalse);
      open = false;
      await kept.favor([_game(6)], true, save);
      expect(saved, [(-6, true)]);
      await expectLater(
          kept.favor([_game(5)], false, save), throwsA(anything));
      expect(kept.isFavorite(_game(5)), isTrue);
    });

    test('several games, new names and rules go there', () async {
      await kept.putAll('Cozy', [_game(5), _game(6)], true);
      expect(value('uc-1')['added'], [1, 2, 5, 6]);
      await kept.rename('Cozy', 'Calm');
      expect((value('uc-1')['name'], value('uc-1')['later']), ('Calm', 'kept'));
      expect(kept.names, ['Calm', 'Rule']);
      expect(kept.contains('Calm', _game(6)), isTrue);

      final racing = const LibraryFilter()
          .toggle(LibraryFilter.tags, 699)
          .toggle(LibraryFilter.state, 4);
      await kept.create('Races', filter: racing);
      final made = cloud.entries.singleWhere((e) => e.value.contains('"Races"'));
      final spec = (jsonDecode(made.value) as Map)['filterSpec'] as Map;
      expect(spec['nFormatVersion'], 2);
      expect(spec['strSearchText'], '');
      expect(spec['setSuggestions'], isEmpty);
      expect(spec['filterGroups'], [
        for (var i = 0; i < 9; i++)
          {
            'rgOptions': switch (i) { 1 => [4], 4 => [699], _ => <int>[] },
            'bAcceptUnion': i == 0,
          },
      ]);
      expect(kept.contains('Races', _game(9)), isFalse);
      await kept.learn([_game(8), _game(9)]);
      expect(kept.contains('Races', _game(9)), isTrue);
      expect(kept.contains('Races', _game(8)), isFalse);
      // What the rule finds can be taken out, and stays out.
      await kept.put('Races', _game(9), false);
      expect(kept.contains('Races', _game(9)), isFalse);
      await kept.put('Races', _game(9), true);
      await kept.fill('Races', null, games: [_game(8), _game(9)]);
      final plain = jsonDecode(cloud[made.key]!) as Map;
      expect(plain['filterSpec'], isNull);
      expect(plain['added'], [9]);
      expect(kept.isFilled('Races'), isFalse);

      await kept.create('Empty');
      expect(cloud.values.where((text) => text.contains('"Empty"')), hasLength(1));
      expect(await shelvesFile().exists(), isFalse);
    });

    test('a rule made without Steam is kept here', () async {
      open = false;
      await kept.create('Unplayed',
          filter: const LibraryFilter().toggle(LibraryFilter.state, 4));
      await kept.put('Unplayed', _game(3), false);
      final again = Shelves(
        steam: () async => const SteamCollections(),
        store: SteamCollectionStore(steam),
      );
      await again.load(steam: true);
      expect(again.isFilled('Unplayed'), isTrue);
      expect(again.contains('Unplayed', _game(2)), isTrue);
      expect(again.contains('Unplayed', _game(3)), isFalse);
      await again.rename('Unplayed', 'Later');
      expect(again.names, ['Later']);
      expect(again.contains('Later', _game(2)), isTrue);
      expect(again.problemWith('later'), isNotNull);
      expect(again.problemWith('later', before: 'Later'), isNull);
      expect(again.problemWith('Favorites'), isNotNull);
      expect(again.problemWith(' '), isNotNull);
      await again.delete('Later');
      expect(again.names, isEmpty);
    });

    test('nothing is lost or pretended while Steam is closed', () async {
      open = false;
      await expectLater(kept.put('Cozy', _game(1), false), throwsA(anything));
      expect(kept.contains('Cozy', _game(1)), isTrue);
      await expectLater(kept.delete('Cozy'), throwsA(anything));
      await kept.put('Mine', _game(1), true);
      await kept.setHidden(_game(2), true);
      expect(kept.own, ['Mine']);
      expect(kept.isHidden(_game(2)), isTrue);
    });
  });

  testWidgets('the library hides games and has filters for them',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final games = [_game(1), _game(2, outdated: true), _game(3)];
    await tester.runAsync(() async {
      await shelves.setHidden(games[0], true);
      await shelves.put('Racing', games[2], true);
    });
    var filter = 'All';
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => LibraryView(
            games: games,
            loaded: true,
            filter: filter,
            setFilter: (value) => setState(() => filter = value),
            onOpen: (_, _) {},
            scrollController: scroll,
          ),
        ),
      ),
    ));
    Future<List<int>> shown(String? chip) async {
      if (chip != null) await tester.tap(find.text(chip).first);
      await tester.pumpAndSettle();
      return [
        for (final id in [1, 2, 3])
          if (find.bySemanticsLabel(RegExp('Game $id')).evaluate().isNotEmpty ||
              find.text('Game $id').evaluate().isNotEmpty)
            id,
      ];
    }

    expect(await shown(null), [2, 3]);
    expect(await shown('Hidden'), [1]);
    expect(await shown('Racing'), [3]);
    expect(await shown('Updates'), [2]);
    expect(find.text('Update all'), findsOneWidget);
    await tester.runAsync(() async => shelvesFile().delete());
  });

  test('family games join the library, but not the ones the user has', () {
    SteamGame game(int appid) =>
        SteamGame(appid: appid, name: 'Game $appid', playtimeMinutes: 0, cover: '', wide: '');
    final games = steamLibrary([game(1)], const {}, const {}, family: [game(1), game(2)]);
    expect([for (final game in games) (game.id, game.family)],
        [(-1, false), (-2, true)]);
  });

  test('an Epic game with a newer version', () async {
    final root = await Directory.systemTemp.createTemp('tintcade-epic-');
    addTearDown(() => root.delete(recursive: true));
    await File('${root.path}/installed.json').writeAsString(jsonEncode({
      'Example': {
        'title': 'Sample',
        'install_path': '/games/Sample',
        'version': '1.0',
        'platform': 'Windows',
      },
    }));
    await Directory('${root.path}/metadata').create();
    Future<bool> outdated(String latest) async {
      await File('${root.path}/metadata/Example.json').writeAsString(jsonEncode({
        'app_name': 'Example',
        'app_title': 'Sample',
        'metadata': {'title': 'Sample'},
        'asset_infos': {
          'Windows': {'build_version': latest},
        },
      }));
      return (await legendaryLibrary(root)).single.outdated;
    }

    expect(await outdated('1.0'), isFalse);
    expect(await outdated('1.1'), isTrue);
  });
}
