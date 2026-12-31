import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_library.dart';
import '../notifications.dart';
import '../platform.dart' show openExternalUrl;
import '../steam.dart' show addFreeSteamGame;
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/steam_loader.dart';
import 'reader.dart';
import 'store_cart.dart';
import 'store_game_parts.dart';
import 'store_offer_card.dart';

/// The bundle or package of a link to Steam's store.
({int id, bool package})? storeLinkBundle(String url) {
  final found =
      RegExp(r'^https?://store\.steampowered\.com/(bundle|sub)/(\d+)(?:[/?#]|$)')
          .firstMatch(url);
  return found == null
      ? null
      : (id: int.parse(found[2]!), package: found[1] == 'sub');
}

/// What is in a bundle and what it costs, as a page of its own.
class StoreBundleView extends StatelessWidget {
  const StoreBundleView({
    super.key,
    required this.id,
    required this.package,
    required this.country,
    required this.games,
    this.store,
    this.cart,
    this.openUrl = openExternalUrl,
  });

  final int id;

  /// Whether it is one of Steam's packages.
  final bool package;
  final String country;
  final List<Game> games;
  final Storefront? store;
  final StoreCart? cart;
  final Future<bool> Function(String url) openUrl;

  @override
  Widget build(BuildContext context) => SteamLoader(
        load: () =>
            (store ?? storefront).bundle(id, country, package: package),
        builder: (context, bundle, _) => bundle == null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 14,
                  children: [
                    const SteamHint('Steam does not sell this here.'),
                    CssButton(
                      label: 'Open in browser',
                      kind: CssButtonKind.tonal,
                      onTap: () => unawaited(openUrl(
                        StoreBundle(id: id, name: '', package: package).url,
                      )),
                    ),
                  ],
                ),
              )
            : SingleChildScrollView(
                padding: EdgeInsets.only(bottom: InsideScope.bottomOf(context)),
                child: _Bundle(this, bundle),
              ),
      );
}

class _Bundle extends StatefulWidget {
  const _Bundle(this.view, this.bundle);

  final StoreBundleView view;
  final StoreBundle bundle;

  @override
  State<_Bundle> createState() => _BundleState();
}

class _BundleState extends State<_Bundle> {
  bool _busy = false;

  StoreBundle get _bundle => widget.bundle;
  StoreCart get _cart => widget.view.cart ?? storeCart;

  /// What the cart knows it by.
  int get _package => _bundle.package ? _bundle.id : -_bundle.id;

  void _showCart() => unawaited(showDialog<void>(
        context: context,
        barrierColor: fade(C.scrim, 0.65),
        builder: (context) => CartDialog(
          store: widget.view.store ?? storefront,
          country: widget.view.country,
          cart: _cart,
          openUrl: widget.view.openUrl,
        ),
      ));

  Future<void> _buy() async {
    if (_cart.holds(_package)) return _showCart();
    setState(() => _busy = true);
    try {
      await _cart.add(_package, widget.view.country);
      if (mounted) _showCart();
    } catch (_) {
      // Steam is closed, or only sells it on its page.
      if (!await widget.view.openUrl(_bundle.url)) {
        notifications.notify(
          title: _bundle.name,
          body: 'Could not open the page in your browser.',
          icon: 'error',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  StoreOffer get _offer => StoreOffer(
        store: 'Steam',
        id: '${_bundle.id}',
        title: _bundle.name,
        url: _bundle.url,
        image: _bundle.image,
        price: _bundle.price,
      );

  Widget _small(String text) => CssText(
        text,
        style: gs(13, lineHeight: 1.45, color: C.onSurfaceVariant),
      );

  @override
  Widget build(BuildContext context) {
    final bundle = _bundle;
    final owned = bundle.games
        .where((game) => ownedGame(game, widget.view.games) != null)
        .length;
    return ListenableBuilder(
      listenable: _cart,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CssText.raw(
            bundle.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: gs(28, weight: 600, lineHeight: 1.25, color: C.onSurface),
          ),
          const SizedBox(height: 14),
          if (bundle.description.isNotEmpty) ...[
            CssText.raw(
              bundle.description,
              style:
                  gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
          ],
          PurchaseBox(
            title: bundle.price == null
                ? '${bundle.name} is not sold right now'
                : 'Buy ${bundle.name}',
            offer: _offer,
            main: true,
            enabled: !_busy,
            notes: [
              if (bundle.until case final until?)
                _small('Special promotion! Offer ends ${storeDate(until)}'),
              if (bundle.percent > 0)
                _small('${bundle.percent}% off for buying all of it together'),
              if (owned > 0)
                _small(bundle.package
                    ? 'You have $owned of these games. The price stays the '
                        'same.'
                    : 'You have $owned of these games. Steam takes them off '
                        'the price.'),
            ],
            button: bundle.price == null
                ? 'View on Steam'
                : _cart.holds(_package)
                    ? 'In your cart'
                    : 'Add to cart',
            onTap: bundle.price == null
                ? () => unawaited(widget.view.openUrl(bundle.url))
                : () => unawaited(_buy()),
          ),
          const SizedBox(height: 8),
          CssText(
            bundle.games.length == 1
                ? '1 item in it'
                : '${bundle.games.length} items in it',
            style: gs(20, weight: 500, lineHeight: 1.4, color: C.onSurface),
          ),
          const SizedBox(height: 10),
          for (final game in bundle.games)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _Item(
                game: game,
                owned: ownedGame(game, widget.view.games) != null,
              ),
            ),
        ],
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({required this.game, required this.owned});

  final StoreOffer game;
  final bool owned;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: () => unawaited(openInside(context, game.url)),
        focusRadius: S.m,
        semanticLabel: game.title,
        builder: (context, state) => CssBox(
          'bundle-item',
          height: 70,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: state.hovered || state.pressed
                ? C.surfaceContainerHighest
                : C.surfaceContainer,
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: Row(
            children: [
              SizedBox(width: 150, height: 70, child: OfferArt(offer: game)),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText.raw(
                      game.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(15,
                          weight: 600, lineHeight: 1.4, color: C.onSurface),
                    ),
                    if (owned)
                      CssText('In your library',
                          style: gs(12, lineHeight: 1.4, color: C.primary)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              PriceTag(offer: game),
              const SizedBox(width: 16),
            ],
          ),
        ),
      );
}

/// Gets a demo and starts its download.
class DemoCard extends StatefulWidget {
  const DemoCard({
    super.key,
    required this.demo,
    required this.title,
    required this.games,
    required this.onOpenGame,
    this.add = addFreeSteamGame,
    this.onAdded,
  });

  /// The app of the demo, and what its game is called.
  final int demo;
  final String title;
  final List<Game> games;
  final void Function(int id, String trigger) onOpenGame;
  final Future<void> Function(int appid, String title) add;
  final VoidCallback? onAdded;

  @override
  State<DemoCard> createState() => _DemoCardState();
}

class _DemoCardState extends State<DemoCard> {
  bool _busy = false;
  bool _added = false;

  String get _name => '${widget.title} Demo';

  Future<void> _get() async {
    setState(() => _busy = true);
    final done =
        await steamChange(_name, () => widget.add(widget.demo, _name));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _added = done;
    });
    if (!done) return;
    widget.onAdded?.call();
    readerLinks.install?.call(Game(
      id: -widget.demo,
      name: _name,
      store: 'Steam',
      installed: false,
      favorite: false,
      art: GameArt(),
      description: '',
      genres: const [],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final owned = widget.games.any((game) => game.id == -widget.demo);
    return CssBox(
      'demo',
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Row(
        spacing: 12,
        children: [
          Expanded(
            child: CssText(
              'Try the demo of ${widget.title}',
              style: gs(16, weight: 500, lineHeight: 1.4, color: C.onSurface),
            ),
          ),
          CssButton(
            label: owned
                ? 'Open in library'
                : _busy
                    ? 'Adding…'
                    : _added
                        ? 'In your library'
                        : 'Install demo',
            icon: owned ? null : 'download',
            iconSize: 20,
            kind: CssButtonKind.tonal,
            enabled: !_busy && (owned || !_added),
            onTap: owned
                ? () => widget.onOpenGame(
                    -widget.demo, 'store-demo-${widget.demo}')
                : () => unawaited(_get()),
          ),
        ],
      ),
    );
  }
}

/// The bundles that have a game in them.
class BundlesOfGame extends StatelessWidget {
  const BundlesOfGame(this.bundles, {super.key});

  final List<StoreBundle> bundles;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final bundle in bundles.take(3))
            PurchaseBox(
              key: ValueKey(bundle.id),
              title: bundle.name,
              offer: StoreOffer(
                store: 'Steam',
                id: '${bundle.id}',
                title: bundle.name,
                url: bundle.url,
                price: bundle.price,
              ),
              notes: [
                CssText(
                  bundle.percent > 0
                      ? 'A bundle that takes ${bundle.percent}% off for buying '
                          'all of it together'
                      : 'A bundle with this game in it',
                  style:
                      gs(13, lineHeight: 1.45, color: C.onSurfaceVariant),
                ),
              ],
              button: 'What is in it',
              onTap: () => unawaited(openInside(context, bundle.url)),
            ),
        ],
      );
}
