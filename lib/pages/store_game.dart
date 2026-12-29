import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../game_detail/achievement_sets.dart' show storeLabel;
import '../game_library.dart';
import '../notifications.dart';
import '../platform.dart' show errorText, openExternalUrl;
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'store_offer_card.dart';

class StoreGameView extends StatefulWidget {
  const StoreGameView({
    super.key,
    required this.offer,
    required this.country,
    required this.store,
    required this.games,
    required this.onBack,
    required this.onOpenGame,
    this.openUrl = openExternalUrl,
  });

  final StoreOffer offer;
  final String country;
  final Storefront store;
  final List<Game> games;
  final VoidCallback onBack;
  final void Function(int id, String trigger) onOpenGame;
  final Future<bool> Function(String url) openUrl;

  @override
  State<StoreGameView> createState() => _StoreGameViewState();
}

class _StoreGameViewState extends State<StoreGameView> {
  StoreGameDetails? _details;
  StoreOffer? _other;
  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    StoreGameDetails? details;
    StoreOffer? other;
    var error = '';
    try {
      final appid = widget.offer.steamAppId;
      if (appid != null) {
        // One store failing must not hide what the other one answered.
        final otherLoad = widget.store
            .counterpart(widget.offer, widget.country)
            .then<StoreOffer?>((offer) => offer, onError: (Object e) {
          error = errorText(e);
          return null;
        });
        details = await widget.store.steamGame(appid, widget.country);
        other = await otherLoad;
      } else {
        other = await widget.store.counterpart(widget.offer, widget.country);
        final match = other?.steamAppId;
        if (match != null) {
          details = await widget.store.steamGame(match, widget.country);
        }
      }
    } catch (e) {
      error = errorText(e);
    }
    if (!mounted) return;
    setState(() {
      _details = details;
      _other = other;
      _error = error;
      _loading = false;
    });
  }

  Future<void> _buy(StoreOffer offer) async {
    if (await widget.openUrl(offer.url)) return;
    notifications.notify(
      title: storeLabel(offer.store),
      body: 'Could not open the store page in your browser.',
      icon: 'error',
    );
  }

  List<StoreOffer> get _offers => [widget.offer, ?_other]
    ..sort((a, b) => b.store.compareTo(a.store));

  @override
  Widget build(BuildContext context) {
    final offer = widget.offer;
    final details = _details;
    final description = offer.description.isNotEmpty
        ? offer.description
        : details?.offer.description ?? '';
    final released = offer.released;
    final meta = [
      if (details != null && details.developers.isNotEmpty)
        details.developers.join(', ')
      else if (offer.seller.isNotEmpty)
        offer.seller,
      if (details != null && details.releaseDate.isNotEmpty)
        details.releaseDate
      else if (released != null)
        '${storeDate(released)}, ${released.toLocal().year}',
      if (details?.metacritic case final score?) 'Metacritic $score',
    ];
    final offers = _offers;
    final cheapest = cheapestOffer(offers);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: CssButton(
            label: 'Back to stores',
            icon: 'arrow_back',
            iconSize: 20,
            kind: CssButtonKind.text,
            onTap: widget.onBack,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 5,
              child: AspectRatio(
                aspectRatio: 460 / 215,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(S.xl),
                  child: OfferArt(offer: offer),
                ),
              ),
            ),
            const SizedBox(width: 28),
            Expanded(
              flex: 6,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    offer.title,
                    style: gs(32,
                        weight: 600,
                        lineHeight: 1.2,
                        letterSpacingEm: -0.02,
                        color: C.onSurface),
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      meta.join(' · '),
                      style: gs(14,
                          lineHeight: 20 / 14, color: C.onSurfaceVariant),
                    ),
                  ],
                  if (details != null && details.genres.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      details.genres.join(' · '),
                      style: gs(14,
                          lineHeight: 20 / 14, color: C.onSurfaceVariant),
                    ),
                  ],
                  if (description.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      description,
                      maxLines: 6,
                      overflow: TextOverflow.ellipsis,
                      style: gs(15, lineHeight: 23 / 15, color: C.onSurface),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 28),
        for (final item in offers) ...[
          _offerRow(item, best: item == cheapest),
          const SizedBox(height: 12),
        ],
        Text(
          _loading
              ? 'Comparing prices…'
              : _error.isNotEmpty
                  ? _error
                  : _other == null
                      ? '${storeLabel(offer.store == 'Steam' ? 'Epic' : 'Steam')} '
                          'has no game with this exact title.'
                      : 'Checkout opens on the store’s own site in your browser.',
          style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
        ),
        if (details != null && details.screenshots.isNotEmpty) ...[
          const SizedBox(height: 28),
          _screenshots(details.screenshots.take(6).toList()),
        ],
      ],
    );
  }

  Widget _offerRow(StoreOffer offer, {required bool best}) {
    final owned = ownedGame(offer, widget.games);
    final freeUntil = offer.freeUntil;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Row(
        children: [
          StoreIcon(offer.store, size: 28),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  storeLabel(offer.store),
                  style: gs(16,
                      weight: 600, lineHeight: 22 / 16, color: C.onSurface),
                ),
                if (owned != null || best || freeUntil != null)
                  Text(
                    owned != null
                        ? 'In your library'
                        : freeUntil != null
                            ? 'Free until ${storeDate(freeUntil)}'
                            : 'Lowest price',
                    style: gs(14, lineHeight: 20 / 14, color: C.primary),
                  ),
              ],
            ),
          ),
          PriceTag(offer: offer, size: 16),
          const SizedBox(width: 20),
          if (owned != null)
            CssButton(
              label: 'Open in library',
              kind: CssButtonKind.tonal,
              onTap: () => widget.onOpenGame(owned.id, 'store-${offer.key}'),
            )
          else
            CssButton(
              label: offer.price == null || offer.freeFrom != null
                  ? 'View on ${storeLabel(offer.store)}'
                  : offer.price!.free
                      ? 'Get on ${storeLabel(offer.store)}'
                      : 'Buy on ${storeLabel(offer.store)}',
              icon: 'open_in_new',
              iconSize: 18,
              kind: best ? CssButtonKind.filled : CssButtonKind.tonal,
              onTap: () => _buy(offer),
            ),
        ],
      ),
    );
  }

  Widget _screenshots(List<String> urls) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 16.0;
        final width =
            ((constraints.maxWidth - spacing * 2) / 3).floorToDouble();
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final url in urls)
              SizedBox(
                width: width,
                height: width * 9 / 16,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(S.l),
                  child: ColoredBox(
                    color: C.surfaceContainerHigh,
                    child: ArtImage(url: url),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
