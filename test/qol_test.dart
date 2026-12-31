import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/css.dart';
import 'package:tintcade/download_queue.dart';
import 'package:tintcade/epic.dart';
import 'package:tintcade/game_detail/controller_dialog.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/notifications.dart';
import 'package:tintcade/pages/dialogs/epic_code_dialog.dart';
import 'package:tintcade/pages/dialogs/picker_dialog.dart';
import 'package:tintcade/pages/epic_saves.dart';
import 'package:tintcade/pages/recording_settings.dart';
import 'package:tintcade/pages/servers.dart';
import 'package:tintcade/pages/steam_offline.dart';
import 'package:tintcade/pages/storage.dart';
import 'package:tintcade/platform.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/storage.dart';
import 'package:tintcade/tokens.dart';
import 'package:tintcade/uninstall_games.dart';
import 'package:tintcade/widgets.dart';

Game steam(int appid, String name) => Game(
      id: -appid,
      name: name,
      store: 'Steam',
      steamAppId: appid,
      installed: true,
      installPath: '/a/steamapps/common/$name',
      favorite: false,
      art: GameArt(),
      description: '',
      genres: [],
    );

/// What the buttons do when something goes wrong, in the smallest window and
/// with the largest text.
void main() {
  // The one of the tests is twice as wide, so nothing would fit.
  setUpAll(() async {
    final font = File('assets/fonts/GoogleSans.ttf').readAsBytesSync();
    await (FontLoader('Google Sans')
          ..addFont(Future.value(ByteData.sublistView(font))))
        .load();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> show(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(960, 600);
    tester.view.devicePixelRatio = 1;
    textScale = 1.3;
    css.refresh();
    addTearDown(() {
      tester.view.reset();
      textScale = 1;
      css.refresh();
    });
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
    await settle(tester);
  }

  /// Waits for files and programs, which do not follow the clock of the test.
  Future<void> work(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  /// Presses a button that does [open].
  Future<void> press(
    WidgetTester tester,
    void Function(BuildContext context) open,
  ) async {
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => open(context),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  /// The words of a message that came since [before], which is then gone.
  Future<String> said(WidgetTester tester, int before) async {
    expect(notifications.items.length, greaterThan(before));
    final item = notifications.items.first;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    return '${item.title}: ${item.body}';
  }

  testWidgets('the back button of the mouse closes a dialog, and only one',
      (tester) async {
    await press(tester, (context) {
      for (final name in ['below', 'above']) {
        unawaited(showDialog<void>(
          context: context,
          builder: (_) =>
              PickerDialog(title: name, description: '', children: const []),
        ));
      }
    });
    for (final (at, left) in [
      (tester.getCenter(find.text('above')), 1),
      (const Offset(5, 300), 0),
    ]) {
      await tester.tapAt(
        at,
        buttons: kBackMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await settle(tester);
      expect(find.byType(PickerDialog), findsNWidgets(left));
    }
  });

  testWidgets('Escape leaves the login of Epic', (tester) async {
    await press(
      tester,
      (context) => unawaited(showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const EpicCodeDialog(),
      )),
    );
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(EpicCodeDialog), findsNothing);
  });

  testWidgets('moving says so when there is only one folder', (tester) async {
    final games = [steam(1, 'Small'), steam(2, 'One with a very long name')];
    final queue = DownloadQueue(onInstalled: (_) {});
    addTearDown(queue.dispose);
    await show(
      tester,
      StoragePage(
        games: () => games,
        queue: queue,
        onJobs: (_, _) {},
        read: (games) => readStorage(
          games,
          installed: () async => const [],
          libraries: () => ['/a'],
          space: (_) async => (total: 900 << 30, free: 5 << 30),
        ),
        measure: (_) async => 123 << 30,
        places: ({required steam}) async =>
            [(folder: 0, path: '/a', free: 5 << 30)],
      ),
    );
    for (final game in games) {
      await tester.tap(find.text(game.name));
      await tester.pump();
    }
    await tester.tap(find.text('Move'));
    await settle(tester);
    expect(find.textContaining('no other folder'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a full disk is not taken for an unknown one', (tester) async {
    final games = [steam(1, 'Small')];
    final queue = DownloadQueue(onInstalled: (_) {});
    addTearDown(queue.dispose);
    await show(
      tester,
      StoragePage(
        games: () => games,
        queue: queue,
        onJobs: (_, _) {},
        read: (games) => readStorage(
          games,
          installed: () async => const [],
          libraries: () => ['/a'],
          space: (_) async => null,
        ),
        measure: (_) async => 1 << 30,
        places: ({required steam}) async => [
          (folder: 0, path: '/full', free: 0),
          (folder: 1, path: '/unknown', free: -1),
        ],
      ),
    );
    await tester.tap(find.text('Small'));
    await tester.pump();
    await tester.tap(find.text('Move'));
    await settle(tester);
    expect(find.text('Not enough space'), findsOneWidget);
    await tester.tap(find.text('/full'));
    await settle(tester);
    expect(find.text('/full'), findsOneWidget);
    await tester.tap(find.text('/unknown'));
    await settle(tester);
    expect(find.text('/full'), findsNothing);
  });

  testWidgets('the question fits however many games are uninstalled',
      (tester) async {
    await press(
      tester,
      (context) => unawaited(uninstallGames(
        context,
        [for (var i = 1; i < 90; i++) steam(i, 'A game with the number $i')],
        browserOff: () async => true,
      )),
    );
    expect(tester.takeException(), isNull);
    final text = tester.renderObject<RenderBox>(find.descendant(
      of: find.textContaining('The game files will be deleted'),
      matching: find.byType(RichText),
    ));
    expect(text.size.height, text.getMaxIntrinsicHeight(text.size.width));
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a favorite server that cannot be saved is none', (tester) async {
    final temp = Directory.systemTemp.createTempSync('tintcade-qol');
    addTearDown(() => temp.deleteSync(recursive: true));
    File('${temp.path}/file').writeAsStringSync('');
    await show(
      tester,
      ServersPage(
        game: steam(440, 'Game'),
        favorites: ServerFavorites(File('${temp.path}/file/servers.json')),
        ask: (_) async => null,
        join: (_, _, _, _) async {},
        find: (list, appid, {filters = const {}, most = 300}) => Stream.value((
          address: '10.0.0.1:27015',
          queryPort: 27015,
          appid: 440,
          name: 'near',
          map: '',
          players: 1,
          most: 2,
          bots: 0,
          ping: 5,
          password: false,
          secure: true,
        )),
      ),
    );
    final before = notifications.items.length;
    await tester.tap(find.byTooltip('Add to favorites'));
    await work(tester);
    expect(find.byTooltip('Add to favorites'), findsOneWidget);
    expect(await said(tester, before), contains('Could not save'));
  });

  testWidgets('layouts that cannot be read are not waited for', (tester) async {
    await show(
      tester,
      ControllerDialog(
        appid: 1,
        title: 'Game',
        open: () async => throw PlatformExceptionText('Steam is closed.'),
      ),
    );
    expect(find.text('Steam is closed.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Steam that stays online is not shown as offline',
      (tester) async {
    final before = notifications.items.length;
    await show(
      tester,
      SteamOfflineRow(
        load: () async => throw PlatformExceptionText('no'),
        set: (_) async => throw PlatformExceptionText('It did not restart.'),
      ),
    );
    await tester.tap(find.text('Go offline'));
    await settle(tester);
    expect(tester.widget<ToggleRow>(find.byType(ToggleRow)).checked, isFalse);
    expect(await said(tester, before), contains('It did not restart.'));
  });

  testWidgets('a folder that cannot be chosen is told', (tester) async {
    await show(
      tester,
      EpicSavesDialog(
        game: Game(
          id: 1,
          name: 'Game',
          store: 'Epic',
          epic: EpicEntry('app', 'Game', installPath: '/x'),
          installed: true,
          favorite: false,
          art: GameArt(),
          description: '',
          genres: [],
        ),
        saves: EpicSaves(
          run: (_) async =>
              throw PlatformExceptionText('Legendary is missing.'),
          root: () => '/not there',
        ),
        pick: () async => throw PlatformExceptionText('No file chooser.'),
      ),
    );
    await work(tester);
    await tester.tap(find.text('Choose folder'));
    await settle(tester);
    expect(find.text('No file chooser.'), findsOneWidget);
  });

  testWidgets('recording settings that cannot be saved are put back',
      (tester) async {
    final temp = Directory.systemTemp.createTempSync('tintcade-qol');
    addTearDown(() => temp.deleteSync(recursive: true));
    File('${temp.path}/file').writeAsStringSync('');
    final before = notifications.items.length;
    await show(
      tester,
      SingleChildScrollView(
        child: RecordingSettings(
          store: OverlayStore(Directory('${temp.path}/file')),
        ),
      ),
    );
    await tester.tap(find.text('Only when I ask'));
    await settle(tester);
    await tester.tap(find.text('The whole session').last);
    await settle(tester);
    await work(tester);
    expect(find.text('Only when I ask'), findsOneWidget);
    expect(await said(tester, before), contains('Could not save settings.'));
  });
}
