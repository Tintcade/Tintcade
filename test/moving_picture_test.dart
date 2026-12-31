import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/widgets/moving_picture.dart';

void main() {
  testWidgets('shows a video only while it can be seen', (tester) async {
    late Directory dir;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('tintcade-video');
      // Stands for the helper: writes the same picture until nobody reads.
      final player = File('${dir.path}/player');
      await player.writeAsString(
        '#!/bin/sh\necho "\$\$ \$2 \$3" >> "${dir.path}/runs"\n'
        'exec cat /dev/zero\n',
      );
      await Process.run('chmod', ['+x', player.path]);
    });
    addTearDown(() => dir.deleteSync(recursive: true));
    Widget app({required bool shown}) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 100,
          height: 50,
          child: TickerMode(
            enabled: shown,
            child: MovingPicture(
              url: 'https://example.org/back.webm',
              player: () => '${dir.path}/player',
              load: (_) async => File('${dir.path}/player'),
            ),
          ),
        ),
      ),
    );
    Future<void> wait(bool Function() done) async {
      for (var i = 0; i < 60 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(done(), isTrue);
    }

    RawImage image() => tester.widget<RawImage>(find.byType(RawImage));
    List<String> runs() {
      final file = File('${dir.path}/runs');
      return file.existsSync() ? file.readAsLinesSync() : const [];
    }

    bool alive(String run) =>
        Directory('/proc/${run.split(' ').first}').existsSync();

    await tester.pumpWidget(app(shown: false));
    await tester.pump();
    expect(runs(), isEmpty);
    expect(image().image, isNull);

    await tester.pumpWidget(app(shown: true));
    await wait(() => image().image != null);
    expect(image().image!.width, 100);
    expect(runs().single, endsWith(' 100 50'));

    await tester.pumpWidget(app(shown: false));
    await wait(() => !alive(runs().single));
    // The last picture stays.
    expect(image().image, isNotNull);

    await tester.pumpWidget(app(shown: true));
    await wait(() => runs().length == 2);
    await tester.pumpWidget(const SizedBox());
    await wait(() => !alive(runs().last));
  });
}
