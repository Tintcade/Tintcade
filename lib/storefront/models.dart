part of '../storefront.dart';

/// Regions offered in the picker. Both stores price by country, not currency.
const storeCountries = {
  'AR': 'Argentina',
  'AU': 'Australia',
  'AT': 'Austria',
  'BE': 'Belgium',
  'BR': 'Brazil',
  'CA': 'Canada',
  'CN': 'China',
  'CZ': 'Czechia',
  'DK': 'Denmark',
  'FI': 'Finland',
  'FR': 'France',
  'DE': 'Germany',
  'IN': 'India',
  'IT': 'Italy',
  'JP': 'Japan',
  'KZ': 'Kazakhstan',
  'MX': 'Mexico',
  'NL': 'Netherlands',
  'NO': 'Norway',
  'PL': 'Poland',
  'PT': 'Portugal',
  'KR': 'South Korea',
  'ES': 'Spain',
  'SE': 'Sweden',
  'CH': 'Switzerland',
  'TR': 'Türkiye',
  'UA': 'Ukraine',
  'GB': 'United Kingdom',
  'US': 'United States',
};

const _euroCountries = {
  'AT', 'BE', 'BG', 'CY', 'DE', 'EE', 'ES', 'FI', 'FR', 'GR', 'HR', 'IE', 'IT', //
  'LT', 'LU', 'LV', 'MT', 'NL', 'PT', 'SI', 'SK',
};

/// How Steam writes the currencies that belong to a single region.
const _balanceCountries = {
  r'CDN$': 'CA',
  r'Mex$': 'MX',
  r'CLP$': 'CL',
  r'COL$': 'CO',
  r'NZ$': 'NZ',
  r'HK$': 'HK',
  r'NT$': 'TW',
  r'$U': 'UY',
  r'R$': 'BR',
  r'A$': 'AU',
  r'S$': 'SG',
  'S/': 'PE',
  '₹': 'IN',
  '£': 'GB',
  '₴': 'UA',
  '₸': 'KZ',
  '₩': 'KR',
  'руб': 'RU',
  'zł': 'PL',
  '₫': 'VN',
  '฿': 'TH',
  '₪': 'IL',
  'Rp': 'ID',
  'RM': 'MY',
  '₡': 'CR',
  'CHF': 'CH',
  'kr': 'NO',
  'KD': 'KW',
  'QR': 'QA',
  'SR': 'SA',
  'AED': 'AE',
};

/// The region a balance such as "₹12.34" comes from. The euro and the dollar
/// are used in many, so for those [system] decides when it fits.
String? _balanceCountry(String balance, String? system) {
  for (final MapEntry(key: symbol, value: country)
      in _balanceCountries.entries) {
    if (balance.contains(symbol)) return country;
  }
  if (balance.contains('¥')) {
    return RegExp(r'[.,]\d\d$').hasMatch(balance.trim()) ? 'CN' : 'JP';
  }
  final own = system?.trim().toUpperCase();
  final euro = _euroCountries.contains(own);
  if (balance.contains('€')) return euro ? own : 'DE';
  if (balance.contains(r'$')) {
    return euro || _balanceCountries.containsValue(own) ? 'US' : own;
  }
  return null;
}

/// The Steam Wallet's region, since Steam prices by account and not by where
/// the computer is. Without a wallet, the system's.
String resolveStoreCountry({String? wallet, String? balance, String? system}) {
  final known = wallet?.trim() ?? '';
  final account = known.isEmpty && balance != null
      ? _balanceCountry(balance, system)
      : known;
  for (final value in [account, system]) {
    final code = value?.trim().toUpperCase() ?? '';
    if (RegExp(r'^[A-Z]{2}$').hasMatch(code)) return code;
  }
  return 'US';
}

const _symbols = {
  'USD': r'$',
  'EUR': '€',
  'GBP': '£',
  'TRY': '₺',
  'JPY': '¥',
  'KRW': '₩',
  'INR': '₹',
  'UAH': '₴',
  'KZT': '₸',
  'BRL': r'R$',
  'CAD': r'CA$',
  'AUD': r'A$',
};
const _wholeCurrencies = {'JPY', 'KRW', 'IDR', 'VND', 'CLP', 'COP'};

class StorePrice {
  const StorePrice({
    required this.current,
    required this.original,
    required this.currency,
    this.decimals = 2,
    this.text,
    this.originalText,
  });

  /// Amounts in units of 10^-[decimals].
  final int current;
  final int original;
  final String currency;
  final int decimals;

  /// How the store writes it, for replies that do not name the currency.
  final String? text;
  final String? originalText;

  bool get free => current == 0;
  bool get onSale => original > current;
  int get percentOff =>
      onSale ? ((original - current) * 100 / original).round() : 0;
  double get amount => _major(current);

  String get label => free ? 'Free' : text ?? _format(current);
  String get originalLabel => originalText ?? _format(original);

  double _major(int value) {
    var result = value.toDouble();
    for (var i = 0; i < decimals; i++) {
      result /= 10;
    }
    return result;
  }

  String _format(int value) {
    final fixed = _major(value)
        .toStringAsFixed(_wholeCurrencies.contains(currency) ? 0 : 2);
    final parts = fixed.split('.');
    parts[0] = parts[0].replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'),
      (match) => '${match[1]},',
    );
    final number = parts.join('.');
    final symbol = _symbols[currency];
    return symbol == null ? '$number $currency' : '$symbol$number';
  }
}

/// The least a game ever cost, and when.
typedef LowestPrice = ({DateTime day, StorePrice price});

/// A game as one store sells it.
class StoreOffer {
  const StoreOffer({
    required this.store,
    required this.id,
    required this.title,
    required this.url,
    this.image,
    this.fallbackImage,
    this.price,
    this.description = '',
    this.seller = '',
    this.released,
    this.freeUntil,
    this.freeFrom,
    this.large,
    this.tall,
    this.soon = false,
  });

  final String store;

  /// The app id on Steam, the offer id on Epic.
  final String id;
  final String title;
  final String url;
  final String? image;
  final String? fallbackImage;

  /// Null when the store has no price for this region.
  final StorePrice? price;
  final String description;
  final String seller;
  final DateTime? released;
  final DateTime? freeUntil;
  final DateTime? freeFrom;

  /// For where it is shown big, and upright like the cover of a box.
  final String? large;
  final String? tall;

  /// Whether it is not out yet, and has no price to show.
  final bool soon;

  String get key => '$store:$id';
  int? get steamAppId => store == 'Steam' ? int.tryParse(id) : null;
}

/// What is shown of a game on Steam's front page before it is opened.
class StorePreview {
  const StorePreview({
    this.offer,
    this.info = const SteamStoreInfo(),
    this.description = '',
    this.screenshots = const [],
  });

  /// Steam knows prices better here than in its lists.
  final StoreOffer? offer;
  final SteamStoreInfo info;
  final String description;
  final List<String> screenshots;
}

/// A video on a store page. [stream] lists the pieces of all of it, [video] is
/// a few silent seconds.
typedef StoreTrailer = ({
  String name,
  String still,
  String video,
  String? stream,
});

/// What Steam's store page shows of a game.
class SteamShowcase {
  const SteamShowcase({
    this.description = '',
    this.developers = const [],
    this.publishers = const [],
    this.released,
    this.trailers = const [],
    this.screenshots = const [],
    this.about = const [],
  });

  final String description;
  final List<String> developers;
  final List<String> publishers;
  final DateTime? released;
  final List<StoreTrailer> trailers;

  /// Small ones. [largeScreenshot] is the same one in full.
  final List<String> screenshots;
  final List<OverlayBlock> about;

  bool get isEmpty =>
      trailers.isEmpty && screenshots.isEmpty && about.isEmpty;
}

class StoreGameDetails {
  const StoreGameDetails({
    required this.offer,
    this.genres = const [],
    this.developers = const [],
    this.publishers = const [],
    this.releaseDate = '',
    this.soon = false,
    this.metacritic,
    this.features = const [],
    this.languages = const [],
    this.addons = const [],
    this.achievements = 0,
    this.website = '',
  });

  final StoreOffer offer;
  final List<String> genres;
  final List<String> developers;
  final List<String> publishers;
  final String releaseDate;

  /// Whether it is still to come.
  final bool soon;
  final int? metacritic;

  /// Steam's numbers and names of what the game can do.
  final List<StoreTag> features;

  /// With whether it is spoken as well.
  final List<(String, bool)> languages;

  /// The app ids of what can be bought for the game.
  final List<int> addons;
  final int achievements;
  final String website;
}

/// The lists on the front page of a store.
enum StoreList {
  featured('Featured & recommended'),
  specials('Special offers'),
  releases('New & trending'),
  sellers('Top sellers'),
  upcoming('Popular upcoming'),
  free('Free games'),
  freeToPlay('Free to play');

  const StoreList(this.title);

  final String title;
}

class StoreSection {
  const StoreSection(this.list, this.store, this.offers);

  final StoreList list;
  final String store;
  final List<StoreOffer> offers;
}

/// What loaded, and what went wrong with the rest.
class StoreResults<T> {
  const StoreResults(this.items, this.errors);

  final List<T> items;
  final List<String> errors;
}

/// The cheapest offer, or null when prices cannot be compared.
StoreOffer? cheapestOffer(Iterable<StoreOffer> offers) {
  final priced = offers.where((offer) => offer.price != null).toList();
  if (priced.length < 2) return null;
  final currencies = {
    for (final offer in priced)
      if (!offer.price!.free) offer.price!.currency,
  };
  if (currencies.length > 1) return null;
  priced.sort((a, b) => a.price!.amount.compareTo(b.price!.amount));
  return priced[0].price!.amount == priced[1].price!.amount ? null : priced[0];
}
