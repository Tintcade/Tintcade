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

class ProtonCard extends StatelessWidget {
  const ProtonCard({super.key, required this.appid});

  final int appid;

  @override
  Widget build(BuildContext context) => ProtonRatingBuilder(
        appid: appid,
        builder: (context, rating) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Pressable(
            onTap: () => openExternalUrl(protonDbUrl(appid)),
            focusRadius: S.xl,
            semanticLabel:
                'ProtonDB: ${rating.label}. ${rating.meaning}. Open ProtonDB',
            builder: (context, state) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: BoxDecoration(
                color: state.hovered
                    ? mix(C.onSurface, 0.06, C.surfaceContainerHigh)
                    : C.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(S.xl),
              ),
              child: Row(
                children: [
                  SymbolIcon(rating.tier == 'borked' ? 'error' : 'verified',
                      size: 28,
                      color: _tierColors[rating.tier] ?? C.onSurfaceVariant),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('ProtonDB',
                            style: gs(13.33, color: C.onSurfaceVariant)),
                        Text(
                          '${rating.label} · ${rating.meaning}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: gs(16, weight: 700, color: C.onSurface),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    rating.reports == 1
                        ? '1 report'
                        : '${rating.reports} reports',
                    style: gs(13.33, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
