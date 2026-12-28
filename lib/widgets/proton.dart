import 'package:material_ui/material_ui.dart';

import '../platform.dart' show openExternalUrl;
import '../protondb.dart';
import '../tokens.dart';
import 'icons.dart';
import 'pressable.dart';

const _tierColors = {
  'platinum': Color(0xFFB4C7DC),
  'gold': Color(0xFFE0BE4A),
  'silver': Color(0xFFB0B0B0),
  'bronze': Color(0xFFD08B4C),
  'borked': Color(0xFFFF6B60),
};

/// Shows nothing until ProtonDB has a verdict for the game.
class ProtonRatingBuilder extends StatefulWidget {
  const ProtonRatingBuilder({
    super.key,
    required this.appid,
    required this.builder,
  });

  final int appid;
  final Widget Function(BuildContext context, ProtonRating rating) builder;

  @override
  State<ProtonRatingBuilder> createState() => _ProtonRatingBuilderState();
}

class _ProtonRatingBuilderState extends State<ProtonRatingBuilder> {
  ProtonRating? _rating;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ProtonRatingBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appid != widget.appid) _load();
  }

  void _load() {
    final appid = widget.appid;
    _rating = protonDb.peek(appid);
    protonDb.rating(appid).then((rating) {
      if (!mounted || widget.appid != appid || rating == null) return;
      if (rating.tier != _rating?.tier || rating.reports != _rating?.reports) {
        setState(() => _rating = rating);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final rating = _rating;
    if (rating == null || !rating.known) return const SizedBox.shrink();
    return widget.builder(context, rating);
  }
}

class ProtonBadge extends StatelessWidget {
  const ProtonBadge({super.key, required this.appid});

  final int appid;

  @override
  Widget build(BuildContext context) => ProtonRatingBuilder(
        appid: appid,
        builder: (context, rating) => Semantics(
          label: 'ProtonDB: ${rating.label}. ${rating.meaning}.',
          excludeSemantics: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: C.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(S.m),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: _tierColors[rating.tier],
                    shape: BoxShape.circle,
                  ),
                ),
                Text(
                  rating.label,
                  style: gs(12,
                      weight: 500, lineHeight: 16 / 12, color: C.onSurface),
                ),
              ],
            ),
          ),
        ),
      );
}

class ProtonChip extends StatelessWidget {
  const ProtonChip({super.key, required this.appid});

  final int appid;

  @override
  Widget build(BuildContext context) => ProtonRatingBuilder(
        appid: appid,
        builder: (context, rating) {
          final color = _tierColors[rating.tier] ?? C.onSurface;
          final reports = rating.reports == 1 ? '1 report' : '${rating.reports} reports';
          final description = 'ProtonDB · ${rating.meaning} · $reports';
          return Tooltip(
            message: description,
            child: Pressable(
              onTap: () => openExternalUrl(protonDbUrl(appid)),
              semanticLabel: '${rating.label}. $description. Open ProtonDB',
              focusRadius: S.full,
              builder: (context, state) => Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: mix(color, state.pressed ? .24 : state.hovered ? .18 : .10,
                      C.surfaceContainerHigh),
                  borderRadius: BorderRadius.circular(S.full),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                  SymbolIcon(switch (rating.tier) {
                    'borked' => 'close',
                    'bronze' => 'error',
                    _ => 'check',
                  }, size: 16, color: color),
                  Text(rating.label, style: gs(14, weight: 600, color: color)),
                ]),
              ),
            ),
          );
        },
      );
}
