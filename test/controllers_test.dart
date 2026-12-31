import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/big_picture/pad.dart';
import 'package:tintcade/controllers.dart';
import 'package:tintcade/pages/controllers_page.dart';
import 'package:tintcade/platform.dart';
import 'package:tintcade/steam.dart';

const _wireless = Controller(
  id: 'event21',
  name: 'Library',
  vendor: 0x45e,
  product: 0x28e,
  wireless: true,
  battery: 12,
);

PadReading _reading({
  Map<int, double> axes = const {},
  Set<int> buttons = const {},
  PadKind kind = PadKind.xbox,
}) =>
    (
      id: '/dev/input/event21',
      name: 'Pad',
      kind: kind,
      vendor: 0x45e,
      product: 0x28e,
      axes: axes,
      buttons: buttons,
    );

const _preferences = '''
"ControllerPersonalization"
{
	"name"		"Pad"
	"stick_left_deadzone"		"-1"
	"stick_right_deadzone"		"9000"
	"rumble"		"1"
}
''';

void main() {
  test('controllers and their batteries from the kernel', () async {
    final root = Directory.systemTemp.createTempSync('tintcade-sys-');
    addTearDown(() => root.deleteSync(recursive: true));
    void device(
      String event,
      String name, {
      required String keys,
      String vendor = '054c',
      String product = '09cc',
      String bus = '0005',
      Map<String, String> battery = const {},
    }) {
      final real = Directory('${root.path}/devices/$event-parent');
      final input = Directory('${real.path}/input/input1')
        ..createSync(recursive: true);
      for (final MapEntry(:key, :value) in {
        'name': name,
        'capabilities/key': keys,
        'id/vendor': vendor,
        'id/product': product,
        'id/bustype': bus,
      }.entries) {
        File('${input.path}/$key')
          ..createSync(recursive: true)
          ..writeAsStringSync('$value\n');
      }
      final node = Directory('${root.path}/class/input/$event')
        ..createSync(recursive: true);
      Link('${node.path}/device').createSync(input.path);
      if (battery.isEmpty) return;
      final power = Directory('${real.path}/power_supply/$event-battery')
        ..createSync(recursive: true);
      for (final MapEntry(:key, :value) in battery.entries) {
        File('${power.path}/$key').writeAsStringSync('$value\n');
      }
      Directory('${root.path}/class/power_supply').createSync(recursive: true);
      Link('${root.path}/class/power_supply/$event-battery')
          .createSync(power.path);
    }

    // BTN_GAMEPAD is bit 48 of the fifth word.
    const pad = '7fdb000000000000 0 0 0 0';
    device('event3', 'DualShock', keys: pad, battery: {
      'capacity': '40',
      'status': 'Charging',
    });
    device('event4', 'Pro Controller', keys: pad, battery: {
      'capacity_level': 'Low',
      'status': 'Discharging',
    });
    device('event5', 'Wired', keys: pad, bus: '0003');
    device('event6', 'Keyboard', keys: '1000000000007 ff800000000007ff');
    device('event7', 'Steam', keys: pad, vendor: '28de', product: '11ff');

    final found = await readControllers(root.path);
    expect([for (final one in found) one.name],
        ['DualShock', 'Pro Controller', 'Wired']);
    expect(found[0].battery, 40);
    expect(found[0].charging, isTrue);
    expect(found[0].wireless, isTrue);
    expect(found[0].vendor, 0x54c);
    expect(found[1].power, 'Low');
    expect(found[1].low, isTrue);
    expect(found[2].power, isEmpty);
    expect(found[2].wireless, isFalse);
    expect(await readControllers('${root.path}/none'), isEmpty);
  });

  test('sticks, triggers and names of buttons', () {
    final xbox = _reading(
      axes: {0: .5, 1: -.5, 2: 1, 3: .25, 4: 0, 5: -1, 16: -1, 17: 0},
      buttons: {0x130, 0x137},
    );
    final sticks = padSticks(xbox);
    expect(sticks.left, const Offset(.5, -.5));
    expect(sticks.right, const Offset(.25, 0));
    expect((sticks.l2, sticks.r2), (1, 0));
    expect(padButtons(xbox), ['A', 'RB', 'Left']);
    // An Xbox controller over Bluetooth has its right stick elsewhere.
    final wireless = padSticks(_reading(
      axes: {0: 0, 1: 0, 2: .3, 5: .4, 9: 1, 10: -1},
    ));
    expect(wireless.right, const Offset(.3, .4));
    expect((wireless.l2, wireless.r2), (0, 1));
    expect(
      padButtons(_reading(kind: PadKind.playstation, buttons: {0x130, 0x138})),
      ['Cross', 'L2'],
    );
    expect(deadZoneFor(0), leastDeadZone);
    expect(deadZoneFor(.1), inInclusiveRange(5000, 5800));
    expect(deadZoneFor(.5), mostDeadZone);
  });

  group('dead zones', () {
    late Directory root;
    late File file;
    setUp(() {
      root = Directory.systemTemp.createTempSync('tintcade-zones-');
      file = File(
        '${root.path}/steamapps/common/Steam Controller Configs/77/config/'
        'preferences_45e-28e-abc.vdf',
      )
        ..createSync(recursive: true)
        ..writeAsStringSync(_preferences);
    });
    tearDown(() => root.deleteSync(recursive: true));

    test('are read and written, and nothing else', () async {
      var closed = 0;
      final zones = StickCalibration(root.path, '77', whileClosed: (change) {
        closed++;
        return change();
      });
      expect(await zones.read(0x45e, 0x28e), (left: null, right: 9000));
      expect(await zones.read(0x54c, 0x9cc), isNull);
      await zones.write(0x45e, 0x28e, (left: 500, right: null));
      expect(closed, 1);
      expect(
        file.readAsStringSync(),
        _preferences
            .replaceFirst('"-1"', '"$leastDeadZone"')
            .replaceFirst('"9000"', '"-1"'),
      );
      await expectLater(
        zones.write(0x54c, 0x9cc, (left: null, right: null)),
        throwsA(isA<PlatformExceptionText>()),
      );
      expect(closed, 1);
    });

    testWidgets('are measured in the test', (tester) async {
      final calibration = StickCalibration(
        root.path,
        '77',
        whileClosed: (change) => change(),
      );
      Future<void> send(Map<int, double> axes, [List<int> buttons = const []]) =>
          tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            'tintcade/big_picture',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('pad-state', {
                'id': '/dev/input/event21',
                'name': 'Pad',
                'kind': 'xbox',
                'vendor': 0x45e,
                'product': 0x28e,
                'axes': axes,
                'buttons': buttons,
              }),
            ),
            (_) {},
          );

      await tester.runAsync(() async {
        await tester.pumpWidget(MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) =>
                    ControllerTest(_wireless, calibration: calibration),
              ),
              child: const Text('open'),
            ),
          ),
        ));
        await tester.tap(find.text('open'));
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.text('27%'), findsOneWidget);

      await send({0: 0, 1: 0, 3: .1, 4: 0}, [0x130]);
      await tester.pump();
      expect(find.text('A'), findsOneWidget);
      await tester.ensureVisible(find.text('Measure'));
      await tester.tap(find.text('Measure'));
      await tester.pump();
      await send({0: .05, 1: 0, 3: .12, 4: 0});
      await tester.pump(const Duration(seconds: 4));
      final right = deadZoneFor(.12);
      expect(find.text('${(right * 100 / stickRange).round()}%'),
          findsOneWidget);

      // Held, B closes it. A short press is only shown.
      await send({}, [0x131]);
      await tester.pump(const Duration(milliseconds: 300));
      await send({});
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(ControllerTest), findsOneWidget);
      await send({}, [0x131]);
      await tester.pump(const Duration(milliseconds: 1300));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ControllerTest), findsNothing);
    });
  });

  testWidgets('the sign shows the one with the least left', (tester) async {
    final before = controllers;
    addTearDown(() => controllers = before);
    var all = <Controller>[];
    controllers = Controllers(() async => all);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Row(children: [PadBatterySign()]))),
    );
    await tester.pump();
    expect(find.byType(PadPower), findsNothing);
    all = [_wireless];
    await tester.pump(const Duration(seconds: 31));
    await tester.pump();
    expect(find.text('12%'), findsOneWidget);
    // Nobody looks, nobody asks.
    await tester.pumpWidget(const SizedBox());
  });
}
