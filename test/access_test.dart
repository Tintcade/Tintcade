import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/art_cache.dart';
import 'package:tintcade/big_picture/scale.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/css.dart';
import 'package:tintcade/notifications/center.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/theme/access.dart';
import 'package:tintcade/theme/palette.dart';
import 'package:tintcade/tokens.dart';

void main() {
  test('the settings are kept, and nonsense is not', () {
    final base = Config.defaultConfig;
    final config = base.copyWith(
      language: 'tr',
      mutedNotices: ['games', 'chat'],
      appearance: base.appearance.copyWith(
        scale: 125,
        bigScale: 150,
        textSize: 115,
        highContrast: true,
        reduceMotion: true,
      ),
    );
    final again = normalizeConfig(config.toJson());
    expect(again.language, 'tr');
    expect(again.mutedNotices, ['games', 'chat']);
    expect(again.appearance.bigScale, 150);
    expect(again.appearance.highContrast, isTrue);
    expect(again.appearance.reduceMotion, isTrue);
    final odd = normalizeConfig({
      ...config.toJson(),
      'language': 'xx',
      'mutedNotices': ['games', 3, 'nothing'],
      'appearance': {'scale': 9000, 'textSize': 'big'},
    });
    expect(odd.language, 'System');
    expect(odd.mutedNotices, ['games']);
    expect(uiScales, contains(odd.appearance.scale));
    expect(odd.appearance.textSize, 100);
  });

  test('high contrast is one', () {
    for (final light in [true, false]) {
      final colors = contrastOf(
        paletteOf(const Color(0xFF6750A4), light: light),
        light: light,
      );
      for (final (text, back) in [
        ('on-surface', 'surface'),
        ('on-surface-variant', 'surface-container-highest'),
        ('primary', 'surface'),
        ('on-primary', 'primary'),
      ]) {
        expect(
          contrastBetween(colors[text]!, colors[back]!),
          greaterThanOrEqualTo(text == 'on-primary' ? 4.5 : 7),
          reason: '$text on $back, light: $light',
        );
      }
    }
  });

  test('a kind that is turned off is not shown', () {
    final center = notifications;
    addTearDown(() {
      center.muted = const {};
      center.clear();
    });
    center.clear();
    center.muted = {'chat'};
    center
      ..notify(title: 'Juno', body: 'hey', kind: 'chat')
      ..notify(title: 'Failed', body: 'no', icon: 'error');
    expect([for (final item in center.items) item.title], ['Failed']);
  });

  testWidgets('sizes, text and motion', (tester) async {
    tester.view
      ..physicalSize = const Size(1600, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sizes = <double>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('tintcade/big_picture'),
      (call) async {
        if (call.method == 'scale') sizes.add(call.arguments as double);
        return null;
      },
    );
    late MediaQueryData media;
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => ScreenScale(child: child!),
      home: Builder(builder: (context) {
        media = MediaQuery.of(context);
        return const SizedBox();
      }),
    ));
    expect(media.size, const Size(1600, 900));
    final base = Config.defaultConfig;
    addTearDown(() {
      access.value = (scale: 1, bigScale: 1, still: false);
      textScale = 1;
      bigPicture.value = false;
      css.refresh();
    });
    followConfig(base.copyWith(
      appearance: base.appearance.copyWith(
        scale: 125,
        bigScale: 80,
        textSize: 130,
        reduceMotion: true,
      ),
    ));
    await tester.pumpAndSettle();
    expect(sizes, [1.25]);
    expect(media.size, const Size(1280, 720));
    expect(media.disableAnimations, isTrue);
    expect(fontScale, closeTo(1.3, .001));
    bigPicture.value = true;
    await tester.pumpAndSettle();
    expect(media.size, const Size(1600, 900));
  });

  test('small pictures have a place of their own', () async {
    const avatar = 'https://avatars.steamstatic.com/'
        '0123456789012345678901234567890123456789_medium.jpg';
    const icon = 'https://shared.akamai.steamstatic.com/community_assets/images'
        '/apps/440/0123456789012345678901234567890123456789.jpg';
    expect(ArtCache.keeps(avatar), isTrue);
    expect(ArtCache.keeps(icon), isTrue);
    expect(
      ArtCache.keeps('https://shared.akamai.steamstatic.com/store_item_assets/'
          'steam/apps/440/library_600x900.jpg'),
      isFalse,
    );
    expect(keptArtDir().path, isNot(artCacheDir().path));
    expect(Directory(keptArtDir().path).parent.path, configDir().path);
  });
}
