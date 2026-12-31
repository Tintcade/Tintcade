part of '../steam.dart';

/// [message] with what Tintcade says in it in the language of the app. The
/// overlay translates its own texts, for which it gets `words.overlay`; names,
/// chats and pages stay as they are.
Map<String, dynamic> overlayMessage(Map<String, dynamic> message) {
  if (words.english) return message;
  Object? said(Object? value) => value is String ? tr(value) : value;
  Map<String, dynamic> within(Object? raw, Set<String> keys) => {
        for (final MapEntry(:key, :value) in _asMap(raw).entries)
          key: keys.contains(key) ? said(value) : value,
      };
  List<Object?> all(Object? raw, Set<String> keys) => [
        for (final item in raw is List ? raw : const <Object?>[])
          within(item, keys),
      ];

  final out = {...message};
  if (out['error'] case final error?) out['error'] = said(error);
  switch (out['type']) {
    case 'toast':
      out['message'] = said(out['message']);
    case 'data' when out['what'] == 'friends':
      for (final list in ['items', 'requests', 'recent']) {
        if (out[list] != null) out[list] = all(out[list], const {'status'});
      }
    case 'profile' when out['profile'] is Map:
      final page =
          within(out['profile'], const {'status', 'private', 'commentHint'});
      if (page['counts'] != null) {
        page['counts'] = all(page['counts'], const {'label'});
      }
      for (final list in ['groups', 'friends']) {
        if (page[list] != null) page[list] = all(page[list], const {'text'});
      }
      if (page['sections'] case final List<Object?> sections) {
        page['sections'] = [
          for (final section in sections)
            {
              ...within(section, const {'title', 'note'}),
              if (_asMap(section)['games'] case final games?)
                'games': all(games, const {'text', 'more', 'achievements'}),
              if (_asMap(section)['stats'] case final stats?)
                'stats': all(stats, const {'label'}),
            },
        ];
      }
      out['profile'] = page;
  }
  return out;
}
