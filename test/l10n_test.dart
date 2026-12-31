import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tintcade/config.dart';
import 'package:tintcade/css.dart';
import 'package:tintcade/l10n/l10n.dart';
import 'package:tintcade/steam.dart';

class _Assets extends CachingAssetBundle {
  _Assets(this.files);

  final Map<String, String> files;
  final asked = <String>[];

  @override
  Future<ByteData> load(String key) async {
    asked.add(key);
    final text = files[key];
    if (text == null) throw FlutterError('no $key');
    return ByteData.sublistView(utf8.encode(text));
  }
}

Dictionary _dictionary(Map<String, Object> app, [String language = 'tr']) =>
    Dictionary.parse(jsonEncode({'app': app}), language: language);

/// What is wrong with a language, by its texts.
List<String> _broken(Map<String, dynamic> file) {
  final hole = RegExp(r'\{(\d+)!?\}');
  Set<String> holes(String text) =>
      {for (final match in hole.allMatches(text)) match[1]!};
  return [
    for (final part in ['app', 'overlay'])
      for (final MapEntry(:key, :value)
          in ((file[part] ?? const <String, dynamic>{}) as Map<String, dynamic>).entries)
        for (final text in switch (value) {
          final String text => [text],
          final Map<String, dynamic> forms => forms.values.cast<String>(),
          _ => [''],
        })
          if (text.isNotEmpty)
            if (!holes(key).containsAll(holes(text)) ||
                // A form for one thing may leave the number out.
                value is String && !holes(text).containsAll(holes(key)) ||
                text.contains('{s}') ||
                text.replaceAll(hole, '').contains(RegExp('[{}]')) !=
                    key
                        .replaceAll(hole, '')
                        .replaceAll('{s}', '')
                        .contains(RegExp('[{}]')))
              key,
  ];
}

void main() {
  tearDown(() => words.useDictionary(null));

  test('texts, holes and what is missing', () {
    final all = _dictionary({
      'Settings': 'Ayarlar',
      'Library': 'Kütüphane',
      'Freed {0}.': '{0} boşaltıldı.',
      'Close {0}': '{0} kapat',
      'Close {0} now': '{0} şimdi kapat',
      '{0} of {1} achievements': '{1} başarımdan {0}',
      'Go to {0}': '{0!} aç',
      'Not yet': '',
    });
    expect(all.of('Settings'), 'Ayarlar');
    expect(all.of('Freed 3.4 GB.'), '3.4 GB boşaltıldı.');
    expect(all.of('Close Portal'), 'Portal kapat');
    expect(all.of('Close Portal now'), 'Portal şimdi kapat');
    expect(all.of('3 of 40 achievements'), '40 başarımdan 3');
    expect(all.of('Go to Library'), 'Kütüphane aç');
    expect(all.of('Go to Hades'), 'Hades aç');
    expect(all.of('Not yet'), isNull);
    expect(all.of('Something else'), isNull);
    expect(all.of('Freed'), isNull);
    // Asked again it is the same.
    expect(all.of('Close Portal'), 'Portal kapat');
  });

  test('plurals', () {
    final german = _dictionary({
      '{0} game{s} found': {'one': '{0} Spiel da', 'other': '{0} Spiele da'},
    }, 'de');
    expect(german.of('1 game found'), '1 Spiel da');
    expect(german.of('12 games found'), '12 Spiele da');
    final russian = _dictionary({
      '{0} game{s}': {
        'one': '{0} игра',
        'few': '{0} игры',
        'many': '{0} игр',
        'other': '{0} игры',
      },
    }, 'ru');
    expect(
      [for (final n in [1, 2, 5, 11, 21, 104, 112]) russian.of('$n games')],
      ['1 игра', '2 игры', '5 игр', '11 игр', '21 игра', '104 игры', '112 игр'],
    );
    expect(pluralForm('fr', 0), 'one');
    expect(pluralForm('tr', 0), 'other');
  });

  test('the language of the system', () {
    expect(languageFor('System', ['pl-PL', 'pt-PT']), 'pt-BR');
    expect(languageFor('System', ['tr-TR', 'en-US']), 'tr');
    expect(languageFor('System', ['ja-JP']), 'en');
    expect(languageFor('de', ['tr-TR']), 'de');
    expect(languageFor('xx', ['tr-TR']), 'en');
  });

  test('only the chosen language is loaded', () async {
    final assets = _Assets({
      'assets/lang/de.json': jsonEncode({
        'app': {'Settings': 'Einstellungen'},
        'overlay': {
          'Friends': 'Freunde',
          '{0} friend{s} playing': {'one': 'Ein Freund', 'other': '{0} Freunde'},
        },
      }),
    });
    final all = Words(assets: assets);
    expect(await all.use('English'), isFalse);
    expect(await all.use('en'), isFalse);
    expect(assets.asked, isEmpty);
    expect(await all.use('de'), isTrue);
    expect(all.language, 'de');
    expect(all.overlay, {
      'Friends': 'Freunde',
      '{0} friend{s} playing': {'one': 'Ein Freund', 'other': '{0} Freunde'},
    });
    // Not translated yet, so it is English again.
    expect(await all.use('fr'), isTrue);
    expect(all.language, 'en');
    expect(all.overlay, isEmpty);
    expect(assets.asked, ['assets/lang/de.json', 'assets/lang/fr.json']);
  });

  testWidgets('what people wrote stays', (tester) async {
    words.useDictionary(_dictionary({'Library': 'Kütüphane'}));
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: Column(children: [CssText('Library'), CssText.raw('Library')]),
    ));
    expect(find.text('Kütüphane'), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
  });

  test('a broken text is found', () {
    expect(
      _broken({
        'app': <String, dynamic>{
          'Close {0}': 'Kapat',
          'Freed {0}.': '{1} boşaltıldı.',
          '{0} game{s}': '{0} oyun{s}',
          'Open {0}': '{0 aç',
          'Start {0}': '{0!} başlat',
          'Later': '',
        },
      }),
      ['Close {0}', 'Freed {0}.', '{0} game{s}', 'Open {0}'],
    );
  });

  test('what the overlay gets ready-made is translated, names are not', () {
    final message = {
      'type': 'data',
      'what': 'friends',
      'items': [
        {'name': 'Online', 'status': 'Playing Online', 'game': 'Online'},
      ],
    };
    expect(overlayMessage(message), same(message));
    words.useDictionary(Dictionary.parse(
      jsonEncode({
        'app': {
          'Online': 'Çevrimiçi',
          'Playing {0}': '{0} oynuyor',
          'Recent Activity': 'Son etkinlik',
          'Steam did not answer.': 'Steam yanıt vermedi.',
        },
      }),
      language: 'tr',
    ));
    addTearDown(() => words.useDictionary(null));
    expect(overlayMessage(message)['items'], [
      {'name': 'Online', 'status': 'Online oynuyor', 'game': 'Online'},
    ]);
    expect(
      overlayMessage({'type': 'answer', 'error': 'Steam did not answer.'}),
      {'type': 'answer', 'error': 'Steam yanıt vermedi.'},
    );
    final page = overlayMessage({
      'type': 'profile',
      'profile': {
        'name': 'Online',
        'status': 'Online',
        'sections': [
          {
            'title': 'Recent Activity',
            'games': [
              {'title': 'Online'},
            ],
          },
        ],
      },
    })['profile'];
    expect(page, {
      'name': 'Online',
      'status': 'Çevrimiçi',
      'sections': [
        {
          'title': 'Son etkinlik',
          'games': [
            {'title': 'Online'},
          ],
        },
      ],
    });
  });

  test('no language is broken', () {
    for (final file in Directory('assets/lang').listSync().whereType<File>()) {
      if (!file.path.endsWith('.json') ||
          file.path.endsWith('template.json')) {
        continue;
      }
      final name = file.uri.pathSegments.last.replaceAll('.json', '');
      expect(appLanguages.keys, contains(name));
      expect(
        _broken(jsonDecode(file.readAsStringSync()) as Map<String, dynamic>),
        isEmpty,
        reason: name,
      );
    }
  });
}
