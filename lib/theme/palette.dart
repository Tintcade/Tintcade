import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../tokens.dart' show colorTokens;

/// What the light look grows from when no other colour is chosen.
const tintcadeSeed = Color(0xFF6650A4);

/// Every colour of the app, grown from one. Without a seed it is Tintcade's
/// own look, which is what the colours are when nothing is said about them.
Map<String, Color> paletteOf(Color? seed, {required bool light}) {
  if (seed == null && !light) return const {};
  final from = seed ?? tintcadeSeed;
  // A seed without a colour would come out as blue.
  final grey = _spread(from) < .06;
  final scheme = ColorScheme.fromSeed(
    seedColor: from,
    brightness: light ? Brightness.light : Brightness.dark,
    dynamicSchemeVariant: grey
        ? DynamicSchemeVariant.monochrome
        : DynamicSchemeVariant.tonalSpot,
  );
  return {
    // White text is on it in both looks.
    'download-card': light
        ? scheme.primary
        : grey
            ? scheme.outlineVariant
            : scheme.primaryContainer,
    'download-button': scheme.secondaryContainer,
    'primary': scheme.primary,
    'on-primary': scheme.onPrimary,
    'primary-container': scheme.primaryContainer,
    'on-primary-container': scheme.onPrimaryContainer,
    'secondary': scheme.secondary,
    'on-secondary': scheme.onSecondary,
    'secondary-container': scheme.secondaryContainer,
    'on-secondary-container': scheme.onSecondaryContainer,
    'tertiary': scheme.tertiary,
    'on-tertiary': scheme.onTertiary,
    'tertiary-container': scheme.tertiaryContainer,
    'on-tertiary-container': scheme.onTertiaryContainer,
    if (light) 'online': const Color(0xFF1B6C36),
    'error': scheme.error,
    'on-error': scheme.onError,
    'error-container': scheme.errorContainer,
    'on-error-container': scheme.onErrorContainer,
    'surface': scheme.surface,
    'on-surface': scheme.onSurface,
    'surface-variant': light
        ? scheme.surfaceContainerHighest
        : scheme.outlineVariant,
    'on-surface-variant': scheme.onSurfaceVariant,
    'outline': scheme.outline,
    'outline-variant': scheme.outlineVariant,
    'surface-container-lowest': scheme.surfaceContainerLowest,
    'surface-container-low': scheme.surfaceContainerLow,
    'surface-container': scheme.surfaceContainer,
    'surface-container-high': scheme.surfaceContainerHigh,
    'surface-container-highest': scheme.surfaceContainerHighest,
    'inverse-surface': scheme.inverseSurface,
    'inverse-on-surface': scheme.onInverseSurface,
    'inverse-primary': scheme.inversePrimary,
  };
}

/// The same colours, further apart: black or white behind everything, text as
/// clear as it gets, and lines that can be seen.
Map<String, Color> contrastOf(
  Map<String, Color> palette, {
  required bool light,
}) {
  final back = light ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
  final front = light ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
  Color towards(Color color, double part) => Color.lerp(color, front, part)!;

  /// [color], moved until it can be read on [on].
  Color clear(Color color, Color on, {double least = 7}) {
    for (var part = 0.0; part < 1; part += .1) {
      final next = towards(color, part);
      if (contrastBetween(next, on) >= least) return next;
    }
    return front;
  }

  final colors = {
    for (final (name, color) in colorTokens) name: palette[name] ?? color,
  };
  // Filled parts keep their colour, so their text goes to the better end.
  Color over(Color fill) =>
      contrastBetween(fill, front) >= contrastBetween(fill, back)
          ? front
          : back;
  final raised = towards(back, .12);
  return {
    ...colors,
    'surface': back,
    'surface-container-lowest': back,
    'surface-container-low': towards(back, .04),
    'surface-container': towards(back, .06),
    'surface-container-high': towards(back, .09),
    'surface-container-highest': raised,
    'surface-variant': raised,
    'on-surface': front,
    'on-surface-variant': towards(back, .9),
    'outline': towards(back, .8),
    'outline-variant': towards(back, .55),
    'inverse-surface': front,
    'inverse-on-surface': back,
    for (final name in ['primary', 'secondary', 'tertiary', 'error']) ...{
      name: clear(colors[name]!, raised),
      'on-$name': over(clear(colors[name]!, raised)),
      'on-$name-container': over(colors['$name-container']!),
    },
    'online': clear(colors['online']!, raised),
  };
}

/// As the WCAG measure it: 1 for the same colour, 21 for black on white.
double contrastBetween(Color a, Color b) {
  final one = a.computeLuminance() + .05;
  final other = b.computeLuminance() + .05;
  return math.max(one, other) / math.min(one, other);
}

double _spread(Color color) =>
    math.max(color.r, math.max(color.g, color.b)) -
    math.min(color.r, math.min(color.g, color.b));

/// The colour a picture is remembered by: of all hues in it the one with the
/// most and strongest pixels. Grey when it has none.
Color? seedOf(Uint8List rgba) {
  const bins = 24;
  final weight = List.filled(bins, 0.0);
  final sums = List.generate(bins, (_) => [0.0, 0.0, 0.0]);
  var seen = 0;
  var all = 0.0;
  var bright = 0.0;
  for (var at = 0; at + 3 < rgba.length; at += 4) {
    if (rgba[at + 3] < 128) continue;
    seen++;
    final color = Color.fromARGB(255, rgba[at], rgba[at + 1], rgba[at + 2]);
    final spread = _spread(color);
    bright += (color.r + color.g + color.b) / 3;
    if (spread < .08) continue;
    final hue = HSVColor.fromColor(color).hue;
    final bin = (hue / 360 * bins).floor() % bins;
    // Strong colours count for more than large dull areas.
    final counts = spread * spread;
    all += counts;
    weight[bin] += counts;
    sums[bin][0] += color.r * counts;
    sums[bin][1] += color.g * counts;
    sums[bin][2] += color.b * counts;
  }
  if (seen == 0) return null;
  if (all / seen < .004) {
    final grey = (bright / seen * 255).round().clamp(0, 255);
    return Color.fromARGB(255, grey, grey, grey);
  }
  // A hue between two bins is not lost to a smaller one beside it.
  var best = 0;
  var most = -1.0;
  for (var bin = 0; bin < bins; bin++) {
    final near = weight[bin] +
        (weight[(bin + 1) % bins] + weight[(bin + bins - 1) % bins]) / 2;
    if (weight[bin] > 0 && near > most) {
      most = near;
      best = bin;
    }
  }
  int channel(int index) =>
      (sums[best][index] / weight[best] * 255).round().clamp(0, 255);
  return Color.fromARGB(255, channel(0), channel(1), channel(2));
}
