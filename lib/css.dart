import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import 'art_cache.dart';
import 'css/sheet.dart';
import 'l10n/l10n.dart';
import 'paths.dart';
import 'tokens.dart';

export 'l10n/l10n.dart' show tr;
export 'css/sheet.dart'
    show CssNode, CssProblem, CssSheet, cssColor, cssLength;

final css = CssStyles();

/// Keeps the user's `style.css`. Without one every styled widget is the plain
/// Flutter widget it stands for, so it costs nothing.
class CssStyles extends ChangeNotifier {
  CssSheet _sheet = CssSheet.empty;
  String _text = '';
  DateTime? _changed;
  final _found = <String, Map<String, String>>{};

  static File file() => File('${configDir().path}/style.css');

  /// Starts without the user's styles, for when they broke the app.
  static bool off = Platform.environment['TINTCADE_NO_CSS'] == '1';

  bool get active => _sheet.rules.isNotEmpty;
  CssSheet get sheet => _sheet;
  String get text => _text;

  /// The styles of plugins. The user's own go over them.
  String _packs = '';

  void setPacks(String text) {
    if (off || text == _packs) return;
    _packs = text;
    _use(_text);
  }

  /// Reads the file again when it was changed.
  Future<void> load() async {
    if (off) return;
    try {
      final stat = await file().stat();
      if (stat.type == FileSystemEntityType.notFound) {
        _changed = null;
        if (_text.isNotEmpty) apply('');
        return;
      }
      if (stat.modified == _changed) return;
      _changed = stat.modified;
      apply(await file().readAsString());
    } on FileSystemException {
      // What was read before stays.
    }
  }

  Future<void> save(String text) async {
    apply(text);
    final target = file();
    if (text.trim().isEmpty) {
      if (await target.exists()) await target.delete();
      _changed = null;
      return;
    }
    await target.parent.create(recursive: true);
    final fresh = File('${target.path}.new');
    await fresh.writeAsString(text, flush: true);
    await fresh.rename(target.path);
    _changed = (await target.stat()).modified;
  }

  void apply(String text) {
    if (text != _text) _use(text);
  }

  void _use(String own) {
    _text = own;
    final text = _packs.isEmpty ? own : '$_packs\n$own';
    _sheet = text.trim().isEmpty ? CssSheet.empty : CssSheet.parse(text);
    _found.clear();
    refresh();
    if (hidden('picture')) PaintingBinding.instance.imageCache.clear();
  }

  /// Draws everything again with the colours and sizes there are now.
  void refresh() {
    _applyTokens();
    notifyListeners();
    // Colours and sizes are read while building, and nothing else tells the
    // widgets that they changed.
    final binding = WidgetsBinding.instance;
    void again(Element element) {
      element.markNeedsBuild();
      element.visitChildren(again);
    }

    binding.rootElement?.visitChildren(again);
  }

  /// Whether pages stay ready after leaving them.
  bool get keepsPages => _sheet.variables['keep-pages'] != 'none';

  void _applyTokens() {
    resetTokens();
    final cache = double.tryParse(_sheet.variables['picture-cache'] ?? '');
    ArtCache.limit = cache == null
        ? ArtCache.maxMemoryBytes
        : (cache.clamp(0, 256) * 1024 * 1024).round();
    for (final MapEntry(:key, :value) in _sheet.variables.entries) {
      final color = cssColor(value);
      if (color != null && setColorToken(key, color)) continue;
      final length = cssLength(value);
      if (length != null && setSizeToken(key, length)) continue;
      if (key == 'font-family') fontFamily = _unquoted(cssList(value).first);
      if (key == 'font-scale') {
        fontScale =
            ((double.tryParse(value) ?? 1) * textScale).clamp(.6, 2);
      }
    }
  }

  /// Everything the user's rules say about a place.
  Map<String, String> of(CssNode node) {
    if (!active) return const {};
    final signature = StringBuffer();
    for (CssNode? at = node; at != null; at = at.parent) {
      signature.write(
        '${at.type}#${at.id}.${at.classes.join('.')}'
        ':${at.states.join(':')} ',
      );
    }
    if (_found.length > 2000) _found.clear();
    return _found.putIfAbsent('$signature', () => _sheet.of(node));
  }

  /// Whether the user took something out. What is hidden is never built, so
  /// it loads nothing and does no work.
  bool hidden(String type, {String id = ''}) =>
      active && of(CssNode(type, id: id))['display'] == 'none';
}

String _unquoted(String text) => text.replaceAll(RegExp(r'''^["']|["']$'''), '');

/// Lets the rules see what a widget is in.
class CssScope extends InheritedWidget {
  const CssScope({super.key, required this.node, this.style, required super.child});

  final CssNode node;

  /// What text inside takes over.
  final Map<String, String>? style;

  /// What is inside keeps its own look, whatever the rules say.
  const CssScope.plain({super.key, required super.child})
      : node = const CssNode(''),
        style = null;

  bool get plain => node.type.isEmpty;

  static CssScope? of(BuildContext context) => css.active
      ? context.dependOnInheritedWidgetOfExactType<CssScope>()
      : null;

  @override
  bool updateShouldNotify(CssScope oldWidget) =>
      oldWidget.node != node || oldWidget.style != style;
}

/// Pointer and keyboard on the button around a widget.
class CssPress extends InheritedWidget {
  const CssPress({super.key, required this.states, required super.child});

  final Set<String> states;

  static Set<String> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CssPress>()?.states ??
      const {};

  @override
  bool updateShouldNotify(CssPress oldWidget) =>
      oldWidget.states.length != states.length ||
      !oldWidget.states.containsAll(states);
}

const _inherited = {
  'color', 'font-family', 'font-size', 'font-weight', 'font-style', //
  'letter-spacing', 'text-transform', 'text-align', 'text-shadow',
};

EdgeInsets? _edges(Map<String, String> style, String name) {
  final words = cssWords(style[name] ?? '').map(cssLength).toList();
  double? at(int index) => switch (words.length) {
        0 => null,
        1 => words[0],
        2 => words[index % 2],
        3 => words[index == 3 ? 1 : index],
        _ => words[index],
      };
  final sides = [
    for (final (index, side) in const ['top', 'right', 'bottom', 'left'].indexed)
      cssLength(style['$name-$side']) ?? at(index),
  ];
  if (sides.every((side) => side == null)) return null;
  final [top, right, bottom, left] = [
    for (final side in sides) math.max(0.0, side ?? 0),
  ];
  return EdgeInsets.fromLTRB(left, top, right, bottom);
}

BorderRadius? _radius(Map<String, String> style) {
  final value = style['border-radius'];
  if (value == null) return null;
  final words = [
    for (final word in cssWords(value)) cssLength(word, whole: 200) ?? 0.0,
  ];
  double at(int index) => switch (words.length) {
        1 => words[0],
        2 => words[index % 2],
        3 => words[index == 3 ? 1 : index],
        _ => words[index],
      };
  if (words.isEmpty) return null;
  return BorderRadius.only(
    topLeft: Radius.circular(at(0)),
    topRight: Radius.circular(at(1)),
    bottomRight: Radius.circular(at(2)),
    bottomLeft: Radius.circular(at(3)),
  );
}

BorderSide? _side(String? text) {
  if (text == null) return null;
  if (text.trim() == 'none' || text.trim() == '0') return BorderSide.none;
  var width = 1.0;
  Color color = C.outline;
  for (final word in cssWords(text)) {
    final length = cssLength(word);
    if (length != null) {
      width = length;
    } else if (cssColor(word) case final found?) {
      color = found;
    }
  }
  return BorderSide(width: width, color: color);
}

BoxBorder? _border(Map<String, String> style) {
  var all = _side(style['border']);
  final color = cssColor(style['border-color']);
  final width = cssLength(style['border-width']);
  if (color != null || width != null) {
    all = BorderSide(
      color: color ?? all?.color ?? C.outline,
      width: width ?? all?.width ?? 1,
    );
  }
  final sides = [
    for (final side in const ['top', 'right', 'bottom', 'left'])
      _side(style['border-$side']),
  ];
  if (all == null && sides.every((side) => side == null)) return null;
  final [top, right, bottom, left] = [
    for (final side in sides) side ?? all ?? BorderSide.none,
  ];
  if (top == right && right == bottom && bottom == left) {
    return Border.fromBorderSide(top);
  }
  return Border(top: top, right: right, bottom: bottom, left: left);
}

List<BoxShadow>? _shadows(String? text) {
  if (text == null) return null;
  if (text.trim() == 'none') return const [];
  final out = <BoxShadow>[];
  for (final part in cssList(text)) {
    final lengths = <double>[];
    Color color = const Color(0x80000000);
    for (final word in cssWords(part)) {
      final length = cssLength(word);
      if (length != null) {
        lengths.add(length);
      } else if (cssColor(word) case final found?) {
        color = found;
      }
    }
    if (lengths.length < 2) continue;
    out.add(BoxShadow(
      color: color,
      offset: Offset(lengths[0], lengths[1]),
      blurRadius: lengths.length > 2 ? math.max(0, lengths[2]) : 0,
      spreadRadius: lengths.length > 3 ? lengths[3] : 0,
    ));
  }
  return out;
}

Gradient? cssGradient(String text) {
  final call = RegExp(r'^(linear|radial)-gradient\((.*)\)$', dotAll: true)
      .firstMatch(text.trim());
  if (call == null) return null;
  final parts = cssList(call[2]!);
  var angle = math.pi;
  final first = parts.first;
  final degrees = RegExp(r'^(-?[\d.]+)deg$').firstMatch(first);
  if (degrees != null) {
    angle = double.parse(degrees[1]!) * math.pi / 180;
    parts.removeAt(0);
  } else if (first.startsWith('to ')) {
    final up = first.contains('top');
    final down = first.contains('bottom');
    angle = switch ((first.contains('right'), first.contains('left'))) {
      (true, _) => up ? .25 : down ? .75 : .5,
      (_, true) => up ? 1.75 : down ? 1.25 : 1.5,
      _ => up ? 0 : 1,
    } * math.pi;
    parts.removeAt(0);
  } else if (cssColor(cssWords(first).firstOrNull) == null) {
    parts.removeAt(0);
  }
  final colors = <Color>[];
  final stops = <double?>[];
  for (final part in parts) {
    final words = cssWords(part);
    final color = cssColor(words.firstOrNull);
    if (color == null) return null;
    colors.add(color);
    stops.add(words.length > 1 ? cssLength(words[1], whole: 1) : null);
  }
  if (colors.length < 2) return null;
  stops.first ??= 0;
  stops.last ??= 1;
  for (var i = 1; i < stops.length; i++) {
    if (stops[i] != null) continue;
    var next = i;
    while (stops[next] == null) {
      next++;
    }
    final from = stops[i - 1]!;
    stops[i] = from + (stops[next]! - from) / (next - i + 1);
  }
  final places = [for (final stop in stops) stop!.clamp(0.0, 1.0)];
  if (call[1] == 'radial') {
    return RadialGradient(colors: colors, stops: places, radius: .7);
  }
  final direction = Alignment(math.sin(angle), -math.cos(angle));
  return LinearGradient(
    begin: Alignment(-direction.x, -direction.y),
    end: direction,
    colors: colors,
    stops: places,
  );
}

/// A picture next to the style sheet. The web is not asked for any.
DecorationImage? _image(String text, Map<String, String> style) {
  final name = RegExp(
    r'''url\(\s*["']?([^"')]+)["']?\s*\)''',
  ).firstMatch(text)?[1];
  if (name == null || name.contains('://') && !name.startsWith('file://')) {
    return null;
  }
  final path = name.startsWith('file://')
      ? Uri.parse(name).toFilePath()
      : name.startsWith('/')
          ? name
          : '${configDir().path}/$name';
  return DecorationImage(
    // Never larger in memory than the window.
    image: ResizeImage(
      FileImage(File(path)),
      width: 1280,
      policy: ResizeImagePolicy.fit,
    ),
    fit: switch (style['background-size']) {
      'contain' => BoxFit.contain,
      'auto' => BoxFit.none,
      _ => BoxFit.cover,
    },
    repeat: style['background-repeat'] == 'repeat'
        ? ImageRepeat.repeat
        : ImageRepeat.noRepeat,
    onError: (_, _) {},
  );
}

BoxDecoration cssDecoration(BoxDecoration base, Map<String, String> style) {
  final background = style['background'];
  final picture = style['background-image'] ?? background ?? '';
  final gradient = cssGradient(picture);
  final image = _image(picture, style);
  final color = cssColor(style['background-color']) ?? cssColor(background);
  final clear = background != null || style['background-color'] != null;
  final radius = _radius(style);
  final round = base.shape == BoxShape.circle && radius == null;
  final border = _border(style);
  return BoxDecoration(
    color: gradient != null
        ? null
        : color ??
            (background == 'none'
                ? Colors.transparent
                : base.color),
    gradient: gradient ?? (clear ? null : base.gradient),
    image: image ?? base.image,
    shape: round ? BoxShape.circle : BoxShape.rectangle,
    borderRadius: round
        ? null
        // Corners can only be round when all sides of the border are alike.
        : border is Border && !border.isUniform
            ? null
            : radius ?? base.borderRadius,
    border: border ?? base.border,
    boxShadow: _shadows(style['box-shadow']) ?? base.boxShadow,
  );
}

Matrix4? _transform(String? text) {
  if (text == null || text == 'none') return null;
  final out = Matrix4.identity();
  for (final call in RegExp(r'(\w+)\(([^)]*)\)').allMatches(text)) {
    final values = cssList(call[2]!);
    double number(int index, double other) => index >= values.length
        ? other
        : cssLength(values[index].replaceAll('deg', '')) ?? other;
    switch (call[1]) {
      case 'scale':
        final x = number(0, 1);
        out.scaleByDouble(x, number(1, x), 1, 1);
      case 'rotate':
        out.rotateZ(number(0, 0) * math.pi / 180);
      case 'translate':
        out.translateByDouble(number(0, 0), number(1, 0), 0, 1);
      case 'translateX':
        out.translateByDouble(number(0, 0), 0, 0, 1);
      case 'translateY':
        out.translateByDouble(0, number(0, 0), 0, 1);
    }
  }
  return out;
}

Duration? _duration(String? text) {
  final match = RegExp(r'([\d.]+)(ms|s)\b').firstMatch(text ?? '');
  if (match == null) return text == 'none' ? Duration.zero : null;
  final number = double.parse(match[1]!);
  return Duration(
    milliseconds: (match[2] == 's' ? number * 1000 : number).round(),
  );
}

/// A box the user's rules can change: `Container` and `AnimatedContainer` with
/// a name.
class CssBox extends StatelessWidget {
  const CssBox(
    this.name, {
    super.key,
    this.id = '',
    this.classes = const {},
    this.checked = false,
    this.disabled = false,
    this.width,
    this.height,
    this.constraints,
    this.padding,
    this.margin,
    this.alignment,
    this.decoration = const BoxDecoration(),
    this.clipBehavior = Clip.none,
    this.duration,
    this.curve = Curves.linear,
    this.child,
  });

  final String name;
  final String id;
  final Set<String> classes;
  final bool checked;
  final bool disabled;
  final double? width;
  final double? height;
  final BoxConstraints? constraints;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final AlignmentGeometry? alignment;
  final BoxDecoration decoration;
  final Clip clipBehavior;

  /// How long changes take. Null: they happen at once.
  final Duration? duration;
  final Curve curve;
  final Widget? child;

  Widget _box({
    required double? width,
    required double? height,
    required BoxConstraints? constraints,
    required EdgeInsetsGeometry? padding,
    required EdgeInsetsGeometry? margin,
    required BoxDecoration decoration,
    required Duration? duration,
    required Widget? child,
    Matrix4? transform,
  }) =>
      duration == null
          ? Container(
              width: width,
              height: height,
              constraints: constraints,
              padding: padding,
              margin: margin,
              alignment: alignment,
              decoration: decoration,
              clipBehavior: clipBehavior,
              transform: transform,
              transformAlignment: Alignment.center,
              child: child,
            )
          : AnimatedContainer(
              duration: duration,
              curve: curve,
              width: width,
              height: height,
              constraints: constraints,
              padding: padding,
              margin: margin,
              alignment: alignment,
              decoration: decoration,
              clipBehavior: clipBehavior,
              transform: transform,
              transformAlignment: Alignment.center,
              child: child,
            );

  @override
  Widget build(BuildContext context) {
    final scope = CssScope.of(context);
    if (!css.active || (scope?.plain ?? false)) {
      return _box(
        width: width,
        height: height,
        constraints: constraints,
        padding: padding,
        margin: margin,
        decoration: decoration,
        duration: duration,
        child: child,
      );
    }
    final node = CssNode(
      name,
      id: id,
      classes: classes,
      states: {
        ...CssPress.of(context),
        if (checked) 'checked',
        if (disabled) 'disabled',
      },
      parent: scope?.node,
    );
    final style = css.of(node);
    if (style['display'] == 'none') return const SizedBox.shrink();
    final passed = {
      ...?scope?.style,
      for (final MapEntry(:key, :value) in style.entries)
        if (_inherited.contains(key)) key: value,
    };
    final inside = child == null
        ? null
        : CssScope(node: node, style: passed, child: child!);
    if (style.isEmpty) {
      return _box(
        width: width,
        height: height,
        constraints: constraints,
        padding: padding,
        margin: margin,
        decoration: decoration,
        duration: duration,
        child: inside,
      );
    }
    double? limit(String name) => cssLength(style[name]);
    final wide = limit('width') ?? width;
    final high = limit('height') ?? height;
    final limits = BoxConstraints(
      minWidth: limit('min-width') ?? constraints?.minWidth ?? 0,
      maxWidth: limit('max-width') ?? constraints?.maxWidth ?? double.infinity,
      minHeight: limit('min-height') ??
          (limit('height') == null ? constraints?.minHeight ?? 0 : 0),
      maxHeight:
          limit('max-height') ?? constraints?.maxHeight ?? double.infinity,
    ).normalize();
    final decorated = cssDecoration(decoration, style);
    Widget box = _box(
      width: wide,
      height: high,
      constraints: limits == const BoxConstraints() ? null : limits,
      padding: _edges(style, 'padding') ?? padding,
      margin: _edges(style, 'margin') ?? margin,
      decoration: decorated,
      duration: _duration(style['transition']) ?? duration,
      transform: _transform(style['transform']),
      child: inside,
    );
    final blur = RegExp(r'blur\(([\d.]+)').firstMatch(
      style['backdrop-filter'] ?? '',
    )?[1];
    if (blur != null) {
      final sigma = (double.tryParse(blur) ?? 0).clamp(0.0, 60.0);
      box = ClipRRect(
        borderRadius: decorated.borderRadius ?? BorderRadius.zero,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: box,
        ),
      );
    }
    final opacity = double.tryParse(style['opacity'] ?? '');
    return opacity == null
        ? box
        : Opacity(opacity: opacity.clamp(0, 1), child: box);
  }
}

TextStyle cssTextStyle(TextStyle? base, Map<String, String> style) {
  final size = cssLength(style['font-size'], em: base?.fontSize ?? 14);
  final weight = switch (style['font-weight']) {
    null => null,
    'bold' => 700,
    'normal' => 400,
    final number => int.tryParse(number),
  };
  final family = style['font-family'];
  final shadows = _shadows(style['text-shadow']);
  return (base ?? const TextStyle()).copyWith(
    color: cssColor(style['color']),
    fontSize: size,
    fontWeight: weight == null
        ? null
        : FontWeight.values[((weight / 100).round() - 1).clamp(0, 8)],
    fontVariations: weight == null
        ? null
        : [FontVariation('wght', weight.toDouble())],
    fontFamily: family == null ? null : _unquoted(cssList(family).first),
    fontStyle: switch (style['font-style']) {
      'italic' => FontStyle.italic,
      'normal' => FontStyle.normal,
      _ => null,
    },
    letterSpacing: cssLength(
      style['letter-spacing'],
      em: size ?? base?.fontSize ?? 14,
    ),
    height: double.tryParse(style['line-height'] ?? ''),
    decoration: switch (style['text-decoration']) {
      'none' => TextDecoration.none,
      'underline' => TextDecoration.underline,
      'line-through' => TextDecoration.lineThrough,
      _ => null,
    },
    shadows: shadows,
  );
}

/// Text the user's rules can change: `h1`, `h2`, `h3` and `text`, by its size.
class CssText extends StatelessWidget {
  const CssText(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.semanticsLabel,
  }) : raw = false;

  /// What people and stores wrote, such as the name of a game. It is the same
  /// in every language.
  const CssText.raw(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.semanticsLabel,
  }) : raw = true;

  final bool raw;
  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final words = raw ? this.data : tr(this.data);
    var data = words;
    var style = this.style;
    var align = textAlign;
    final scope = CssScope.of(context);
    if (css.active && !(scope?.plain ?? false)) {
      final size = style?.fontSize ?? 14;
      final own = css.of(CssNode(
        size >= 26 * fontScale
            ? 'h1'
            : size >= 20 * fontScale
                ? 'h2'
                : size >= 17 * fontScale
                    ? 'h3'
                    : 'text',
        states: CssPress.of(context),
        parent: scope?.node,
      ));
      if (own['display'] == 'none') return const SizedBox.shrink();
      final all = {...?scope?.style, ...own};
      if (all.isNotEmpty) {
        style = cssTextStyle(style, all);
        data = switch (all['text-transform']) {
          'uppercase' => data.toUpperCase(),
          'lowercase' => data.toLowerCase(),
          _ => data,
        };
        align = switch (all['text-align']) {
          'center' => TextAlign.center,
          'right' => TextAlign.right,
          'left' => TextAlign.left,
          _ => align,
        };
      }
    }
    return Text(
      data,
      style: style,
      textAlign: align,
      maxLines: maxLines,
      overflow: overflow,
      softWrap: softWrap,
      semanticsLabel: semanticsLabel ?? (data == words ? null : words),
    );
  }
}

/// A [Tooltip] in the language of the app.
class CssTip extends StatelessWidget {
  const CssTip({
    super.key,
    required this.message,
    this.raw = false,
    this.waitDuration,
    this.preferBelow,
    this.excludeFromSemantics,
    this.child,
  });

  final String message;

  /// As with [CssText.raw].
  final bool raw;
  final Duration? waitDuration;
  final bool? preferBelow;
  final bool? excludeFromSemantics;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: raw ? message : tr(message),
        waitDuration: waitDuration,
        preferBelow: preferBelow,
        excludeFromSemantics: excludeFromSemantics,
        child: child,
      );
}

/// A part of the app the user can take out. It is not built then, so nothing
/// of it is loaded or asked for.
class CssPart extends StatelessWidget {
  const CssPart(this.name, {super.key, this.id = '', required this.child});

  final String name;
  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = CssScope.of(context);
    if (!css.active || (scope?.plain ?? false)) return child;
    final node = CssNode(name, id: id, parent: scope?.node);
    final style = css.of(node);
    if (style['display'] == 'none') return const SizedBox.shrink();
    return CssScope(
      node: node,
      style: {
        ...?scope?.style,
        for (final MapEntry(:key, :value) in style.entries)
          if (_inherited.contains(key)) key: value,
      },
      child: child,
    );
  }
}

/// The overlay's rules. Pictures next to the style sheet get their full
/// address, and none come from the web.
String overlayStyle(CssSheet sheet) {
  final font = sheet.overlayVariables['font-family'];
  return [
    if (font != null) '* { font-family: $font; }',
    sheet.overlayText.replaceAllMapped(
      RegExp(r'''url\(\s*["']?([^"')]+)["']?\s*\)'''),
      (match) {
        final name = match[1]!;
        if (name.startsWith('file://')) return 'url("$name")';
        if (name.contains(':')) return 'none';
        final path = name.startsWith('/') ? name : '${configDir().path}/$name';
        return 'url("${Uri.file(path)}")';
      },
    ),
  ].join('\n');
}
