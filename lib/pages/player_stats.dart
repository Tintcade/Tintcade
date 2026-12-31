import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../platform.dart' show errorText;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';

/// What stats sites know about a player, read once the user asks for it.
class PlayerStatsCard extends StatefulWidget {
  const PlayerStatsCard({super.key, required this.id, this.load});

  final String id;
  final Future<PlayerStats> Function(String id, PlayerSource source)? load;

  @override
  State<PlayerStatsCard> createState() => _PlayerStatsCardState();
}

class _PlayerStatsCardState extends State<PlayerStatsCard>
    with AutomaticKeepAliveClientMixin {
  bool _open = false;
  bool _asked = false;
  final _stats = <PlayerSource, PlayerStats>{};
  final _errors = <PlayerSource, String>{};

  @override
  bool get wantKeepAlive => _asked;

  bool get _loading =>
      _asked && _stats.length + _errors.length < PlayerSource.values.length;

  Future<void> _ask(PlayerSource source) async {
    try {
      final stats =
          await (widget.load ?? loadPlayerStats)(widget.id, source);
      _stats[source] = stats;
    } catch (error) {
      _errors[source] = errorText(error);
    }
    if (mounted) setState(() {});
  }

  void _toggle() {
    setState(() => _open = !_open);
    if (_open && (!_asked || _errors.isNotEmpty)) {
      final again = _asked ? _errors.keys.toList() : PlayerSource.values;
      _asked = true;
      _errors.clear();
      updateKeepAlive();
      for (final source in again) {
        unawaited(_ask(source));
      }
    }
  }

  Widget _group(PlayerSource source, PlayerStats stats) => RiseIn(
        key: ValueKey(source),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            CssText(source.title,
                style: gs(14, weight: 700, color: C.primary)),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (name, value) in stats.values)
                  _Stat(name: name, value: value),
              ],
            ),
            if (stats.matches.isNotEmpty) _Matches(stats.matches),
          ],
        ),
      );

  Widget _body() {
    final shown = [
      for (final source in PlayerSource.values)
        if (_stats[source] case final stats? when !stats.isEmpty)
          _group(source, stats),
    ];
    final failed = [for (final source in _errors.keys) source.title];
    final quiet = gs(13, color: C.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 18,
      children: [
        ...shown,
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(8),
              child: SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
            ),
          )
        else if (shown.isEmpty && failed.isEmpty)
          CssText('No site knows this player.', style: quiet),
        if (!_loading && failed.isNotEmpty)
          CssText('Did not answer: ${failed.join(', ')}.', style: quiet),
        if (!_loading)
          CssText(
            'All but the Steam account is read from $playerStatsSite. '
            'The sites count different matches, so their numbers differ.',
            style: quiet,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final still = MediaQuery.disableAnimationsOf(context);
    return CssBox(
      'player-stats',
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 12,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText('Player data',
                        style: gs(16, weight: 700, color: C.onSurface)),
                    CssText(
                      'Bans, account age and Counter-Strike stats',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(13, color: C.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              CssButton(
                label: _open ? 'Hide data' : 'See data',
                icon: _open ? 'keyboard_arrow_up' : 'keyboard_arrow_down',
                iconSize: 18,
                kind: CssButtonKind.tonal,
                onTap: _toggle,
              ),
            ],
          ),
          AnimatedSize(
            duration: still
                ? Duration.zero
                : const Duration(milliseconds: 320),
            curve: M.emphasized,
            alignment: Alignment.topCenter,
            child: _open
                ? Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: _body(),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.name, required this.value});

  final String name;
  final String value;

  @override
  Widget build(BuildContext context) => CssBox(
        'player-stat',
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: fade(C.onSurface, .05),
          borderRadius: BorderRadius.circular(S.m),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CountUp(
              value,
              style: gs(
                18,
                weight: 700,
                color: value == 'Banned' ? C.error : C.onSurface,
              ),
            ),
            CssText(name, style: gs(12, color: C.onSurfaceVariant)),
          ],
        ),
      );
}

/// A number that counts up to what it is, once it appears.
class CountUp extends StatelessWidget {
  const CountUp(this.value, {super.key, this.style});

  final String value;
  final TextStyle? style;

  static final _number = RegExp(r'^([+-]?)(\d[\d,]*)(\.\d+)?(?![\d/:])');

  @override
  Widget build(BuildContext context) {
    final found = _number.firstMatch(value);
    final whole = found?[2]?.replaceAll(',', '') ?? '';
    // Long numbers are names, not amounts.
    if (found == null ||
        whole.length > 9 ||
        MediaQuery.disableAnimationsOf(context)) {
      return CssText(value, style: style);
    }
    final digits = (found[3]?.length ?? 1) - 1;
    final to = double.parse('$whole${found[3] ?? ''}');
    final grouped = found[2]!.contains(',');
    final rest = value.substring(found.end);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: to),
      duration: const Duration(milliseconds: 750),
      curve: Curves.easeOutCubic,
      builder: (context, now, _) {
        if (now == to) return CssText(value, style: style);
        var text = now.toStringAsFixed(digits);
        if (grouped) {
          text = text.replaceAllMapped(
            RegExp(r'\B(?=(\d{3})+(?!\d))'),
            (_) => ',',
          );
        }
        return CssText('${found[1]}$text$rest', style: style);
      },
    );
  }
}

class _Matches extends StatelessWidget {
  const _Matches(this.matches);

  final List<PlayerMatch> matches;

  @override
  Widget build(BuildContext context) {
    final quiet = gs(13, color: C.onSurfaceVariant);
    Widget cell(String text, int flex, TextStyle style) => Expanded(
          flex: flex,
          child: CssText(text,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
        );
    Widget row(List<String> texts, TextStyle style, {TextStyle? score}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
          child: Row(
            spacing: 8,
            children: [
              cell(texts[0], 3, style),
              cell(texts[1], 2, score ?? style),
              cell(texts[2], 3, style),
              cell(texts[3], 2, style),
              cell(texts[4], 2, style),
              cell(texts[5], 3, style),
            ],
          ),
        );
    return Column(
      children: [
        row(const ['Map', 'Score', 'K/D/A', 'Damage', 'Rating', 'Played'],
            quiet),
        for (final match in matches)
          row(
            [
              match.map,
              match.score,
              match.kills,
              match.damage,
              match.rating,
              match.when,
            ],
            gs(13, weight: 600, color: C.onSurface),
            score: gs(
              13,
              weight: 700,
              color: match.result > 0
                  ? C.online
                  : match.result < 0
                      ? C.error
                      : C.onSurface,
            ),
          ),
      ],
    );
  }
}
