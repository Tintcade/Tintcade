import 'package:material_ui/material_ui.dart';

import 'easings.dart';

class C {
  /// Whether the app is light, also when a style sheet made it so.
  static bool get light => surface.computeLuminance() > .4;

  static Color downloadCard = const Color(0xFF4F378B);
  static Color downloadButton = const Color(0xFF4A4458);
  static Color artTitle = const Color(0xFFFFFFFF);
  static Color primary = const Color(0xFFD3BCFD);
  static Color onPrimary = const Color(0xFF2B2150);
  static Color primaryContainer = const Color(0xFF4D3D7D);
  static Color onPrimaryContainer = const Color(0xFFEADCFF);
  static Color secondary = const Color(0xFFCBC2D9);
  static Color onSecondary = const Color(0xFF332D41);
  static Color secondaryContainer = const Color(0xFF43384F);
  static Color onSecondaryContainer = const Color(0xFFEADFF8);
  static Color tertiary = const Color(0xFFEFB8D0);
  static Color onTertiary = const Color(0xFF4A2538);
  static Color tertiaryContainer = const Color(0xFF633A51);
  static Color onTertiaryContainer = const Color(0xFFFFD8E8);
  static Color online = const Color(0xFFC4EED0);
  static Color error = const Color(0xFFFFB4AB);
  static Color onError = const Color(0xFF690005);
  static Color errorContainer = const Color(0xFF93000A);
  static Color onErrorContainer = const Color(0xFFFFDAD6);
  static Color surface = const Color(0xFF16131B);
  static Color onSurface = const Color(0xFFF5EFFF);
  static Color surfaceVariant = const Color(0xFF4A4554);
  static Color onSurfaceVariant = const Color(0xFFD3C9DF);
  static Color outline = const Color(0xFF998FA5);
  static Color outlineVariant = const Color(0xFF504858);
  static Color surfaceContainerLowest = const Color(0xFF100D15);
  static Color surfaceContainerLow = const Color(0xFF1D1A23);
  static Color surfaceContainer = const Color(0xFF221E2A);
  static Color surfaceContainerHigh = const Color(0xFF302A37);
  static Color surfaceContainerHighest = const Color(0xFF3B3442);
  static Color inverseSurface = const Color(0xFFF5EFFF);
  static Color inverseOnSurface = const Color(0xFF322E3A);
  static Color inversePrimary = const Color(0xFF6650A4);
  static Color scrim = const Color(0xFF000000);
  static Color shadow = const Color(0xFF000000);
}

class L {
  static const margin = 76.0;
  static const coverType = 64.0;
  static const dockHeight = 56.0;
  static const dockRadius = 18.0;
  static const dockItem = 44.0;
  static const dockItemRadius = 14.0;
  static const setupFillOpacity = 0.05;
}

class S {
  static double downloadRow = 20.0;
  static double thumbnail = 10.0;
  static double xs = 4.0;
  static double s = 8.0;
  static double m = 12.0;
  static double l = 16.0;
  static double xl = 28.0;
  static double full = 9999;
}

class M {
  static const emphasized = Cubic(0.2, 0, 0, 1);
  static const cover = Cubic(0.83, 0, 0.17, 1);
  static const land = Cubic(0.47, 0, 0.82, 0.55);
  static const switchHandle = Cubic(0.175, 0.885, 0.32, 1.275);
  /// Like easeOutBack, but softer: the dock's highlight travels far.
  static const dock = Cubic(0.34, 1.35, 0.64, 1);
  static const pageSwipe = Duration(milliseconds: 360);
  static const easeOut = Cubic(0, 0, 0.58, 1);
  static const easeIn = Cubic(0.42, 0, 1, 1);
  static const easeInOut = Cubic(0.42, 0, 0.58, 1);
  static const achievementsExpand = easeOutCubic;
  static const achievementsShrink = easeInOutCubic;
  static const achievementsText = easeOutCubic;
  static const achievementsCard = easeInOutQuad;
  static const achievementsExpandDuration = Duration(milliseconds: 480);
}

Color mix(Color a, double percent, Color b) {
  return Color.alphaBlend(a.withValues(alpha: percent), b);
}

Color fade(Color a, double percent) => a.withValues(alpha: percent);

TextStyle gs(
  double size, {
  double weight = 400,
  double? lineHeight,
  double? letterSpacingEm,
  Color? color,
}) {
  return TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: const ['Roboto', 'Segoe UI', 'Noto Sans', 'sans-serif'],
    fontSize: size * fontScale,
    fontWeight: FontWeight.values[((weight / 100).round() - 1).clamp(0, 8)],
    fontVariations: [FontVariation('wght', weight)],
    height: lineHeight,
    letterSpacing: letterSpacingEm == null ? null : letterSpacingEm * size * fontScale,
    color: color,
  );
}

Color? parseCssColor(String value) {
  final v = value.trim();
  final hex = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(v);
  if (hex != null) {
    return Color(int.parse('FF${hex.group(1)}', radix: 16));
  }
  final rgb = RegExp(r'^rgb\(\s*([^,]+),\s*([^,]+),\s*([^)]+)\)$').firstMatch(v);
  if (rgb != null) {
    final parts = [rgb.group(1)!, rgb.group(2)!, rgb.group(3)!];
    if (parts.every((p) => int.tryParse(p.trim()) != null)) {
      return Color.fromARGB(
        255,
        int.parse(parts[0].trim()),
        int.parse(parts[1].trim()),
        int.parse(parts[2].trim()),
      );
    }
  }
  return null;
}

double clampNum(double v, double lo, double hi) =>
    v < lo ? lo : (v > hi ? hi : v);

/// The name, start value and place of each colour, for style sheets.
final _colorTokens = <String, (Color, void Function(Color))>{
  'download-card': (const Color(0xFF4F378B), (value) => C.downloadCard = value),
  'download-button': (const Color(0xFF4A4458), (value) => C.downloadButton = value),
  'art-title': (const Color(0xFFFFFFFF), (value) => C.artTitle = value),
  'primary': (const Color(0xFFD3BCFD), (value) => C.primary = value),
  'on-primary': (const Color(0xFF2B2150), (value) => C.onPrimary = value),
  'primary-container': (const Color(0xFF4D3D7D), (value) => C.primaryContainer = value),
  'on-primary-container': (const Color(0xFFEADCFF), (value) => C.onPrimaryContainer = value),
  'secondary': (const Color(0xFFCBC2D9), (value) => C.secondary = value),
  'on-secondary': (const Color(0xFF332D41), (value) => C.onSecondary = value),
  'secondary-container': (const Color(0xFF43384F), (value) => C.secondaryContainer = value),
  'on-secondary-container': (const Color(0xFFEADFF8), (value) => C.onSecondaryContainer = value),
  'tertiary': (const Color(0xFFEFB8D0), (value) => C.tertiary = value),
  'on-tertiary': (const Color(0xFF4A2538), (value) => C.onTertiary = value),
  'tertiary-container': (const Color(0xFF633A51), (value) => C.tertiaryContainer = value),
  'on-tertiary-container': (const Color(0xFFFFD8E8), (value) => C.onTertiaryContainer = value),
  'online': (const Color(0xFFC4EED0), (value) => C.online = value),
  'error': (const Color(0xFFFFB4AB), (value) => C.error = value),
  'on-error': (const Color(0xFF690005), (value) => C.onError = value),
  'error-container': (const Color(0xFF93000A), (value) => C.errorContainer = value),
  'on-error-container': (const Color(0xFFFFDAD6), (value) => C.onErrorContainer = value),
  'surface': (const Color(0xFF16131B), (value) => C.surface = value),
  'on-surface': (const Color(0xFFF5EFFF), (value) => C.onSurface = value),
  'surface-variant': (const Color(0xFF4A4554), (value) => C.surfaceVariant = value),
  'on-surface-variant': (const Color(0xFFD3C9DF), (value) => C.onSurfaceVariant = value),
  'outline': (const Color(0xFF998FA5), (value) => C.outline = value),
  'outline-variant': (const Color(0xFF504858), (value) => C.outlineVariant = value),
  'surface-container-lowest': (const Color(0xFF100D15), (value) => C.surfaceContainerLowest = value),
  'surface-container-low': (const Color(0xFF1D1A23), (value) => C.surfaceContainerLow = value),
  'surface-container': (const Color(0xFF221E2A), (value) => C.surfaceContainer = value),
  'surface-container-high': (const Color(0xFF302A37), (value) => C.surfaceContainerHigh = value),
  'surface-container-highest': (const Color(0xFF3B3442), (value) => C.surfaceContainerHighest = value),
  'inverse-surface': (const Color(0xFFF5EFFF), (value) => C.inverseSurface = value),
  'inverse-on-surface': (const Color(0xFF322E3A), (value) => C.inverseOnSurface = value),
  'inverse-primary': (const Color(0xFF6650A4), (value) => C.inversePrimary = value),
  'scrim': (const Color(0xFF000000), (value) => C.scrim = value),
  'shadow': (const Color(0xFF000000), (value) => C.shadow = value),
};

final _sizeTokens = <String, (double, void Function(double))>{
  'radius-download-row': (20.0, (value) => S.downloadRow = value),
  'radius-thumbnail': (10.0, (value) => S.thumbnail = value),
  'radius-xs': (4.0, (value) => S.xs = value),
  'radius-s': (8.0, (value) => S.s = value),
  'radius-m': (12.0, (value) => S.m = value),
  'radius-l': (16.0, (value) => S.l = value),
  'radius-xl': (28.0, (value) => S.xl = value),
  'radius-full': (9999.0, (value) => S.full = value),
};

Iterable<(String, Color)> get colorTokens => [
      for (final MapEntry(:key, :value) in _colorTokens.entries) (key, value.$1),
    ];
Iterable<(String, double)> get sizeTokens => [
      for (final MapEntry(:key, :value) in _sizeTokens.entries) (key, value.$1),
    ];

String fontFamily = 'Google Sans';
double fontScale = 1;

/// The size of the text the user chose. A style sheet's comes on top.
double textScale = 1;

/// The colours that were chosen instead of Tintcade's own. A style sheet still
/// comes before them.
Map<String, Color> basePalette = const {};

/// The same for the game overlay, which is always dark.
Map<String, Color> overlayPalette = const {};

/// A fixed colour that is made for a dark app, so that it can also be read in
/// a light one.
Color readable(Color color) {
  if (!C.light) return color;
  final hsl = HSLColor.fromColor(color);
  var lightness = hsl.lightness.clamp(0.0, .45);
  while (lightness > .1 &&
      hsl.withLightness(lightness).toColor().computeLuminance() > .16) {
    lightness -= .02;
  }
  return hsl.withLightness(lightness).toColor();
}

void resetTokens() {
  for (final MapEntry(key: name, value: (color, set)) in _colorTokens.entries) {
    set(basePalette[name] ?? color);
  }
  for (final (size, set) in _sizeTokens.values) {
    set(size);
  }
  fontFamily = 'Google Sans';
  fontScale = textScale;
}

bool setColorToken(String name, Color color) {
  final token = _colorTokens[name];
  token?.$2(color);
  return token != null;
}

bool setSizeToken(String name, double size) {
  final token = _sizeTokens[name];
  token?.$2(size.clamp(0, 9999));
  return token != null;
}
