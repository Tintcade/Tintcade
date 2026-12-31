import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../art_cache.dart';
import '../game_library.dart';
import '../steam.dart' show steamTitleKey;
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'store_hover.dart';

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
enum OfferShape { wide, large, tall }

class OfferArt extends StatefulWidget {
  const OfferArt({
    super.key,
    required this.offer,
    this.shape = OfferShape.wide,
  });

  final StoreOffer offer;
  final OfferShape shape;

  @override
  State<OfferArt> createState() => _OfferArtState();
}

class _OfferArtState extends State<OfferArt> {
  int _failed = 0;

  List<String> get _images => {
        if (widget.shape == OfferShape.large) ?widget.offer.large,
        if (widget.shape == OfferShape.tall) ?widget.offer.tall,
        ?widget.offer.image,
        ?widget.offer.fallbackImage,
      }.toList();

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

/// The colors each store marks its discounts with, and what is on them.
(Color, Color) discountColors(String store) => store == 'Epic'
    ? (const Color(0xFF26BBFF), const Color(0xFF101014))
    : (const Color(0xFF4C6B22), const Color(0xFFBEEE11));

class PriceTag extends StatelessWidget {
  const PriceTag({super.key, required this.offer, this.size = 14});

  final StoreOffer offer;
  final double size;

  @override
  Widget build(BuildContext context) {
    final price = offer.price;
    final freeFrom = offer.freeFrom;
    if (freeFrom != null || price == null) {
      return CssText(
        freeFrom != null
            ? 'Free from ${storeDate(freeFrom)}'
            : offer.soon
                ? switch (offer.released) {
                    final date? when date.year < 2090 => storeDate(date),
                    _ => 'Coming soon',
                  }
                : 'No price listed',
        style: gs(size, lineHeight: 1.4, color: C.onSurfaceVariant),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (price.onSale) ...[
          CssBox('price-tag',
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: discountColors(offer.store).$1,
              borderRadius: BorderRadius.circular(S.s),
            ),
            child: CssText(
              '-${price.percentOff}%',
              style: gs(size - 1,
                  weight: 700,
                  lineHeight: 1.4,
                  color: discountColors(offer.store).$2),
            ),
          ),
          const SizedBox(width: 8),
        ],
        CssText(
          price.label,
          style: gs(size, weight: 600, lineHeight: 1.4, color: C.onSurface),
        ),
        if (price.onSale) ...[
          const SizedBox(width: 6),
          Flexible(
            child: CssText(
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

/// The price the way Steam writes it: the discount beside both prices.
class PriceBlock extends StatelessWidget {
  const PriceBlock({super.key, required this.offer, this.color});

  final StoreOffer offer;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final price = offer.price;
    if (price == null || !price.onSale) {
      return price == null
          ? PriceTag(offer: offer)
          : CssText(
              price.label,
              style: gs(15, weight: 600, color: color ?? C.onSurface),
            );
    }
    final (back, ink) = discountColors(offer.store);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CssBox(
          'price-tag',
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: back,
            borderRadius: BorderRadius.circular(S.s),
          ),
          child: CssText(
            '-${price.percentOff}%',
            style: gs(17, weight: 700, lineHeight: 22 / 17, color: ink),
          ),
        ),
        const SizedBox(width: 10),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            CssText(
              price.originalLabel,
              style: gs(11,
                      lineHeight: 1.3,
                      color: fade(color ?? C.onSurface, .65))
                  .copyWith(decoration: TextDecoration.lineThrough),
            ),
            CssText(
              price.label,
              style: gs(15,
                  weight: 600, lineHeight: 1.3, color: color ?? C.onSurface),
            ),
          ],
        ),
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
    return StoreHover(
      offer: offer,
      child: Pressable(
        onTap: onTap,
        focusRadius: S.l,
        semanticLabel: offer.title,
        builder: (context, state) => CssBox(
          'store-offer-card',
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: state.hovered || state.pressed
                ? C.surfaceContainerHighest
                : C.surfaceContainer,
            borderRadius: BorderRadius.circular(S.l),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 460 / 215,
                child: ClipRect(
                  child: Springy(
                    scale: state.hovered ? 1.04 : 1,
                    child: OfferArt(offer: offer),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText.raw(
                      offer.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(14,
                          weight: 600, lineHeight: 20 / 14, color: C.onSurface),
                    ),
                    const SizedBox(height: 4),
                    if (owned)
                      CssText(
                        'In your library',
                        style: gs(14, lineHeight: 1.4, color: C.primary),
                      )
                    else if (freeUntil != null)
                      CssText(
                        'Free until ${storeDate(freeUntil)}',
                        style: gs(14,
                            weight: 600, lineHeight: 1.4, color: C.primary),
                      )
                    else
                      PriceTag(offer: offer),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
