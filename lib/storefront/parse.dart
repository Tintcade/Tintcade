part of '../storefront.dart';

Map<String, dynamic> _map(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

List<dynamic> _list(dynamic value) => value is List ? value : const [];

String? _string(dynamic value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

int? _whole(dynamic value) => value is num ? value.toInt() : null;

DateTime? _date(dynamic value) =>
    value is String ? DateTime.tryParse(value) : null;

List<String> _strings(dynamic value) =>
    [for (final item in _list(value)) ?_string(item)];

dynamic _decode(String body, String store) {
  try {
    return jsonDecode(body);
  } on FormatException {
    throw PlatformExceptionText('$store sent an unexpected store reply.');
  }
}

String steamStoreUrl(int appid) =>
    'https://store.steampowered.com/app/$appid/';

StorePrice? _steamPrice(dynamic current, dynamic original, dynamic currency) {
  final now = _whole(current);
  final code = _string(currency);
  if (now == null || code == null) return null;
  return StorePrice(
    current: now,
    original: _whole(original) ?? now,
    currency: code,
  );
}

List<StoreSection> parseSteamFeatured(String body) {
  final root = _map(_decode(body, 'Steam'));
  const names = {
    'specials': StoreList.specials,
    'new_releases': StoreList.releases,
    'top_sellers': StoreList.sellers,
    'coming_soon': StoreList.upcoming,
  };
  return [
    for (final MapEntry(:key, :value) in names.entries)
      StoreSection(
        value,
        'Steam',
        _steamFeatured(
          _map(root[key])['items'],
          soon: value == StoreList.upcoming,
        ),
      ),
  ];
}

/// The games Steam itself puts at the top of its store.
StoreSection parseSteamSpotlight(String body) {
  final root = _map(_decode(body, 'Steam'));
  return StoreSection(StoreList.featured, 'Steam', _steamFeatured([
    ..._list(root['large_capsules']),
    ..._list(root['featured_win']),
  ]));
}

List<StoreOffer> _steamFeatured(dynamic items, {bool soon = false}) {
  final offers = <String, StoreOffer>{};
  for (final raw in _list(items)) {
    final item = _map(raw);
    final id = _whole(item['id']);
    final title = _string(item['name']);
    // Type 0 is an app. Packages and bundles have ids of their own.
    if (id == null || title == null || item['type'] != 0) continue;
    offers['$id'] ??= StoreOffer(
      store: 'Steam',
      id: '$id',
      title: title,
      url: steamStoreUrl(id),
      image: _string(item['header_image']) ?? wideUrl(id),
      fallbackImage: _string(item['large_capsule_image']),
      large: _string(item['large_capsule_image']),
      soon: soon,
      price: soon
          ? null
          : _steamPrice(
              item['final_price'],
              item['original_price'],
              item['currency'],
            ),
    );
  }
  return offers.values.toList();
}

List<StoreOffer> parseSteamSearch(String body) {
  final offers = <StoreOffer>[];
  for (final raw in _list(_map(_decode(body, 'Steam'))['items'])) {
    final item = _map(raw);
    final id = _whole(item['id']);
    final title = _string(item['name']);
    if (id == null || title == null || item['type'] != 'app') continue;
    final price = _map(item['price']);
    offers.add(StoreOffer(
      store: 'Steam',
      id: '$id',
      title: title,
      url: steamStoreUrl(id),
      image: wideUrl(id),
      fallbackImage: _string(item['tiny_image']),
      price: _steamPrice(price['final'], price['initial'], price['currency']),
    ));
  }
  return offers;
}

/// Null when Steam does not sell this app in the requested region.
StoreGameDetails? parseSteamGame(int appid, String body) {
  final entry = _map(_map(_decode(body, 'Steam'))['$appid']);
  final data = _map(entry['data']);
  final title = _string(data['name']);
  if (entry['success'] != true || title == null) return null;
  final price = _map(data['price_overview']);
  final release = _map(data['release_date']);
  final developers = _strings(data['developers']);
  return StoreGameDetails(
    offer: StoreOffer(
      store: 'Steam',
      id: '$appid',
      title: title,
      url: steamStoreUrl(appid),
      image: _string(data['header_image']) ?? wideUrl(appid),
      price: data['is_free'] == true
          ? const StorePrice(current: 0, original: 0, currency: '')
          : _steamPrice(price['final'], price['initial'], price['currency']),
      description: cleanDescription(_string(data['short_description']) ?? ''),
      seller: developers.join(', '),
    ),
    genres: [
      for (final genre in _list(data['genres']))
        ?_string(_map(genre)['description']),
    ],
    developers: developers,
    publishers: _strings(data['publishers']),
    releaseDate: _string(release['date']) ?? '',
    soon: release['coming_soon'] == true,
    metacritic: _whole(_map(data['metacritic'])['score']),
    features: [
      for (final entry in _list(data['categories']).map(_map))
        if ((_whole(entry['id']), _string(entry['description']))
            case (final id?, final name?))
          (id: id, name: name),
    ],
    languages: _languages(_string(data['supported_languages']) ?? ''),
    addons: [for (final id in _list(data['dlc'])) ?_whole(id)],
    achievements: _whole(_map(data['achievements'])['total']) ?? 0,
    website: _string(data['website']) ?? '',
  );
}

/// "English<strong>*</strong>, French<br>…", where the star means it is spoken.
List<(String, bool)> _languages(String html) => [
      for (final part in html.split(RegExp(r'<br\s*/?>')).first.split(','))
        if (cleanDescription(part).replaceAll('*', '').trim() case final name
            when name.isNotEmpty)
          (name, part.contains('*')),
    ];

/// The long texts are not read from here, and not worth remembering.
String _lessOfGame(int appid, String body) {
  final entry = _map(_map(_decode(body, 'Steam'))['$appid']);
  final data = _map(entry['data']);
  return jsonEncode({
    '$appid': {
      'success': entry['success'],
      if (data.isNotEmpty)
        'data': {
          for (final key in const [
            'name', 'header_image', 'is_free', 'price_overview', //
            'short_description', 'genres', 'developers', 'publishers',
            'release_date', 'metacritic', 'categories', 'supported_languages',
            'dlc', 'website',
          ])
            key: ?data[key],
          if (_map(data['achievements'])['total'] case final total?)
            'achievements': {'total': total},
        },
    },
  });
}

String _epicUrl(Map<String, dynamic> item) {
  final candidates = [
    for (final mapping in _list(_map(item['catalogNs'])['mappings']))
      _map(mapping)['pageSlug'],
    for (final mapping in _list(item['offerMappings']))
      _map(mapping)['pageSlug'],
    item['productSlug'],
    item['urlSlug'],
  ];
  for (final candidate in candidates) {
    final slug = _string(candidate)?.replaceFirst(RegExp(r'/home$'), '');
    // Epic fills unset slugs with "[]".
    if (slug != null && RegExp(r'^[\w-]+$').hasMatch(slug)) {
      return 'https://store.epicgames.com/p/$slug';
    }
  }
  return 'https://store.epicgames.com/';
}

StoreOffer? _epicOffer(
  dynamic raw, {
  DateTime? now,
  DateTime? freeUntil,
  DateTime? freeFrom,
}) {
  final item = _map(raw);
  final id = _string(item['id']);
  final title = _string(item['title']);
  if (id == null || title == null) return null;
  final images = <String, dynamic>{
    for (final image in _list(item['keyImages']))
      ?_string(_map(image)['type']): _map(image)['url'],
  };
  final total = _map(_map(item['price'])['totalPrice']);
  final current = _whole(total['discountPrice']);
  final currency = _string(total['currencyCode']);
  final soon =
      now != null && (_date(item['releaseDate'])?.isAfter(now) ?? false);
  final description = _string(item['description']) ?? '';
  return StoreOffer(
    store: 'Epic',
    id: id,
    title: title,
    url: _epicUrl(item),
    image: epicArt(
      images['OfferImageWide'] ??
          images['DieselStoreFrontWide'] ??
          images['Thumbnail'] ??
          images['OfferImageTall'],
      960,
    ),
    large: epicArt(
      images['OfferImageWide'] ??
          images['DieselStoreFrontWide'] ??
          images['Thumbnail'],
      1280,
    ),
    tall: epicArt(images['OfferImageTall'], 480),
    soon: soon,
    // Until it has a price, Epic says that it costs nothing.
    price: current == null || currency == null || soon && current == 0
        ? null
        : StorePrice(
            current: current,
            original: _whole(total['originalPrice']) ?? current,
            currency: currency,
            decimals: _whole(_map(total['currencyInfo'])['decimals']) ?? 2,
          ),
    description: description == title ? '' : cleanDescription(description),
    seller: _string(_map(item['seller'])['name']) ?? '',
    released: _date(item['releaseDate']),
    freeUntil: freeUntil,
    freeFrom: freeFrom,
  );
}

List<dynamic> _epicElements(String body) {
  final root = _map(_decode(body, 'Epic Games'));
  final search = _map(_map(_map(root['data'])['Catalog'])['searchStore']);
  if (search['elements'] is! List) {
    throw PlatformExceptionText('Epic Games sent an unexpected store reply.');
  }
  return _list(search['elements']);
}

List<StoreOffer> parseEpicSearch(String body, {DateTime? now}) =>
    [for (final item in _epicElements(body)) ?_epicOffer(item, now: now)];

/// Giveaways that are running now, followed by the announced ones.
List<StoreOffer> parseEpicFreeGames(String body, DateTime now) {
  final running = <StoreOffer>[];
  final upcoming = <StoreOffer>[];
  for (final item in _epicElements(body)) {
    final promotions = _map(_map(item)['promotions']);
    ({DateTime start, DateTime end})? next;
    var active = false;
    for (final group in [
      ..._list(promotions['promotionalOffers']),
      ..._list(promotions['upcomingPromotionalOffers']),
    ]) {
      for (final raw in _list(_map(group)['promotionalOffers'])) {
        final promotion = _map(raw);
        final start = _date(promotion['startDate']);
        final end = _date(promotion['endDate']);
        // Epic writes "pay 0 percent" for a giveaway.
        final pays =
            _whole(_map(promotion['discountSetting'])['discountPercentage']);
        if (start == null || end == null || pays != 0 || !end.isAfter(now)) {
          continue;
        }
        if (next == null || start.isBefore(next.start)) {
          next = (start: start, end: end);
          active = !start.isAfter(now);
        }
      }
    }
    if (next == null) continue;
    final offer = _epicOffer(
      item,
      freeUntil: active ? next.end : null,
      freeFrom: active ? null : next.start,
    );
    if (offer != null) (active ? running : upcoming).add(offer);
  }
  return [...running, ...upcoming];
}

/// Reads CheapShark's page about one game. Its amounts are US dollars.
LowestPrice? parseLowestPrice(Map<String, dynamic> game) {
  final lowest = _map(game['cheapestPriceEver']);
  final dollars = double.tryParse('${lowest['price']}');
  final time = int.tryParse('${lowest['date']}');
  if (dollars == null || dollars < 0 || time == null || time <= 0) return null;
  final cents = (dollars * 100).round();
  return (
    day: DateTime.fromMillisecondsSinceEpoch(time * 1000, isUtc: true),
    price: StorePrice(current: cents, original: cents, currency: 'USD'),
  );
}
