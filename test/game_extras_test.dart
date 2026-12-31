import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/game_shortcut.dart';
import 'package:tintcade/pages/cloud_files.dart';
import 'package:tintcade/pages/notes_card.dart';
import 'package:tintcade/play_request.dart';
import 'package:tintcade/platform.dart' show askedToPlay;
import 'package:tintcade/steam.dart';

Game sample({
  int id = -42,
  String store = 'Steam',
  String name = 'Sample',
  EpicEntry? epic,
  bool installed = true,
}) =>
    Game(
      id: id,
      name: name,
      store: store,
      epic: epic,
      installed: installed,
      favorite: false,
      art: GameArt(),
      description: '',
      genres: [],
    );

/// Lets files be read and written, which test time does not.
Future<void> files(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump();
  }
}

void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('tintcade-extras'));
  tearDown(() => temp.deleteSync(recursive: true));

  test('keys name one game each', () {
    final games = [
      sample(),
      sample(id: 42, store: 'Local'),
      sample(id: 7, store: 'Epic', epic: const EpicEntry('Fir', 'Fir')),
    ];
    expect(games.map(playKey), ['steam:42', 'game:42', 'epic:Fir']);
    for (final game in games) {
      expect(gameToPlay(games, playKey(game)), same(game));
    }
    expect(gameToPlay(games, '42'), same(games.first));
    expect(gameToPlay(games, 'steam:1'), isNull);
    expect(playArgument(['--no-css', '--play', 'steam:42']), 'steam:42');
    expect(playArgument(['--play=epic:Fir']), 'epic:Fir');
    expect(playArgument(['--play']), isNull);
  });

  test('a shortcut is made in both places and removed again', () async {
    final env = {
      'HOME': temp.path,
      'XDG_CONFIG_HOME': '${temp.path}/config',
      'XDG_DATA_HOME': '${temp.path}/data',
    };
    Directory('${temp.path}/config').createSync();
    File('${temp.path}/config/user-dirs.dirs')
        .writeAsStringSync('XDG_DESKTOP_DIR="\$HOME/Masaüstü"\n');
    final game = sample(name: 'Evil\nExec=rm \\ %f');
    for (final place in ShortcutPlace.values) {
      await setShortcut(
        game,
        place,
        true,
        program: '/opt/Tint "cade"/100%',
        environment: env,
        icon: (_) async => '/tmp/icon.png',
      );
    }
    final file = File('${temp.path}/Masaüstü/tintcade-steam-42.desktop');
    expect(file.statSync().mode & 0x40, isNot(0));
    final lines = file.readAsLinesSync();
    expect(lines.where((line) => line.startsWith('Exec=')), [
      r'Exec="/opt/Tint \\"cade\\"/100%%" --play "steam:42"',
    ]);
    expect(lines, contains(r'Name=Evil Exec=rm \\ %f'));
    expect(lines, contains('Icon=/tmp/icon.png'));
    expect(
      File('${temp.path}/data/applications/tintcade-steam-42.desktop')
          .existsSync(),
      isTrue,
    );
    await setShortcut(game, ShortcutPlace.desktop, false, environment: env);
    expect(file.existsSync(), isFalse);
    expect(shortcutFile(game, ShortcutPlace.menu, env).existsSync(), isTrue);
  });

  testWidgets('a game is played once the library is there', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final context = tester.element(find.byType(Scaffold));
    List<Game>? games;
    final played = <String>[];
    askedToPlay.value = 'steam:42';
    final stop = servePlayRequests(
      context: () => context,
      games: () => games,
      play: (_, game) async => played.add(game.name),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(played, isEmpty);
    games = [sample()];
    await tester.pump(const Duration(seconds: 1));
    expect(played, ['Sample']);
    // Again, as from a Tintcade that runs already.
    askedToPlay.value = 'steam:42';
    expect(played, hasLength(2));
    askedToPlay.value = 'steam:1';
    expect(played, hasLength(2));
    expect(askedToPlay.value, isNull);
    stop();
    askedToPlay.value = 'steam:42';
    await tester.pump(const Duration(seconds: 1));
    expect(played, hasLength(2));
    askedToPlay.value = null;
    await tester.pump(const Duration(seconds: 10));
  });

  test('notes are read without their marks', () {
    expect(
      noteText('# Plan\n- [x] one\n- [ ] **two** *now*\n![](/a/b.png)\n'),
      'Plan\n☑ one\n☐ two now',
    );
    expect(notePictures('![](/a/b.png) ![](http://x/y.png)'), ['/a/b.png']);
  });

  testWidgets('notes are those of the overlay', (tester) async {
    final store = OverlayStore(temp);
    await tester.runAsync(() => store.writeNote(42, '**Old** note'));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: NotesCard(
            game: sample(),
            store: store,
            steamNotes: (_) async => [(title: 'Mine', text: 'In Steam')],
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(find.text('Old note'), findsOneWidget);
    expect(find.text('In Steam'), findsOneWidget);

    await tester.tap(find.text('New note'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Second');
    await tester.tap(find.text('Done'));
    await tester.pump();
    await files(tester);
    expect(store.readNotes(42), hasLength(2));
    expect(store.readNotes(42).map((note) => note.id), containsAll(['', '2']));

    await tester.tap(find.text('Old note'));
    await tester.pump();
    // As it was written, so nothing of it is lost.
    expect(find.text('**Old** note'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pump();
    await tester.tap(find.text('Delete').first);
    await tester.pump();
    await tester.tap(find.text('Delete it?'));
    await tester.pump();
    await files(tester);
    expect(store.readNotes(42), hasLength(1));
  });

  const cache = '''
"42"
{
	"ChangeNumber"		"9"
	"save/One.sav"
	{
		"size"		"100"
		"localtime"		"1700000000"
		"time"		"1700000000"
		"remotetime"		"1700000000"
		"syncstate"		"1"
		"persiststate"		"0"
	}
	"new.sav"
	{
		"size"		"5"
		"localtime"		"1700000001"
		"time"		"1700000001"
		"remotetime"		"0"
		"persiststate"		"0"
	}
	"gone.sav"
	{
		"size"		"0"
		"localtime"		"0"
		"remotetime"		"1700000000"
		"persiststate"		"1"
	}
}
''';

  test('the cloud is listed with what is on this computer', () async {
    final local = parseRemoteCache(cache);
    expect(local.map((file) => file.name), ['save/One.sav', 'new.sav']);
    final files = mergeCloudFiles([
      (
        name: '%GameInstall%save/One.sav',
        size: 100,
        changed: 1,
        inCloud: true,
        here: false,
      ),
      (name: 'other.sav', size: 7, changed: 1, inCloud: true, here: false),
    ], local);
    expect({
      for (final file in files) file.name: (file.inCloud, file.here),
    }, {
      '%GameInstall%save/One.sav': (true, true),
      'new.sav': (false, true),
      'other.sav': (true, false),
    });
  });

  test('every page of the cloud is read, and only read', () async {
    final asked = <String>[];
    final found = await steamCloudFiles(
      42,
      root: temp.path,
      call: (method, fields) async {
        asked.add('$method ${fields[4]}');
        final start = fields[4]! as int;
        return protoDecode(protoEncode({
          1: [
            for (var i = start; i < start + 2 && i < 3; i++)
              protoEncode({3: 'file$i', 4: 5, 5: 10 + i}),
          ],
          2: 3,
        }));
      },
    );
    expect(asked, [
      'Cloud.EnumerateUserFiles 0',
      'Cloud.EnumerateUserFiles 2',
    ]);
    expect(found.live, isTrue);
    expect(found.files.map((file) => file.size), [10, 11, 12]);
  });

  testWidgets('the page tells where each file is', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CloudFilesPage(
          title: 'Sample',
          load: () async => (files: parseRemoteCache(cache), live: false),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('save/One.sav'), findsOneWidget);
    expect(find.text('Not uploaded yet'), findsOneWidget);
    expect(find.textContaining('Steam keeps one file'), findsOneWidget);
    expect(find.textContaining('Steam is closed'), findsOneWidget);
  });
}
