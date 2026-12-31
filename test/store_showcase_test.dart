import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/art_cache.dart';
import 'package:tintcade/game_detail/store_showcase.dart';
import 'package:tintcade/storefront.dart';
import 'package:tintcade/trailer.dart';
import 'package:tintcade/widgets/trailer_view.dart';

String _reply({int success = 1}) => jsonEncode({
      'response': {
        'store_items': [
          {
            'appid': 42,
            'success': success,
            'basic_info': {
              'short_description': 'Boats &amp; more',
              'developers': [
                {'name': 'Harbour'},
              ],
              'publishers': [
                {'name': 'Pier'},
              ],
            },
            'release': {'steam_release_date': 1691074826},
            'screenshots': {
              'all_ages_screenshots': [
                for (final name in ['a', 'b', 'c'])
                  {'filename': 'steam/apps/42/ss_$name.jpg?t=1'},
              ],
            },
            'trailers': {
              'highlights': [
                {
                  'trailer_name': 'Launch',
                  'screenshot_medium': '7/movie_600x337.jpg',
                  'microtrailer': [
                    {'filename': '42/1/microtrailer.webm'},
                    {'filename': '42/1/microtrailer.mp4'},
                  ],
                  'adaptive_trailers': [
                    {'cdn_path': '42/1/dash.mpd', 'encoding': 'dash_h264'},
                    {'cdn_path': '42/1/main.m3u8', 'encoding': 'hls_h264'},
                  ],
                },
              ],
            },
            'full_description_bbcode':
                '[p]One[/p][p]Two[/p][p]Three[/p][p]Four[/p]',
          },
        ],
      },
    });

void main() {
  Future<int Function()> open(
    WidgetTester tester, {
    double above = 0,
    int success = 1,
    String? player,
    TrailerFetch? fetch,
  }) async {
    var asked = 0;
    await tester.binding.setSurfaceSize(const Size(1000, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = Storefront(fetch: (url, {json}) async {
      asked++;
      return (status: 200, body: _reply(success: success));
    });
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(
          size: Size(1000, 720),
          disableAnimations: true),
        child: Material(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: above),
                StoreShowcase(
                  appid: 42,
                  country: 'DE',
                  store: store,
                  player: () => player,
                  fetch: fetch,
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    return () => asked;
  }

  Finder picture(String url) =>
      find.byWidgetPredicate((widget) => widget is ArtImage && widget.url == url);

  const base = 'https://shared.fastly.steamstatic.com/store_item_assets/'
      'steam/apps/';

  testWidgets('shows pictures, facts and the text of the store page',
      (tester) async {
    final asked = await open(tester);
    expect(asked(), 1);
    expect(find.text('Harbour'), findsOneWidget);
    expect(find.text('3 Aug 2023'), findsOneWidget);
    expect(find.text('Boats & more'), findsOneWidget);
    // The video first, large and in the strip.
    expect(picture('${base}7/movie_600x337.jpg'), findsNWidgets(2));
    expect(picture('${base}7/movie_full.jpg'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Next picture').first);
    await tester.pump();
    expect(picture('${base}42/ss_a.1920x1080.jpg?t=1'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Previous picture').first);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Previous picture').first);
    await tester.pump();
    expect(picture('${base}42/ss_c.1920x1080.jpg?t=1'), findsOneWidget);

    expect(find.text('Four'), findsNothing);
    await tester.ensureVisible(find.text('Read more'));
    await tester.tap(find.text('Read more'));
    await tester.pump();
    expect(find.text('Four'), findsOneWidget);
  });

  testWidgets('a screenshot fills the window, and the last one stays chosen',
      (tester) async {
    await open(tester);
    await tester.tap(find.bySemanticsLabel('Next picture').first);
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Show it large'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.text('2 / 3'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsNothing);
    expect(picture('${base}42/ss_b.1920x1080.jpg?t=1'), findsOneWidget);
  });

  testWidgets('plays all of a trailer until another picture is chosen',
      (tester) async {
    final asked = <Uri>[];
    await open(
      tester,
      player: '/nowhere/player',
      fetch: (url) {
        asked.add(url);
        // Stays on its way.
        return Completer<Uint8List>().future;
      },
    );
    await tester.tap(find.bySemanticsLabel('Play Launch'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(TrailerView), findsOneWidget);
    expect('${asked.single}',
        'https://video.fastly.steamstatic.com/store_trailers/42/1/main.m3u8');
    await tester.tap(find.bySemanticsLabel('Show it large'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getSize(find.byType(TrailerView)), const Size(1000, 720));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getSize(find.byType(TrailerView)).width, lessThan(1000));
    await tester.tap(find.bySemanticsLabel('Next picture').first);
    await tester.pump();
    expect(find.byType(TrailerView), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('asks for nothing before it is scrolled close', (tester) async {
    final asked = await open(tester, above: 2000);
    expect(asked(), 0);
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -1800));
    await tester.pump();
    await tester.pump();
    expect(asked(), 1);
    expect(find.text('Harbour'), findsOneWidget);
  });

  testWidgets('shows nothing for a game Steam does not sell', (tester) async {
    await open(tester, success: 15);
    expect(find.text('On the store'), findsNothing);
  });

  testWidgets('a picture is unpacked from its file in the size of its place',
      (tester) async {
    final folder = Directory.systemTemp.createTempSync('art');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/a.png')
      ..writeAsBytesSync(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAABAAAAAJCAIAAAC0SDtlAAAAE0lEQVR4nGP4TyJgGNXwfzCEEgC7T65gO8f0tAAAAABJRU5ErkJggg==',
      ));
    final url = '${file.uri}';
    final provider = ArtPicture(url, width: 8, height: 4);
    final image = await tester.runAsync(() async {
      final done = provider.resolve(ImageConfiguration.empty);
      ImageInfo? shown;
      done.addListener(ImageStreamListener((info, _) => shown = info));
      for (var i = 0; i < 200 && shown == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      return shown;
    });
    expect((image!.image.width, image.image.height), (8, 4));
    expect(ArtCache.sizeOf(url), (width: 16, height: 9));
    expect(provider.fits, isTrue);
    expect(provider, ArtPicture(url, width: 8, height: 4));
  });
}
