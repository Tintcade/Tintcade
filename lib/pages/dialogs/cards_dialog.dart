import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../art_cache.dart';
import '../../css.dart';
import '../../steam.dart';
import '../../tokens.dart';
import 'sheet_dialog.dart';
import 'steam_loader.dart';

/// The user's trading cards, and how far they are to the next badge.
class CardsDialog extends StatelessWidget {
  const CardsDialog({
    super.key,
    required this.user,
    this.load = steamCardSets,
    this.badge = steamBadgeState,
  });

  final String user;
  final Future<List<CardSet>> Function(String user) load;
  final Future<BadgeState> Function(int appid) badge;

  @override
  Widget build(BuildContext context) => SheetDialog(
        title: 'Trading cards and badges',
        children: [
          Expanded(
            child: SteamLoader(
              load: () => load(user),
              builder: (context, sets, _) => sets.isEmpty
                  ? const Center(
                      child: SteamHint(
                          'You have no trading cards. Many games drop some '
                          'while you play.'),
                    )
                  : ListView.builder(
                      itemCount: sets.length,
                      itemExtent: 92,
                      itemBuilder: (context, index) => _CardRow(
                        key: ValueKey(sets[index].appid),
                        set: sets[index],
                        load: badge,
                      ),
                    ),
            ),
          ),
        ],
      );
}

class _CardRow extends StatefulWidget {
  const _CardRow({super.key, required this.set, required this.load});

  final CardSet set;
  final Future<BadgeState> Function(int appid) load;

  @override
  State<_CardRow> createState() => _CardRowState();
}

class _CardRowState extends State<_CardRow> {
  BadgeState? _badge;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final badge = await widget.load(widget.set.appid);
      if (mounted) setState(() => _badge = badge);
    } catch (_) {
      // The cards alone are worth showing.
    }
  }

  @override
  Widget build(BuildContext context) {
    final set = widget.set;
    final all = _badge?.cards ?? 0;
    final have = set.cards.length;
    final spare = set.cards.values.fold(0, (sum, count) => sum + count) - have;
    return CssBox(
      'card-set',
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.m),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(S.s),
            child: SizedBox(
              width: 120,
              height: 56,
              child: ArtImage(url: wideUrl(set.appid)),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                CssText.raw(
                  set.game,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      gs(15, weight: 600, lineHeight: 1.3, color: C.onSurface),
                ),
                LinearProgressIndicator(
                  value: all == 0 ? 0 : (have / all).clamp(0, 1),
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(S.full),
                  color: C.primary,
                  backgroundColor: C.surfaceContainerHighest,
                ),
                CssText(
                  [
                    all == 0 ? '$have cards' : '$have of $all cards',
                    if (spare > 0) '$spare spare',
                    if (set.foils > 0) '${set.foils} foil',
                    if (all > 0 && have >= all) 'Ready for a badge',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(13, lineHeight: 1.3, color: C.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (_badge case final badge? when badge.level > 0) ...[
            const SizedBox(width: 16),
            CssText(
              'Level ${badge.level}',
              style: gs(14, weight: 600, color: C.primary),
            ),
          ],
        ],
      ),
    );
  }
}
