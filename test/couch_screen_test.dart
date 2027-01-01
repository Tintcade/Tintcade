import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/couch_mode/scale.dart';
import 'package:tintcade/couch_mode/screen.dart';
import 'package:tintcade/couch_mode/screen_dialog.dart';

const _wayland = {'WAYLAND_DISPLAY': 'wayland-1', 'NIRI_SOCKET': '/run/niri'};

class _Niri {
  final set = <String>[];
  bool works = true;
  final now = {'DP-1': 0, 'HDMI-A-1': 0};
  static const modes = [
    (3840, 2160, 60000),
    (1920, 1080, 60000),
    (1920, 1080, 120000),
    (640, 480, 60000),
  ];

  Future<String?> run(List<String> command) async {
    if (command.contains('--json')) {
      return jsonEncode({
        for (final MapEntry(key: name, value: at) in now.entries)
          name: {
            'name': name,
            'modes': [
              for (final (width, height, rate) in modes)
                {'width': width, 'height': height, 'refresh_rate': rate},
            ],
            'current_mode': at,
          },
      });
    }
    if (!works) return null;
    set.add('${command[3]} ${command[5]}');
    now[command[3]] = modes.indexWhere((mode) =>
        command[5] ==
        '${mode.$1}x${mode.$2}@${(mode.$3 / 1000).toStringAsFixed(3)}');
    return '';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final told = <String>[];
  var names = ['DP-1', 'HDMI-A-1'];

  setUp(() {
    told.clear();
    names = ['DP-1', 'HDMI-A-1'];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tintcade/couch_mode'),
            (call) async {
      if (call.method == 'screens') {
        return [
          for (final name in names) {'name': name, 'model': 'TV'},
        ];
      }
      told.add('${call.method} ${call.arguments}');
      return null;
    });
  });

  test('every desktop is read', () {
    final kde = readKde(jsonEncode({
      'outputs': [
        {
          'name': 'DP-1',
          'connected': true,
          'enabled': true,
          'currentModeId': '2',
          'modes': [
            {'id': '1', 'refreshRate': 60, 'size': {'width': 1920, 'height': 1080}},
            {'id': '2', 'refreshRate': 59.9, 'size': {'width': 3840, 'height': 2160}},
          ],
        },
        {'name': 'DP-2', 'connected': false, 'enabled': false, 'modes': []},
      ],
    }));
    expect(kde.single.current!.width, 3840);
    final hyprland = readHyprland(jsonEncode([
      {
        'name': 'DP-1', 'width': 2560, 'height': 1440, 'refreshRate': 59.951,
        'x': 0, 'y': 0, 'scale': 1.25,
        'availableModes': ['2560x1440@59.95Hz', '1920x1080@60.00Hz'],
      },
    ])).single;
    expect(
      screenTool({'WAYLAND_DISPLAY': 'a', 'HYPRLAND_INSTANCE_SIGNATURE': 'b'})!
          .use(hyprland, hyprland.modes.last)
          .last,
      'DP-1,1920x1080@60.00,0x0,1.25',
    );
    final sway = readSway(jsonEncode([
      {
        'name': 'DP-1',
        'active': true,
        'modes': [
          {'width': 1920, 'height': 1080, 'refresh': 60000},
        ],
        'current_mode': {'width': 1920, 'height': 1080, 'refresh': 60000},
      },
    ]));
    expect(sway.single.current!.id, '1920x1080@60.000Hz');
    final wlroots = readWlroots(jsonEncode([
      {
        'name': 'DP-1',
        'enabled': true,
        'modes': [
          {'width': 1920, 'height': 1080, 'refresh': 60.0, 'current': true},
        ],
      },
    ]));
    expect(wlroots.single.current!.height, 1080);
    final x11 = readXrandr('''
Screen 0: minimum 16 x 16, current 2560 x 1440, maximum 32767 x 32767
HDMI-1 connected primary 2560x1440+0+0 (normal left) 700mm x 390mm
   2560x1440    143.83*+  59.95
   1920x1080    119.88    60.00
   1920x1080i   60.00
DP-1 disconnected (normal left inverted right x axis y axis)
''');
    expect(x11.single.name, 'HDMI-1');
    expect(x11.single.modes, hasLength(4));
    expect(
      screenTool({'DISPLAY': ':0'})!
          .use(x11.single, bestModes(x11.single).last),
      ['xrandr', '--output', 'HDMI-1', '--mode', '1920x1080', '--rate', '119.88'],
    );
  });

  test('no tool where there is none to use', () {
    expect(screenTool({'WAYLAND_DISPLAY': 'a', 'XDG_CURRENT_DESKTOP': 'GNOME'}),
        isNull);
    expect(screenTool({'DISPLAY': ':0', 'XDG_CURRENT_DESKTOP': 'gamescope'}),
        isNull);
    expect(screenTool({}), isNull);
  });

  test('the resolution comes and goes with couch mode', () async {
    final niri = _Niri();
    final screen = CouchScreen(run: niri.run, env: _wayland);
    await screen.enter('HDMI-A-1', '1920x1080');
    expect(told, ['screen HDMI-A-1', 'fullscreen true']);
    expect(niri.set, ['HDMI-A-1 1920x1080@120.000']);
    await screen.leave();
    await screen.restore();
    expect(niri.set.skip(1), ['HDMI-A-1 3840x2160@60.000']);

    niri.set.clear();
    await screen.enter('DP-9', '1920x1080');
    await screen.leave();
    await screen.enter('', '');
    expect(niri.set, isEmpty);
  });

  Future<Future<ChosenScreen>> choose(WidgetTester tester, _Niri niri) async {
    couchMode.value = true;
    addTearDown(() => couchMode.value = false);
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (inside) {
        context = inside;
        return const SizedBox();
      }),
    ));
    final chosen = chooseCouchScreen(
      context,
      screen: '',
      resolution: '',
      on: CouchScreen(run: niri.run, env: _wayland),
    );
    await tester.pumpAndSettle();
    return chosen;
  }

  testWidgets('a screen and its resolution are chosen', (tester) async {
    final niri = _Niri();
    final chosen = await choose(tester, niri);
    await tester.tap(find.text('TV (HDMI-A-1)'));
    await tester.pumpAndSettle();
    expect(told, ['screen HDMI-A-1', 'fullscreen true']);
    expect(find.textContaining('640'), findsNothing);
    await tester.tap(find.text('1920 × 1080, 120 Hz'));
    await tester.pumpAndSettle();
    expect(niri.set, ['HDMI-A-1 1920x1080@120.000']);
    await tester.tap(find.text('Keep it'));
    await tester.pumpAndSettle();
    final (:choice, :screen, :resolution) = await chosen;
    expect((choice, screen, resolution),
        (ScreenChoice.chosen, 'HDMI-A-1', '1920x1080'));
  });

  testWidgets('a resolution nobody sees goes back', (tester) async {
    names = ['DP-1'];
    final niri = _Niri();
    final chosen = await choose(tester, niri);
    await tester.tap(find.text('1920 × 1080, 120 Hz'));
    await tester.pumpAndSettle();
    expect(find.text('Keep this resolution?'), findsOneWidget);
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();
    expect((await chosen).resolution, '');
    expect(niri.set.last, 'DP-1 3840x2160@60.000');
  });

  testWidgets('a resolution that fails is not kept', (tester) async {
    names = ['DP-1'];
    final niri = _Niri()..works = false;
    final chosen = await choose(tester, niri);
    await tester.tap(find.text('1920 × 1080, 120 Hz'));
    await tester.pumpAndSettle();
    expect(find.text('Keep this resolution?'), findsNothing);
    expect((await chosen).resolution, '');
    await tester.pump(const Duration(seconds: 10));
  });
}
