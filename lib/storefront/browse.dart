part of '../storefront.dart';

enum StoreSort {
  relevance('Relevance', '_ASC'),
  released('Release date', 'Released_DESC'),
  name('Name', 'Name_ASC'),
  cheap('Lowest price', 'Price_ASC'),
  dear('Highest price', 'Price_DESC'),
  reviews('User reviews', 'Reviews_DESC');

  const StoreSort(this.title, this.steam);

  final String title;
  final String steam;
}

/// A list Steam keeps itself.
enum StoreChart {
  sellers('Top sellers', 'topsellers'),
  releases('New & trending', 'popularnew'),
  upcoming('Popular upcoming', 'popularcomingsoon');

  const StoreChart(this.title, this.steam);

  final String title;
  final String steam;
}

/// What a list of games is narrowed down to.
class StoreQuery {
  const StoreQuery({
    this.term = '',
    this.chart,
    this.tags = const [],
    this.players = const {},
    this.features = const {},
    this.developer = '',
    this.publisher = '',
    this.sort = StoreSort.relevance,
    this.specials = false,
    this.maxPrice,
    this.linux = false,
    this.deck = false,
    this.vr = false,
    this.hideFree = false,
  });

  final String term;
  final StoreChart? chart;
  final List<StoreTag> tags;

  /// Steam's numbers of [playerModes] and [gameFeatures].
  final Set<int> players;
  final Set<int> features;
  final String developer;
  final String publisher;
  final StoreSort sort;
  final bool specials;

  /// In whole units of the region's currency. Zero is only what is free.
  final int? maxPrice;
  final bool linux;
  final bool deck;
  final bool vr;
  final bool hideFree;

  static const playerModes = {
    2: 'Single-player',
    1: 'Multi-player',
    9: 'Co-op',
    38: 'Online co-op',
    24: 'Shared or split screen',
    36: 'Online PvP',
    20: 'MMO',
  };
  static const gameFeatures = {
    22: 'Steam Achievements',
    28: 'Full controller support',
    23: 'Steam Cloud',
    29: 'Steam Trading Cards',
    30: 'Steam Workshop',
    62: 'Family Sharing',
  };

  StoreQuery copyWith({
    String? term,
    StoreChart? Function()? chart,
    List<StoreTag>? tags,
    Set<int>? players,
    Set<int>? features,
    StoreSort? sort,
    bool? specials,
    int? Function()? maxPrice,
    bool? linux,
    bool? deck,
    bool? vr,
    bool? hideFree,
  }) =>
      StoreQuery(
        term: term ?? this.term,
        chart: chart == null ? this.chart : chart(),
        tags: tags ?? this.tags,
        players: players ?? this.players,
        features: features ?? this.features,
        developer: developer,
        publisher: publisher,
        sort: sort ?? this.sort,
        specials: specials ?? this.specials,
        maxPrice: maxPrice == null ? this.maxPrice : maxPrice(),
        linux: linux ?? this.linux,
        deck: deck ?? this.deck,
        vr: vr ?? this.vr,
        hideFree: hideFree ?? this.hideFree,
      );

  String get title {
    if (term.isNotEmpty) return 'Results for “$term”';
    if (developer.isNotEmpty) return developer;
    if (publisher.isNotEmpty) return publisher;
    final names = tags.map((tag) => tag.name).join(', ');
    final of = chart?.title ?? (specials ? 'Special offers' : '');
    if (names.isNotEmpty) return of.isEmpty ? names : '$of · $names';
    if (of.isNotEmpty) return of;
    for (final MapEntry(:key, :value)
        in {...playerModes, ...gameFeatures}.entries) {
      if (players.contains(key) || features.contains(key)) return value;
    }
    return deck
        ? 'Great on Steam Deck'
        : vr
            ? 'Virtual reality'
            : maxPrice == 0
                ? 'Free to play'
                : 'All games';
  }

  Map<String, String> _parameters(int start, int count, String country) => {
        'query': '',
        'start': '$start',
        'count': '$count',
        'infinite': '1',
        'l': 'english',
        'cc': country,
        // Only games.
        'category1': '998',
        if (term.isNotEmpty) 'term': term,
        'filter': ?chart?.steam,
        if (tags.isNotEmpty) 'tags': tags.map((tag) => tag.id).join(','),
        if (players.isNotEmpty) 'category3': players.join(','),
        if (features.isNotEmpty) 'category2': features.join(','),
        if (developer.isNotEmpty) 'developer': developer,
        if (publisher.isNotEmpty) 'publisher': publisher,
        if (sort != StoreSort.relevance) 'sort_by': sort.steam,
        if (specials) 'specials': '1',
        if (maxPrice case final most?) 'maxprice': most == 0 ? 'free' : '$most',
        if (linux) 'os': 'linux',
        if (deck) 'deck_compatibility': '3',
        if (vr) 'vrsupport': '402',
        if (hideFree) 'hidef2p': '1',
      };
}

/// A game in a list, with what decides whether to look at it.
class FoundGame {
  const FoundGame(
    this.offer, {
    this.released = '',
    this.releasedAt,
    this.rating = '',
    this.positive = 0,
    this.reviews = 0,
    this.linux = false,
    this.detail = '',
  });

  final StoreOffer offer;

  /// The day in words, as the store writes it.
  final String released;
  final DateTime? releasedAt;

  /// Steam's words for the reviews, and how many percent are good.
  final String rating;
  final int positive;
  final int reviews;
  final bool linux;

  /// What this list is about, such as how many play it.
  final String detail;
}

typedef FoundPage = ({List<FoundGame> games, int total});

/// Steam only answers a search with a page. This keeps what is shown of it.
String _lessOfSearch(String body) {
  final reply = _map(_decode(body, 'Steam'));
  final html = _string(reply['results_html']) ?? '';
  String? find(String row, String pattern) =>
      RegExp(pattern, dotAll: true).firstMatch(row)?[1]?.trim();
  return jsonEncode({
    'total': reply['total_count'],
    // What Steam left out for a reason still counts for the next page.
    'games': [
      for (final row in html.split('<a href=').skip(1))
        if ((
              find(row, r'data-ds-appid="(\d+)"'),
              find(row, r'class="title">(.*?)</span>'),
            )
            case (final id?, final title?))
          {
            'id': id,
            'title': title,
            'image': find(row, r'<img src="([^"]+)"'),
            'released': find(row, r'search_released[^>]*>(.*?)</div>'),
            'reviews': find(row, r'data-tooltip-html="([^"]*)"'),
            'cents': int.tryParse(find(row, r'data-price-final="(\d+)"') ?? ''),
            'off': int.tryParse(find(row, r'data-discount="(\d+)"') ?? ''),
            'price': find(row, r'discount_final_price[^>]*>(.*?)</div>'),
            'before': find(row, r'discount_original_price[^>]*>(.*?)</div>'),
            'linux': row.contains('platform_img linux'),
          },
    ],
  });
}

FoundGame? _found(dynamic raw) {
  final game = _map(raw);
  final id = int.tryParse('${game['id']}');
  if (id == null) return null;
  String words(String key) => cleanDescription(_string(game[key]) ?? '');
  final cents = _whole(game['cents']) ?? 0;
  final off = _whole(game['off']) ?? 0;
  final price = words('price');
  final reviews = RegExp(r'^(.*?)(?:&lt;|<)br.*?(\d+)% of the ([\d,.]+)')
      .firstMatch(_string(game['reviews']) ?? '');
  return FoundGame(
    StoreOffer(
      store: 'Steam',
      id: '$id',
      title: words('title'),
      url: steamStoreUrl(id),
      image: _string(game['image']) ?? wideUrl(id),
      fallbackImage: wideUrl(id),
      soon: price.isEmpty,
      price: price.isEmpty
          ? null
          : StorePrice(
              current: cents,
              original: off <= 0
                  ? cents
                  : off >= 100
                      ? 1
                      : (cents * 100 / (100 - off)).round(),
              currency: '',
              text: price,
              originalText: words('before'),
            ),
    ),
    released: words('released'),
    rating: reviews?[1]?.trim() ?? '',
    positive: int.tryParse(reviews?[2] ?? '') ?? 0,
    reviews:
        int.tryParse((reviews?[3] ?? '').replaceAll(RegExp('[,.]'), '')) ?? 0,
    linux: game['linux'] == true,
  );
}

const _monthNames = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

FoundGame? _foundItem(dynamic raw) {
  final item = _map(raw);
  final offer = _steamItem(item);
  if (offer == null) return null;
  final info = _steamInfo(item, const {});
  final seconds = _whole(_map(item['release'])['steam_release_date']) ?? 0;
  final day = seconds <= 0
      ? null
      : DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  return FoundGame(
    offer,
    releasedAt: day,
    released: day == null
        ? ''
        : '${day.day} ${_monthNames[day.month - 1]}, ${day.year}',
    rating: info?.rating ?? '',
    positive: info?.positive ?? 0,
    reviews: info?.reviews ?? 0,
    linux: _map(item['platforms'])['steamos_linux'] == true,
  );
}

/// What a package in the cart is.
typedef StorePackageName = ({String title, String price, int? appid});

extension StoreBrowsing on Storefront {
  static const pageSize = 50;

  /// The games [query] asks for, from the one at [start] on.
  Future<FoundPage> browse(
    StoreQuery query,
    String country, {
    int start = 0,
    int count = pageSize,
  }) async {
    final reply = _map(_decode(
      await _get(
        'Steam',
        Uri.https('store.steampowered.com', '/search/results/',
            query._parameters(start, count, country)),
        less: _lessOfSearch,
      ),
      'Steam',
    ));
    return (
      games: [for (final game in _list(reply['games'])) ?_found(game)],
      total: _whole(reply['total']) ?? 0,
    );
  }

  /// [appids] in the same order, as rows of a list.
  Future<List<FoundGame>> foundGames(List<int> appids, String country) async {
    final games = <int, FoundGame>{};
    for (var start = 0; start < appids.length; start += 50) {
      final reply = await _steamApi('IStoreBrowseService/GetItems', {
        'ids': [
          for (final appid in appids.skip(start).take(50)) {'appid': appid},
        ],
        'context': {'language': 'english', 'country_code': country},
        'data_request': {
          'include_assets': true,
          'include_reviews': true,
          'include_release': true,
          'include_platforms': true,
        },
      });
      for (final item in _list(reply['store_items'])) {
        if (_foundItem(item) case final game?) {
          games[game.offer.steamAppId!] = game;
        }
      }
    }
    return [for (final appid in appids) ?games[appid]];
  }

  /// One game to look at quickly. Null when Steam does not show it here.
  Future<StorePreview?> preview(int appid, String country) async =>
      (await _previews([appid], country, keep: false))[appid];

  /// How the last 30 days of reviews went, in every language.
  Future<({int positive, int all})> recentReviews(int appid) async {
    Future<int> count(int verdict) async => _whole(
          (await _steamApi('IUserReviewsService/GetAppReviews', {
            'appid': appid,
            'num_per_page': 1,
            'sort': 1,
            'day_range': 30,
            'review_type': verdict,
          }))['total_matching'],
        ) ??
        0;
    final (good, bad) = await (count(1), count(2)).wait;
    return (positive: good, all: good + bad);
  }

  /// A bundle, or a package, with the games in it. Null when Steam does not
  /// sell it in this region.
  Future<StoreBundle?> bundle(
    int id,
    String country, {
    bool package = false,
  }) async {
    final reply = await _steamApi('IStoreBrowseService/GetItems', {
      'ids': [
        {package ? 'packageid' : 'bundleid': id},
      ],
      'context': {'language': 'english', 'country_code': country},
      'data_request': {
        'include_assets': true,
        'include_basic_info': true,
        'include_included_items': true,
        'included_item_data_request': {'include_assets': true},
      },
    });
    return _steamBundle(
      _list(reply['store_items']).firstOrNull,
      package: package,
    );
  }

  /// What [packages] are called and cost. A bundle is its number below zero.
  Future<Map<int, StorePackageName>> packageNames(
    Iterable<int> packages,
    String country,
  ) async {
    if (packages.isEmpty) return const {};
    final reply = await _steamApi('IStoreBrowseService/GetItems', {
      'ids': [
        for (final id in packages)
          id < 0 ? {'bundleid': -id} : {'packageid': id},
      ],
      'context': {'language': 'english', 'country_code': country},
      'data_request': {'include_assets': true},
    });
    return {
      for (final item in _list(reply['store_items']).map(_map))
        if ((_whole(item['id']), _string(item['name']))
            case (final id?, final name?))
          // EStoreItemType
          item['item_type'] == 2 ? -id : id: (
            title: name,
            price: _string(_map(item['best_purchase_option'])[
                    'formatted_final_price']) ??
                '',
            appid: _whole(item['appid']) ??
                _whole(_list(item['included_appids']).firstOrNull),
          ),
    };
  }
}

/// Steam's words for [positive] of [all] reviews. Empty for too few.
String reviewWords(int positive, int all) {
  if (all < 10) return '';
  final percent = positive * 100 / all;
  return switch (percent) {
    >= 95 when all >= 500 => 'Overwhelmingly Positive',
    >= 80 => all >= 50 ? 'Very Positive' : 'Positive',
    >= 70 => 'Mostly Positive',
    >= 40 => 'Mixed',
    >= 20 => 'Mostly Negative',
    _ => all >= 500
        ? 'Overwhelmingly Negative'
        : all >= 50
            ? 'Very Negative'
            : 'Negative',
  };
}
