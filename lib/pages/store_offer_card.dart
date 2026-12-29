import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../game_library.dart';
import '../steam.dart' show steamTitleKey;
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';

/// The library game this offer would buy again, if any.
Game? ownedGame(StoreOffer offer, List<Game> games) {
  final key = steamTitleKey(offer.title);
  for (final game in games) {
    if (!game.stores.contains(offer.store)) continue;
    final same = offer.store == 'Steam'
        ? game.steamId == offer.steamAppId
        : key.isNotEmpty && steamTitleKey(game.epic?.title ?? game.name) == key;
    if (same) return game;
  }
  return null;
}

String storeDate(DateTime date) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final local = date.toLocal();
  return '${months[local.month - 1]} ${local.day}';
}

/// Store art that falls back to a second image, then to a plain tile.
class OfferArt extends StatefulWidget {
  const OfferArt({super.key, required this.offer});

  final StoreOffer offer;

  @override
  State<OfferArt> createState() => _OfferArtState();
}

class _OfferArtState extends State<OfferArt> {
  int _failed = 0;

  List<String> get _images =>
      [?widget.offer.image, ?widget.offer.fallbackImage];

  @override
  void didUpdateWidget(covariant OfferArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.offer.image != widget.offer.image) _failed = 0;
  }

  @override
  Widget build(BuildContext context) {
    final images = _images;
    if (_failed >= images.length) {
      return ColoredBox(
        color: C.surfaceContainerHighest,
        child: Center(child: StoreIcon(widget.offer.store, size: 32)),
      );
    }
    return ColoredBox(
      color: C.surfaceContainerHigh,
      child: ArtImage(
        url: images[_failed],
        onFailed: () {
          if (mounted) setState(() => _failed++);
        },
      ),
    );
  }
}

class PriceTag extends StatelessWidget {
  const PriceTag({super.key, required this.offer, this.size = 14});

  final StoreOffer offer;
  final double size;

  @override
  Widget build(BuildContext context) {
    final price = offer.price;
    final freeFrom = offer.freeFrom;
    if (freeFrom != null || price == null) {
      return Text(
        freeFrom != null ? 'Free from ${storeDate(freeFrom)}' : 'No price listed',
        style: gs(size, lineHeight: 1.4, color: C.onSurfaceVariant),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (price.onSale) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: C.tertiaryContainer,
              borderRadius: BorderRadius.circular(S.s),
            ),
            child: Text(
              '-${price.percentOff}%',
              style: gs(size - 1,
                  weight: 600, lineHeight: 1.4, color: C.onTertiaryContainer),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Text(
          price.label,
          style: gs(size, weight: 600, lineHeight: 1.4, color: C.onSurface),
        ),
        if (price.onSale) ...[
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              price.originalLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: gs(size - 1, lineHeight: 1.4, color: C.onSurfaceVariant)
                  .copyWith(decoration: TextDecoration.lineThrough),
            ),
          ),
        ],
      ],
    );
  }
}

class StoreOfferCard extends StatelessWidget {
  const StoreOfferCard({
    super.key,
    required this.offer,
    required this.owned,
    required this.onTap,
  });

  final StoreOffer offer;
  final bool owned;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final freeUntil = offer.freeUntil;
    return Pressable(
      onTap: onTap,
      focusRadius: S.l,
      semanticLabel: offer.title,
      builder: (context, state) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: 460 / 215,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(S.l),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  OfferArt(offer: offer),
                  if (state.hovered || state.pressed)
                    ColoredBox(
                      color: fade(C.onSurface, state.pressed ? 0.12 : 0.08),
                    ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: C.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(S.m),
                      ),
                      child: StoreIcon(offer.store, size: 18),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            offer.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style:
                gs(14, weight: 500, lineHeight: 20 / 14, color: C.onSurface),
          ),
          const SizedBox(height: 2),
          if (owned)
            Text(
              'In your library',
              style: gs(14, lineHeight: 1.4, color: C.primary),
            )
          else if (freeUntil != null)
            Text(
              'Free until ${storeDate(freeUntil)}',
              style: gs(14, weight: 600, lineHeight: 1.4, color: C.primary),
            )
          else
            PriceTag(offer: offer),
        ],
      ),
    );
  }
}
