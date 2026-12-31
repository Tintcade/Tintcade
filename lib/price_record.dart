import 'dart:convert';
import 'dart:io';

import 'paths.dart';
import 'storefront.dart';

typedef SeenPrice = ({DateTime day, StorePrice price});

final priceRecord = PriceRecord();

/// The prices Tintcade came across, since no store tells what a price was
/// before. Only changes are kept, in one small file.
class PriceRecord {
  PriceRecord({this._now = DateTime.now});

  static const maxGames = 600;
  static const maxChanges = 12;

  final DateTime Function() _now;

  /// Day and amount of each change, the oldest first. Games come in the order
  /// they were last seen in.
  Map<String, List<(int, int)>>? _seen;
  Future<void> _work = Future.value();

  static File file() => File('${configDir().path}/prices.json');

  static String? _key(StoreOffer offer) {
    final currency = offer.price?.currency ?? '';
    return currency.isEmpty ? null : '${offer.key}:$currency';
  }

  Future<Map<String, List<(int, int)>>> _load() async {
    final known = _seen;
    if (known != null) return known;
    final read = <String, List<(int, int)>>{};
    try {
      final raw = jsonDecode(await file().readAsString());
      for (final MapEntry(:key, :value) in (raw as Map).entries) {
        read['$key'] = [
          for (final [int day, int amount] in value as List) (day, amount),
        ];
      }
    } catch (_) {
      // None yet, or it cannot be read and starts again.
    }
    return _seen = read;
  }

  /// Notes the prices of [offers].
  Future<void> add(Iterable<StoreOffer> offers) => _work = _work.then((_) async {
        final seen = await _load();
        final now = _now();
        final today = DateTime.utc(now.year, now.month, now.day)
                .millisecondsSinceEpoch ~/
            86400000;
        var changed = false;
        for (final offer in offers) {
          final key = _key(offer);
          if (key == null) continue;
          final amount = offer.price!.current;
          final changes = seen.remove(key) ?? [];
          seen[key] = changes;
          if (changes.lastOrNull?.$2 == amount) continue;
          changes.add((today, amount));
          if (changes.length > maxChanges) {
            final low = _lowest(changes);
            changes.removeAt(changes.first == low ? 1 : 0);
          }
          changed = true;
        }
        if (!changed) return;
        while (seen.length > maxGames) {
          seen.remove(seen.keys.first);
        }
        try {
          await file().parent.create(recursive: true);
          await file().writeAsString(jsonEncode({
            for (final MapEntry(:key, :value) in seen.entries)
              key: [
                for (final (day, amount) in value) [day, amount],
              ],
          }));
        } on FileSystemException {
          // It is still known until Tintcade closes.
        }
      });

  static (int, int) _lowest(List<(int, int)> changes) =>
      changes.reduce((a, b) => b.$2 < a.$2 ? b : a);

  /// Every price seen for [offer] in its currency, the oldest first.
  Future<List<SeenPrice>> of(StoreOffer offer) async {
    await _work;
    final price = offer.price;
    final changes = (await _load())[_key(offer)];
    if (price == null || changes == null) return const [];
    return [
      for (final (day, amount) in changes)
        (
          day: DateTime(1970, 1, 1 + day),
          price: StorePrice(
            current: amount,
            original: amount,
            currency: price.currency,
            decimals: price.decimals,
          ),
        ),
    ];
  }
}

SeenPrice? lowestSeen(List<SeenPrice> prices) => prices.isEmpty
    ? null
    : prices.reduce((a, b) => b.price.current < a.price.current ? b : a);
