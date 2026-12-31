part of '../storefront.dart';

/// Sends a GET, or a JSON POST when [json] is set.
typedef StoreFetch = Future<({int status, String body})> Function(
  Uri url, {
  Object? json,
});

const _epicSearch = r'''
query search($country: String!, $count: Int, $keywords: String, $onSale: Boolean, $sortBy: String, $sortDir: String, $releaseDate: String, $freeGame: Boolean) {
  Catalog {
    searchStore(country: $country, locale: "en-US", category: "games/edition/base", count: $count, keywords: $keywords, onSale: $onSale, sortBy: $sortBy, sortDir: $sortDir, releaseDate: $releaseDate, freeGame: $freeGame) {
      elements {
        id title description releaseDate productSlug urlSlug
        seller { name }
        keyImages { type url }
        catalogNs { mappings(pageType: "productHome") { pageSlug } }
        offerMappings { pageSlug }
        price(country: $country) {
          totalPrice { discountPrice originalPrice currencyCode currencyInfo { decimals } }
        }
      }
    }
  }
}''';

/// Public catalog data of both stores. No request carries an account.
class Storefront {
  Storefront({
    StoreFetch? fetch,
    DateTime Function()? now,
    Directory Function()? folder,
    this.maxAge = const Duration(minutes: 10),
  })  : _fetch = fetch ?? _send,
        _now = now ?? DateTime.now,
        _kept = folder == null ? null : _Kept(folder, now ?? DateTime.now);

  final StoreFetch _fetch;
  final DateTime Function() _now;
  final Duration maxAge;
  final _Kept? _kept;

  /// How old a page may be that is shown while the new one loads.
  static const _lastAge = Duration(days: 2);
  final Map<String, ({DateTime time, String body})> _cache = {};
  static const _maxCached = 24;

  void clear() => _cache.clear();

  /// The front page of [store].
  Future<StoreResults<StoreSection>> discover(String country, String store) =>
      _parts(store == 'Epic' ? _epicFront(country) : _steamFront(country));

  /// The front page as it was the last time, without asking the store. Null
  /// when it was not seen for some days.
  Future<StoreResults<StoreSection>?> lastFront(
    String country,
    String store,
  ) async {
    if (_kept == null) return null;
    final last = await _parts(
      store == 'Epic'
          ? _epicFront(country, last: true)
          : _steamFront(country, last: true),
    );
    return last.items.any((section) => section.offers.isNotEmpty)
        ? StoreResults(last.items, const [])
        : null;
  }

  List<Future<List<StoreSection>>> _steamFront(
    String country, {
    bool last = false,
  }) {
    Future<String> ask(String what) => _get(
          'Steam',
          Uri.https('store.steampowered.com', '/api/$what/', {
            'cc': country,
            'l': 'english',
          }),
          keep: '$what-$country',
          last: last,
        );
    return [
      ask('featured').then((body) => [parseSteamSpotlight(body)]),
      ask('featuredcategories').then(parseSteamFeatured),
    ];
  }

  List<Future<List<StoreSection>>> _epicFront(
    String country, {
    bool last = false,
  }) {
    // Within an hour it is the same question, which is answered from memory.
    final hour = _now().toUtc().toIso8601String().split(':').first;
    final today = '$hour:00:00.000Z';
    Future<List<StoreSection>> list(
      StoreList list,
      int count,
      Map<String, Object> how, {
      bool later = false,
    }) async =>
        [
          StoreSection(
            list,
            'Epic',
            await _epicQuery(country, {
              'count': count,
              'sortBy': 'releaseDate',
              'sortDir': later ? 'ASC' : 'DESC',
              'releaseDate': later ? '[$today,]' : '[,$today]',
              ...how,
            }, keep: 'epic-${list.name}-$country', last: last),
          ),
        ];
    return [
      _epicFreeGames(country, last: last)
          .then((offers) => [StoreSection(StoreList.free, 'Epic', offers)]),
      list(StoreList.specials, 18, {'onSale': true}),
      list(StoreList.releases, 8, {}),
      list(StoreList.freeToPlay, 6, {'freeGame': true}),
      list(StoreList.upcoming, 6, {}, later: true),
    ];
  }

  Future<List<StoreOffer>> search(String term, String country, String store) =>
      store == 'Epic'
          ? _epicQuery(country, {'count': 24, 'keywords': term})
          : _steamSearch(term, country);

  Future<StoreGameDetails?> steamGame(int appid, String country) async =>
      parseSteamGame(
        appid,
        await _get(
          'Steam',
          Uri.https('store.steampowered.com', '/api/appdetails', {
            'appids': '$appid',
            'cc': country,
            'l': 'english',
          }),
          less: (body) => _lessOfGame(appid, body),
        ),
      );

  Future<Map<String, dynamic>> _steamApi(
    String method,
    Object input, {
    String? keep,
    Duration? age,
    bool last = false,
  }) async =>
      _map(_map(_decode(
        await _get(
          'Steam',
          Uri.https('api.steampowered.com', '/$method/v1/', {
            'input_json': jsonEncode(input),
          }),
          keep: keep,
          age: age,
          last: last,
        ),
        'Steam',
      ))['response']);

  /// Tags, what players think, and how it can be given away. Null when Steam
  /// does not show the game in this region.
  Future<SteamStoreInfo?> steamInfo(int appid, String country) async {
    final (reply, names) = await (
      _steamApi('IStoreBrowseService/GetItems', {
        'ids': [
          {'appid': appid},
        ],
        'context': {'language': 'english', 'country_code': country},
        'data_request': {
          'include_tag_count': 20,
          'include_reviews': true,
          'include_all_purchase_options': true,
        },
      }),
      steamTags(),
    ).wait;
    return _steamInfo(_list(reply['store_items']).firstOrNull, names);
  }

  /// Pictures, videos and what is written on the store page of a game. They
  /// hardly ever change.
  Future<SteamShowcase?> steamShowcase(int appid, String country) async {
    final reply = await _steamApi(
      'IStoreBrowseService/GetItems',
      {
        'ids': [
          {'appid': appid},
        ],
        'context': {'language': 'english', 'country_code': country},
        'data_request': {
          'include_basic_info': true,
          'include_release': true,
          'include_screenshots': true,
          'include_trailers': true,
          'include_full_description': true,
        },
      },
      keep: 'game-$appid-$country',
      age: const Duration(days: 1),
    );
    return _steamShowcase(_map(_list(reply['store_items']).firstOrNull));
  }

  /// Pictures, tags and what players think of [appids], all at once. First as
  /// they were the last time, then as they are.
  Stream<Map<int, StorePreview>> steamPreviews(
    Iterable<int> appids,
    String country,
  ) async* {
    if (appids.isEmpty) return;
    if (_kept != null) {
      Map<int, StorePreview>? last;
      try {
        last = await _previews(appids, country, last: true);
      } catch (_) {
        // They were not shown yet.
      }
      if (last != null) yield last;
    }
    yield await _previews(appids, country);
  }

  Future<Map<int, StorePreview>> _previews(
    Iterable<int> appids,
    String country, {
    bool last = false,
    bool keep = true,
  }) async {
    final (reply, names) = await (
      _steamApi('IStoreBrowseService/GetItems', {
        'ids': [
          for (final appid in appids) {'appid': appid},
        ],
        'context': {'language': 'english', 'country_code': country},
        'data_request': {
          'include_assets': true,
          'include_screenshots': true,
          'include_tag_count': 5,
          'include_reviews': true,
          'include_basic_info': true,
        },
      }, keep: keep ? 'previews-$country-${appids.join('-')}' : null, last: last),
      steamTags(),
    ).wait;
    return {
      for (final item in _list(reply['store_items']).map(_map))
        if (item['success'] == 1)
          ?_whole(item['appid']): _steamPreview(item, names),
    };
  }

  /// The least a game on Steam ever cost at any store in the US. CheapShark
  /// keeps track of it for everyone; null when it does not know the game.
  Future<LowestPrice?> lowestPrice(int appid) async {
    Future<Object?> ask(Map<String, String> query) async => _decode(
          await _get(
            'CheapShark',
            Uri.https('www.cheapshark.com', '/api/1.0/games', query),
          ),
          'CheapShark',
        );
    final id = _list(await ask({'steamAppID': '$appid'}))
        .map(_map)
        .where((game) => '${game['steamAppID']}' == '$appid')
        .firstOrNull?['gameID'];
    if (id == null) return null;
    return parseLowestPrice(_map(await ask({'id': '$id'})));
  }

  /// The names of Steam's tags by their number.
  Future<Map<int, String>> steamTags() async {
    final url = Uri.https('api.steampowered.com', '/IStoreService/GetTagList/v1/',
        {'language': 'english'});
    final reply = _map(_decode(await _get(
      'Steam',
      url,
      keep: 'tags',
      age: const Duration(days: 7),
    ), 'Steam'));
    return {
      for (final tag in _list(_map(reply['response'])['tags']))
        ?_whole(_map(tag)['tagid']): _string(_map(tag)['name']) ?? '',
    };
  }

  /// What [appids] are and cost, in the same order. Those Steam does not sell
  /// in this region are left out.
  Future<List<StoreOffer>> steamOffers(List<int> appids, String country) async {
    final offers = <String, StoreOffer>{};
    for (var start = 0; start < appids.length; start += 50) {
      final reply = await _steamApi('IStoreBrowseService/GetItems', {
        'ids': [
          for (final appid in appids.skip(start).take(50)) {'appid': appid},
        ],
        'context': {'language': 'english', 'country_code': country},
        'data_request': {'include_assets': true},
      });
      for (final item in _list(reply['store_items'])) {
        if (_steamItem(item) case final offer?) offers[offer.id] = offer;
      }
    }
    return [for (final appid in appids) ?offers['$appid']];
  }

  /// The most helpful reviews in any of [languages], as Steam names them, or
  /// the newest. [positive] leaves out those that are not.
  Future<List<StoreReview>> steamReviews(
    int appid,
    List<String> languages, {
    bool? positive,
    bool newest = false,
  }) async {
    final reply = await _steamApi('IUserReviewsService/GetAppReviews', {
      'appid': appid,
      'num_per_page': 12,
      'languages': languages,
      if (newest) 'filter': 1,
      if (positive != null) 'review_type': positive ? 1 : 2,
    });
    return [
      for (final review in _list(reply['reviews'])) ?_steamReview(review),
    ];
  }

  /// The same game in the other store. Only an exact title counts as a match.
  Future<StoreOffer?> counterpart(StoreOffer offer, String country) async {
    final offers = offer.store == 'Steam'
        ? await _epicQuery(country, {'count': 12, 'keywords': offer.title})
        : await _steamSearch(offer.title, country);
    final key = steamTitleKey(offer.title);
    final same = [
      for (final item in offers)
        if (key.isNotEmpty && steamTitleKey(item.title) == key) item,
    ];
    // Epic can list a free trial under the same title as the paid game.
    for (final item in same) {
      if (item.price?.free == false) return item;
    }
    return same.firstOrNull;
  }

  Future<List<StoreOffer>> _steamSearch(String term, String country) async =>
      parseSteamSearch(await _get(
        'Steam',
        Uri.https('store.steampowered.com', '/api/storesearch/', {
          'term': term,
          'cc': country,
          'l': 'english',
        }),
      ));

  Future<List<StoreOffer>> _epicFreeGames(
    String country, {
    bool last = false,
  }) async =>
      parseEpicFreeGames(
        await _get(
          'Epic',
          Uri.https('store-site-backend-static-ipv4.ak.epicgames.com',
              '/freeGamesPromotions', {
            'locale': 'en-US',
            'country': country,
            'allowCountries': country,
          }),
          keep: 'epic-free-$country',
          last: last,
        ),
        _now(),
      );

  Future<List<StoreOffer>> _epicQuery(
    String country,
    Map<String, Object> variables, {
    String? keep,
    bool last = false,
  }) async =>
      parseEpicSearch(await _get(
        'Epic',
        Uri.https('store.epicgames.com', '/graphql'),
        json: {
          'query': _epicSearch,
          'variables': {'country': country, ...variables},
        },
        keep: keep,
        last: last,
      ), now: _now());

  /// One list that fails does not take the others with it.
  Future<StoreResults<StoreSection>> _parts(
    List<Future<List<StoreSection>>> loads,
  ) async {
    final errors = <String>{};
    final parts = await Future.wait([
      for (final load in loads)
        load.catchError((Object error) {
          errors.add('$error');
          return <StoreSection>[];
        }),
    ]);
    return StoreResults([for (final part in parts) ...part], errors.toList());
  }

  /// With a name to [keep] it under, the answer is on disk and asked for again
  /// after [age]. [last] only takes the one from the last time. [less] leaves
  /// out what nobody reads before anything is remembered.
  Future<String> _get(
    String store,
    Uri url, {
    Object? json,
    String? keep,
    Duration? age,
    bool last = false,
    String Function(String body)? less,
  }) async {
    final name = store == 'Epic' ? 'Epic Games' : store;
    final kept = keep == null ? null : _kept;
    if (kept != null) {
      final known = await kept.read(keep!, last ? _lastAge : age ?? maxAge);
      if (known != null) return known;
      if (last) throw PlatformExceptionText('$name was not seen lately.');
    }
    final key = json == null ? '$url' : '$url ${jsonEncode(json)}';
    final cached = _cache[key];
    if (cached != null && _now().difference(cached.time) < maxAge) {
      return cached.body;
    }
    final ({int status, String body}) response;
    try {
      response = await _fetch(url, json: json);
    } catch (_) {
      throw PlatformExceptionText(
        'Could not reach $name. Check your internet connection.',
      );
    }
    if (response.status == 429) {
      throw PlatformExceptionText(
        '$name is getting too many requests. Try again in a few minutes.',
      );
    }
    if (response.status != 200) {
      throw PlatformExceptionText(
        '$name could not load the store (error ${response.status}).',
      );
    }
    final body = less == null ? response.body : less(response.body);
    if (kept != null) {
      unawaited(kept.write(keep!, body));
      return body;
    }
    _cache.removeWhere((_, entry) => _now().difference(entry.time) >= maxAge);
    if (_cache.length >= _maxCached) _cache.remove(_cache.keys.first);
    _cache[key] = (time: _now(), body: body);
    return body;
  }

  static Future<({int status, String body})> _send(
    Uri url, {
    Object? json,
  }) async {
    final reply = await webGet(url, json: json);
    return (status: reply.status, body: reply.text);
  }
}
