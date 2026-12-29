import 'package:material_ui/material_ui.dart';

import 'easings.dart';

class C {
  static const downloadCard = Color(0xFF4F378B);
  static const downloadButton = Color(0xFF4A4458);
  static const artTitle = Color(0xFFFFFFFF);
  static const primary = Color(0xFFD3BCFD);
  static const onPrimary = Color(0xFF2B2150);
  static const primaryContainer = Color(0xFF4D3D7D);
  static const onPrimaryContainer = Color(0xFFEADCFF);
  static const secondary = Color(0xFFCBC2D9);
  static const onSecondary = Color(0xFF332D41);
  static const secondaryContainer = Color(0xFF43384F);
  static const onSecondaryContainer = Color(0xFFEADFF8);
  static const tertiary = Color(0xFFEFB8D0);
  static const onTertiary = Color(0xFF4A2538);
  static const tertiaryContainer = Color(0xFF633A51);
  static const onTertiaryContainer = Color(0xFFFFD8E8);
  static const online = Color(0xFFC4EED0);
  static const error = Color(0xFFFFB4AB);
  static const onError = Color(0xFF690005);
  static const errorContainer = Color(0xFF93000A);
  static const onErrorContainer = Color(0xFFFFDAD6);
  static const surface = Color(0xFF16131B);
  static const onSurface = Color(0xFFF5EFFF);
  static const surfaceVariant = Color(0xFF4A4554);
  static const onSurfaceVariant = Color(0xFFD3C9DF);
  static const outline = Color(0xFF998FA5);
  static const outlineVariant = Color(0xFF504858);
  static const surfaceContainerLowest = Color(0xFF100D15);
  static const surfaceContainerLow = Color(0xFF1D1A23);
  static const surfaceContainer = Color(0xFF221E2A);
  static const surfaceContainerHigh = Color(0xFF302A37);
  static const surfaceContainerHighest = Color(0xFF3B3442);
  static const inverseSurface = Color(0xFFF5EFFF);
  static const inverseOnSurface = Color(0xFF322E3A);
  static const inversePrimary = Color(0xFF6650A4);
  static const scrim = Color(0xFF000000);
  static const shadow = Color(0xFF000000);
}

class L {
  static const margin = 76.0;
  static const coverType = 64.0;
  static const dockWidth = 412.0;
  static const dockHeight = 56.0;
  static const dockRadius = 18.0;
  static const dockItem = 44.0;
  static const dockItemRadius = 14.0;
  static const setupFillOpacity = 0.05;
}

class S {
  static const downloadRow = 20.0;
  static const thumbnail = 10.0;
  static const xs = 4.0;
  static const s = 8.0;
  static const m = 12.0;
  static const l = 16.0;
  static const xl = 28.0;
  static const full = 9999.0;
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
    fontFamily: 'Google Sans',
    fontFamilyFallback: const ['Roboto', 'Segoe UI', 'Noto Sans', 'sans-serif'],
    fontSize: size,
    fontWeight: FontWeight.values[((weight / 100).round() - 1).clamp(0, 8)],
    fontVariations: [FontVariation('wght', weight)],
    height: lineHeight,
    letterSpacing: letterSpacingEm == null ? null : letterSpacingEm * size,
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
