import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/couch_mode/keyboard.dart';
import 'package:tintcade/couch_mode/pad.dart';
import 'package:tintcade/couch_mode/trackpads.dart';
import 'package:tintcade/steam_deck.dart';

void main() {
  setUpAll(() => (FontLoader('Google Sans')
        ..addFont(rootBundle.load('assets/fonts/GoogleSans.ttf')))
      .load());

  final told = <(String, Object?)>[];
  void onKey(PadKey key) =>
      steerPopup(_page.currentContext!, key) || steer(key);

  setUp(() {
    told.clear();
    onSteamDeck = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('tintcade/couch_mode'),
            (call) async {
      told.add((call.method, call.arguments));
      return null;
    });
  });

  Future<void> tell(WidgetTester tester, String method, Object? what) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'tintcade/couch_mode',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, what)),
      (data) => const StandardMethodCodec().decodeEnvelope(data!),
    );
    await tester.pump();
  }

  Future<void> press(WidgetTester tester, String key) =>
      tell(tester, 'pad', {'key': key, 'kind': 'xbox', 'name': 'Pad'});

  List<Object?> at(double x, double y, {bool touched = true}) =>
      [touched, false, x, y];

  Future<void> open(WidgetTester tester, {List<Widget>? fields}) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    pads.listen(onKey);
    addTearDown(() => pads.ignore(onKey));
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: TapToType(
          child: Column(
            key: _page,
            children: fields ?? const [SizedBox(height: 20)],
          ),
        ),
      ),
    ));
  }

  Future<Offset> Function(int side, String label) keyboard(
      WidgetTester tester, void Function(String text) onText) {
    var value = TextEditingValue.empty;
    unawaited(showTouchKeyboard(
      _page.currentContext!,
      TypedText(
        read: () => value,
        write: (next) {
          value = next;
          onText(next.text);
        },
      ),
    ));
    return (side, label) async {
      await tester.pump(const Duration(seconds: 1));
      final plate = find.byWidgetPredicate((widget) =>
          widget is CustomPaint && widget.foregroundPainter is ThumbPainter);
      if (plate.evaluate().isEmpty) {
        await tell(tester, 'trackpads',
            [at(0, 0, touched: false), at(0, 0, touched: false)]);
      }
      final size = tester.renderObject<RenderBox>(plate).size;
      final key = tester.renderObject<RenderBox>(
          find.byWidgetPredicate((w) => w is BigKey && w.label == label));
      final center = key.localToGlobal(key.size.center(Offset.zero),
          ancestor: tester.renderObject(plate));
      final half = size.width * .275;
      final middle = side == 0 ? half : size.width - half;
      return Offset((center.dx - middle) / half / 1.2,
          (1 - center.dy / (size.height / 2)) / 1.2);
    };
  }

  Future<void> close(WidgetTester tester) async {
    for (var i = 0; i < 3 && find.byType(TouchKeyboard).evaluate().isNotEmpty; i++) {
      await press(tester, 'back');
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    }
    expect(find.byType(TouchKeyboard), findsNothing);
  }

  testWidgets('both trackpads type', (tester) async {
    var text = '';
    await open(tester);
    final over = keyboard(tester, (value) => text = value);
    final d = await over(0, 'd');
    expect(told, contains(('trackpads', true)));
    final k = await over(1, 'k');
    await tell(tester, 'trackpads', [at(d.dx, d.dy), at(k.dx, k.dy)]);
    await press(tester, 'leftPad');
    await press(tester, 'rightPad');
    expect(text, 'dk');
    expect(
      told.where((one) => one.$1 == 'tick' && (one.$2! as List)[1] == true),
      hasLength(2),
    );
    await close(tester);
    expect(told.last, ('trackpads', false));
  });

  testWidgets('moving over a new letter vibrates', (tester) async {
    await open(tester);
    final over = keyboard(tester, (_) {});
    final d = await over(0, 'd');
    final f = await over(0, 'f');
    final rest = at(0, 0, touched: false);
    await tell(tester, 'trackpads', [at(d.dx, d.dy), rest]);
    told.clear();
    await tell(tester, 'trackpads', [at(d.dx + .01, d.dy), rest]);
    expect(told, isEmpty);
    await tell(tester, 'trackpads', [at(f.dx, f.dy), rest]);
    expect(told.single.$1, 'tick');
    expect(told.single.$2, [0, false]);
    await close(tester);
  });

  testWidgets('a trigger types while its pad is touched', (tester) async {
    var text = '';
    await open(tester);
    final over = keyboard(tester, (value) => text = value);
    final k = await over(1, 'k');
    final rest = at(0, 0, touched: false);
    await tell(tester, 'trackpads', [rest, at(k.dx, k.dy)]);
    await press(tester, 'r2');
    expect(text, 'k');
    await tell(tester, 'trackpads', [rest, rest]);
    await press(tester, 'r2');
    expect(text, 'k');
    await close(tester);
  });

  testWidgets('a mouse moved by the trackpads does nothing', (tester) async {
    final texts = <String>[];
    await open(tester);
    final over = keyboard(tester, texts.add);
    final d = await over(0, 'd');
    final rest = at(0, 0, touched: false);
    await tell(tester, 'trackpads', [at(d.dx, d.dy), rest]);
    await tester.pump(const Duration(milliseconds: 200));
    for (final at in const [Offset(1200, 200), Offset(640, 640)]) {
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(TouchKeyboard), findsOneWidget);
    expect(texts, isEmpty);
    await tell(tester, 'trackpads', [rest, rest]);
    await tester.pump(const Duration(seconds: 1));
    await tester.tapAt(const Offset(1200, 200));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsNothing);
  });

  testWidgets('every corner has a key', (tester) async {
    await open(tester);
    final texts = <String>[];
    final over = keyboard(tester, texts.add);
    await over(0, 'd');
    for (final (x, y) in const [(-1.0, 1.0), (1.0, 1.0), (1.0, -1.0)]) {
      await tell(tester, 'trackpads', [at(x, y), at(x, y)]);
      await press(tester, 'leftPad');
      await press(tester, 'rightPad');
    }
    expect(tester.takeException(), isNull);
    expect(texts, isNotEmpty);
    await close(tester);
  });

  testWidgets('a tap on a field types when a controller is used',
      (tester) async {
    await open(tester, fields: const [TextField(), SizedBox(height: 200)]);
    pads.typed();
    await tester.tap(find.byType(TextField));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsNothing);

    await press(tester, 'l1');
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsOneWidget);
    await tester.tapAt(const Offset(1200, 200));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsNothing);
    await tester.tapAt(const Offset(600, 150));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsNothing);
  });

  testWidgets('a tap on a field types on a handheld', (tester) async {
    onSteamDeck = true;
    await open(tester, fields: const [TextField()]);
    pads.typed();
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(TouchKeyboard), findsOneWidget);
    await close(tester);
  });

  test('handhelds are known', () {
    bool known(String vendor, String product, [String board = '']) =>
        isHandheld(vendor: vendor, product: product, board: board);
    expect(known('ASUSTeK COMPUTER INC.', 'ROG Ally RC71L_RC71L'), isTrue);
    expect(known('LENOVO', '83E1'), isTrue);
    expect(
        known('Micro-Star International Co., Ltd.', 'Claw 8 AI+', 'MS-1T52'),
        isTrue);
    expect(known('AYANEO', 'AYANEO 2'), isTrue);
    expect(known('GPD', 'G1618-04'), isTrue);
    expect(known('LENOVO', '20XW'), isFalse);
    expect(known('ASUSTeK COMPUTER INC.', 'ROG Strix G614'), isFalse);
    expect(known('GPD', 'P2 MAX'), isFalse);
  });
}

final _page = GlobalKey();
