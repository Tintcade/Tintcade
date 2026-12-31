part of '../storefront.dart';

/// A game that comes out on [day], or did a moment ago.
typedef CalendarGame = ({
  FoundGame game,
  DateTime day,
  bool wished,

  /// What about it the user likes.
  List<String> why,
});

extension StoreCalendar on Storefront {
  static const _most = 48;
  static const _recent = Duration(days: 14);
  static const _ahead = Duration(days: 365);

  /// New and upcoming games by day: those on the wishlist, and the popular
  /// ones that fit what the user [likes], which are tags with a weight.
  Future<List<CalendarGame>> calendar(
    Map<int, double> likes,
    Set<int> wished,
    String country, {
    DateTime? now,
  }) async {
    final today = now ?? DateTime.now();
    const soon = StoreQuery(chart: StoreChart.upcoming);
    const fresh = StoreQuery(chart: StoreChart.releases);
    final (pages, names) = await (
      Future.wait([
        browse(soon, country),
        browse(soon, country, start: 50),
        browse(fresh, country),
      ]),
      steamTags(),
    ).wait;
    final appids = {
      ...wished.take(200),
      for (final page in pages)
        for (final game in page.games) ?game.offer.steamAppId,
    }.toList();
    final answers = await Future.wait([
      for (var start = 0; start < appids.length; start += 50)
        _steamApi('IStoreBrowseService/GetItems', {
          'ids': [
            for (final appid in appids.skip(start).take(50)) {'appid': appid},
          ],
          'context': {'language': 'english', 'country_code': country},
          'data_request': {
            'include_assets': true,
            'include_reviews': true,
            'include_release': true,
            'include_platforms': true,
            'include_tag_count': 12,
          },
        }),
    ]);
    final found = <(double, CalendarGame)>[];
    for (final answer in answers) {
      for (final item in _list(answer['store_items']).map(_map)) {
        final game = _foundItem(item);
        final day = game?.releasedAt;
        final release = _map(item['release']);
        if (game == null ||
            day == null ||
            day.isBefore(today.subtract(_recent)) ||
            day.isAfter(today.add(_ahead)) ||
            // Only a month or a year is known.
            release['is_coming_soon'] == true &&
                release['coming_soon_display'] != 'date_full') {
          continue;
        }
        final liked = [
          for (final tag in _list(item['tagids']).map(_whole).nonNulls)
            if (likes[tag] case final weight?) (weight, tag),
        ]..sort((a, b) => b.$1.compareTo(a.$1));
        final mine = wished.contains(game.offer.steamAppId);
        if (!mine && liked.isEmpty && likes.isNotEmpty) continue;
        found.add((
          liked.fold(mine ? 100 : 0, (sum, like) => sum + like.$1),
          (
            game: game,
            day: day,
            wished: mine,
            why: [for (final (_, tag) in liked.take(2)) ?names[tag]],
          ),
        ));
      }
    }
    found.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final (_, game) in found.take(_most)) game]
      ..sort((a, b) => a.day.compareTo(b.day));
  }
}
