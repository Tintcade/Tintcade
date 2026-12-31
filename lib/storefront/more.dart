part of '../storefront.dart';

/// A game and how many people play it.
typedef PlayedGame = ({StoreOffer offer, int now, int peak});

/// What a curator wrote about a game.
typedef CuratorPick = ({int appid, String text, CuratorVerdict verdict, String url});

enum CuratorVerdict { recommended, notRecommended, informational }

/// A game because someone recommends it.
typedef CuratedOffer = ({StoreOffer offer, SteamCurator curator, String text});

class SteamCurator {
  const SteamCurator({
    required this.id,
    required this.name,
    required this.followers,
    this.avatar = '',
    this.picks = const [],
  });

  final String id;
  final String name;
  final int followers;
  final String avatar;
  final List<CuratorPick> picks;

  String get url => 'https://store.steampowered.com/curator/$id/';
}

/// What a computer needs for a game. [lines] are pairs of a part and what it
/// has to be, without a name where Steam gives none.
class Requirements {
  const Requirements({
    required this.system,
    this.minimum = const [],
    this.recommended = const [],
  });

  final String system;
  final List<(String, String)> minimum;
  final List<(String, String)> recommended;
}

const _systems = {
  'linux_requirements': 'Linux',
  'pc_requirements': 'Windows',
  'mac_requirements': 'macOS',
};

List<(String, String)> _needs(String? html) => [
      for (final line in (html ?? '').split(
        RegExp(r'<br\s*/?>|</?li>|</?ul[^>]*>|</?p>', caseSensitive: false),
      ))
        if (cleanDescription(line) case final text when text.isNotEmpty)
          if (RegExp(r'^([^:]{2,28}?)\s*\*?\s*:\s*(.*)$').firstMatch(text)
              case final match?)
            // The heading has nothing behind its colon.
            if (match[2]!.isNotEmpty) (match[1]!, match[2]!) else ...const []
          else
            ('', text),
    ];

List<Requirements> parseRequirements(Map<String, dynamic> game) => [
      for (final MapEntry(:key, value: system) in _systems.entries)
        // Without any, Steam sends an empty list.
        if (_map(game[key]) case final needs when needs.isNotEmpty)
          if ((
                _needs(_string(needs['minimum'])),
                _needs(_string(needs['recommended'])),
              )
              case (final minimum, final recommended)
              when minimum.isNotEmpty || recommended.isNotEmpty)
            Requirements(
              system: system,
              minimum: minimum,
              recommended: recommended,
            ),
    ];

/// The games Steam finds alike, without the lists that follow them.
List<int> parseSimilar(String html, int appid) {
  final from = html.indexOf('similar_grid_ctn');
  if (from < 0) return const [];
  final end = html.indexOf('morelike_section_divider">Upcoming', from);
  return {
    for (final match in RegExp(r'data-ds-appid="(\d+)"')
        .allMatches(html.substring(from, end < 0 ? null : end)))
      int.parse(match[1]!),
  }.where((id) => id != appid).toList();
}

/// The curators are written into a script of the page.
List<dynamic> _curatorData(String body) {
  final html = _string(_map(_decode(body, 'Steam'))['results_html']) ?? '';
  final found = RegExp(r'g_rgTopCurators = (\[.*?\]);\s*[\r\n]').firstMatch(html);
  try {
    return _list(jsonDecode(found?[1] ?? '[]'));
  } on FormatException {
    return const [];
  }
}

/// Only what is shown of them: the whole answer is a hundred times larger.
String _lessOfCurators(String body) => jsonEncode([
      for (final raw in _curatorData(body).map(_map))
        {
          'id': '${raw['clanID']}',
          'name': raw['name'],
          'followers': raw['total_followers'],
          'avatar': raw['strAvatarHash'],
          'picks': [
            for (final pick in _list(raw['m_rgAppRecommendations']).map(_map))
              {
                'appid': pick['appid'],
                'text': pick['blurb'],
                'state': pick['recommendation_state'],
                'url': pick['link_url'],
              },
          ],
        },
    ]);

List<SteamCurator> _curators(String body) => [
      for (final raw in _list(_decode(body, 'Steam')).map(_map))
        if ((_string(raw['id']), _string(raw['name']))
            case (final id?, final name?))
          SteamCurator(
            id: id,
            name: name,
            followers: _whole(raw['followers']) ?? 0,
            avatar: switch (_string(raw['avatar'])) {
              final hash? =>
                'https://avatars.fastly.steamstatic.com/${hash}_medium.jpg',
              null => '',
            },
            picks: [
              for (final pick in _list(raw['picks']).map(_map))
                if (_whole(pick['appid']) case final appid?)
                  (
                    appid: appid,
                    text: cleanDescription(_string(pick['text']) ?? ''),
                    verdict: CuratorVerdict.values.elementAtOrNull(
                          _whole(pick['state']) ?? 0,
                        ) ??
                        CuratorVerdict.informational,
                    url: _string(pick['url']) ?? '',
                  ),
            ],
          ),
    ];

/// What else Steam shows around a game.
extension StoreExtras on Storefront {
  /// What the game asks of a computer, for every system it runs on.
  Future<List<Requirements>> requirements(int appid) async => parseRequirements(
        _map(_decode(
          await _get(
            'Steam',
            Uri.https('store.steampowered.com', '/api/appdetails', {
              'appids': '$appid',
              'l': 'english',
            }),
            keep: 'needs-$appid',
            age: const Duration(days: 5),
            less: (body) {
              final data = _map(
                _map(_map(_decode(body, 'Steam'))['$appid'])['data'],
              );
              return jsonEncode({
                for (final key in _systems.keys) key: data[key],
              });
            },
          ),
          'Steam',
        )),
      );

  /// Games players of [appid] may like too.
  Future<List<StoreOffer>> similar(int appid, String country) async {
    final ids = await _get(
      'Steam',
      Uri.https('store.steampowered.com', '/recommended/morelike/app/$appid/',
          {'l': 'english', 'cc': country}),
      keep: 'similar-$appid',
      age: const Duration(days: 5),
      less: (body) => jsonEncode(parseSimilar(body, appid)),
    );
    return steamOffers(
      [for (final id in _list(_decode(ids, 'Steam')).take(12)) ?_whole(id)],
      country,
    );
  }

  /// The largest curators, or those that wrote about [appid].
  Future<List<SteamCurator>> curators({int? appid}) async => _curators(
        await _get(
          'Steam',
          Uri.https(
            'store.steampowered.com',
            '/curators/ajaxgetcurators/render/',
            {'start': '0', 'count': '10', 'appid': ?appid?.toString()},
          ),
          keep: 'curators-${appid ?? 'all'}',
          age: const Duration(days: 1),
          less: _lessOfCurators,
        ),
      );

  /// What the largest curators recommended last, one after the other.
  Future<List<CuratedOffer>> curatorPicks(String country) async {
    final chosen = <int, (SteamCurator, CuratorPick)>{};
    final all = await curators();
    for (var turn = 0; turn < 2; turn++) {
      for (final curator in all) {
        final pick = curator.picks
            .where((pick) =>
                pick.verdict == CuratorVerdict.recommended &&
                pick.text.isNotEmpty &&
                !chosen.containsKey(pick.appid))
            .firstOrNull;
        if (pick != null) chosen[pick.appid] = (curator, pick);
      }
    }
    return [
      for (final offer in await steamOffers([...chosen.keys], country))
        if (chosen[offer.steamAppId] case (final curator, final pick))
          (offer: offer, curator: curator, text: pick.text),
    ];
  }

  /// What is played the most at the moment.
  Future<List<PlayedGame>> mostPlayed(String country) async {
    final body = await _get(
      'Steam',
      Uri.https(
        'api.steampowered.com',
        '/ISteamChartsService/GetGamesByConcurrentPlayers/v1/',
        {
          'input_json': jsonEncode({
            'context': {'language': 'english', 'country_code': country},
            'data_request': {'include_assets': true},
          }),
        },
      ),
      keep: 'played-$country',
      age: const Duration(minutes: 15),
      less: (body) => jsonEncode(
        _list(_map(_map(_decode(body, 'Steam'))['response'])['ranks'])
            .take(30)
            .toList(),
      ),
    );
    return [
      for (final rank in _list(_decode(body, 'Steam')).map(_map))
        if (_steamItem(rank['item']) case final offer?)
          (
            offer: offer,
            now: _whole(rank['concurrent_in_game']) ?? 0,
            peak: _whole(rank['peak_in_game']) ?? 0,
          ),
    ];
  }
}
