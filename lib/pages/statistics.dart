import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../easings.dart';
import '../game_library.dart';
import '../platform.dart' show errorText;
import '../playtime/log.dart';
import '../playtime/stats.dart';
import '../playtime/tracker.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/sheet_dialog.dart';
import 'player_stats.dart' show CountUp;
import 'reader.dart' show openSheet;

/// How much was played, when and what.
Future<void> openStatistics(BuildContext context, List<Game> games) =>
    openSheet(context, 'Statistics', (_) => StatisticsPage(games: games));

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];
const _weekdays = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', //
  'Sunday',
];

String _date(DateTime day) => '${day.day} ${_months[day.month - 1]}';

/// Hours with one digit, or minutes when it is less than one.
String playedText(int seconds) => seconds < 3600
    ? '${(seconds / 60).round()} min'
    : '${(seconds / 3600).toStringAsFixed(seconds < 360000 ? 1 : 0)} h';

String _days(int count) => count == 1 ? '1 day' : '$count days';

enum _View { week, month, year, review }

class StatisticsPage extends StatefulWidget {
  const StatisticsPage({
    super.key,
    required this.games,
    this.store,
    this.unlocks = steamUnlockTimes,
    this.now = DateTime.now,
  });

  final List<Game> games;
  final PlaytimeStore? store;
  final Future<Map<int, List<int>>> Function() unlocks;
  final DateTime Function() now;

  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  PlaytimeLog? _log;
  Map<int, List<int>> _unlocks = const {};
  String _error = '';
  _View _view = _View.week;
  late int _year = widget.now().year;

  PlaytimeStore get _store => widget.store ?? playtimeStore;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _store.addListener(_load);
  }

  @override
  void dispose() {
    _store.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final log = await _store.read();
      if (mounted) setState(() => _log = log);
      final unlocks = await widget.unlocks();
      if (mounted) setState(() => _unlocks = unlocks);
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    }
  }

  /// The years a look back is possible at.
  List<int> _years(PlaytimeLog log) => {
        for (final day in log.days.keys) ?int.tryParse(day.split('-').first),
        widget.now().year,
      }.toList()
        ..sort();

  PlayStats _stats(PlaytimeLog log, StatsSpan span, [int? year]) {
    final now = widget.now();
    return PlayStats.of(
      log,
      widget.games,
      span: span,
      now: year == null || year == now.year ? now : DateTime(year, 12, 31),
      unlocks: _unlocks,
    );
  }

  @override
  Widget build(BuildContext context) {
    final log = _log;
    return SheetDialog(
      title: 'Statistics',
      width: 760,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (view, label) in const [
              (_View.week, 'This week'),
              (_View.month, 'This month'),
              (_View.year, 'This year'),
              (_View.review, 'Year in review'),
            ])
              ChipButton(
                label: label,
                selected: _view == view,
                onTap: () => setState(() => _view = view),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Expanded(
          child: log == null
              ? CssText(_error, style: gs(14, color: C.error))
              : _view == _View.review
                  ? _Review(
                      key: ValueKey(_year),
                      stats: _stats(log, StatsSpan.year, _year),
                      years: _years(log),
                      year: _year,
                      onYear: (year) => setState(() => _year = year),
                    )
                  : _Overview(
                      key: ValueKey(_view),
                      span: StatsSpan.values[_view.index],
                      stats: _stats(log, StatsSpan.values[_view.index]),
                      today: widget.now(),
                    ),
        ),
      ],
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({
    super.key,
    required this.span,
    required this.stats,
    required this.today,
  });

  final StatsSpan span;
  final PlayStats stats;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        RiseIn(
          child: _Numbers([
            ('schedule', 'Played', playedText(stats.seconds)),
            ('calendar_month', 'Days played', '${stats.byDay.length}'),
            ('bolt', 'Days in a row', '${stats.streak}'),
            ('emoji_events', 'Achievements', '${stats.achievements}'),
            ('add', 'New games', '${stats.fresh.length}'),
          ]),
        ),
        const SizedBox(height: 14),
        RiseIn(
          order: 1,
          child: _Panel(
            title: span == StatsSpan.year ? 'Hours per month' : 'Hours per day',
            child: PlayedChart(span: span, slots: stats.slots, today: today),
          ),
        ),
        if (stats.games.isNotEmpty)
          RiseIn(
            order: 2,
            child: _Panel(
              title: 'Most played',
              child: _MostPlayed(stats.games.take(8).toList()),
            ),
          ),
        if (stats.fresh.isNotEmpty)
          RiseIn(
            order: 3,
            child: _Panel(
              title: 'New in your library',
              child: CssText(
                [
                  for (final game in stats.fresh.take(12)) game.name,
                  if (stats.fresh.length > 12)
                    'and ${stats.fresh.length - 12} more',
                ].join(', '),
                style:
                    gs(14, lineHeight: 21 / 14, color: C.onSurfaceVariant),
              ),
            ),
          ),
        _Since(stats),
      ],
    );
  }
}

/// Says from when on the numbers are.
class _Since extends StatelessWidget {
  const _Since(this.stats);

  final PlayStats stats;

  @override
  Widget build(BuildContext context) {
    final since = stats.since;
    final text = since != null
        ? 'Tintcade counts days since ${_date(since)} ${since.year}. '
            'What was played before is only in the totals of your games.'
        : stats.byDay.isEmpty
            ? 'Nothing was played yet. Tintcade counts from now on.'
            : '';
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: CssText(text,
          style: gs(13, lineHeight: 19 / 13, color: C.onSurfaceVariant)),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => CssBox(
        'stats-panel',
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.l),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CssText(title, style: gs(16, weight: 700, color: C.onSurface)),
            const SizedBox(height: 12),
            child,
          ],
        ),
      );
}

class _Numbers extends StatelessWidget {
  const _Numbers(this.items);

  final List<(String icon, String label, String value)> items;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final row = (box.maxWidth / 140).floor().clamp(1, items.length);
          return _tiles((box.maxWidth - 10 * (row - 1)) / row);
        },
      );

  Widget _tiles(double width) => Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final (icon, label, value) in items)
            CssBox(
              'stats-number',
              // A little less, so that rounding does not break the row.
              width: width - .01,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: C.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(S.l),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SymbolIcon(icon, size: 20, color: C.primary),
                  const SizedBox(height: 8),
                  CountUp(value,
                      style: gs(24, weight: 700, color: C.onSurface)),
                  CssText(label, style: gs(13, color: C.onSurfaceVariant)),
                ],
              ),
            ),
        ],
      );
}

class _MostPlayed extends StatelessWidget {
  const _MostPlayed(this.games);

  final List<PlayedGame> games;

  @override
  Widget build(BuildContext context) {
    final most = games.first.seconds;
    return Column(
      spacing: 10,
      children: [
        for (final game in games)
          Row(
            spacing: 12,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(S.s),
                child: SizedBox(
                  width: 75,
                  height: 35,
                  child: game.game == null
                      ? ColoredBox(color: C.surfaceContainerHighest)
                      : ArtImage(url: game.game!.art.wide),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 5,
                  children: [
                    CssText.raw(
                      game.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(14, weight: 600, color: C.onSurface),
                    ),
                    _Grow(
                      (value) => CustomPaint(
                        size: const Size.fromHeight(6),
                        painter: _LinePainter(
                          game.seconds / max(1, most) * value,
                          C.primary,
                          C.surfaceContainerHighest,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 72,
                child: CssText(
                  playedText(game.seconds),
                  textAlign: TextAlign.end,
                  style: gs(14, color: C.onSurface),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// Lets something grow once, from 0 to 1.
class _Grow extends StatelessWidget {
  const _Grow(this.builder);

  final Widget Function(double value) builder;

  @override
  Widget build(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
          ? builder(1)
          : TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 800),
              curve: easeOutQuint,
              builder: (context, value, _) => builder(value),
            );
}

class _LinePainter extends CustomPainter {
  const _LinePainter(this.part, this.color, this.track);

  final double part;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final round = Radius.circular(size.height / 2);
    final paint = Paint()..color = track;
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, round), paint);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & Size(max(size.height, size.width * part), size.height),
        round,
      ),
      paint..color = color,
    );
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.part != part || old.color != color || old.track != track;
}

/// Bars of hours. The one under the pointer tells its number.
class PlayedChart extends StatefulWidget {
  const PlayedChart({
    super.key,
    required this.span,
    required this.slots,
    required this.today,
    this.height = 190,
  });

  final double height;
  final StatsSpan span;
  final List<PlayedSlot> slots;
  final DateTime today;

  @override
  State<PlayedChart> createState() => _PlayedChartState();
}

class _PlayedChartState extends State<PlayedChart> {
  static const _left = 34.0;
  int? _over;

  String _short(PlayedSlot slot) => switch (widget.span) {
        StatsSpan.week => _weekdays[slot.from.weekday - 1].substring(0, 3),
        StatsSpan.month => '${slot.from.day}',
        StatsSpan.year => _months[slot.from.month - 1].substring(0, 3),
      };

  String _long(PlayedSlot slot) => widget.span == StatsSpan.year
      ? '${_months[slot.from.month - 1]} ${slot.from.year}'
      : '${_weekdays[slot.from.weekday - 1]}, ${_date(slot.from)}';

  void _point(double x, double width) {
    final count = widget.slots.length;
    final at = ((x - _left) / ((width - _left) / count)).floor();
    final over = at < 0 || at >= count ? null : at;
    if (over != _over) setState(() => _over = over);
  }

  @override
  Widget build(BuildContext context) {
    final slots = widget.slots;
    var most = 0;
    for (var i = 1; i < slots.length; i++) {
      if (slots[i].seconds > slots[most].seconds) most = i;
    }
    // Without a pointer the longest one tells its number.
    final told = _over ?? (slots[most].seconds > 0 ? most : null);
    return Semantics(
      label: [
        for (final slot in slots)
          if (slot.seconds > 0) '${_long(slot)}: ${playedText(slot.seconds)}',
      ].join('. '),
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            CssText(
              told == null
                  ? 'Nothing played'
                  : '${_long(slots[told])}: ${playedText(slots[told].seconds)}',
              style: gs(14, color: C.onSurfaceVariant),
            ),
            LayoutBuilder(
              builder: (context, box) => MouseRegion(
                onHover: (event) =>
                    _point(event.localPosition.dx, box.maxWidth),
                onExit: (_) => setState(() => _over = null),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (tap) =>
                      _point(tap.localPosition.dx, box.maxWidth),
                  child: _Grow(
                    (value) => CustomPaint(
                      size: Size(box.maxWidth, widget.height),
                      painter: _BarsPainter(
                        hours: [for (final slot in slots) slot.seconds / 3600],
                        labels: [for (final slot in slots) _short(slot)],
                        // Every day of a month would not fit.
                        every: slots.length > 12 ? 5 : 1,
                        over: _over,
                        grown: value,
                        left: _left,
                        bar: C.primary,
                        line: C.outlineVariant,
                        text: gs(12, color: C.onSurfaceVariant),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The hours the lines of a chart are at.
List<double> chartSteps(double most) {
  for (final step in const [
    .25, .5, 1.0, 2.0, 4.0, 5.0, 10.0, 20.0, 25.0, 50.0, 100.0, 200.0, //
  ]) {
    if (most <= step * 3) return [step, step * 2, step * 3];
  }
  final step = (most / 300).ceil() * 100.0;
  return [step, step * 2, step * 3];
}

class _BarsPainter extends CustomPainter {
  const _BarsPainter({
    required this.hours,
    required this.labels,
    required this.every,
    required this.over,
    required this.grown,
    required this.left,
    required this.bar,
    required this.line,
    required this.text,
  });

  final List<double> hours;
  final List<String> labels;
  final int every;
  final int? over;
  final double grown;
  final double left;
  final Color bar;
  final Color line;
  final TextStyle text;

  void _write(Canvas canvas, String label, Offset at, {bool center = false}) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: text),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      at - Offset(center ? painter.width / 2 : 0, center ? 0 : painter.height / 2),
    );
    painter.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final steps = chartSteps(hours.reduce(max));
    final base = size.height - 22;
    const top = 8.0;
    double y(double hours) => base - (base - top) * hours / steps.last;
    final lines = Paint()
      ..color = line.withValues(alpha: .5)
      ..strokeWidth = 1;
    for (final step in [0.0, ...steps]) {
      canvas.drawLine(Offset(left, y(step)), Offset(size.width, y(step)), lines);
      if (step > 0) {
        _write(
          canvas,
          step < 1 ? '${(step * 60).round()}m' : '${_trim(step)}h',
          Offset(0, y(step)),
        );
      }
    }
    final wide = (size.width - left) / hours.length;
    final width = min(28.0, max(2.0, wide - 2));
    for (var i = 0; i < hours.length; i++) {
      final middle = left + wide * (i + .5);
      if (hours[i] > 0) {
        final height = max(2.0, (base - y(hours[i])) * grown);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(middle - width / 2, base - height, width, height),
            topLeft: const Radius.circular(4),
            topRight: const Radius.circular(4),
          ),
          Paint()
            ..color = over == null || over == i ? bar : bar.withValues(alpha: .45),
        );
      }
      if (i % every == 0) {
        _write(canvas, labels[i], Offset(middle, base + 5), center: true);
      }
    }
  }

  static String _trim(double value) =>
      value == value.roundToDouble() ? '${value.round()}' : '$value';

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.grown != grown ||
      old.over != over ||
      old.hours != hours ||
      old.bar != bar;
}

/// Every day of a year as a square, the stronger the more was played.
class _YearPainter extends CustomPainter {
  const _YearPainter({
    required this.year,
    required this.byDay,
    required this.grown,
    required this.color,
    required this.empty,
  });

  final int year;
  final Map<DateTime, int> byDay;
  final double grown;
  final Color color;
  final Color empty;

  static double heightFor(double width) => width / 53 * 7;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / 53;
    final before = DateTime(year).weekday - 1;
    final most = byDay.values.fold(1, max);
    final paint = Paint();
    for (var i = 0; i < 366; i++) {
      final day = DateTime(year, 1, 1 + i);
      if (day.year != year) break;
      final column = (i + before) ~/ 7;
      // The year fills up from January on.
      final here = ((grown * 1.4 - column / 53) / .4).clamp(0.0, 1.0);
      final played = byDay[day] ?? 0;
      paint.color = Color.lerp(
        empty,
        color,
        played == 0 ? 0 : (.3 + .7 * sqrt(played / most)) * here,
      )!;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            min(column, 52) * cell + 1,
            (i + before) % 7 * cell + 1,
            cell - 2,
            cell - 2,
          ),
          Radius.circular(cell / 5),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_YearPainter old) =>
      old.grown != grown || old.year != year || old.color != color;
}

class _Review extends StatelessWidget {
  const _Review({
    super.key,
    required this.stats,
    required this.years,
    required this.year,
    required this.onYear,
  });

  final PlayStats stats;
  final List<int> years;
  final int year;
  final ValueChanged<int> onYear;

  Widget _hero() => CssBox(
        'stats-hero',
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: C.primaryContainer,
          borderRadius: BorderRadius.circular(S.xl),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CssText('Your $year in games',
                style: gs(16, weight: 600, color: C.onPrimaryContainer)),
            const SizedBox(height: 6),
            CountUp(
              playedText(stats.seconds),
              style: gs(56, weight: 800, color: C.onPrimaryContainer),
            ),
            CssText(
              'in ${stats.games.length == 1 ? '1 game' : '${stats.games.length} games'}, '
              'on ${_days(stats.byDay.length)}',
              style: gs(16, color: C.onPrimaryContainer),
            ),
          ],
        ),
      );

  Widget _favorite(PlayedGame game) => CssBox(
        'stats-favorite',
        height: 190,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.xl),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (game.game?.art case final art?)
              ArtImage(url: art.background ?? art.wide),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x33000000), Color(0xCC000000)],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CssText('Your game of the year',
                      style: gs(14, weight: 600, color: C.artTitle)),
                  CssText.raw(
                    game.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(28, weight: 800, color: C.artTitle),
                  ),
                  CountUp(
                    '${playedText(game.seconds)} on ${_days(game.days)}',
                    style: gs(15, color: C.artTitle),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final longest = stats.longestDay;
    final weekday = stats.weekday;
    final parts = <Widget>[
      _hero(),
      if (stats.games.firstOrNull case final game?) _favorite(game),
      if (stats.byDay.isNotEmpty) ...[
        _Panel(
          title: 'Every day of it',
          child: LayoutBuilder(
            builder: (context, box) => _Grow(
              (value) => CustomPaint(
                size: Size(box.maxWidth, _YearPainter.heightFor(box.maxWidth)),
                painter: _YearPainter(
                  year: year,
                  byDay: stats.byDay,
                  grown: value,
                  color: C.primary,
                  empty: C.surfaceContainerHighest,
                ),
              ),
            ),
          ),
        ),
        _Numbers([
          ('bolt', 'Best streak', '${stats.longestStreak}'),
          ('emoji_events', 'Achievements', '${stats.achievements}'),
          ('add', 'New games', '${stats.fresh.length}'),
          if (longest != null)
            ('schedule', 'Longest day, ${_date(longest.key)}',
                playedText(longest.value)),
          if (weekday != null)
            ('favorite', 'Favorite day', _weekdays[weekday - 1]),
        ]),
        if (stats.games.length > 1)
          _Panel(
            title: 'Most played',
            child: _MostPlayed(stats.games.take(5).toList()),
          ),
      ],
      _Since(stats),
    ];
    return ListView(
      children: [
        if (years.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Wrap(
              spacing: 8,
              children: [
                for (final one in years)
                  ChipButton(
                    label: '$one',
                    selected: one == year,
                    onTap: () => onYear(one),
                  ),
              ],
            ),
          ),
        for (final (index, part) in parts.indexed)
          Padding(
            padding: EdgeInsets.only(bottom: part is _Panel ? 0 : 14),
            child: RiseIn(order: index * 2, child: part),
          ),
      ],
    );
  }
}
