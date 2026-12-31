import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// [text], which is English, in the language of the app.
///
/// `CssText`, `CssTip` and the other parts of the interface do this
/// themselves. What people and stores wrote is not to come here.
String tr(String text) => words._dictionary?.of(text) ?? text;

final words = Words();

/// The language of the app. Only the chosen one is in memory, and for English
/// there is nothing at all.
class Words {
  Words({this._assets});

  final AssetBundle? _assets;
  Dictionary? _dictionary;
  String _choice = 'System';
  String _language = 'en';
  int _asked = 0;

  /// What is spoken, such as "en" or "pt-BR".
  String get language => _language;

  /// Whether everything stays as it is written.
  bool get english => _dictionary == null;

  /// Whether [choice] is what was asked for last.
  bool isFor(String choice) => choice == _choice && _asked > 0;

  /// Takes the language [choice], one of `appLanguages`. True when the words
  /// are others than before.
  Future<bool> use(String choice) async {
    if (isFor(choice)) return false;
    _choice = choice;
    final asked = ++_asked;
    final next = languageFor(
      choice,
      [
        for (final locale in PlatformDispatcher.instance.locales)
          locale.toLanguageTag(),
      ],
    );
    if (next == _language) return false;
    Dictionary? dictionary;
    if (next != 'en') {
      try {
        // Not kept by the bundle, which would never let go of it.
        dictionary = Dictionary.parse(
          await (_assets ?? rootBundle)
              .loadString('assets/lang/$next.json', cache: false),
          language: next,
        );
      } catch (_) {
        // It is not translated yet: English then.
      }
    }
    if (asked != _asked) return false;
    final before = _dictionary;
    _dictionary = dictionary;
    _language = dictionary == null ? 'en' : next;
    return before != null || dictionary != null;
  }

  /// The words the game overlay needs, which is another program.
  Map<String, Object> get overlay => _dictionary?.overlay ?? const {};

  /// For tests.
  void useDictionary(Dictionary? dictionary) => _dictionary = dictionary;
}

/// Whether a language can be chosen: not before assets/lang has any.
const languagesReady = false;

const _languages = ['en', 'tr', 'de', 'es', 'fr', 'pt-BR', 'ru'];

/// The language to speak for a setting, given what the system prefers.
String languageFor(String choice, List<String> system) {
  if (choice != 'System') return _languages.contains(choice) ? choice : 'en';
  for (final wanted in system) {
    final short = wanted.split('-').first;
    for (final language in _languages) {
      if (language.split('-').first == short) return language;
    }
  }
  return 'en';
}

/// One language. The keys are the English texts. What the app puts into a text
/// is a numbered placeholder there: "Freed {0}.". The translation may have
/// them in another order, `{0!}` for one that is a text of its own, and more
/// than one form where a number asks for it:
///
///     "{0} game{s}": {"one": "{0} oyun", "other": "{0} oyun"}
///
/// `{s}` stands for the English plural and is not in a translation.
class Dictionary {
  Dictionary._(this._exact, this._templates, this.overlay, this._language);

  factory Dictionary.parse(String json, {required String language}) {
    final raw = jsonDecode(json) as Map<String, dynamic>;
    final exact = <String, String>{};
    final templates = <String, List<_Template>>{};
    for (final MapEntry(:key, :value)
        in ((raw['app'] ?? const <String, dynamic>{}) as Map<String, dynamic>)
            .entries) {
      final forms = switch (value) {
        final String text when text.isNotEmpty => {'other': text},
        final Map<String, dynamic> forms => {
            for (final MapEntry(:key, :value) in forms.entries)
              if (value is String && value.isNotEmpty) key: value,
          },
        _ => const <String, String>{},
      };
      final other = forms['other'];
      // Not translated yet.
      if (other == null) continue;
      if (!_hole.hasMatch(key)) {
        exact[key] = other;
        continue;
      }
      final template = _Template(key, forms);
      (templates[_firstWord(template.parts.first)] ??= []).add(template);
    }
    for (final list in templates.values) {
      // "Close {0} now" comes before "Close {0}".
      list.sort((a, b) => b.weight.compareTo(a.weight));
    }
    return Dictionary._(
      exact,
      templates,
      {
        for (final MapEntry(:key, :value) in ((raw['overlay'] ??
                const <String, dynamic>{}) as Map<String, dynamic>)
            .entries)
          if (value is Map<String, dynamic> ||
              value is String && value.isNotEmpty)
            key: value as Object,
      },
      language,
    );
  }

  final Map<String, String> _exact;

  /// By the first word, or '' when that is not always the same.
  final Map<String, List<_Template>> _templates;

  /// A text, or its forms.
  final Map<String, Object> overlay;
  final String _language;

  /// What was looked for lately and is no text of its own. Lists ask for the
  /// same few again and again.
  final _seen = <String, String?>{};
  static const _mostSeen = 400;

  /// Null when there is no translation.
  String? of(String text) {
    if (_exact[text] case final found?) return found;
    if (_templates.isEmpty || text.isEmpty || text.length > 600) return null;
    if (_seen.containsKey(text)) return _seen[text];
    if (_seen.length >= _mostSeen) _seen.clear();
    return _seen[text] = _fill(_templates[_firstWord(text)], text) ??
        _fill(_templates[''], text);
  }

  String? _fill(List<_Template>? templates, String text) {
    for (final template in templates ?? const <_Template>[]) {
      final values = template.match(text);
      if (values == null) continue;
      final number = values
          .map((value) => num.tryParse(value.replaceAll(RegExp('[,.]'), '')))
          .nonNulls
          .firstOrNull;
      final form = number == null
          ? 'other'
          : pluralForm(_language, number.toInt());
      final words = template.forms[form] ?? template.forms['other']!;
      return words.replaceAllMapped(_hole, (match) {
        final at = int.tryParse(match[1]!);
        if (at == null) return '';
        final value = template.valueOf(at, values);
        return match[2] == '!' ? of(value) ?? value : value;
      });
    }
    return null;
  }
}

final _hole = RegExp(r'\{(\d+|s)(!?)\}');

/// Only a whole word that is followed by something says where to look.
String _firstWord(String text) {
  final end = text.indexOf(' ');
  return end <= 0 ? '' : text.substring(0, end);
}

class _Template {
  _Template(String key, this.forms)
      : parts = key.split(RegExp(r'\{(?:\d+|s)!?\}')),
        holes = [for (final match in _hole.allMatches(key)) match[1]!];

  final Map<String, String> forms;

  /// What is always there, around the holes.
  final List<String> parts;
  final List<String> holes;

  int get weight => parts.fold(0, (sum, part) => sum + part.length);

  /// What [text] has in the holes, or null when it is another text.
  List<String>? match(String text) {
    if (!text.startsWith(parts.first)) return null;
    final values = <String>[];
    var at = parts.first.length;
    for (var i = 0; i < holes.length; i++) {
      final next = parts[i + 1];
      if (holes[i] == 's') {
        // The English plural: there or not.
        final many = text.startsWith('s$next', at);
        if (!many && !text.startsWith(next, at)) return null;
        at += (many ? 1 : 0) + next.length;
        values.add(many ? 's' : '');
        if (i == holes.length - 1 && at != text.length) return null;
        continue;
      }
      final last = i == holes.length - 1;
      final end = last
          ? text.length - next.length
          : next.isEmpty
              ? -1
              : text.indexOf(next, at);
      // Two holes with nothing between them cannot be told apart.
      if (end < at || last && !text.endsWith(next)) return null;
      if (end == at) return null;
      values.add(text.substring(at, end));
      at = end + next.length;
    }
    return values;
  }

  String valueOf(int number, List<String> values) {
    final at = holes.indexOf('$number');
    return at < 0 ? '' : values[at];
  }
}

/// Which form of a text goes with [number], for the languages there are.
String pluralForm(String language, int number) {
  final n = number.abs();
  switch (language) {
    case 'ru':
      final ten = n % 10, hundred = n % 100;
      if (ten == 1 && hundred != 11) return 'one';
      if (ten >= 2 && ten <= 4 && (hundred < 12 || hundred > 14)) return 'few';
      return 'many';
    case 'fr' || 'pt-BR':
      return n < 2 ? 'one' : 'other';
    default:
      return n == 1 ? 'one' : 'other';
  }
}
