/// The user's style sheet: real CSS syntax, for the app and the overlay.
library;

import 'dart:math' as math;
import 'dart:ui' show Color;


/// One element as selectors see it.
class CssNode {
  const CssNode(
    this.type, {
    this.id = '',
    this.classes = const {},
    this.states = const {},
    this.parent,
  });

  final String type;
  final String id;
  final Set<String> classes;

  /// Pseudo classes such as `hover` and `checked`.
  final Set<String> states;
  final CssNode? parent;
}

class _Compound {
  String type = '';
  String id = '';
  final classes = <String>{};
  final states = <String>{};
  final not = <_Compound>[];

  /// Whether it has to be the parent of what follows, not just around it.
  bool direct = false;

  bool matches(CssNode node) =>
      (type.isEmpty || type == '*' || type == node.type) &&
      (id.isEmpty || id == node.id) &&
      node.classes.containsAll(classes) &&
      node.states.containsAll(states) &&
      !not.any((other) => other.matches(node));

  int get weight =>
      (id.isEmpty ? 0 : 10000) +
      (classes.length + states.length) * 100 +
      (type.isEmpty || type == '*' ? 0 : 1) +
      not.fold(0, (sum, other) => sum + other.weight);
}

class _Selector {
  _Selector(this.parts);

  final List<_Compound> parts;

  int get weight => parts.fold(0, (sum, part) => sum + part.weight);

  bool matches(CssNode node) => _from(parts.length - 1, node);

  bool _from(int index, CssNode node) {
    if (!parts[index].matches(node)) return false;
    if (index == 0) return true;
    final direct = parts[index - 1].direct;
    for (var at = node.parent; at != null; at = at.parent) {
      if (_from(index - 1, at)) return true;
      if (direct) return false;
    }
    return false;
  }
}

class CssRule {
  CssRule._(this.selectorText, this.selectors, this.declarations, this.order);

  final String selectorText;
  // ignore: library_private_types_in_public_api
  final List<_Selector> selectors;

  /// Values with their variables filled in.
  final Map<String, String> declarations;
  final int order;
}

typedef CssProblem = ({int line, String text});

const _states = {
  'hover', 'active', 'focus', 'disabled', 'checked', //
};

class CssSheet {
  CssSheet._(
    this.variables,
    this.overlayVariables,
    this.rules,
    this.overlayText,
    this.overlayHidden,
    this.problems,
  );

  static final empty = CssSheet._(const {}, const {}, const [], '', const [], const []);

  /// What `:root` sets, without the dashes in front.
  final Map<String, String> variables;
  final Map<String, String> overlayVariables;

  /// The rules of the app, the strongest last.
  final List<CssRule> rules;

  /// The rules of the overlay, which has its own CSS engine.
  final String overlayText;

  /// What the overlay leaves out: names of panels, ids and classes.
  final List<String> overlayHidden;
  final List<CssProblem> problems;

  bool get isEmpty =>
      variables.isEmpty &&
      overlayVariables.isEmpty &&
      rules.isEmpty &&
      overlayText.isEmpty;

  factory CssSheet.parse(String source) => _Parser(source).sheet();

  /// Everything the rules say about [node].
  Map<String, String> of(CssNode node) {
    final found = <(int, CssRule)>[];
    for (final rule in rules) {
      var weight = -1;
      for (final selector in rule.selectors) {
        if (selector.weight > weight && selector.matches(node)) {
          weight = selector.weight;
        }
      }
      if (weight >= 0) found.add((weight, rule));
    }
    if (found.isEmpty) return const {};
    found.sort((a, b) {
      final weight = a.$1.compareTo(b.$1);
      return weight != 0 ? weight : a.$2.order.compareTo(b.$2.order);
    });
    final out = <String, String>{};
    final important = <String, String>{};
    for (final (_, rule) in found) {
      for (final MapEntry(:key, :value) in rule.declarations.entries) {
        if (value.endsWith('!important')) {
          important[key] = value
              .substring(0, value.length - '!important'.length)
              .trim();
        } else {
          out[key] = value;
        }
      }
    }
    return out..addAll(important);
  }
}

class _Raw {
  _Raw(this.selector, this.body, this.app, this.overlay, this.at);

  final String selector;
  final String body;
  final bool app;
  final bool overlay;
  final int at;
}

class _Parser {
  _Parser(String source)
    : source = source.replaceAllMapped(
        RegExp(r'/\*.*?(\*/|$)', dotAll: true),
        // Lines keep their numbers.
        (match) => match[0]!.replaceAll(RegExp('[^\n]'), ' '),
      );

  final String source;
  final problems = <CssProblem>[];
  final raw = <_Raw>[];
  final frames = StringBuffer();

  void problem(int at, String text) => problems.add((
    line: '\n'.allMatches(source.substring(0, at)).length + 1,
    text: text,
  ));

  /// The end of the block that opens at [open].
  int close(int open, int end) {
    var depth = 0;
    for (var i = open; i < end; i++) {
      final char = source[i];
      if (char == '"' || char == "'") {
        final next = source.indexOf(char, i + 1);
        if (next < 0 || next >= end) return -1;
        i = next;
      } else if (char == '{') {
        depth++;
      } else if (char == '}' && --depth == 0) {
        return i;
      }
    }
    return -1;
  }

  void read(int from, int to, bool app, bool overlay) {
    var at = from;
    while (at < to) {
      final open = source.indexOf('{', at);
      final semicolon = source.indexOf(';', at);
      if (semicolon >= 0 &&
          semicolon < to &&
          (open < 0 || semicolon < open) &&
          source.substring(at, semicolon).trimLeft().startsWith('@')) {
        problem(
          semicolon,
          '${source.substring(at, semicolon).trim().split(' ').first} '
          'is not supported.',
        );
        at = semicolon + 1;
        continue;
      }
      if (open < 0 || open >= to) {
        final rest = source.substring(at, to).trim();
        if (rest.isNotEmpty) problem(to, 'Expected { after "$rest".');
        return;
      }
      final end = close(open, to);
      final head = source.substring(at, open).trim();
      if (end < 0) {
        problem(open, 'The block of "$head" is not closed.');
        return;
      }
      if (head.startsWith('@media')) {
        final where = head.substring(6).trim().toLowerCase();
        if (where == 'app' || where == 'overlay') {
          read(open + 1, end, app && where == 'app', overlay && where != 'app');
        } else {
          problem(open, 'Only @media app and @media overlay are known.');
        }
      } else if (head.startsWith('@keyframes')) {
        // Only the overlay's engine plays these.
        if (overlay) frames.writeln('$head ${source.substring(open, end + 1)}');
      } else if (head.startsWith('@')) {
        problem(open, '${head.split(' ').first} is not supported.');
      } else {
        raw.add(_Raw(head, source.substring(open + 1, end), app, overlay, open));
      }
      at = end + 1;
    }
  }

  static List<String> split(String text, String separator) {
    final parts = <String>[];
    var depth = 0;
    var quote = '';
    var start = 0;
    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (quote.isNotEmpty) {
        if (char == quote) quote = '';
      } else if (char == '"' || char == "'") {
        quote = char;
      } else if (char == '(') {
        depth++;
      } else if (char == ')') {
        depth--;
      } else if (depth == 0 && char == separator) {
        parts.add(text.substring(start, i));
        start = i + 1;
      }
    }
    parts.add(text.substring(start));
    return parts;
  }

  Map<String, String> declarations(_Raw rule) {
    final out = <String, String>{};
    for (final line in split(rule.body, ';')) {
      final text = line.trim();
      if (text.isEmpty) continue;
      final colon = text.indexOf(':');
      if (colon < 1) {
        problem(rule.at, 'Expected "name: value" instead of "$text".');
        continue;
      }
      final name = text.substring(0, colon).trim();
      out[name.startsWith('--') ? name : name.toLowerCase()] = text
          .substring(colon + 1)
          .trim();
    }
    return out;
  }

  String fill(String value, Map<String, String> variables, [int depth = 0]) {
    final start = value.indexOf('var(');
    if (start < 0 || depth > 20) return value;
    var level = 0;
    var end = start;
    for (var i = start; i < value.length; i++) {
      if (value[i] == '(') level++;
      if (value[i] == ')' && --level == 0) {
        end = i;
        break;
      }
    }
    if (end == start) return value;
    final parts = split(value.substring(start + 4, end), ',');
    final name = parts.first.trim().replaceFirst('--', '');
    final known = variables[name] ?? parts.skip(1).join(',').trim();
    return fill(
      value.replaceRange(start, end + 1, known),
      variables,
      depth + 1,
    );
  }

  _Compound? compound(String text) {
    final out = _Compound();
    var rest = text;
    final type = RegExp(r'^(\*|[a-zA-Z][-\w]*)').firstMatch(rest);
    if (type != null) {
      out.type = type[0]!.toLowerCase();
      rest = rest.substring(type.end);
    }
    while (rest.isNotEmpty) {
      final not = RegExp(r'^:not\(([^()]+)\)').firstMatch(rest);
      if (not != null) {
        final inner = compound(not[1]!.trim());
        if (inner == null) return null;
        out.not.add(inner);
        rest = rest.substring(not.end);
        continue;
      }
      final piece = RegExp(r'^([.#:])([-\w]+)').firstMatch(rest);
      if (piece == null) return null;
      final name = piece[2]!;
      switch (piece[1]) {
        case '.':
          out.classes.add(name);
        case '#':
          out.id = name;
        case ':':
          final state = name == 'selected' ? 'checked' : name;
          if (!_states.contains(state)) return null;
          out.states.add(state);
      }
      rest = rest.substring(piece.end);
    }
    return out;
  }

  _Selector? selector(String text) {
    final parts = <_Compound>[];
    for (final word
        in text.replaceAll('>', ' > ').trim().split(RegExp(r'\s+'))) {
      if (word == '>') {
        if (parts.isEmpty) return null;
        parts.last.direct = true;
        continue;
      }
      final part = compound(word);
      if (part == null) return null;
      parts.add(part);
    }
    return parts.isEmpty || parts.last.direct ? null : _Selector(parts);
  }

  CssSheet sheet() {
    read(0, source.length, true, true);
    final variables = <String, String>{};
    final overlayVariables = <String, String>{};
    final rest = <(_Raw, Map<String, String>)>[];
    for (final rule in raw) {
      final values = declarations(rule);
      if (rule.selector != ':root') {
        rest.add((rule, values));
        continue;
      }
      for (final MapEntry(:key, :value) in values.entries) {
        if (!key.startsWith('--')) {
          problem(rule.at, ':root only holds variables, "$key" is not one.');
          continue;
        }
        if (rule.app) variables[key.substring(2)] = value;
        if (rule.overlay) overlayVariables[key.substring(2)] = value;
      }
    }
    Map<String, String> filled(Map<String, String> from) => {
      for (final MapEntry(:key, :value) in from.entries)
        key: fill(value, from),
    };
    final app = filled(variables);
    final overlay = filled(overlayVariables);
    final rules = <CssRule>[];
    final text = StringBuffer(frames);
    final hidden = <String>{};
    for (final (index, (rule, values)) in rest.indexed) {
      if (rule.overlay) {
        final own = {
          for (final MapEntry(:key, :value) in values.entries)
            if (!key.startsWith('--')) key: fill(value, overlay),
        };
        // Its engine cannot leave things out, so the overlay does it itself.
        if (own.remove('display')?.startsWith('none') ?? false) {
          for (final part in split(rule.selector, ',')) {
            final name = RegExp(
              r'^(?:[a-z]+)?([#.][-\w]+)$',
            ).firstMatch(part.trim())?[1];
            if (name != null) {
              hidden.add(name);
            } else if (!rule.app) {
              problem(
                rule.at,
                'The overlay can only leave out one #name or .name, '
                'not "${part.trim()}".',
              );
            }
          }
        }
        if (own.isNotEmpty) {
          text.writeln(
            '${rule.selector} { '
            '${own.entries.map((e) => '${e.key}: ${e.value};').join(' ')} }',
          );
        }
      }
      if (!rule.app) continue;
      final selectors = <_Selector>[];
      for (final part in split(rule.selector, ',')) {
        final parsed = selector(part);
        if (parsed != null) {
          selectors.add(parsed);
        } else if (!rule.overlay) {
          problem(rule.at, 'Cannot read the selector "${part.trim()}".');
        }
      }
      if (selectors.isEmpty) continue;
      rules.add(
        CssRule._(
          rule.selector,
          selectors,
          {
            for (final MapEntry(:key, :value) in values.entries)
              key: fill(value, app),
          },
          index,
        ),
      );
    }
    return CssSheet._(
      app,
      overlay,
      rules,
      text.toString(),
      hidden.toList(),
      problems,
    );
  }
}

const _colorNames = {
  'transparent': 0x00000000,
  'black': 0xFF000000,
  'white': 0xFFFFFFFF,
  'red': 0xFFFF0000,
  'green': 0xFF008000,
  'blue': 0xFF0000FF,
  'yellow': 0xFFFFFF00,
  'orange': 0xFFFFA500,
  'purple': 0xFF800080,
  'pink': 0xFFFFC0CB,
  'gray': 0xFF808080,
  'grey': 0xFF808080,
  'silver': 0xFFC0C0C0,
  'cyan': 0xFF00FFFF,
  'magenta': 0xFFFF00FF,
  'lime': 0xFF00FF00,
  'teal': 0xFF008080,
  'navy': 0xFF000080,
  'gold': 0xFFFFD700,
  'crimson': 0xFFDC143C,
  'violet': 0xFFEE82EE,
  'indigo': 0xFF4B0082,
};

Color? cssColor(String? text) {
  if (text == null) return null;
  final value = text.trim().toLowerCase();
  final named = _colorNames[value];
  if (named != null) return Color(named);
  if (value.startsWith('#')) {
    var hex = value.substring(1);
    if (!RegExp(r'^[0-9a-f]+$').hasMatch(hex)) return null;
    if (hex.length == 3 || hex.length == 4) {
      hex = hex.split('').map((digit) => '$digit$digit').join();
    }
    if (hex.length == 6) return Color(int.parse('ff$hex', radix: 16));
    if (hex.length != 8) return null;
    return Color(
      int.parse('${hex.substring(6)}${hex.substring(0, 6)}', radix: 16),
    );
  }
  final call = RegExp(r'^(rgb|hsl)a?\(([^)]*)\)$').firstMatch(value);
  if (call == null) return null;
  final parts = call[2]!
      .split(RegExp(r'[\s,/]+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.length < 3) return null;
  double? number(String part, double whole) {
    final percent = part.endsWith('%');
    final digits = double.tryParse(part.replaceAll(RegExp('%|deg'), ''));
    if (digits == null) return null;
    return percent ? digits / 100 * whole : digits;
  }

  final alpha = parts.length > 3 ? number(parts[3], 1) : 1.0;
  if (alpha == null) return null;
  final clear = alpha.clamp(0.0, 1.0);
  if (call[1] == 'rgb') {
    final values = [for (final part in parts.take(3)) number(part, 255)];
    if (values.contains(null)) return null;
    final [r, g, b] = [for (final value in values) value!.round().clamp(0, 255)];
    return Color.fromRGBO(r, g, b, clear);
  }
  final hue = number(parts[0], 360);
  final saturation = number(parts[1], 1);
  final light = number(parts[2], 1);
  if (hue == null || saturation == null || light == null) return null;
  final a = saturation.clamp(0, 1) * math.min(light, 1 - light);
  int channel(int n) {
    final k = (n + hue / 30) % 12;
    final value = light - a * math.max(-1, math.min(k - 3, math.min(9 - k, 1)));
    return (value * 255).round().clamp(0, 255);
  }

  return Color.fromRGBO(channel(0), channel(8), channel(4), clear);
}

/// A length in pixels. [whole] is what percentages are of.
double? cssLength(String? text, {double? whole, double em = 14}) {
  if (text == null) return null;
  final match = RegExp(
    r'^(-?\d*\.?\d+)(px|em|rem|%|pt)?$',
  ).firstMatch(text.trim().toLowerCase());
  if (match == null) return null;
  final number = double.parse(match[1]!);
  return switch (match[2]) {
    '%' => whole == null ? null : number / 100 * whole,
    'em' || 'rem' => number * em,
    'pt' => number * 4 / 3,
    _ => number,
  };
}

/// Splits at spaces that are not inside brackets.
List<String> cssWords(String text) => [
  for (final word in _Parser.split(text, ' '))
    if (word.trim().isNotEmpty) word.trim(),
];

List<String> cssList(String text) => [
  for (final part in _Parser.split(text, ',')) part.trim(),
];
