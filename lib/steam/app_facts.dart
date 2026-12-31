part of '../steam.dart';

/// What Steam's own files say about a game, as far as its library filters and
/// sorts by it.
class SteamFacts {
  const SteamFacts({
    this.tags = const {},
    this.categories = const {},
    this.languages = const {},
    this.controller = 0,
    this.vr = false,
    this.onlyVr = false,
    this.linux = false,
    this.deck = 0,
    this.steamOs = 0,
    this.machine = 0,
    this.frame = 0,
    this.releasedAt = 0,
    this.metacritic = 0,
    this.review = 0,
  });

  /// The numbers of the store's tags.
  final Set<int> tags;

  /// The store's features, such as 2 for single-player.
  final Set<int> categories;

  /// Their names as Steam spells them.
  final Set<String> languages;

  /// 0 without, 1 with partial and 2 with full support.
  final int controller;
  final bool vr;
  final bool onlyVr;
  final bool linux;

  /// 0 unknown, 1 unsupported, 2 playable and 3 verified, as all of these.
  final int deck;
  final int steamOs;
  final int machine;
  final int frame;

  /// In seconds since 1970, or 0.
  final int releasedAt;
  final int metacritic;

  /// How many percent recommend it.
  final int review;
}

SteamFacts _factsOf(Map<String, dynamic> common) {
  int number(Object? value) => _asInt(value) ?? 0;
  final deck = _asMap(common['steam_deck_compatibility']);
  final onlyVr = number(common['onlyvrsupport']) == 1;
  return SteamFacts(
    tags: {for (final tag in _asMap(common['store_tags']).values) ?_asInt(tag)},
    categories: {
      for (final MapEntry(:key, :value) in _asMap(common['category']).entries)
        if (_asInt(value) == 1) ?int.tryParse(key.split('_').last),
    },
    languages: {
      for (final MapEntry(:key, :value)
          in _asMap(common['supported_languages']).entries)
        if ('${_asMap(value)['supported']}' == 'true') key,
    },
    controller: switch ('${common['controller_support']}') {
      'full' => 2,
      'partial' => 1,
      _ => 0,
    },
    vr: onlyVr ||
        number(common['openvrsupport']) == 1 ||
        number(common['openxrsupport']) == 1,
    onlyVr: onlyVr,
    linux: '${common['oslist'] ?? ''}'.split(',').contains('linux'),
    deck: number(deck['category']),
    steamOs: number(deck['steamos_compatibility']),
    machine: number(deck['steam_machine_compatibility']),
    frame: number(_asMap(common['steam_frame_compatibility'])['category']),
    releasedAt: number(
      common['original_release_date'] ?? common['steam_release_date'],
    ),
    metacritic: number(common['metacritic_score']),
    review: number(common['review_percentage']),
  );
}

/// The facts in one of the files [parseSteamAppInfo] reads.
Map<int, SteamFacts> parseSteamFacts(Uint8List bytes, Set<int> appids) {
  final out = <int, SteamFacts>{};
  _eachSteamApp(
    bytes,
    (appid, app) => out[appid] = _factsOf(_asMap(app['common'])),
    wanted: appids.contains,
  );
  return out;
}

/// What is known of [appids] without asking anybody.
Future<Map<int, SteamFacts>> steamFacts(Set<int> appids) async {
  final root = await _currentSteamRoot();
  if (root == null || appids.isEmpty) return const {};
  return Isolate.run(() {
    final facts = <int, SteamFacts>{};
    for (final file in _appInfoFiles(root)) {
      try {
        facts.addAll(parseSteamFacts(file.readAsBytesSync(), appids));
      } catch (_) {}
    }
    return facts;
  });
}

/// Which of the store's tags the user likes, up to 1 for the one they like
/// most. Tags that nearly every game has say little.
Future<Map<int, double>> steamLikes() async {
  final played = await localSteamPlayed();
  return likesOf(
    {for (final entry in played.entries) entry.key: entry.value.minutes},
    await steamFacts(played.keys.toSet()),
  );
}

Map<int, double> likesOf(Map<int, int> minutes, Map<int, SteamFacts> facts) {
  final games = <int, int>{};
  final time = <int, double>{};
  for (final MapEntry(key: appid, value: about) in facts.entries) {
    final hours = (minutes[appid] ?? 0) / 60;
    if (hours <= 0) continue;
    for (final tag in about.tags) {
      games[tag] = (games[tag] ?? 0) + 1;
      time[tag] = (time[tag] ?? 0) + math.log(1 + hours);
    }
  }
  final scores = [
    for (final MapEntry(key: tag, value: hours) in time.entries)
      (tag, hours * math.log((facts.length + 1) / games[tag]!)),
  ]..sort((a, b) => b.$2.compareTo(a.$2));
  if (scores.isEmpty || scores.first.$2 <= 0) return const {};
  return {
    for (final (tag, score) in scores.take(40))
      if (score > 0) tag: score / scores.first.$2,
  };
}
