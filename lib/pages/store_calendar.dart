import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../storefront.dart';
import '../tokens.dart';
import 'dialogs/steam_loader.dart';
import 'store_offer_card.dart';

/// New and upcoming games for the user, day by day.
class StoreCalendarView extends StatelessWidget {
  const StoreCalendarView({
    super.key,
    required this.load,
    required this.owned,
    required this.onOpen,
  });

  final Future<List<CalendarGame>> Function() load;
  final bool Function(StoreOffer offer) owned;
  final ValueChanged<StoreOffer> onOpen;

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  static DateTime _date(DateTime time) {
    final local = time.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  static String _name(DateTime day, DateTime today) => day == today
      ? 'Today'
      : day == DateTime(today.year, today.month, today.day + 1)
          ? 'Tomorrow'
          : '${_days[day.weekday - 1]}, ${storeDate(day)}'
              '${day.year == today.year ? '' : ', ${day.year}'}';

  Widget _title(String text, double size) => Padding(
        padding: EdgeInsets.only(top: size, bottom: 10),
        child: CssText(
          text,
          style: gs(size, weight: 600, lineHeight: 1.3, color: C.onSurface),
        ),
      );

  Widget _day(double width, List<CalendarGame> games) {
    final columns = (width / 260).floor().clamp(2, 5);
    final each = (width - (columns - 1) * 12) / columns;
    return Wrap(
      spacing: 12,
      runSpacing: 14,
      children: [
        for (final entry in games)
          SizedBox(
            width: each,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                StoreOfferCard(
                  offer: entry.game.offer,
                  owned: owned(entry.game.offer),
                  onTap: () => onOpen(entry.game.offer),
                ),
                if (entry.wished || entry.why.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: CssText(
                      entry.wished
                          ? 'On your wishlist'
                          : 'You like ${entry.why.join(' and ')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(12, lineHeight: 1.4, color: C.primary),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => CssBox(
        'store-calendar',
        child: SteamLoader(
          load: load,
          builder: (context, games, _) {
            if (games.isEmpty) {
              return const SteamHint('Nothing for you comes out soon.');
            }
            final today = _date(DateTime.now());
            final days = <DateTime, List<CalendarGame>>{};
            for (final game in games) {
              (days[_date(game.day)] ??= []).add(game);
            }
            final past = [
              for (final day in days.keys)
                if (day.isBefore(today)) day,
            ];
            return LayoutBuilder(
              builder: (context, box) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CssText(
                    'Your calendar',
                    style: gs(28, weight: 600, color: C.onSurface),
                  ),
                  for (final MapEntry(key: day, value: games) in days.entries)
                    if (!day.isBefore(today)) ...[
                      _title(_name(day, today), 18),
                      _day(box.maxWidth, games),
                    ],
                  if (past.isNotEmpty) ...[
                    _title('New lately', 22),
                    _day(box.maxWidth, [
                      for (final day in past.reversed) ...days[day]!,
                    ]),
                  ],
                ],
              ),
            );
          },
        ),
      );
}
