import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/game_detail/manage_dialog.dart';
import 'package:tintcade/game_library.dart';
import 'package:tintcade/platform.dart';
import 'package:tintcade/steam.dart';

void main() {
  late Directory dir;
  late File manifest;
  late String game;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('tintcade-updates');
    game = '${dir.path}/steamapps/common/Lantern Coast';
    await Directory(game).create(recursive: true);
    manifest = File('${dir.path}/steamapps/appmanifest_42.acf');
    await manifest.writeAsString(
      '"AppState"\n{\n\t"appid"\t\t"42"\n\t"StateFlags"\t\t"4"\n'
      '\t"AutoUpdateBehavior"\t\t"1"\n\t"UserConfig"\n\t{\n'
      '\t\t"language"\t\t"english"\n\t}\n}\n',
    );
  });
  tearDown(() async {
    steamApps = SteamApps((_) async => null);
    await dir.delete(recursive: true);
  });

  test('with Steam closed the choice is in the manifest', () async {
    expect(await savedSteamUpdates(42, game), SteamUpdates.onLaunch);
    final before = await manifest.readAsString();
    await saveSteamUpdates(42, game, SteamUpdates.first,
        steamRunning: () => false);
    expect(await savedSteamUpdates(42, game), SteamUpdates.first);
    expect(
      await manifest.readAsString(),
      before.replaceFirst('"AutoUpdateBehavior"\t\t"1"',
          '"AutoUpdateBehavior"\t\t"2"'),
    );
    expect(await savedSteamUpdates(43, game), isNull);
  });

  test('an open Steam that does not answer keeps its manifest', () async {
    final before = await manifest.readAsString();
    await expectLater(
      saveSteamUpdates(42, game, SteamUpdates.always, steamRunning: () => true),
      throwsA(isA<PlatformExceptionText>()),
    );
    expect(await manifest.readAsString(), before);
  });

  testWidgets('an open Steam is asked', (tester) async {
    final asked = <String>[];
    var now = 0;
    steamApps = SteamApps((command) async {
      if (command == 'app 42') return {'state': 4, 'autoUpdate': now};
      asked.add(command);
      now = int.parse(command.split(' ').last);
      return {'ok': true};
    });
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: ManageDialog(
          game: steamGame(SteamGame(
            appid: 42,
            name: 'Lantern Coast',
            playtimeMinutes: 0,
            cover: '',
            wide: '',
          )).copyWith(installed: true, installPath: game),
          onJob: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Automatic updates'), findsOneWidget);
    await tester.tap(find.text(SteamUpdates.shared.label).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(SteamUpdates.onLaunch.label).last);
    await tester.pumpAndSettle();
    expect(
      asked.where((command) => !command.startsWith('languages')),
      ['auto-update 42 1'],
    );
    expect(find.text(SteamUpdates.onLaunch.label), findsOneWidget);
  });
}
