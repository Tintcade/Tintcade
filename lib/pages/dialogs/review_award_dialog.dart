import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../art_cache.dart';
import '../../css.dart';
import '../../notifications.dart';
import '../../platform.dart' show PlatformExceptionText;
import '../../steam.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import '../steam_panel.dart' show thousands;
import 'friend_lists_dialog.dart' show sureTo;
import 'picker_dialog.dart';
import 'steam_loader.dart';

typedef _Awards = ({List<SteamAward> awards, Set<int> given, int points});

/// Gives an award to a review, paid with Steam points.
class ReviewAwardDialog extends StatefulWidget {
  const ReviewAwardDialog({
    super.key,
    required this.review,
    this.call = SteamService.call,
    this.account = steamAccount,
  });

  /// Steam's number of the review.
  final String review;
  final SteamServiceCall call;
  final Future<SteamAccount?> Function() account;

  @override
  State<ReviewAwardDialog> createState() => _ReviewAwardDialogState();
}

class _ReviewAwardDialogState extends State<ReviewAwardDialog> {
  bool _busy = false;

  Future<_Awards> _load() async {
    final user = (await widget.account())?.id;
    if (user == null) throw PlatformExceptionText('Log in to Steam first.');
    final (awards, given, points) = await (
      steamReviewAwards(call: widget.call),
      steamAwardsGiven(widget.review, call: widget.call),
      steamPoints(user, call: widget.call),
    ).wait;
    return (awards: awards, given: given, points: points);
  }

  Future<void> _give(SteamAward award, int points) async {
    if (_busy) return;
    if (points < award.cost) {
      notifications.notify(
        title: award.name,
        body: 'It costs ${thousands(award.cost)} points and you have '
            '${thousands(points)}.',
        icon: 'error',
      );
      return;
    }
    if (!await sureTo(
      context,
      'Give ${award.name}?',
      'This costs ${thousands(award.cost)} of your ${thousands(points)} Steam '
          'points. You cannot take it back.',
      'Give for ${thousands(award.cost)} points',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    final done = await steamChange(
      award.name,
      () => giveSteamAward(widget.review, award, call: widget.call),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!done) return;
    notifications.notify(
      title: award.name,
      body: 'The review has your award.',
      icon: 'emoji_events',
    );
    Navigator.pop(context);
  }

  Widget _award(SteamAward award, _Awards all) {
    final given = all.given.contains(award.id);
    return CssTip(
      message: given ? 'You gave this one already.' : award.about,
      child: Pressable(
        onTap: given || _busy
            ? null
            : () => unawaited(_give(award, all.points)),
        focusRadius: S.m,
        semanticLabel: award.name,
        builder: (context, state) => CssBox(
          'review-award',
          checked: given,
          width: 118,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: fade(C.onSurface, state.hovered ? .1 : .04),
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 56,
                child: ArtImage(
                  url: steamAwardImage(award.id),
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(height: 6),
              CssText.raw(
                award.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gs(13, weight: 600, color: C.onSurface),
              ),
              CssText(
                given ? 'Given' : '${thousands(award.cost)} points',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gs(12, color: C.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PickerDialog(
        title: 'Give an award',
        description: 'Awards cost Steam points. Whoever wrote the review gets '
            'some of them.',
        width: 560,
        children: [
          SizedBox(
            height: 340,
            child: SteamLoader(
              load: _load,
              builder: (context, all, _) => SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText(
                      'You have ${thousands(all.points)} points.',
                      style: gs(14, color: C.onSurface),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final award in all.awards) _award(award, all),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
}
