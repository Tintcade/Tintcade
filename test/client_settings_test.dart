import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/pages/paired_devices.dart';
import 'package:tintcade/pages/steam_options.dart';
import 'package:tintcade/platform.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/widgets.dart';

/// A Steam that only exists here.
class _Steam {
  final asked = <String>[];
  int region = 190;
  bool shaders = true;
  bool letsIn = true;
  final devices = <Map<String, Object>>[
    {'id': '11', 'name': 'Phone', 'streaming': false},
  ];

  Future<Map<String, dynamic>?> ask(String command) async {
    asked.add(command);
    switch (command.split(' ')) {
      case ['settings']:
        return {
          'region': region,
          'shaders': shaders,
          'shaderWork': false,
          'shaderSize': 7411682206,
          'devices': [...devices],
        };
      case ['region', final id]:
        region = int.parse(id);
      case ['shaders', final on]:
        shaders = on == '1';
      case ['pair', _] when letsIn:
        devices.add({'id': '12', 'name': '', 'streaming': true});
      case ['unpair', final id]:
        devices.removeWhere((device) => device['id'] == id);
    }
    return {'ok': true};
  }
}

void main() {
  late _Steam steam;
  setUp(() {
    steam = _Steam();
    final before = steamSettings;
    steamSettings = SteamSettings(steam.ask, Duration.zero);
    addTearDown(() => steamSettings = before);
  });

  test('what Steam says about itself', () async {
    final now = (await steamSettings.read())!;
    expect((now.region, now.shaders, now.shaderWork), (190, true, false));
    expect(now.devices!.single.name, 'Phone');
    expect(await SteamSettings((_) async => null).read(), isNull);
    expect((await SteamSettings((_) async => {}).read())!.devices, isNull);
  });

  test('pairing waits for the device', () async {
    await steamSettings.pair('1234');
    expect(steam.asked, ['settings', 'pair 1234', 'settings']);
    steam.letsIn = false;
    await expectLater(
      steamSettings.pair('0000'),
      throwsA(isA<PlatformExceptionText>()),
    );
    await steamSettings.setPin('');
    expect(steam.asked.last, 'stream-pin -');
    await expectLater(
      SteamSettings((_) async => {'ok': false}).setRegion(3),
      throwsA(isA<PlatformExceptionText>()),
    );
  });

  test('only the bits of the computer change', () async {
    final sent = <Map<int, Object>>[];
    Future<ProtoFields> call(String method, Map<int, Object> fields) async {
      sent.add(fields);
      return {};
    }

    expect(await setSteamNotice(8, 2 | 4 | 8, false, call: call), 6);
    expect(await setSteamNotice(8, 6, true, call: call), 15);
    expect(sent, [
      {
        1: {1: 8, 2: 6},
      },
      {
        1: {1: 8, 2: 15},
      },
    ]);
  });

  test('no regions without a Steam', () async {
    final root = Directory.systemTemp.createTempSync('tintcade-regions-');
    addTearDown(() => root.deleteSync(recursive: true));
    expect(await steamRegions(root: root.path), isEmpty);
  });

  testWidgets('region and shaders', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SteamDownloadOptions(
          regions: ({language = 'en'}) async => const [
            (id: 190, name: 'Turkey - Istanbul'),
            (id: 5, name: 'Germany - Frankfurt'),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Turkey - Istanbul'), findsOneWidget);
    expect(find.textContaining('6.9'), findsOneWidget);
    await tester.tap(find.text('Turkey - Istanbul'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Germany - Frankfurt').last);
    await tester.pumpAndSettle();
    expect(steam.region, 5);
    expect(find.textContaining('started again'), findsOneWidget);
    await tester.tap(find.text('Shader pre-caching'));
    await tester.pumpAndSettle();
    expect(steam.shaders, isFalse);
    // Nothing is prepared when there are none.
    expect(find.text('Prepare shaders in the background'), findsNothing);
  });

  testWidgets('a kind that Steam refuses is put back', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SteamNoticeRows(
          load: () async => {5: 9, 8: 6},
          set: (kind, targets, on) async => throw PlatformExceptionText('no'),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(ToggleRow), findsNWidgets(2));
    await tester.tap(find.text('Friend requests'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ToggleRow>(find.byType(ToggleRow).first).checked,
      isTrue,
    );
  });

  testWidgets('phones and TVs', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: PairedDevices())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Phone'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '12a345');
    await tester.pump();
    await tester.tap(find.text('Pair'));
    await tester.pumpAndSettle();
    expect(steam.asked, contains('pair 1234'));
    expect(find.text('Unnamed device'), findsOneWidget);
    expect(find.text('Playing now'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.ancestor(of: find.text('Phone'), matching: find.byType(Row)),
        matching: find.text('Remove'),
      ).first,
    );
    await tester.pumpAndSettle();
    expect(steam.asked, contains('unpair 11'));
    expect(find.text('Phone'), findsNothing);
  });
}
