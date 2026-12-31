import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../art_cache.dart';
import '../../css.dart';
import '../../steam.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import '../store_offer_card.dart' show storeDate;
import 'sheet_dialog.dart';
import 'steam_loader.dart';

/// Votes in the Steam Awards.
class AwardsDialog extends StatefulWidget {
  const AwardsDialog({
    super.key,
    this.load = steamAwards,
    this.names = steamAppNames,
    this.vote = voteForAward,
  });

  final Future<SteamAwards?> Function() load;
  final Future<Map<int, String>> Function(Iterable<int> appids) names;
  final Future<void> Function(int sale, int vote, int appid) vote;

  @override
  State<AwardsDialog> createState() => _AwardsDialogState();
}

class _AwardsDialogState extends State<AwardsDialog> {
  final _picked = <int, int>{};
  Map<int, String> _names = const {};
  bool _busy = false;

  Future<SteamAwards?> _load() async {
    final awards = await widget.load();
    if (awards != null) {
      _names = await widget.names({
        for (final vote in awards.votes) ...vote.games,
      });
    }
    return awards;
  }

  Future<void> _vote(int sale, AwardVote vote, int appid) async {
    final before = _picked[vote.id] ?? vote.picked;
    if (_busy || before == appid) return;
    setState(() {
      _busy = true;
      _picked[vote.id] = appid;
    });
    final done = await steamChange(
        'Steam Awards', () => widget.vote(sale, vote.id, appid));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!done) _picked[vote.id] = before;
    });
  }

  Widget _award(SteamAwards awards, AwardVote vote) {
    final picked = _picked[vote.id] ?? vote.picked;
    return CssBox(
      'award',
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          CssText.raw(vote.title,
              style:
                  gs(18, weight: 600, lineHeight: 1.35, color: C.onSurface)),
          if (vote.about.isNotEmpty)
            CssText(
              vote.about,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: gs(13, lineHeight: 1.45, color: C.onSurfaceVariant),
            ),
          const SizedBox(height: 2),
          Row(
            spacing: 10,
            children: [
              for (final appid in vote.games.take(5))
                Expanded(
                  child: Pressable(
                    onTap: () => unawaited(_vote(awards.sale, vote, appid)),
                    focusRadius: S.m,
                    semanticLabel: _names[appid] ?? '$appid',
                    builder: (context, state) => Column(
                      spacing: 6,
                      children: [
                        CssBox(
                          'award-game',
                          checked: picked == appid,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(S.m),
                          ),
                          child: DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(S.m),
                              border: Border.all(
                                width: picked == appid ? 3 : 1,
                                color: picked == appid
                                    ? C.primary
                                    : fade(C.outline, state.hovered ? .8 : .2),
                              ),
                            ),
                            child: AspectRatio(
                              aspectRatio: 460 / 215,
                              child: ArtImage(url: wideUrl(appid)),
                            ),
                          ),
                        ),
                        CssText.raw(
                          _names[appid] ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: gs(12,
                              weight: picked == appid ? 700 : 400,
                              lineHeight: 1.4,
                              color: picked == appid
                                  ? C.primary
                                  : C.onSurface),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SheetDialog(
        title: 'Steam Awards',
        width: 860,
        children: [
          Expanded(
            child: SteamLoader(
              load: _load,
              builder: (context, awards, _) => awards == null
                  ? const Center(
                      child: SteamHint('Voting is closed. It opens every year '
                          'during the winter sale.'),
                    )
                  : ListView.builder(
                      itemCount: awards.votes.length + 1,
                      itemBuilder: (context, index) => index == 0
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: CssText(
                                'Click a game to vote for it. Voting ends on '
                                '${storeDate(awards.ends)}.',
                                style: gs(14, color: C.onSurfaceVariant),
                              ),
                            )
                          : _award(awards, awards.votes[index - 1]),
                    ),
            ),
          ),
        ],
      );
}
