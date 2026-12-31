import 'dart:convert';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/art_cache.dart';
import 'package:tintcade/pages/resting_page.dart';
import 'package:tintcade/widgets/near_view.dart';

void main() {
  testWidgets('a page left behind keeps its state but no picture',
      (tester) async {
    final url = 'data:image/png;base64,${base64Encode(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAABAAAAAJCAIAAAC0SDtlAAAAE0lEQVR4nGP4TyJgGNXwfzCEEgC7T65gO8f0tAAAAABJRU5ErkJggg==',
    ))}';
    final field = TextEditingController();
    addTearDown(field.dispose);
    Widget page({required bool shown, required bool awake}) => MaterialApp(
          home: Material(
            child: Offstage(
              offstage: !shown,
              child: RestingPage(
                awake: awake,
                child: Column(
                  children: [
                    TextField(controller: field),
                    RepaintBoundary(
                      child: ClipOval(
                        clipBehavior: Clip.antiAliasWithSaveLayer,
                        child: SizedBox(
                          width: 64,
                          height: 36,
                          child: ArtImage(url: url),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
    final picture = find.byType(RawImage, skipOffstage: false);
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(page(shown: true, awake: true));
    await settle();
    await tester.enterText(find.byType(TextField), 'kept');
    await tester.pumpAndSettle();
    final image = tester.widget<RawImage>(picture).image!;
    expect(image.debugDisposed, isFalse);

    // Just left: it may be opened again at once.
    await tester.pumpWidget(page(shown: false, awake: true));
    expect(picture, findsOneWidget);

    await tester.pumpWidget(page(shown: false, awake: false));
    await tester.pump();
    expect(picture, findsNothing);
    expect(image.debugDisposed, isTrue);
    final drawing = tester.renderObject<RenderProxyBox>(
      find.descendant(
        of: find.byType(RestingPage, skipOffstage: false),
        matching: find.byWidgetPredicate((widget) => '$widget' == '_Drawing',
            skipOffstage: false),
        skipOffstage: false,
      ),
    );
    expect(drawing.debugLayer!.firstChild, isNull);

    await tester.pumpWidget(page(shown: true, awake: true));
    await settle();
    expect(tester.widget<RawImage>(picture).image, isNotNull);
    expect(find.text('kept'), findsOneWidget);
    expect(drawing.debugLayer!.firstChild, isNotNull);
  });

  testWidgets('pictures are loaded near the view and let go of far from it',
      (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    late BuildContext place;
    await tester.pumpWidget(MaterialApp(
      home: SingleChildScrollView(
        controller: scroll,
        child: Column(
          children: [
            const SizedBox(height: 2000),
            PicturesNear(
              child: Builder(builder: (context) {
                place = context;
                PicturesAwake.of(context);
                return const SizedBox(height: 100);
              }),
            ),
            const SizedBox(height: 4000),
          ],
        ),
      ),
    ));
    await tester.pump();
    // The window is 600 high, so it is at 1400.
    for (final (offset, awake) in [
      (0.0, false),
      (900.0, false),
      (1100.0, true),
      (3200.0, true),
      (3400.0, false),
      (3200.0, false),
      (2400.0, true),
    ]) {
      scroll.jumpTo(offset);
      await tester.pump();
      expect(PicturesAwake.of(place), awake, reason: 'at $offset');
    }
  });
}
