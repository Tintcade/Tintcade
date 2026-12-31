part of '../steam.dart';

/// What an item costs on the Community Market, as Steam writes it.
typedef MarketPrice = ({String lowest, String median, String sold});

/// The number Steam has for the money of a country. Everyone else pays in
/// dollars.
int marketCurrency(String country) => switch (country.toUpperCase()) {
      'GB' => 2,
      'AT' || 'BE' || 'BG' || 'CY' || 'DE' || 'EE' || 'ES' || 'FI' || 'FR' ||
      'GR' || 'HR' || 'IE' || 'IT' || 'LT' || 'LU' || 'LV' || 'MT' || 'NL' ||
      'PT' || 'SI' || 'SK' =>
        3,
      'CH' => 4,
      'RU' => 5,
      'PL' => 6,
      'BR' => 7,
      'JP' => 8,
      'NO' => 9,
      'ID' => 10,
      'MY' => 11,
      'PH' => 12,
      'SG' => 13,
      'TH' => 14,
      'VN' => 15,
      'KR' => 16,
      'UA' => 18,
      'MX' => 19,
      'CA' => 20,
      'AU' => 21,
      'NZ' => 22,
      'CN' => 23,
      'IN' => 24,
      'CL' => 25,
      'PE' => 26,
      'CO' => 27,
      'ZA' => 28,
      'HK' => 29,
      'TW' => 30,
      'SA' => 31,
      'AE' => 32,
      'IL' => 35,
      'KZ' => 37,
      'KW' => 38,
      'QA' => 39,
      'CR' => 40,
      'UY' => 41,
      _ => 1,
    };

/// The page of an item on the market.
String marketUrl(int appid, String item) =>
    'https://steamcommunity.com/market/listings/$appid/'
    '${Uri.encodeComponent(item)}';

/// The game and the name of the item [url] is about, or null.
({int appid, String item})? marketItem(String url) {
  final path = Uri.tryParse(url)?.pathSegments ?? const [];
  if (path.length < 4 || path[0] != 'market' || path[1] != 'listings') {
    return null;
  }
  final appid = int.tryParse(path[2]);
  return appid == null || path[3].isEmpty
      ? null
      : (appid: appid, item: path[3]);
}

MarketPrice? parseMarketPrice(String body) {
  final Map<String, dynamic> raw;
  try {
    raw = _asMap(jsonDecode(body));
  } on FormatException {
    return null;
  }
  final lowest = _nonEmpty(raw['lowest_price']) ?? '';
  final median = _nonEmpty(raw['median_price']) ?? '';
  if (raw['success'] != true || lowest.isEmpty && median.isEmpty) return null;
  return (lowest: lowest, median: median, sold: _nonEmpty(raw['volume']) ?? '');
}

String _marketPriceUrl(int appid, String item, String country) =>
    Uri.https('steamcommunity.com', '/market/priceoverview/', {
      'appid': '$appid',
      'currency': '${marketCurrency(country)}',
      'market_hash_name': item,
    }).toString();

/// Asks the market for prices, one after the other. Steam only answers about
/// twenty a minute.
class MarketPrices {
  MarketPrices({
    this._get = _httpGetWithStatus,
    this._pause = const Duration(milliseconds: 3200),
    this._refused = const Duration(minutes: 1),
  });

  final Future<(int, String)> Function(String url) _get;
  final Duration _pause;
  final Duration _refused;

  /// So many come at once before it has to wait.
  static const _atOnce = 10;
  static const _most = 400;

  final _known = <String, MarketPrice?>{};
  final _waiting = <String, List<Completer<MarketPrice?>>>{};
  bool _busy = false;
  int _left = _atOnce;

  /// The price of what [url] shows. [stop] ends the wait of one that is no
  /// longer looked at.
  ({Future<MarketPrice?> price, void Function() stop}) ask(
    String url,
    String country,
  ) {
    final item = marketItem(url);
    if (item == null) return (price: Future.value(), stop: () {});
    final key = _marketPriceUrl(item.appid, item.item, country);
    if (_known.containsKey(key)) {
      return (price: Future.value(_known[key]), stop: () {});
    }
    final answer = Completer<MarketPrice?>();
    (_waiting[key] ??= []).add(answer);
    if (!_busy) unawaited(_work());
    return (
      price: answer.future,
      stop: () {
        if (answer.isCompleted) return;
        _waiting[key]?.remove(answer);
        if (_waiting[key]?.isEmpty ?? false) _waiting.remove(key);
        answer.complete(null);
      },
    );
  }

  Future<void> _work() async {
    _busy = true;
    while (_waiting.isNotEmpty) {
      final key = _waiting.keys.first;
      MarketPrice? price;
      var refused = false;
      try {
        final (status, body) = await _get(key);
        refused = status == 429;
        price = status == 200 ? parseMarketPrice(body) : null;
      } catch (_) {
        // It has none, then.
      }
      if (refused) {
        _left = 0;
        await Future<void>.delayed(_refused);
        continue;
      }
      if (_known.length >= _most) _known.remove(_known.keys.first);
      _known[key] = price;
      for (final answer in _waiting.remove(key) ?? const []) {
        if (!answer.isCompleted) answer.complete(price);
      }
      if (_left > 0) {
        _left--;
      } else {
        await Future<void>.delayed(_pause);
      }
    }
    _busy = false;
  }
}

final marketPrices = MarketPrices();

OverlayPage _marketPage(String url, String item, String body) {
  final price = parseMarketPrice(body);
  return OverlayPage(
    title: item,
    url: url,
    author: 'Community Market',
    blocks: [
      if (price == null)
        const OverlayBlock('p', 'Nobody sells this at the moment.')
      else ...[
        if (price.lowest.isNotEmpty)
          OverlayBlock('row', price.lowest, detail: 'Lowest price now'),
        if (price.median.isNotEmpty)
          OverlayBlock('row', price.median, detail: 'Usual price today'),
        if (price.sold.isNotEmpty)
          OverlayBlock('row', price.sold, detail: 'Sold in the last 24 hours'),
      ],
    ],
  );
}
