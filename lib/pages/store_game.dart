import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_detail/achievement_sets.dart' show storeLabel;
import '../game_detail/store_showcase.dart';
import '../game_library.dart';
import '../interests.dart';
import '../notifications.dart';
import '../platform.dart' show PlatformExceptionText, errorText, openExternalUrl;
import '../price_record.dart';
import '../steam.dart'
    show OverlayBlock, addFreeSteamGame, steamPlayersNow;
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/gift_dialog.dart';
import 'dialogs/reviews_dialog.dart';
import 'friends_of_game.dart';
import 'playtest_card.dart';
import 'reader.dart' show openInside;
import 'store_bundle.dart';
import 'store_cart.dart';
import 'store_extras.dart';
import 'store_game_parts.dart';
import 'store_offer_card.dart';
import 'wish_button.dart';

class StoreGameView extends StatefulWidget {
  const StoreGameView({
    super.key,
    required this.offer,
    required this.country,
    required this.store,
    required this.games,
    required this.onHome,
    required this.onOpenGame,
    this.onBrowse,
    this.openUrl = openExternalUrl,
    this.wishes = false,
    this.onOffer,
    this.onAdded,
    this.addFree = addFreeSteamGame,
    this.queue,
    this.onNext,
    this.players = steamPlayersNow,
  });

  /// Its place among the games shown one after the other, and how many.
  final (int, int)? queue;
  final VoidCallback? onNext;

  /// How many play it right now, in words.
  final Future<String> Function(int appid) players;

  /// Another game was picked on this page.
  final ValueChanged<StoreOffer>? onOffer;

  /// The account got a new game.
  final VoidCallback? onAdded;
  final Future<void> Function(int appid, String title) addFree;

  /// Whether the user has a wishlist and a cart to put it in.
  final bool wishes;

  final StoreOffer offer;
  final String country;
  final Storefront store;
  final List<Game> games;
  final VoidCallback onHome;
  final void Function(int id, String trigger) onOpenGame;
  final ValueChanged<StoreQuery>? onBrowse;
  final Future<bool> Function(String url) openUrl;

  @override
  State<StoreGameView> createState() => _StoreGameViewState();
}

class _StoreGameViewState extends State<StoreGameView> {
  StoreGameDetails? _details;
  StoreOffer? _other;
  bool _loading = true;
  bool _adding = false;
  bool _added = false;
  String _error = '';

  /// Earlier prices by offer.
  Map<String, List<SeenPrice>> _seen = const {};

  LowestPrice? _lowest;
  SteamStoreInfo? _info;
  SteamShowcase? _showcase;
  ({int positive, int all})? _recent;
  String _players = '';
  int? _asked;

  @override
  void initState() {
    super.initState();
    if (widget.offer.steamAppId case final appid?) _loadSteam(appid);
    _load();
  }

  /// What only Steam knows. Each part shows up as soon as it is there, and the
  /// page is complete without any of them.
  void _loadSteam(int appid) {
    if (_asked == appid) return;
    _asked = appid;
    final store = widget.store;
    void take<T>(Future<T> load, void Function(T) set) => unawaited(load.then(
          (value) {
            if (mounted) setState(() => set(value));
          },
          onError: (_) {},
        ));
    take(store.steamInfo(appid, widget.country), (info) => _info = info);
    take(store.steamShowcase(appid, widget.country),
        (showcase) => _showcase = showcase);
    take(store.recentReviews(appid), (recent) => _recent = recent);
    take(widget.players(appid), (players) => _players = players);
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
    if (_appid case final appid?) {
      _loadSteam(appid);
      unawaited(_loadLowest(appid));
    }
    await priceRecord.add(_offers);
    final seen = {
      for (final offer in _offers) offer.key: await priceRecord.of(offer),
    };
    if (mounted) setState(() => _seen = seen);
  }

  /// The page is complete without it, so nothing is said when it fails.
  Future<void> _loadLowest(int appid) async {
    try {
      final lowest = await widget.store.lowestPrice(appid);
      if (mounted) setState(() => _lowest = lowest);
    } on PlatformExceptionText {
      // SteamDB still knows it.
    }
  }

  /// Whether the running Steam can add it without its store page.
  bool _addable(StoreOffer offer) =>
      widget.wishes &&
      offer.steamAppId != null &&
      offer.freeFrom == null &&
      (offer.price?.free ?? false);

  Future<void> _buy(StoreOffer offer) async {
    final appid = offer.steamAppId;
    // The running Steam can add what is free. Everything else is bought on
    // the store's own page.
    if (appid != null && _addable(offer)) {
      if (_adding) return;
      setState(() => _adding = true);
      try {
        await widget.addFree(appid, offer.title);
        _added = true;
        notifications.notify(
          title: offer.title,
          body: 'It is in your Steam library now.',
          icon: 'add',
        );
        widget.onAdded?.call();
      } catch (error) {
        notifications.notify(
          title: 'Could not add ${offer.title}',
          body: errorText(error),
          icon: 'error',
        );
      } finally {
        if (mounted) setState(() => _adding = false);
      }
      return;
    }
    await _open(offer.url, storeLabel(offer.store));
  }

  Future<void> _open(String url, String site) async {
    if (await widget.openUrl(url)) return;
    notifications.notify(
      title: site,
      body: 'Could not open the page in your browser.',
      icon: 'error',
    );
  }

  /// What was tapped, with the price from the store page when the list did not
  /// say in which currency its own is.
  StoreOffer get _offer {
    final listed = widget.offer;
    final page = _details?.offer;
    final price = listed.price;
    return page != null &&
            page.key == listed.key &&
            page.price != null &&
            (price == null || price.currency.isEmpty)
        ? page
        : listed;
  }

  List<StoreOffer> get _offers => [_offer, ?_other]
    ..sort((a, b) => b.store.compareTo(a.store));

  int? get _appid => _offer.steamAppId ?? _other?.steamAppId;

  void _showCart() => unawaited(showDialog<void>(
        context: context,
        barrierColor: fade(C.scrim, 0.65),
        builder: (context) => CartDialog(
          store: widget.store,
          country: widget.country,
          openUrl: widget.openUrl,
        ),
      ));

  /// Puts an edition into the Steam cart, or opens the store's page when the
  /// running Steam cannot.
  Future<void> _toCart(StoreOffer offer, int? package) async {
    if (!widget.wishes || package == null) return _buy(offer);
    if (storeCart.holds(package)) return _showCart();
    if (_adding) return;
    setState(() => _adding = true);
    try {
      await storeCart.add(package, widget.country);
      if (mounted) _showCart();
    } catch (_) {
      await _open(offer.url, storeLabel(offer.store));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  void _gift(int appid, StorePackage package) => unawaited(showDialog<void>(
        context: context,
        barrierColor: fade(C.scrim, 0.65),
        builder: (context) => GiftDialog(
          appid: appid,
          package: package.id,
          title: package.name,
          country: widget.country,
          openUrl: widget.openUrl,
        ),
      ));

  void _reviews(int appid, {bool write = false}) => unawaited(showDialog<void>(
        context: context,
        barrierColor: fade(C.scrim, 0.65),
        builder: (context) => ReviewsDialog(
          appid: appid,
          title: _offer.title,
          country: widget.country,
          store: widget.store,
          openUrl: widget.openUrl,
          write: write,
        ),
      ));

  Widget _crumbs(StoreOffer offer) {
    final genre = _info?.tags.firstOrNull;
    final browse = widget.onBrowse;
    return Row(
      spacing: 8,
      children: [
        StoreLink('All games', onTap: widget.onHome, color: C.onSurfaceVariant),
        if (genre != null && browse != null) ...[
          CssText('›', style: gs(13, color: C.onSurfaceVariant)),
          StoreLink(
            '${genre.name} games',
            color: C.onSurfaceVariant,
            onTap: () => browse(StoreQuery(tags: [genre])),
          ),
        ],
        CssText('›', style: gs(13, color: C.onSurfaceVariant)),
        Expanded(
          child: CssText.raw(
            offer.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: gs(13, lineHeight: 1.45, color: C.onSurface),
          ),
        ),
      ],
    );
  }

  Widget _stage(StoreOffer offer) {
    final showcase = _showcase;
    if (showcase != null &&
        (showcase.trailers.isNotEmpty || showcase.screenshots.isNotEmpty) &&
        !css.hidden('store-showcase')) {
      return ShowcaseStage(game: showcase);
    }
    // As large as what comes, so that nothing jumps.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .62,
          ),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(S.m),
              child: OfferArt(offer: offer, shape: OfferShape.large),
            ),
          ),
        ),
        if (_loading) const SizedBox(height: 124 * 9 / 16),
      ],
    );
  }

  Widget _main(StoreOffer offer, bool wide) {
    final description = offer.description.isNotEmpty
        ? offer.description
        : _details?.offer.description ?? '';
    final summary = GameSummary(
      offer: offer,
      description: description,
      details: _details,
      info: _info,
      recent: _recent,
      onBrowse: widget.onBrowse,
    );
    return CssBox(
      'store-game',
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: C.surfaceContainer,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _stage(offer)),
                const SizedBox(width: 18),
                SizedBox(width: 324, child: summary),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 18,
              children: [_stage(offer), summary],
            ),
    );
  }

  /// Wishlist, follow and ignore, and the way through the queue.
  Widget? _actions(StoreOffer offer) {
    final appid = _appid;
    final queue = widget.queue;
    final mine = widget.wishes && appid != null;
    if (!mine && queue == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        spacing: 8,
        children: [
          if (mine) ...[
            if (!widget.games.any((game) => game.id == -appid))
              WishButton(
                key: ValueKey(appid),
                appid: appid,
                title: offer.title,
              ),
            Expanded(child: _InterestButtons(appid: appid, title: offer.title)),
          ] else
            const Spacer(),
          if (queue case (final at, final of))
            CssButton(
              label: at < of ? 'Next in queue ($at of $of)' : 'Finish the queue',
              icon: 'arrow_forward',
              iconSize: 20,
              onTap: widget.onNext,
            ),
        ],
      ),
    );
  }

  Widget _ownedBanner(Game game, StoreOffer offer) => CssBox(
        'store-owned',
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(20, 12, 14, 12),
        decoration: BoxDecoration(
          color: C.secondaryContainer,
          borderRadius: BorderRadius.circular(S.l),
        ),
        child: Row(
          children: [
            StoreIcon(offer.store, size: 24),
            const SizedBox(width: 16),
            Expanded(
              child: CssText(
                '${offer.title} is already in your '
                '${storeLabel(offer.store)} library'
                '${game.playtime == null ? '' : ' · ${game.playtime} played'}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: gs(15,
                    weight: 600,
                    lineHeight: 1.4,
                    color: C.onSecondaryContainer),
              ),
            ),
            const SizedBox(width: 12),
            CssButton(
              label: 'Open in library',
              onTap: () => widget.onOpenGame(game.id, 'store-${offer.key}'),
            ),
          ],
        ),
      );

  Widget _small(String text, {Color? color}) => CssText(
        text,
        style: gs(13, lineHeight: 1.45, color: color ?? C.onSurfaceVariant),
      );

  /// Every way to buy it in the store of [offer].
  List<Widget> _boxes(StoreOffer offer, {required bool best}) {
    final owned = ownedGame(offer, widget.games);
    if (owned != null) return [_ownedBanner(owned, offer)];
    final label = storeLabel(offer.store);
    final steam = offer.store == 'Steam';
    final free = offer.price?.free ?? false;
    final until = offer.freeUntil;
    final packages = steam && !free && offer.freeFrom == null
        ? _info?.packages ?? const <StorePackage>[]
        : const <StorePackage>[];
    final notes = [
      if (until != null)
        _small('Free until ${storeDate(until)}', color: C.primary)
      else if (best)
        _small('Lowest price', color: C.primary),
      if (_seen[offer.key] case final seen? when seen.length > 1)
        _SeenPrices(seen),
    ];
    if (packages.isEmpty) {
      final sold = offer.price != null && offer.freeFrom == null;
      final package = steam && !free ? _info?.giftPackage : null;
      final cart = sold && widget.wishes && package != null;
      return [
        PurchaseBox(
          title: !sold
              ? offer.soon || (_details?.soon ?? false)
                  ? '${offer.title} is not out yet'
                  : offer.title
              : free
                  ? 'Get ${offer.title}'
                  : 'Buy ${offer.title}',
          offer: offer,
          notes: notes,
          main: best || steam,
          enabled: !_adding && !(_added && _addable(offer)),
          button: !sold
              ? 'View on $label'
              : _addable(offer)
                  ? _added
                      ? 'In your library'
                      : _adding
                          ? 'Adding…'
                          : 'Add to library'
              : free
                  ? 'Get on $label'
                  : cart
                      ? storeCart.holds(package)
                          ? 'In your cart'
                          : 'Add to cart'
                      : 'Buy on $label',
          icon: cart || _addable(offer) ? null : 'open_in_new',
          onTap: () => unawaited(cart ? _toCart(offer, package) : _buy(offer)),
        ),
      ];
    }
    return [
      for (final (index, package) in packages.indexed)
        PurchaseBox(
          key: ValueKey(package.id),
          title: 'Buy ${package.name}',
          offer: StoreOffer(
            store: offer.store,
            id: offer.id,
            title: package.name,
            url: offer.url,
            price: package.price,
          ),
          notes: [
            if (package.until case final until?)
              _small('Special promotion! Offer ends ${storeDate(until)}',
                  color: C.primary),
            if (index == 0) ...notes,
          ],
          extra: package.giftable && widget.wishes
              ? CssTip(
                  message: 'Give it to a friend',
                  child: CssButton(
                    label: 'Gift',
                    icon: 'redeem',
                    iconSize: 18,
                    kind: CssButtonKind.text,
                    onTap: () => _gift(_appid!, package),
                  ),
                )
              : null,
          main: index == 0,
          enabled: !_adding,
          button: !widget.wishes
              ? 'Buy on $label'
              : storeCart.holds(package.id)
                  ? 'In your cart'
                  : 'Add to cart',
          icon: widget.wishes ? null : 'open_in_new',
          onTap: () => unawaited(_toCart(offer, package.id)),
        ),
    ];
  }

  Widget _text(int appid) {
    final about = _showcase?.about ?? const <OverlayBlock>[];
    final addons = _details?.addons ?? const <int>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (about.any((block) => block.type != 'img') &&
            !css.hidden('store-about'))
          CssBox(
            'store-about',
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: C.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(S.l),
            ),
            child: ShowcaseText(about),
          ),
        if (addons.isNotEmpty && !css.hidden('store-addons'))
          LoadsNear(
            load: () => widget.store
                .foundGames(addons.take(30).toList(), widget.country),
            builder: (context, addons) => AddonCard(
              addons,
              onOpen: widget.onOffer ??
                  (offer) => unawaited(_open(offer.url, 'Steam')),
            ),
          ),
        if (!css.hidden('requirements'))
          LoadsNear(
            load: () => widget.store.requirements(appid),
            builder: (context, needs) => RequirementsCard(needs),
          ),
      ],
    );
  }

  Widget _facts(int appid) {
    void Function() inside(String url) =>
        () => unawaited(openInside(context, url));
    final hub = 'https://steamcommunity.com/app/$appid';
    final website = _details?.website ?? '';
    return GameFacts(
      details: _details,
      players: _players,
      onBrowse: widget.onBrowse,
      links: [
        ('forum', 'Discussions', inside('$hub/discussions/')),
        ('menu_book', 'Guides', inside('$hub/guides/')),
        ('image', 'Art and screenshots', inside('$hub/images/')),
        (
          'schedule',
          'News and updates',
          inside('https://store.steampowered.com/news/app/$appid'),
        ),
        if (website.startsWith('http'))
          (
            'public',
            'Website',
            () => unawaited(_open(website, _offer.title)),
          ),
        (
          'open_in_new',
          'Page on Steam',
          () => unawaited(_open(steamStoreUrl(appid), 'Steam')),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => ListenableBuilder(
          listenable: storeCart,
          builder: (context, _) => _page(box.maxWidth >= 860),
        ),
      );

  Widget _page(bool wide) {
    final offer = _offer;
    final offers = _offers;
    final cheapest = cheapestOffer(offers);
    final appid = _appid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _crumbs(offer),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: CssText.raw(
                offer.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: gs(28,
                    weight: 600,
                    lineHeight: 1.25,
                    letterSpacingEm: -0.02,
                    color: C.onSurface),
              ),
            ),
            if (appid != null) ...[
              const SizedBox(width: 16),
              CssButton(
                label: 'Community hub',
                kind: CssButtonKind.tonal,
                onTap: () => unawaited(openInside(
                    context, 'https://steamcommunity.com/app/$appid/')),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        _main(offer, wide),
        ?_actions(offer),
        const SizedBox(height: 20),
        if ((appid, _info?.playtest) case (final appid?, final playtest?)
            when widget.wishes)
          PlaytestCard(
            key: ValueKey('playtest-$playtest'),
            appid: appid,
            playtest: playtest,
            title: offer.title,
          ),
        if (_info?.demoOf case final game?)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: CssButton(
                label: 'See the full game',
                icon: 'arrow_forward',
                iconSize: 20,
                kind: CssButtonKind.tonal,
                onTap: () =>
                    unawaited(openInside(context, steamStoreUrl(game))),
              ),
            ),
          ),
        if (_info?.demos.firstOrNull case final demo? when widget.wishes)
          DemoCard(
            key: ValueKey('demo-$demo'),
            demo: demo,
            title: offer.title,
            games: widget.games,
            onOpenGame: widget.onOpenGame,
            add: widget.addFree,
            onAdded: widget.onAdded,
          ),
        for (final item in offers) ..._boxes(item, best: item == cheapest),
        if (_info?.bundles case final bundles? when bundles.isNotEmpty)
          BundlesOfGame(bundles),
        if (appid != null) ...[
          SteamDbRow(appid: appid, lowest: _lowest),
          const SizedBox(height: 12),
        ],
        CssText(
          _loading
              ? 'Comparing prices…'
              : _error.isNotEmpty
                  ? _error
                  : _other == null
                      ? '${storeLabel(offer.store == 'Steam' ? 'Epic' : 'Steam')} '
                          'has no game with this exact title.'
                      : 'You pay on the store’s own site, in your browser.',
          style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
        ),
        if (appid != null) ...[
          const SizedBox(height: 4),
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _text(appid)),
                const SizedBox(width: 12),
                SizedBox(width: 304, child: _facts(appid)),
              ],
            )
          else ...[
            _text(appid),
            _facts(appid),
          ],
          if (widget.wishes && !css.hidden('friends-of-game'))
            FriendsOfGameCard(
              key: ValueKey('friends-$appid'),
              appid: appid,
              title: offer.title,
              compare: widget.games.any((game) => game.id == -appid),
            ),
          if (!css.hidden('curators'))
            LoadsNear(
              load: () async => [
                for (final curator in await widget.store.curators(appid: appid))
                  if (curator.picks.any((pick) => pick.appid == appid)) curator,
              ],
              builder: (context, curators) => CuratorsCard(curators, appid),
            ),
          if (!css.hidden('similar-games'))
            LoadsNear(
              load: () => widget.store.similar(appid, widget.country),
              builder: (context, offers) => SimilarGames(
                offers,
                onOpen: widget.onOffer ??
                    (offer) => unawaited(openInside(context, offer.url)),
                owned: (offer) => ownedGame(offer, widget.games) != null,
              ),
            ),
          if (!css.hidden('store-reviews'))
            LoadsNear(
              load: () =>
                  widget.store.steamReviews(appid, ReviewSection.languages),
              builder: (context, reviews) => ReviewSection(
                appid: appid,
                store: widget.store,
                first: reviews,
                info: _info,
                onAll: () => _reviews(appid),
                onWrite: widget.wishes &&
                        widget.games.any((game) => game.id == -appid)
                    ? () => _reviews(appid, write: true)
                    : null,
              ),
            ),
        ],
      ],
    );
  }
}

/// Follows a game, or keeps it out of the store.
class _InterestButtons extends StatelessWidget {
  const _InterestButtons({required this.appid, required this.title});

  final int appid;
  final String title;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: interests,
        builder: (context, _) {
          final follows = interests.follows(appid);
          final ignores = interests.ignores(appid);
          return Wrap(
            spacing: 4,
            children: [
              CssTip(
                message: 'Its news show up in your library. Only in Tintcade.',
                child: CssButton(
                  label: follows ? 'Following' : 'Follow',
                  icon: follows ? 'check' : 'add',
                  iconSize: 18,
                  kind: CssButtonKind.text,
                  onTap: () => unawaited(interests.follow(appid, !follows)),
                ),
              ),
              CssTip(
                message: ignores
                    ? 'Show it in the store again.'
                    : 'Keeps it out of the store. Only in Tintcade.',
                child: CssButton(
                  label: ignores ? 'Not interested: on' : 'Not interested',
                  icon: 'visibility_off',
                  iconSize: 18,
                  kind: CssButtonKind.text,
                  onTap: () => unawaited(interests.ignore(appid, !ignores)),
                ),
              ),
            ],
          );
        },
      );
}

/// The lowest of the prices Tintcade came across, and all of them on hover.
class _SeenPrices extends StatelessWidget {
  const _SeenPrices(this.prices);

  final List<SeenPrice> prices;

  static String _day(SeenPrice seen) =>
      '${storeDate(seen.day)}, ${seen.day.year}';

  @override
  Widget build(BuildContext context) {
    final low = lowestSeen(prices)!;
    final now = low.price.current == prices.last.price.current;
    return CssTip(
      message: [
        'Prices seen in Tintcade',
        for (final seen in prices) '${_day(seen)}: ${seen.price.label}',
      ].join('\n'),
      child: CssText(
        now
            ? 'As low as Tintcade has seen it'
            : 'Lowest seen: ${low.price.label} on ${_day(low)}',
        style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
      ),
    );
  }
}
