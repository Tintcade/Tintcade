import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/art_cache.dart';
import 'package:tintcade/pages.dart';

void main() {
  testWidgets('banner uses half the window height and cover fit', (
    tester,
  ) async {
    const url =
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAJCAIAAAC0SDtlAAAAE0lEQVR4nGP4TyJgGNXwfzCEEgC7T65gO8f0tAAAAABJRU5ErkJggg==';
    await tester.runAsync(() => ArtCache.measure(url));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final window in [const Size(1280, 720), const Size(800, 600)]) {
      await tester.binding.setSurfaceSize(window);
      for (final banner in [true, false]) {
        await tester.pumpWidget(
          MaterialApp(
            home: ShellBackdrop(url: url, banner: banner),
          ),
        );
        expect(
          tester.widget<Image>(find.byType(Image)).fit,
          BoxFit.cover,
        );
        expect(
          tester.getRect(find.byType(ShaderMask)),
          Offset.zero &
              Size(
                window.width,
                banner ? window.height / 2 : window.height,
              ),
        );
      }
    }
  });
}
