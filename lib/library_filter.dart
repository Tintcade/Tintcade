import 'dart:convert';

import 'game_library.dart';
import 'steam.dart';

/// Which games are looked for, kept the way Steam's library keeps it: options
/// by their number in a few groups, and a part of the name. A collection with
/// one fills itself.
class LibraryFilter {
  const LibraryFilter({
    this.text = '',
    this.options = const {},
    this.any = const {},
    this._raw = const {},
  });

  /// Steam's numbers for its groups.
  static const state = 1;
  static const features = 2;
  static const tags = 4;
  static const partners = 5;
  static const friends = 6;
  static const language = 7;
  static const accessibility = 8;

  static const states = {
    1: 'Installed',
    3: 'Played before',
    4: 'Unplayed',
    5: 'Runs on Linux',
  };
  static const players = {
    7: 'Single-player',
    8: 'Multiplayer',
    9: 'Co-op',
    27: 'Local multiplayer',
    11: 'Remote Play Together',
  };
  static const extras = {
    1: 'Full controller support',
    2: 'Controller support',
    6: 'Achievements',
    4: 'Trading cards',
    5: 'Workshop',
    10: 'Steam Cloud',
    23: 'Family Sharing',
    22: 'HDR',
    3: 'VR',
    26: 'Without VR',
  };
  static const hardware = {
    12: 'Steam Deck: verified',
    13: 'Steam Deck: playable',
    24: 'SteamOS compatible',
  };

  /// The store's genres are tags as well.
  static const genres = {
    19: 'Action',
    21: 'Adventure',
    597: 'Casual',
    492: 'Indie',
    128: 'Massively Multiplayer',
    699: 'Racing',
    122: 'RPG',
    599: 'Simulation',
    701: 'Sports',
    9: 'Strategy',
  };

  /// As Steam numbers them.
  static const languages = [
    'english', 'german', 'french', 'italian', 'koreana', 'spanish', //
    'schinese', 'tchinese', 'russian', 'thai', 'japanese', 'portuguese',
    'polish', 'danish', 'dutch', 'finnish', 'norwegian', 'swedish',
    'hungarian', 'czech', 'romanian', 'turkish', 'brazilian', 'bulgarian',
    'greek', 'arabic', 'ukrainian', 'latam', 'vietnamese',
  ];

  /// Those that cannot be chosen together.
  static const _either = [
    (features, [3, 26]),
    (state, [3, 4]),
    (features, [12, 13, 14, 15, 24, 25, 29, 30, 31, 32, 33, 34]),
  ];

  final String text;
  final Map<int, List<int>> options;

  /// The groups in which one option is enough.
  final Set<int> any;

  /// What it was read from. Nothing in it that is unknown here gets lost.
  final Map<String, dynamic> _raw;

  static const _version = 2;
  static const _groups = 9;

  /// Null when Steam changed how it writes them.
  static LibraryFilter? fromSteam(Object? raw) {
    if (raw is! Map || raw['nFormatVersion'] != _version) return null;
    final groups = raw['filterGroups'];
    if (groups is! List) return null;
    final options = <int, List<int>>{};
    final any = <int>{};
    for (final (index, group) in groups.indexed) {
      if (group is! Map) continue;
      final chosen = [
        for (final option in group['rgOptions'] is List
            ? group['rgOptions'] as List
            : const [])
          if (option is num) option.toInt(),
      ];
      if (chosen.isNotEmpty) options[index] = chosen;
      if (group['bAcceptUnion'] == true) any.add(index);
    }
    final text = raw['strSearchText'];
    return LibraryFilter(
      text: text is String ? text : '',
      options: options,
      any: any,
      raw: Map<String, dynamic>.from(raw),
    );
  }

  Map<String, dynamic> toSteam() {
    final before = _raw['filterGroups'];
    final groups = before is List ? before : const [];
    return {
      ..._raw,
      'nFormatVersion': _version,
      'strSearchText': text.trim(),
      'filterGroups': [
        for (var i = 0; i < _groups || i < groups.length; i++)
          {
            if (i < groups.length && groups[i] is Map)
              ...Map<String, dynamic>.from(groups[i] as Map),
            'rgOptions': options[i] ?? const <int>[],
            // The kinds of apps, of which each has only one.
            'bAcceptUnion': any.contains(i) || i == 0,
          },
      ],
      'setSuggestions': _raw['setSuggestions'] ?? const <String, dynamic>{},
    };
  }

  bool get isEmpty =>
      text.trim().isEmpty && options.values.every((chosen) => chosen.isEmpty);

  int get count =>
      options.values.fold(0, (sum, chosen) => sum + chosen.length) +
      (text.trim().isEmpty ? 0 : 1);

  /// Whether it asks for something only Steam's own library knows.
  bool get beyond =>
      (options[partners]?.isNotEmpty ?? false) ||
      (options[state]?.any((option) => option > 5) ?? false);

  bool has(int group, int option) => options[group]?.contains(option) ?? false;

  LibraryFilter named(String text) =>
      LibraryFilter(text: text, options: options, any: any, raw: _raw);

  LibraryFilter accept(int group, bool one) => LibraryFilter(
        text: text,
        options: options,
        any: {...any.where((other) => other != group), if (one) group},
        raw: _raw,
      );

  LibraryFilter toggle(int group, int option) {
    final on = !has(group, option);
    final apart = {
      if (on)
        for (final (other, together) in _either)
          if (other == group && together.contains(option)) ...together,
    };
    return LibraryFilter(
      text: text,
      options: {
        ...options,
        group: [
          for (final other in options[group] ?? const <int>[])
            if (other != option && !apart.contains(other)) other,
          if (on) option,
        ],
      },
      any: any,
      raw: _raw,
    );
  }

  /// [only] leaves the others in [group] out.
  LibraryFilter choose(int group, int? only) => LibraryFilter(
        text: text,
        options: {...options, group: [?only]},
        any: any,
        raw: _raw,
      );

  /// [owned] has the games of friends, by the number of their account.
  bool matches(
    Game game,
    SteamFacts? facts, [
    Map<int, Set<int>> owned = const {},
  ]) {
    if (beyond) return false;
    bool group(int group, bool Function(int option) has) {
      final chosen = options[group];
      if (chosen == null || chosen.isEmpty) return true;
      return any.contains(group) ? chosen.any(has) : chosen.every(has);
    }

    final wanted = text.trim().toLowerCase();
    return (wanted.isEmpty || game.name.toLowerCase().contains(wanted)) &&
        group(state, (option) => _state(option, game, facts)) &&
        group(features, (option) => facts != null && _feature(option, facts)) &&
        group(tags, (tag) => facts?.tags.contains(tag) ?? false) &&
        group(
          friends,
          (friend) => owned[friend]?.contains(game.steamId) ?? false,
        ) &&
        group(
          language,
          (index) =>
              index >= 0 &&
              index < languages.length &&
              (facts?.languages.contains(languages[index]) ?? false),
        ) &&
        group(
          accessibility,
          (category) => facts?.categories.contains(category) ?? false,
        );
  }

  static bool _state(int option, Game game, SteamFacts? facts) {
    final played = game.lastPlayedAt > 0 || (game.playtime ?? '').isNotEmpty;
    return switch (option) {
      1 || 2 => game.installed,
      3 => played,
      4 => !played,
      5 => facts == null || facts.linux || facts.steamOs != 1,
      _ => false,
    };
  }

  static bool _feature(int option, SteamFacts facts) {
    bool one(List<int> of) => of.any(facts.categories.contains);
    return switch (option) {
      1 => facts.controller == 2 || one(const [28]),
      2 => facts.controller > 0 || one(const [28, 18]),
      3 => facts.vr || one(const [31]),
      4 => one(const [29]),
      5 => one(const [30]),
      6 => one(const [22]),
      7 => one(const [2]),
      8 => one(const [1, 36, 37, 27, 20, 24]),
      9 => one(const [9, 38, 39]),
      10 => one(const [23]),
      11 => one(const [44]),
      12 => facts.deck >= 3,
      13 => facts.deck >= 2,
      14 => facts.deck != 1,
      15 => true,
      16 => one(const [55, 56]),
      17 => one(const [56]),
      18 => one(const [57, 58]),
      19 => one(const [58]),
      20 => one(const [59]),
      21 => one(const [60]),
      22 => one(const [61]),
      23 => one(const [62]),
      24 => facts.steamOs >= 2,
      25 => facts.steamOs != 1,
      26 => !facts.onlyVr,
      27 => one(const [37, 39, 24]),
      29 => facts.machine >= 3,
      30 => facts.machine >= 2,
      31 => facts.machine != 1,
      32 => facts.frame >= 3,
      33 => facts.frame >= 2,
      34 => facts.frame != 1,
      _ => false,
    };
  }

  @override
  bool operator ==(Object other) =>
      other is LibraryFilter &&
      jsonEncode(other.toSteam()) == jsonEncode(toSteam());

  @override
  int get hashCode => jsonEncode(toSteam()).hashCode;
}
