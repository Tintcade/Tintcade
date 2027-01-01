import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueNotifier;

import 'notifications.dart';
import 'pages/wish_button.dart' show wishlist;
import 'paths.dart';
import 'storefront.dart';

/// Tells when a game on the wishlist gets cheaper. It asks a few times a day
/// and keeps nothing in memory between.
class WishSales {
  WishSales({
    Future<List<int>> Function()? wishes,
    Storefront Function()? store,
    this._file = wishSalesFile,
    this._notify,
  })  : _wishes = wishes ?? wishlist.load,
        _store = store ?? Storefront.new;

  final Future<List<int>> Function() _wishes;
  final Storefront Function() _store;
  final File Function() _file;
  final void Function(String title, String body)? _notify;

  static const _soon = Duration(seconds: 45);
  static const _again = Duration(hours: 6);

  Timer? _timer;
  bool _busy = false;
  String _country = '';

  /// What is cheaper now, the most first. Empty until it was looked at.
  final onSale = ValueNotifier<List<StoreOffer>>(const []);
  bool _looked = false;

  /// Finds out what is on sale, without telling anyone.
  Future<void> look(String country) async {
    if (_looked) return;
    _looked = true;
    try {
      final games = await _wishes();
      if (games.isEmpty) return;
      _show(await _store().steamOffers(games, country));
    } catch (_) {
      _looked = false;
    }
  }

  void _show(List<StoreOffer> offers) {
    _looked = true;
    onSale.value = [
      for (final offer in offers)
        if (offer.price?.onSale ?? false) offer,
    ]..sort((a, b) => b.price!.percentOff.compareTo(a.price!.percentOff));
  }

  /// With no [country] it stops.
  void follow(String? country) {
    if (country == null || country.isEmpty) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _country = country;
    _timer ??= Timer(_soon, () {
      _timer = Timer.periodic(_again, (_) => unawaited(check()));
      unawaited(check());
    });
  }

  void _tell(String title, String body, [String url = '']) => _notify == null
      ? notifications.notify(
          title: title,
          body: body,
          icon: 'sell',
          target: (page: 'Stores', id: url),
        )
      : _notify(title, body);

  Future<void> check() async {
    if (_busy) return;
    _busy = true;
    try {
      await _check(_country);
    } catch (_) {
      // Asked again later.
    } finally {
      _busy = false;
    }
  }

  Future<void> _check(String country) async {
    var known = <String, dynamic>{};
    try {
      final raw = jsonDecode(await _file().readAsString());
      if (raw is Map) known = Map<String, dynamic>.from(raw);
    } on IOException {
      // The first time.
    } on FormatException {
      // It is written anew.
    }
    List<int> games;
    try {
      games = await _wishes();
    } catch (_) {
      // Steam is closed: those from the last time.
      games = [
        for (final id in known['games'] as List? ?? const [])
          if (id is int) id,
      ];
    }
    if (games.isEmpty) return;
    // Prices of another country are no news.
    final told = known['country'] == country && known['sales'] is Map
        ? Map<String, dynamic>.from(known['sales'] as Map)
        : const <String, dynamic>{};
    final offers = await _store().steamOffers(games, country);
    _show(offers);
    final sales = <String, int>{};
    final fresh = <StoreOffer>[];
    for (final offer in offers) {
      final price = offer.price;
      if (price == null || !price.onSale) continue;
      sales[offer.id] = price.current;
      final before = told[offer.id];
      if (before is! int || price.current < before) fresh.add(offer);
    }
    final file = _file();
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode({'country': country, 'games': games, 'sales': sales}),
    );
    if (fresh.isEmpty) return;
    String line(StoreOffer offer) =>
        '${offer.title}: ${offer.price!.label} (-${offer.price!.percentOff}%)';
    if (fresh.length == 1) {
      _tell('On sale from your wishlist', line(fresh.single),
          fresh.single.url);
      return;
    }
    fresh.sort((a, b) => b.price!.percentOff.compareTo(a.price!.percentOff));
    _tell(
      '${fresh.length} games on your wishlist are on sale',
      [
        for (final offer in fresh.take(3)) line(offer),
        if (fresh.length > 3) 'and ${fresh.length - 3} more',
      ].join('\n'),
    );
  }
}

final wishSales = WishSales();
