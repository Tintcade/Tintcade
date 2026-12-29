part of '../storefront.dart';

/// Sends a GET, or a JSON POST when [json] is set.
typedef StoreFetch = Future<({int status, String body})> Function(
  Uri url, {
  Object? json,
});

const _epicSearch = r'''
query search($country: String!, $count: Int, $keywords: String, $onSale: Boolean, $sortBy: String, $sortDir: String) {
  Catalog {
    searchStore(country: $country, locale: "en-US", category: "games/edition/base", count: $count, keywords: $keywords, onSale: $onSale, sortBy: $sortBy, sortDir: $sortDir) {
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
    this.maxAge = const Duration(minutes: 10),
  })  : _fetch = fetch ?? _send,
        _now = now ?? DateTime.now;

  final StoreFetch _fetch;
  final DateTime Function() _now;
  final Duration maxAge;
  final Map<String, ({DateTime time, String body})> _cache = {};

  void clear() => _cache.clear();

  Future<StoreResults<StoreSection>> discover(String country) => _both([
        (
          'Epic',
          () async => [
                StoreSection('Free on Epic Games', 'Epic',
                    await _epicFreeGames(country)),
              ],
        ),
        ('Steam', () => _steamFeaturedSections(country)),
        (
          'Epic',
          () async => [
                StoreSection(
                  'On sale at Epic Games',
                  'Epic',
                  await _epicQuery(country, {
                    'count': 12,
                    'onSale': true,
                    'sortBy': 'releaseDate',
                    'sortDir': 'DESC',
                  }),
                ),
              ],
        ),
      ]);

  Future<StoreResults<StoreOffer>> search(String term, String country) =>
      _both([
        ('Steam', () => _steamSearch(term, country)),
        (
          'Epic',
          () => _epicQuery(country, {'count': 12, 'keywords': term}),
        ),
      ]);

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
        ),
      );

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

  Future<List<StoreSection>> _steamFeaturedSections(String country) async =>
      parseSteamFeatured(await _get(
        'Steam',
        Uri.https('store.steampowered.com', '/api/featuredcategories/', {
          'cc': country,
          'l': 'english',
        }),
      ));

  Future<List<StoreOffer>> _steamSearch(String term, String country) async =>
      parseSteamSearch(await _get(
        'Steam',
        Uri.https('store.steampowered.com', '/api/storesearch/', {
          'term': term,
          'cc': country,
          'l': 'english',
        }),
      ));

  Future<List<StoreOffer>> _epicFreeGames(String country) async =>
      parseEpicFreeGames(
        await _get(
          'Epic',
          Uri.https('store-site-backend-static-ipv4.ak.epicgames.com',
              '/freeGamesPromotions', {
            'locale': 'en-US',
            'country': country,
            'allowCountries': country,
          }),
        ),
        _now(),
      );

  Future<List<StoreOffer>> _epicQuery(
    String country,
    Map<String, Object> variables,
  ) async =>
      parseEpicSearch(await _get(
        'Epic',
        Uri.https('store.epicgames.com', '/graphql'),
        json: {
          'query': _epicSearch,
          'variables': {'country': country, ...variables},
        },
      ));

  Future<StoreResults<T>> _both<T>(
    List<(String, Future<List<T>> Function())> loads,
  ) async {
    final errors = <String, String>{};
    final parts = await Future.wait([
      for (final (store, load) in loads)
        load().catchError((Object error) {
          errors[store] = '$error';
          return <T>[];
        }),
    ]);
    return StoreResults([for (final part in parts) ...part], errors);
  }

  Future<String> _get(String store, Uri url, {Object? json}) async {
    final name = store == 'Epic' ? 'Epic Games' : store;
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
    _cache.removeWhere((_, entry) => _now().difference(entry.time) >= maxAge);
    _cache[key] = (time: _now(), body: response.body);
    return response.body;
  }

  static Future<({int status, String body})> _send(
    Uri url, {
    Object? json,
  }) async {
    const timeout = Duration(seconds: 15);
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await (json == null
              ? client.getUrl(url)
              : client.postUrl(url))
          .timeout(timeout);
      request.headers.set('User-Agent', 'Tintcade/0.1');
      if (json != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(json));
      }
      final response = await request.close().timeout(timeout);
      final body =
          await response.transform(utf8.decoder).join().timeout(timeout);
      return (status: response.statusCode, body: body);
    } finally {
      client.close(force: true);
    }
  }
}
