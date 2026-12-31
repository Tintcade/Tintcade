part of '../steam.dart';

/// A match somebody played, as a stats site tells it.
class PlayerMatch {
  const PlayerMatch({
    required this.map,
    required this.score,
    this.result = 0,
    this.kills = '',
    this.damage = '',
    this.rating = '',
    this.when = '',
  });

  final String map;
  final String score;

  /// Above zero when it was won, below when it was lost.
  final int result;
  final String kills;
  final String damage;
  final String rating;
  final String when;
}

/// What one site knows about a player.
class PlayerStats {
  const PlayerStats(this.values, {this.matches = const []});

  final List<(String, String)> values;
  final List<PlayerMatch> matches;

  bool get isEmpty => values.isEmpty && matches.isEmpty;
}

/// Where the numbers come from, in the order they are shown. All but Steam's
/// are read from the public pages of csst.at, which gathers them.
enum PlayerSource {
  steam('Steam account', ''),
  counterStrike('Counter-Strike', 'game-coordinator'),
  faceit('FACEIT', 'faceit'),
  leetify('Leetify', 'leetify'),
  tracker('cstracker.gg', 'cstracker'),
  scope('Scope.gg', 'scopegg'),
  xp('CSXP', 'csxp');

  const PlayerSource(this.title, this.path);

  final String title;
  final String path;
}

const playerStatsSite = 'csst.at';
String playerStatsUrl(String id) => 'https://$playerStatsSite/profile/$id';

final _playerStats = <(String, PlayerSource), (DateTime, PlayerStats)>{};

/// What [source] knows about somebody. Only asked for when the user wants it.
Future<PlayerStats> loadPlayerStats(
  String id,
  PlayerSource source, {
  Future<String> Function(String url, Map<String, String> headers)? get,
}) async {
  final known = _playerStats[(id, source)];
  if (known != null &&
      DateTime.now().difference(known.$1) < const Duration(hours: 1)) {
    return known.$2;
  }
  get ??= _statsPage;
  final PlayerStats stats;
  if (source == PlayerSource.steam) {
    stats = steamAccountStats(
      await get('https://steamcommunity.com/profiles/$id?xml=1', const {}),
    );
  } else {
    stats = playerStatsFrom(
      source,
      await get(
        'https://$playerStatsSite/$id/${source.path}',
        const {'HX-Request': 'true'},
      ),
    );
  }
  if (_playerStats.length >= 60) {
    _playerStats.remove(_playerStats.keys.first);
  }
  _playerStats[(id, source)] = (DateTime.now(), stats);
  return stats;
}

Future<String> _statsPage(String url, Map<String, String> headers) async {
  final (status, body) = await _httpGetWithStatus(
    url,
    headers: headers,
    timeout: const Duration(seconds: 25),
  );
  // The site has nothing about this player.
  if (status == 404) return '';
  if (status < 200 || status >= 300) {
    throw PlatformExceptionText('No answer (error $status).');
  }
  return body;
}

PlayerStats steamAccountStats(String xml) {
  String of(String tag) {
    final found = RegExp('<$tag>(.*?)</$tag>', dotAll: true).firstMatch(xml);
    return (found?[1] ?? '')
        .replaceAll('<![CDATA[', '')
        .replaceAll(']]>', '')
        .trim();
  }

  if (of('steamID64').isEmpty) return const PlayerStats([]);
  final trade = of('tradeBanState');
  return PlayerStats([
    if (of('memberSince') case final since when since.isNotEmpty)
      ('Member since', since),
    ('VAC bans', of('vacBanned') == '1' ? 'Banned' : 'None'),
    if (trade.isNotEmpty) ('Trade ban', trade),
    if (of('isLimitedAccount') == '1') ('Account', 'Limited'),
    if (of('hoursPlayed2Wk') case final hours
        when (double.tryParse(hours) ?? 0) > 0)
      ('Last two weeks', '$hours h'),
    ('SteamID64', of('steamID64')),
  ]);
}

/// The names the sites use, and what they are called here.
const _statNames = {
  PlayerSource.counterStrike: {
    'XP level': 'Service level',
    'Commendations': 'Friendly / leader / teacher',
  },
  PlayerSource.faceit: {
    'Level': 'Level',
    'Elo': 'Elo',
    'Win rate': 'Win rate',
    'Matches': 'Matches',
    'K/D': 'K/D',
    'ADR': 'Damage per round',
    'HS %': 'Headshots',
    'Last match': 'Last match',
  },
  PlayerSource.leetify: {
    'Rating': 'Rating',
    'Aim': 'Aim',
    'Utility': 'Utility',
    'Win rate': 'Win rate',
    'K/D': 'K/D',
    'KAST': 'KAST',
    'Preaim': 'Preaim',
    'TTD': 'Time to damage',
    'Accuracy': 'Accuracy',
    'HS kills': 'Headshots',
    'Counter-strafe': 'Counter-strafing',
  },
  PlayerSource.tracker: {
    'Trust': 'Trust',
    'HLTV': 'Rating',
    'K/D': 'K/D',
    'ADR': 'Damage per round',
    'Accuracy': 'Accuracy',
    'Preaim': 'Preaim',
    'TTD': 'Time to damage',
    'VAC Live': 'VAC Live',
  },
  PlayerSource.scope: {
    'HLTV 2.1': 'Rating',
    'Aim': 'Aim',
    'Utility': 'Utility',
    'Win rate': 'Win rate',
    'K/D': 'K/D',
    'ADR': 'Damage per round',
    'KAST': 'KAST',
    'Opening duels': 'Opening duels',
  },
};

String _statText(String html) => cleanDescription(
      html.replaceAll(RegExp('<[^>]*>'), ' '),
    ).replaceAll(RegExp(r'\s+'), ' ').trim();

/// Reads the labels and values out of a part of the site's page.
PlayerStats playerStatsFrom(PlayerSource source, String html) {
  final names = _statNames[source] ?? const <String, String>{};
  var text = html
      .replaceAll(RegExp(r'<(svg|script|style)\b.*?</\1>', dotAll: true), '')
      // How much it changed since is not part of the value.
      .replaceAll(
          RegExp(r'<span class="scope-delta[^>]*>.*?</span>', dotAll: true),
          '');
  final matches = source == PlayerSource.tracker
      ? _trackedMatches(text)
      : const <PlayerMatch>[];
  final table = text.indexOf('<table');
  if (table >= 0) text = text.substring(0, table);
  final values = <String, String>{};
  if (source == PlayerSource.faceit) {
    // The game before has a tab of its own.
    final tab = text.indexOf('aria-label="cs2"');
    if (tab >= 0) text = text.substring(tab);
    final level = RegExp(r'alt="Faceit level (\d+)"').firstMatch(text)?[1];
    if (level != null) values['Level'] = level;
  }
  final labels = RegExp(
    r'<(p|dt|h2|span)\b[^>]*class="[^"]*'
    r'(?:text-xs uppercase|cstracker-label|scope-stat__label)[^"]*"[^>]*>'
    r'(.*?)</\1>(?=\s*<)',
    dotAll: true,
  ).allMatches(text).toList();
  for (final (index, label) in labels.indexed) {
    final name = _statText(label[2]!);
    if (!names.containsKey(name) || values.containsKey(name)) continue;
    final end = index + 1 < labels.length
        ? labels[index + 1].start
        : text.length;
    var value = text.substring(label.end, end);
    // Only what is beside the label.
    final close = RegExp(r'</(p|dd|span)>\s*<(/div|div)\b').firstMatch(value);
    if (close != null && name != 'Commendations') {
      value = value.substring(0, close.start);
    }
    value = _statText(value);
    if (name == 'Commendations') {
      value = RegExp(r'\d[\d,]*')
          .allMatches(value)
          .take(3)
          .map((number) => number[0])
          .join(' / ');
    }
    value = value.replaceAll(' /100', '/100').replaceAll(' %', '%');
    if (value.isEmpty || value.length > 24) continue;
    values[name] = value;
  }
  if (source == PlayerSource.xp) {
    return PlayerStats([
      for (final row in RegExp(
        r'csxp-card__board">(.*?)</span>.*?</span>\s*(#[\d,]+)',
        dotAll: true,
      ).allMatches(text))
        (_statText(row[1]!), row[2]!),
    ]);
  }
  return PlayerStats(
    [
      for (final MapEntry(:key, value: shown) in names.entries)
        if (values[key] case final value?) (shown, value),
    ],
    matches: matches,
  );
}

List<PlayerMatch> _trackedMatches(String html) {
  final found = <PlayerMatch>[];
  for (final row in RegExp(r'<tr>(.*?)</tr>', dotAll: true).allMatches(html)) {
    String cell(String name) {
      final cell = RegExp(
        '<td[^>]*data-cell="$name"[^>]*>(.*?)</td>',
        dotAll: true,
      ).firstMatch(row[1]!);
      return cell == null ? '' : _statText(cell[1]!);
    }

    final map = cell('map');
    if (map.isEmpty) continue;
    final score = cell('score');
    final rounds = score.split(':').map(int.tryParse).toList();
    found.add(PlayerMatch(
      map: map,
      score: score,
      result: rounds.length == 2 && rounds[0] != null && rounds[1] != null
          ? rounds[0]!.compareTo(rounds[1]!)
          : 0,
      kills: cell('kda'),
      damage: cell('adr'),
      rating: cell('rating'),
      when: cell('when'),
    ));
    if (found.length == 8) break;
  }
  return found;
}
