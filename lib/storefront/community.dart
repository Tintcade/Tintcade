part of '../storefront.dart';

typedef StoreTag = ({int id, String name});

/// One way to buy a game: alone or as a larger edition.
class StorePackage {
  const StorePackage({
    required this.id,
    required this.name,
    this.price,
    this.until,
    this.giftable = false,
  });

  final int id;
  final String name;
  final StorePrice? price;

  /// When the discount ends.
  final DateTime? until;
  final bool giftable;
}

/// What Steam's store knows about a game besides its description and price.
class SteamStoreInfo {
  const SteamStoreInfo({
    this.tags = const [],
    this.rating = '',
    this.positive = 0,
    this.reviews = 0,
    this.giftPackage,
    this.packages = const [],
    this.playtest,
    this.demos = const [],
    this.demoOf,
    this.bundles = const [],
  });

  /// The strongest first.
  final List<StoreTag> tags;

  /// Steam's words for the reviews, empty without enough of them.
  final String rating;

  /// Percent of the reviews.
  final int positive;
  final int reviews;

  /// What to put in the cart to give the game to a friend.
  final int? giftPackage;

  /// The cheapest edition comes first on Steam.
  final List<StorePackage> packages;

  /// The app of its playtest, when there is one.
  final int? playtest;

  /// The apps of its demos.
  final List<int> demos;

  /// The game this is a demo of.
  final int? demoOf;

  /// The bundles that have it in them.
  final List<StoreBundle> bundles;
}

/// Several games that are sold together. Steam has two kinds: those that take
/// off what the user has, and packages, which always cost the same.
class StoreBundle {
  const StoreBundle({
    required this.id,
    required this.name,
    this.package = false,
    this.image,
    this.price,
    this.until,
    this.description = '',
    this.games = const [],
    this.percent = 0,
  });

  final int id;
  final String name;

  /// Whether it is a package, which can be put into the cart.
  final bool package;
  final String? image;
  final StorePrice? price;

  /// When the discount ends.
  final DateTime? until;
  final String description;
  final List<StoreOffer> games;

  /// What buying all of it together takes off.
  final int percent;

  String get url => 'https://store.steampowered.com/'
      '${package ? 'sub' : 'bundle'}/$id/';
}

DateTime? _discountEnd(Map<String, dynamic> option) => switch (_whole(_map(
        _list(option['active_discounts']).firstOrNull)['discount_end_date'])) {
      final end? when end > 0 =>
        DateTime.fromMillisecondsSinceEpoch(end * 1000),
      _ => null,
    };

StoreBundle? _steamBundle(dynamic raw, {required bool package}) {
  final item = _map(raw);
  final id = _whole(item['id']);
  final name = _string(item['name']);
  if (id == null || name == null || item['success'] != 1) return null;
  final option = _map(item['best_purchase_option']);
  final assets = _map(item['assets']);
  final file = _string(assets['main_capsule']) ?? _string(assets['header']);
  final format = _string(assets['asset_url_format']);
  return StoreBundle(
    id: id,
    name: name,
    package: package,
    image: format == null || file == null
        ? null
        : '$_steamAssets${format.replaceFirst(r'${FILENAME}', file)}',
    price: _optionPrice(option),
    until: _discountEnd(option),
    percent: _whole(option['bundle_discount_pct']) ?? 0,
    description: cleanDescription(
      (_string(_map(item['basic_info'])['short_description']) ?? '')
          .replaceAll(RegExp(r'\[/?[a-z]+[^\]]*\]'), ''),
    ),
    games: [
      for (final game in _list(_map(item['included_items'])['included_apps']))
        ?_steamItem(game),
    ],
  );
}

class StoreReview {
  const StoreReview({
    this.id = '',
    this.author = '',
    required this.text,
    required this.recommended,
    required this.hours,
    required this.written,
    required this.helpful,
  });

  /// Steam's number for it, and the Steam id of who wrote it.
  final String id;
  final String author;
  final String text;
  final bool recommended;

  /// Played when it was written.
  final double hours;
  final DateTime written;
  final int helpful;
}

/// The names Steam uses for the languages of the system.
const _steamLanguages = {
  'bg': 'bulgarian', 'cs': 'czech', 'da': 'danish', 'de': 'german', //
  'el': 'greek', 'es': 'spanish', 'fi': 'finnish', 'fr': 'french',
  'hu': 'hungarian', 'id': 'indonesian', 'it': 'italian', 'ja': 'japanese',
  'ko': 'koreana', 'nl': 'dutch', 'no': 'norwegian', 'pl': 'polish',
  'pt': 'brazilian', 'ro': 'romanian', 'ru': 'russian', 'sv': 'swedish',
  'th': 'thai', 'tr': 'turkish', 'uk': 'ukrainian', 'vi': 'vietnamese',
  'zh': 'schinese',
};

/// The user's language as well as English, which most reviews are in.
List<String> reviewLanguages(String system) =>
    [?_steamLanguages[system], 'english'];

/// EStoreAppType
const _demoType = 1;

SteamStoreInfo? _steamInfo(dynamic raw, Map<int, String> names) {
  final item = _map(raw);
  if (item['success'] != 1) return null;
  final summary = _map(_map(item['reviews'])['summary_filtered']);
  final option = _map(item['best_purchase_option']);
  return SteamStoreInfo(
    playtest: _whole(_map(_list(_map(item['related_items'])['playtests'])
        .firstOrNull)['appid']),
    demos: [
      for (final id in _list(_map(item['related_items'])['demo_appid']))
        ?_whole(id),
    ],
    demoOf: item['type'] == _demoType
        ? _whole(_map(item['related_items'])['parent_appid'])
        : null,
    bundles: [
      for (final entry in _list(item['purchase_options']).map(_map))
        if ((_whole(entry['bundleid']), _string(entry['purchase_option_name']))
            case (final id?, final name?))
          StoreBundle(
            id: id,
            name: name,
            price: _optionPrice(entry),
            until: _discountEnd(entry),
            percent: _whole(entry['bundle_discount_pct']) ?? 0,
          ),
    ],
    tags: [
      for (final id in _list(item['tagids']).map(_whole).nonNulls)
        if (names[id] case final name? when name.isNotEmpty)
          (id: id, name: name),
    ],
    rating: _string(summary['review_score_label']) ?? '',
    positive: _whole(summary['percent_positive']) ?? 0,
    reviews: _whole(summary['review_count']) ?? 0,
    giftPackage: option['user_can_purchase_as_gift'] == true
        ? _whole(option['packageid'])
        : null,
    packages: [
      for (final entry in _list(item['purchase_options']).map(_map))
        if ((_whole(entry['packageid']), _string(entry['purchase_option_name']))
            case (final id?, final name?))
          StorePackage(
            id: id,
            name: name,
            price: _optionPrice(entry),
            until: _discountEnd(entry),
            giftable: entry['user_can_purchase_as_gift'] == true,
          ),
    ],
  );
}

StorePrice? _optionPrice(Map<String, dynamic> option) {
  int? cents(String key) => int.tryParse('${option[key]}');
  final current = cents('final_price_in_cents');
  return current == null
      ? null
      : StorePrice(
          current: current,
          original: cents('original_price_in_cents') ?? current,
          currency: '',
          text: _string(option['formatted_final_price']),
          originalText: _string(option['formatted_original_price']),
        );
}

const _steamAssets =
    'https://shared.fastly.steamstatic.com/store_item_assets/';

StorePreview _steamPreview(Map<String, dynamic> item, Map<int, String> names) =>
    StorePreview(
      offer: _steamItem(item),
      info: _steamInfo(item, names) ?? const SteamStoreInfo(),
      description: cleanDescription(
        _string(_map(item['basic_info'])['short_description']) ?? '',
      ),
      screenshots: [
        for (final shot
            in _list(_map(item['screenshots'])['all_ages_screenshots']).take(4))
          if (_string(_map(shot)['filename']) case final name?)
            _smallScreenshot(name),
      ],
    );

StoreOffer? _steamItem(dynamic raw) {
  final item = _map(raw);
  final id = _whole(item['appid']);
  final title = _string(item['name']);
  if (id == null || title == null || item['success'] != 1) return null;
  final option = _map(item['best_purchase_option']);
  final assets = _map(item['assets']);
  final format = _string(assets['asset_url_format']);
  final header = _string(assets['header']);
  String? asset(String? name) => format == null || name == null
      ? null
      : '$_steamAssets${format.replaceFirst(r'${FILENAME}', name)}';
  return StoreOffer(
    store: 'Steam',
    id: '$id',
    title: title,
    url: steamStoreUrl(id),
    image: asset(header) ?? wideUrl(id),
    fallbackImage: wideUrl(id),
    large: asset(_string(assets['main_capsule'])),
    soon: item['is_coming_soon'] == true,
    price: item['is_free'] == true
        ? const StorePrice(current: 0, original: 0, currency: '')
        : _optionPrice(option),
  );
}

StoreReview? _steamReview(dynamic raw) {
  final review = _map(raw);
  final text = (_string(review['review']) ?? '')
      // [b], [/list], [url=…]
      .replaceAll(RegExp(r'\[/?[a-z0-9*]+(=[^\]]*)?\]', caseSensitive: false), '')
      .trim();
  if (text.isEmpty) return null;
  return StoreReview(
    id: '${review['recommendationid'] ?? ''}',
    author: '${_map(review['author'])['steamid'] ?? ''}',
    text: text,
    recommended: review['voted_up'] == true,
    hours: (_whole(_map(review['author'])['playtime_at_review']) ?? 0) / 60,
    written: DateTime.fromMillisecondsSinceEpoch(
      (_whole(review['timestamp_created']) ?? 0) * 1000,
    ),
    helpful: _whole(review['votes_up']) ?? 0,
  );
}

/// The size Steam makes for its own lists.
String _smallScreenshot(String name) =>
    '$_steamAssets${name.replaceFirst('.jpg', '.600x338.jpg')}';

String largeScreenshot(String small) =>
    small.replaceFirst('.600x338.jpg', '.1920x1080.jpg');

String largeStill(String small) =>
    small.replaceFirst('movie_600x337.jpg', 'movie_full.jpg');

const _steamTrailers =
    'https://video.fastly.steamstatic.com/store_trailers/';

SteamShowcase? _steamShowcase(Map<String, dynamic> item) {
  final appid = _whole(item['appid']);
  if (appid == null || item['success'] != 1) return null;
  final info = _map(item['basic_info']);
  List<String> names(String key) =>
      [for (final entry in _list(info[key])) ?_string(_map(entry)['name'])];
  final released = _whole(_map(item['release'])['steam_release_date']) ?? 0;
  return SteamShowcase(
    description: cleanDescription(_string(info['short_description']) ?? ''),
    developers: names('developers'),
    publishers: names('publishers'),
    released: released <= 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(released * 1000, isUtc: true),
    trailers: [
      for (final trailer
          in _list(_map(item['trailers'])['highlights']).map(_map))
        if ((
              _string(trailer['screenshot_medium']),
              _list(trailer['microtrailer'])
                  .map((file) => _string(_map(file)['filename']))
                  .nonNulls
                  .where((name) => name.endsWith('.webm'))
                  .firstOrNull,
            )
            case (final still?, final video?))
          (
            name: _string(trailer['trailer_name']) ?? '',
            still: '${_steamAssets}steam/apps/$still',
            video: '$_steamTrailers$video',
            stream: switch (_list(trailer['adaptive_trailers'])
                .map(_map)
                .where((entry) => entry['encoding'] == 'hls_h264')
                .map((entry) => _string(entry['cdn_path']))
                .firstOrNull) {
              final path? => '$_steamTrailers$path',
              null => null,
            },
          ),
    ],
    screenshots: [
      for (final shot
          in _list(_map(item['screenshots'])['all_ages_screenshots']))
        if (_string(_map(shot)['filename']) case final name?)
          _smallScreenshot(name),
    ],
    about: storeText(_string(item['full_description_bbcode']) ?? '', appid),
  );
}

final _bbPicture = RegExp(
  r'\[img(?:\s[^\]]*?src="([^"]*)"[^\]]*)?\]([^\[]*)\[/img\]',
  caseSensitive: false,
);
final _bbHeading = RegExp(r'\[h\d\]\s*', caseSensitive: false);
final _bbPoint = RegExp(r'\[\*\]\s*(?:\[p\]\s*)?', caseSensitive: false);
final _bbBreak = RegExp(
  r'\[/?(?:p|h\d|list|olist|ul|ol|li|hr|quote|table|tr|\*)(?:[=\s][^\]]*)?\]',
  caseSensitive: false,
);
final _bbTag = RegExp(r'\[/?[a-z][a-z0-9]*(?:[=\s][^\]]*)?\]', caseSensitive: false);

/// The text of a store page, which Steam writes in its own markup.
List<OverlayBlock> storeText(String text, int appid) {
  const picture = '\u0001', heading = '\u0002', point = '\u0003';
  final lines = text
      .replaceAllMapped(_bbPicture, (match) {
        final source = (match[1] ?? match[2] ?? '').trim();
        return '\n$picture$source\n';
      })
      .replaceAll(_bbHeading, '\n$heading')
      .replaceAll(_bbPoint, '\n$point')
      .replaceAll(_bbBreak, '\n')
      .replaceAll(_bbTag, '')
      .split('\n');
  return [
    for (final line in lines.map((line) => line.trim()))
      if (line.startsWith(picture))
        ?_storePicture(line.substring(1), appid)
      else if (cleanDescription(line.replaceAll(RegExp('[$heading$point]'), ''))
          case final words when words.isNotEmpty)
        OverlayBlock(
          line.startsWith(heading)
              ? 'h'
              : line.startsWith(point)
                  ? 'li'
                  : 'p',
          words,
        ),
  ];
}

OverlayBlock? _storePicture(String source, int appid) {
  final url = source.replaceFirst(
    '{STEAM_APP_IMAGE}',
    '${_steamAssets}steam/apps/$appid',
  );
  final uri = Uri.tryParse(url);
  // Nothing here can unpack an AVIF.
  if (uri == null || uri.scheme != 'https' || uri.path.endsWith('.avif')) {
    return null;
  }
  return OverlayBlock('img', url);
}
