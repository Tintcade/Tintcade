import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/css.dart';
import 'package:tintcade/paths.dart';
import 'package:tintcade/setup_steps/appearance_step.dart';
import 'package:tintcade/theme/look.dart';
import 'package:tintcade/theme/palette.dart';
import 'package:tintcade/theme/wallpaper.dart';
import 'package:tintcade/tokens.dart';

Uint8List _pixels(Map<Color, int> colors) => Uint8List.fromList([
      for (final MapEntry(:key, :value) in colors.entries)
        for (var i = 0; i < value; i++) ...[
          (key.r * 255).round(),
          (key.g * 255).round(),
          (key.b * 255).round(),
          255,
        ],
    ]);

double _contrast(Color a, Color b) {
  final (one, two) = (a.computeLuminance(), b.computeLuminance());
  final (high, low) = one > two ? (one, two) : (two, one);
  return (high + .05) / (low + .05);
}

void main() {
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('look'));
  tearDown(() {
    basePalette = const {};
    overlayPalette = const {};
    resetTokens();
    home.deleteSync(recursive: true);
  });

  File write(String path, String text) => File('${home.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  test("Tintcade's own look is what the colours are without a choice", () {
    expect(paletteOf(null, light: false), isEmpty);
    resetTokens();
    expect(C.primary, const Color(0xFFD3BCFD));
    expect(C.surface, const Color(0xFF16131B));
    expect(C.light, isFalse);
    expect(readable(const Color(0xFFE0BE4A)), const Color(0xFFE0BE4A));
  });

  test('every look can be read', () {
    const pairs = [
      ('on-surface', 'surface'),
      ('on-surface', 'surface-container-highest'),
      ('on-surface-variant', 'surface-container-high'),
      ('on-primary', 'primary'),
      ('on-primary-container', 'primary-container'),
      ('on-secondary-container', 'download-button'),
      ('art-title', 'download-card'),
      ('online', 'surface-container-high'),
      ('error', 'surface-container-high'),
      ('primary', 'surface-container-high'),
    ];
    for (final seed in [
      null,
      const Color(0xFFD02020),
      const Color(0xFF20C060),
      const Color(0xFFF0E020),
      const Color(0xFF808080),
    ]) {
      for (final light in [true, false]) {
        basePalette = paletteOf(seed, light: light);
        resetTokens();
        expect(C.light, light);
        final colors = {
          for (final (name, color) in colorTokens)
            name: basePalette[name] ?? color,
        };
        for (final (ink, paper) in pairs) {
          expect(
            _contrast(colors[ink]!, colors[paper]!),
            greaterThan(4),
            reason: '$ink on $paper, $seed, light: $light',
          );
        }
        expect(
          _contrast(
              readable(const Color(0xFFE0BE4A)), C.surfaceContainerHigh),
          greaterThan(3),
        );
      }
    }
  });

  test('a picture is remembered by its strongest colour', () {
    final seed = seedOf(_pixels({
      const Color(0xFF202024): 900,
      const Color(0xFFE08020): 200,
      const Color(0xFF3050A0): 60,
    }))!;
    expect(HSVColor.fromColor(seed).hue, closeTo(30, 6));
    final grey = seedOf(_pixels({const Color(0xFF909090): 50}))!;
    expect((grey.r, grey.g), (grey.b, grey.b));
    expect(paletteOf(grey, light: false)['primary']!.r,
        closeTo(paletteOf(grey, light: false)['primary']!.b, .01));
    expect(seedOf(Uint8List(0)), isNull);
  });

  group('the wallpaper is read', () {
    DesktopWallpaper of(
      String desktop, {
      String settings = '',
      bool dark = false,
    }) =>
        DesktopWallpaper(
          environment: {'HOME': home.path, 'XDG_CURRENT_DESKTOP': desktop},
          ask: (program, arguments) async => settings,
          dark: () => dark,
        );

    test('from GNOME, with its dark picture and its slideshows', () async {
      final day = write('Pictures/day one.jpg', '');
      final night = write('Pictures/night.jpg', '');
      const schema = 'org.gnome.desktop.background';
      final settings = "$schema picture-options 'zoom'\n"
          "$schema picture-uri '${Uri.file(day.path)}'\n"
          "$schema picture-uri-dark '${Uri.file(night.path)}'\n"
          "$schema primary-color '#102030'\n";
      expect((await of('GNOME', settings: settings).read())!.picture!.path,
          day.path);
      expect(
          (await of('ubuntu:GNOME', settings: settings, dark: true).read())!
              .picture!
              .path,
          night.path);
      expect(
          (await of('GNOME',
                      settings: settings.replaceAll("'zoom'", "'none'"))
                  .read())!
              .color,
          '#102030');
      final show = write('show.xml',
          '<background><static><file>${day.path}</file></static></background>');
      expect(
          (await of('GNOME',
                      settings: "$schema picture-uri 'file://${show.path}'")
                  .read())!
              .picture!
              .path,
          day.path);
      expect(await of('GNOME').read(), isNull);
    });

    test('from KDE, also when it is a package of sizes', () async {
      write('walls/Sea/contents/images/large.png', 'xxxx');
      final small = write('walls/Sea/contents/images/small.png', 'x');
      write('.config/plasma-org.kde.plasma.desktop-appletsrc',
          '[Containments][1][Wallpaper][org.kde.image][General]\n'
          'Image=file://${home.path}/walls/Sea/\n');
      final desktop = of('KDE');
      expect((await desktop.read())!.picture!.path, small.path);
      expect(desktop.watched.single.path, '${home.path}/.config');
      expect(desktop.about('${home.path}/.config/kwinrc'), isFalse);
    });

    test('from desktops that are put together by hand', () async {
      final picture = write('a b.png', '');
      final config = write('.config/hypr/hyprpaper.conf',
          'preload = ~/a b.png\nwallpaper = DP-1,~/a b.png\n');
      expect((await of('Hyprland').read())!.picture!.path, picture.path);
      config.deleteSync();
      write('.config/sway/config', 'output * bg "~/a b.png" fill\n');
      expect((await of('sway').read())!.picture!.path, picture.path);
    });
  });

  testWidgets('a chosen colour is used, and a style sheet comes before it',
      (tester) async {
    configDirForTests = home;
    addTearDown(() => configDirForTests = null);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final own = AppLook();
    addTearDown(own.dispose);
    addTearDown(() => css.apply(''));
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(
      home: LookFade(
        child: Builder(builder: (inner) {
          context = inner;
          return ColoredBox(color: C.surface);
        }),
      ),
    ));
    Color drawn() => tester.widget<ColoredBox>(find
        .descendant(
            of: find.byElementPredicate((e) => e == context),
            matching: find.byType(ColoredBox))
        .first)
        .color;
    const base = Config.defaultConfig;
    var appearance = base.appearance;
    own.follow(appearance);
    await tester.pumpAndSettle();
    expect(drawn(), const Color(0xFF16131B));

    appearance = appearance.copyWith(
        accentSource: accentCustom, customColor: '#20c060');
    own.follow(appearance);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(RawImage), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byType(RawImage), findsNothing);
    expect(C.primary.g, greaterThan(C.primary.r));
    expect(overlayPalette, isNotEmpty);
    expect(drawn(), C.surface);

    own.follow(appearance.copyWith(theme: 'Light'));
    await tester.pumpAndSettle();
    expect(C.light, isTrue);
    expect(drawn(), C.surface);
    css.apply(':root { --surface: #102030 }');
    await tester.pumpAndSettle();
    expect(C.surface, const Color(0xFF102030));
    css.apply('');

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    own.follow(base.appearance);
    await tester.pumpAndSettle();
    expect(C.light, isTrue);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(C.primary, const Color(0xFFD3BCFD));
    expect(basePalette, isEmpty);
  });

  test('settings from before the colours worked keep the look', () {
    final config = normalizeConfig({
      'appearance': {
        'accentSource': 'Wallpaper',
        'wallpaper': {'name': 'Sample wallpaper', 'color': '#d3bcfd'},
      },
    });
    expect(config.appearance.accentSource, accentTintcade);
    expect(config.appearance.wallpaper.own, isFalse);
  });

  testWidgets('each source has its own settings', (tester) async {
    var value = Config.defaultConfig.appearance;
    Future<void> show() => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: AppearanceStep(
              value: value,
              onChange: (next) => value = next,
              preview: false,
            ),
          ),
        ));
    await show();
    expect(find.text('Wallpaper'), findsNothing);
    value = value.copyWith(accentSource: accentFromWallpaper);
    await show();
    expect(find.text('The one on your desktop'), findsOneWidget);
    expect(find.text('Use desktop'), findsNothing);
    value = value.copyWith(
        wallpaper: const WallpaperConfig(name: 'sea.jpg', color: '#204060'));
    await show();
    expect(find.text('sea.jpg'), findsOneWidget);
    await tester.tap(find.text('Use desktop'));
    expect(value.wallpaper.own, isFalse);
    value = value.copyWith(accentSource: accentCustom);
    await show();
    expect(find.text('Accent color'), findsOneWidget);
  });
}
