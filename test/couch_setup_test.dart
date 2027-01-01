import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/app/welcome_intro.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/couch_mode/keyboard.dart';
import 'package:tintcade/couch_mode/scale.dart';
import 'package:tintcade/pages/dialogs/epic_code_dialog.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/setup.dart';
import 'package:tintcade/steam.dart';
import 'package:tintcade/widgets.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tintcade-setup');
    configDirForTests = dir;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.automatic);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('tintcade/couch_mode'), (_) async => null);
  });

  tearDown(() {
    configDirForTests = null;
    dir.deleteSync(recursive: true);
  });

  Future<void> press(WidgetTester tester, String key) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'tintcade/couch_mode',
      const StandardMethodCodec().encodeMethodCall(
          MethodCall('pad', {'key': key, 'kind': 'xbox', 'name': 'Pad'})),
      (_) {},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<Config Function()> openSetup(
    WidgetTester tester,
    ValueChanged<bool> onFinish,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var config = Config.defaultConfig.copyWith(stores: []);
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: StatefulBuilder(
          builder: (context, set) => Setup(
            config: config,
            onChange: (next) => set(() => config = next),
            onFinish: onFinish,
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    return () => config;
  }

  Finder step(int number) => find.text('Step $number of 6');

  testWidgets('a controller starts from the welcome screen', (tester) async {
    var started = 0;
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: WelcomeIntro(
          screenWidth: 800,
          screenHeight: 600,
          markHeight: 100,
          onStart: () => started++,
        ),
      ),
    ));
    await press(tester, 'down');
    expect(started, 0);
    await press(tester, 'accept');
    expect(started, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a controller does the whole setup', (tester) async {
    final finished = <bool>[];
    final config = await openSetup(tester, finished.add);
    await press(tester, 'menu');
    expect(step(1), findsOneWidget);
    await press(tester, 'accept');
    await press(tester, 'accept');
    expect(config().stores, hasLength(1));
    await press(tester, 'menu');
    expect(step(2), findsOneWidget);
    await press(tester, 'back');
    expect(step(1), findsOneWidget);
    await press(tester, 'r1');
    await press(tester, 'r1');
    await press(tester, 'r1');
    expect(step(4), findsOneWidget);
    final size = config().home.tileSize;
    await press(tester, 'accept');
    expect(find.byType(SelectMenu), findsOneWidget);
    await press(tester, 'back');
    expect(find.byType(SelectMenu), findsNothing);
    expect(step(4), findsOneWidget);
    await press(tester, 'accept');
    await press(tester, tileSizes.last == size ? 'up' : 'down');
    await press(tester, 'accept');
    expect(config().home.tileSize, isNot(size));
    await press(tester, 'menu');

    expect(step(5), findsOneWidget);
    await press(tester, 'accept');
    expect(find.text('Stop controller test'), findsOneWidget);
    await press(tester, 'menu');
    expect(step(5), findsOneWidget);
    await press(tester, 'back');
    expect(find.text('Stop controller test'), findsNothing);
    await press(tester, 'down');
    final volume = config().volume;
    await press(tester, 'left');
    expect(config().volume, volume - 5);
    final slider = FocusManager.instance.primaryFocus;
    for (final key in [
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(config().volume, volume - 5);
      expect(FocusManager.instance.primaryFocus == slider,
          key == LogicalKeyboardKey.arrowUp);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(config().volume, volume - 4);
    await press(tester, 'down');
    await press(tester, 'accept');
    expect(config().startInCouchMode, isTrue);

    await press(tester, 'r1');
    await press(tester, 'r1');
    expect(step(6), findsOneWidget);
    expect(finished, isEmpty);
    await tester.runAsync(() async {
      await press(tester, 'menu');
      for (var i = 0; i < 50 && finished.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(finished, [true]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a controller reaches everything in every step', (tester) async {
    await openSetup(tester, (_) {});
    await press(tester, 'accept');
    await press(tester, 'accept');
    for (var number = 1; number <= 6; number++) {
      expect(step(number), findsOneWidget);
      if (number > 1) expect(FocusManager.instance.primaryFocus, isNotNull);
      final scope = FocusManager.instance.primaryFocus!.nearestScope!;
      final reached = <FocusNode>{};
      final queue = [FocusManager.instance.primaryFocus!];
      while (queue.isNotEmpty) {
        final from = queue.removeLast();
        if (!reached.add(from)) continue;
        for (final way in ['down', 'up', 'left', 'right']) {
          from.requestFocus();
          await tester.pump();
          await press(tester, way);
          queue.add(FocusManager.instance.primaryFocus!);
        }
      }
      expect(scope.traversalDescendants.toSet().difference(reached), isEmpty,
          reason: 'step $number');
      await press(tester, 'r1');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the Epic code can be typed with a controller', (tester) async {
    couchMode.value = true;
    addTearDown(() => couchMode.value = false);
    await tester.pumpWidget(const MaterialApp(home: Material(child: SizedBox())));
    final page = tester.element(find.byType(Material).first);
    unawaited(showDialog<void>(
        context: page, builder: (_) => const EpicCodeDialog()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('on your phone'), findsOneWidget);
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(typeInto(focused), isTrue);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('a')));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'a');
    await tester.pumpWidget(const SizedBox());
  });

  test('Steam closes its window only after a new login', () async {
    var id = '1';
    var closed = 0;
    final waiting = closeSteamAfterLogin(
      'x',
      poll: const Duration(milliseconds: 5),
      settle: Duration.zero,
      account: () async => SteamAccount(id: id, name: 'n', avatar: ''),
      close: () async => closed++,
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(closed, 0);
    id = '2';
    await waiting;
    expect(closed, 1);
  });
}
