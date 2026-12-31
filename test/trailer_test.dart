import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/background.dart';
import 'package:tintcade/trailer.dart';
import 'package:tintcade/widgets/trailer_view.dart';

const _main = '''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="x",URI="sound.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=5800000,RESOLUTION=1920x1080,AUDIO="a"
large.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2600000,RESOLUTION=1280x720,AUDIO="a"
middle.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1000000,RESOLUTION=640x360,AUDIO="a"
small.m3u8
''';

String _list(String name) => '''
#EXTM3U
#EXT-X-MAP:URI="$name/head.m4s"
#EXTINF:3
$name/1.m4s
#EXTINF:3
$name/2.m4s
#EXTINF:2.5
$name/3.m4s
#EXT-X-ENDLIST
''';

final _url = Uri.parse('https://example.org/t/main.m3u8');

void main() {
  final asked = <String>[];
  Future<Uint8List> fetch(Uri url) async {
    final path = url.path.substring(3);
    asked.add(path);
    return utf8.encode(switch (path) {
      'main.m3u8' => _main,
      final list when list.endsWith('.m3u8') => _list(list.split('.').first),
      final piece => '<$piece>',
    });
  }

  setUp(asked.clear);

  test('takes the smallest size that fills its place', () async {
    final small = await TrailerStream.open(_url, 380, fetch);
    expect((small.width, small.height), (640, 360));
    expect(small.length, 8500);
    expect('${small.videoHead}', 'https://example.org/t/small/head.m4s');
    expect('${small.pieces[2].sound}', 'https://example.org/t/sound/3.m4s');
    expect((small.pieces[2].start, small.pieces[2].end), (6000, 8500));
    expect((await TrailerStream.open(_url, 500, fetch)).height, 720);
    expect((await TrailerStream.open(_url, 3000, fetch)).height, 1080);
  });

  testWidgets('sends the pieces, shows the pictures and keeps the place',
      (tester) async {
    late Directory dir;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('tintcade-trailer');
      // Stands for the helper: asks for one piece, shows one picture at two
      // seconds, and writes down what it is sent.
      final player = File('${dir.path}/player');
      await player.writeAsString('''
#!/bin/sh
echo "\$\$ \$*" >> "${dir.path}/runs"
printf 'N\\0\\0\\0\\0\\0\\0\\0P\\0\\0\\0\\320\\007\\0\\0'
head -c \$((\$2 * \$3 * 4)) /dev/zero
exec cat 3>&1 >> "${dir.path}/sent"
''');
      await Process.run('chmod', ['+x', player.path]);
    });
    addTearDown(() => dir.deleteSync(recursive: true));
    List<String> lines(String name) {
      final file = File('${dir.path}/$name');
      if (!file.existsSync()) return const [];
      return latin1.decode(file.readAsBytesSync()).split('\n');
    }

    Future<void> wait(bool Function() done) async {
      for (var i = 0; i < 80 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(done(), isTrue);
    }

    final trailer = TrailerPlayer(
      url: _url,
      program: '${dir.path}/player',
      fetch: fetch,
    );
    Widget app({required bool shown}) => MaterialApp(
          home: Material(
            child: Center(
              child: SizedBox(
                width: 640,
                height: 360,
                child: TickerMode(
                  enabled: shown,
                  child: TrailerView(player: trailer),
                ),
              ),
            ),
          ),
        );
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(shown: true));
    await wait(() => trailer.picture.value != null);
    expect(trailer.picture.value!.width, 640);
    expect(lines('runs').first, endsWith(' --trailer 640 360 0 70'));
    expect(find.text('0:02 / 0:08'), findsOneWidget);
    await wait(() => lines('sent').join().contains('T\x00\x00\x00\xb8\x0b'));
    // The heads come first, each with the first piece.
    expect(lines('sent').join(), contains('<small/head.m4s><small/1.m4s>'));
    expect(lines('sent').join(), contains('<sound/head.m4s><sound/1.m4s>'));
    expect(otherSound.busy, isTrue);

    // Hidden, it stops and the music may go on.
    await tester.pumpWidget(app(shown: false));
    await tester.pump();
    expect(otherSound.busy, isFalse);
    await wait(() => lines('sent').join().contains('S\x00\x00\x00\x01'));
    await tester.pumpWidget(app(shown: true));
    await tester.pump();
    expect(otherSound.busy, isTrue);

    await tester.tap(find.bySemanticsLabel('Pause'));
    await tester.pump();
    expect(trailer.playing, isFalse);
    expect(otherSound.busy, isFalse);

    // Another place starts with the piece it is in.
    asked.clear();
    trailer.seek(7000);
    await wait(() => lines('runs').length == 3 && asked.length == 4);
    expect(lines('runs')[1], endsWith(' --trailer 640 360 7000 70'));
    expect(asked, containsAll(['small/3.m4s', 'sound/3.m4s']));

    final pid = lines('runs')[1].split(' ').first;
    await tester.pumpWidget(const SizedBox());
    trailer.dispose();
    await wait(() => !Directory('/proc/$pid').existsSync());
  });

  testWidgets('says when it cannot be played', (tester) async {
    final trailer =
        TrailerPlayer(url: _url, program: '/nowhere/player', fetch: fetch);
    addTearDown(trailer.dispose);
    await tester.runAsync(() async {
      trailer.fit(const Size(640, 360));
      for (var i = 0; i < 100 && !trailer.failed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(trailer.failed, isTrue);
    expect(otherSound.busy, isFalse);
  });
}
