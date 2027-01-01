import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:material_ui/material_ui.dart';

import '../app_history.dart';
import '../css.dart';
import '../config.dart';
import '../game_library.dart';
import '../interests.dart';
import '../notifications.dart';
import '../platform.dart' show errorText;
import '../price_record.dart';
import '../steam.dart' show steamLikes;
import '../steam_wallet.dart';
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'reader.dart';
import 'dialogs/awards_dialog.dart';
import 'dialogs/points_dialog.dart';
import 'own_steam.dart';
import 'store_calendar.dart';
import 'dialogs/picker_dialog.dart';
import 'dialogs/tag_dialog.dart';
import 'store_bar.dart';
import 'store_browse.dart';
import 'store_cart.dart';
import 'store_game.dart';
import 'store_hover.dart';
import 'store_front.dart';
import 'steam_panel.dart' show thousands;
import 'store_offer_card.dart';
import 'wish_button.dart';

/// The region the wallet belongs to, or the system's.
String walletCountry(SteamWalletModel wallet) => resolveStoreCountry(
      wallet: wallet.value.wallet?.country,
      balance: wallet.value.wallet?.balance,
      system: PlatformDispatcher.instance.locale.countryCode,
    );

/// A page of the store that was opened: a list, a game, or the front page when
/// it is neither.
class _Place {
  _Place({
    this.list,
    this.offer,
    this.wishes = false,
    this.queue,
    this.calendar = false,
  });

  final BrowseModel? list;
  final StoreOffer? offer;

  /// Whether the list is the user's wishlist.
  final bool wishes;

  final bool calendar;

  bool get front => list == null && offer == null && !calendar;

  /// Its place in the discovery queue.
  final int? queue;

  /// How far it was scrolled when it was left.
  double offset = 0;
}

class DiscoverView extends StatefulWidget {
  const DiscoverView({
    super.key,
    required this.active,
    required this.config,
    required this.onChange,
    required this.games,
    required this.wallet,
    required this.onOpenGame,
    this.onAdded,
    this.onMove,
    this.shop = 'Steam',
    this.store,
  });

  /// Which of the stores it is: Steam or Epic.
  final String shop;

  /// Nothing is requested before the page is first shown.
  final bool active;
  final Config config;
  final ValueChanged<Config> onChange;
  final List<Game> games;
  final SteamWalletModel wallet;
  final void Function(int id, String trigger) onOpenGame;

  /// The account got a new game.
  final VoidCallback? onAdded;
  final ValueChanged<bool>? onMove;
  final Storefront? store;

  @override
  State<DiscoverView> createState() => DiscoverViewState();
}

class DiscoverViewState extends State<DiscoverView> {
  final _search = TextEditingController();
  bool _started = false;

  StoreResults<StoreSection>? _sections;
  int _sectionsRequest = 0;

  /// The way here, with the page that is shown last.
  List<_Place> _trail = [_Place()];
  static const _longestTrail = 30;

  /// The games that are shown one after the other.
  List<StoreOffer> _queue = const [];
  bool _queueing = false;

  /// The region the shown prices were requested for.
  String _loadedCountry = '';

  _Place get _place => _trail.last;

  Storefront get _store => widget.store ?? storefront;
  String get _automaticCountry => walletCountry(widget.wallet);
  String get _country => widget.config.storeCountry.isEmpty
      ? _automaticCountry
      : widget.config.storeCountry;
  bool get _steam => widget.shop != 'Epic';
  bool get _account => widget.config.stores.contains('Steam');
  bool get _wishing => _steam && _account;

  @override
  void initState() {
    super.initState();
    widget.wallet.addListener(_onWallet);
    interests.addListener(_onInterests);
    _start();
  }

  @override
  void didUpdateWidget(covariant DiscoverView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wallet != widget.wallet) {
      oldWidget.wallet.removeListener(_onWallet);
      widget.wallet.addListener(_onWallet);
    }
    if (oldWidget.shop != widget.shop) {
      final words = _place.list?.words ?? '';
      _forget();
      if (_started) {
        // The same words in the other store.
        if (words.isNotEmpty) _trail.add(_Place(list: _searchFor(words)));
        _reload();
        return;
      }
    }
    if (!_started) {
      _start();
      return;
    }
    if (_loadedCountry != _country) _reload();
  }

  @override
  void dispose() {
    widget.wallet.removeListener(_onWallet);
    interests.removeListener(_onInterests);
    _forget();
    _search.dispose();
    super.dispose();
  }

  void _start() {
    if (!widget.active) return;
    _started = true;
    _reload();
  }

  void _onInterests() {
    if (_started && _steam) setState(() {});
  }

  void _onWallet() {
    if (_started && _loadedCountry != _country) setState(_reload);
  }

  void _reload() {
    _loadedCountry = _country;
    readerLinks.country = _country;
    if (_account) {
      unawaited(interests.load());
      unawaited(storeCart.load(_country));
    }
    unawaited(_loadSections());
  }

  /// Leaves all pages but the front page.
  void _forget() {
    for (final place in _trail) {
      place.list?.dispose();
    }
    _trail = [_Place()];
    appHistory.leave(this);
  }

  bool back() {
    if (_trail.length < 2) return false;
    _back();
    return true;
  }

  void _show(List<_Place> trail) {
    if (!mounted) return;
    widget.onMove?.call(trail.length < _trail.length);
    _place.offset = Scrollable.maybeOf(context)?.position.pixels ?? 0;
    setState(() => _trail = trail);
    if (_place.front) _search.clear();
    _scrollTo(_place.offset);
  }

  void _go(_Place place) {
    widget.onMove?.call(false);
    _place.offset = Scrollable.maybeOf(context)?.position.pixels ?? 0;
    if (appHistory.hosted) {
      final from = _trail;
      final to = [..._trail, place];
      // The first one is the front page.
      if (to.length > _longestTrail) to.removeAt(1);
      appHistory.add(HistoryStep(
        owner: this,
        back: () => _show(from),
        forward: () => _show(to),
        forgotten: () => place.list?.dispose(),
      ));
      setState(() => _trail = to);
      _scrollTo(0);
      return;
    }
    setState(() {
      _trail.add(place);
      if (_trail.length > _longestTrail) {
        // The first one is the front page.
        _trail.removeAt(1).list?.dispose();
      }
    });
    _scrollTo(0);
  }

  void _back() {
    if (_trail.length < 2) return;
    if (identical(appHistory.last?.owner, this)) return appHistory.back();
    if (appHistory.hosted) {
      // Something else was opened since: this is a step of its own.
      final (from, to) = (_trail, _trail.sublist(0, _trail.length - 1));
      appHistory.add(HistoryStep(
        owner: this,
        back: () => _show(from),
        forward: () => _show(to),
      ));
      return _show(to);
    }
    widget.onMove?.call(true);
    final left = _trail.last;
    setState(() => _trail.removeLast());
    // Not while its page is still shown.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => left.list?.dispose());
    if (_place.front) _search.clear();
    _scrollTo(_place.offset);
  }

  /// Back to the front page.
  void _home() {
    _search.clear();
    if (_place.front) {
      _scrollTo(0);
      return;
    }
    _go(_Place());
  }

  void _browse(StoreQuery query) =>
      _go(_Place(list: BrowseModel(_store, query)));

  BrowseModel _searchFor(String words) => _steam
      ? BrowseModel(_store, StoreQuery(term: words))
      : BrowseModel.fixed(
          _store,
          'Results for “$words”',
          (country) async => [
            for (final offer in await _store.search(words, country, 'Epic'))
              FoundGame(
                offer,
                releasedAt: offer.released,
                released: switch (offer.released) {
                  final day? when day.year < 2090 =>
                    '${storeDate(day)}, ${day.toLocal().year}',
                  _ => '',
                },
              ),
          ],
          words: words,
          empty: 'No games match “$words”.',
        );

  void _openWishes() => _go(_Place(
        wishes: true,
        list: BrowseModel.fixed(
          _store,
          'Your wishlist',
          (country) async =>
              _store.foundGames(await wishlist.load(fresh: true), country),
          empty: 'Your wishlist is empty.',
          arrange: wishlist.arrange,
        ),
      ));

  Future<List<CalendarGame>> _calendar() async {
    var wished = const <int>[];
    try {
      wished = await wishlist.load();
    } catch (_) {
      // What the user likes to play says enough.
    }
    return _store.calendar(await steamLikes(), wished.toSet(), _country);
  }

  void _openPlayed() => _go(_Place(
        list: BrowseModel.fixed(
          _store,
          'Most played',
          (country) async => [
            for (final game in await _store.mostPlayed(country))
              FoundGame(
                game.offer,
                detail: '${thousands(game.now)} playing now',
              ),
          ],
        ),
      ));

  /// What is new and what sells, without what the user has, wishes for or
  /// does not care about.
  Future<void> _startQueue() async {
    if (_queueing) return;
    _queueing = true;
    try {
      final (fresh, sold) = await (
        _store.browse(
            const StoreQuery(chart: StoreChart.releases), _country),
        _store.browse(const StoreQuery(chart: StoreChart.sellers), _country),
      ).wait;
      if (!mounted) return;
      final seen = {for (final offer in _queue) offer.key};
      bool wanted(StoreOffer offer) =>
          !seen.contains(offer.key) &&
          ownedGame(offer, widget.games) == null &&
          !interests.ignores(offer.steamAppId) &&
          !(wishlist.contains(offer.steamAppId!) ?? false);
      final all = <String, StoreOffer>{
        for (var i = 0; i < StoreBrowsing.pageSize; i++)
          for (final page in [fresh, sold])
            if (page.games.elementAtOrNull(i)?.offer case final offer?)
              if (wanted(offer)) offer.key: offer,
      };
      if (all.isEmpty) {
        notifications.notify(
          title: 'Discovery queue',
          body: 'You have seen all of it for today.',
          icon: 'explore',
        );
        return;
      }
      _queue = all.values.take(12).toList();
      _go(_Place(offer: _queue.first, queue: 0));
    } catch (error) {
      notifications.notify(
        title: 'Discovery queue',
        body: errorText(error is ParallelWaitError ? 'Steam did not answer.' : error),
        icon: 'error',
      );
    } finally {
      _queueing = false;
    }
  }

  void _nextInQueue() {
    final next = _place.queue! + 1;
    if (next >= _queue.length) return _home();
    // The way back leads out of the queue, not through all of it.
    setState(() {
      _trail.last = _Place(offer: _queue[next], queue: next);
    });
    _scrollTo(0);
  }

  void _showCart() => unawaited(showDialog<void>(
        context: context,
        barrierColor: fade(C.scrim, 0.65),
        builder: (context) => CartDialog(store: _store, country: _country),
      ));

  Future<void> _pickTag() async {
    final Map<int, String> names;
    try {
      names = await _store.steamTags();
    } catch (error) {
      notifications.notify(
        title: 'Steam',
        body: errorText(error),
        icon: 'error',
      );
      return;
    }
    if (!mounted) return;
    final tag = await showDialog<StoreTag>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => TagDialog(names: names),
    );
    if (tag != null && mounted) _browse(StoreQuery(tags: [tag]));
  }

  Future<void> _loadSections() async {
    final request = ++_sectionsRequest;
    _sections = null;
    final (country, shop) = (_country, widget.shop);
    // The page as it was the last time is there at once.
    final last = await _store.lastFront(country, shop);
    if (!mounted || request != _sectionsRequest) return;
    if (last != null) setState(() => _sections = last);
    final result = await _store.discover(country, shop);
    unawaited(priceRecord.add(result.items.expand((item) => item.offers)));
    if (!mounted || request != _sectionsRequest) return;
    // Without a connection that one is better than nothing.
    final empty = result.items.every((item) => item.offers.isEmpty);
    setState(() => _sections = empty && last != null
        ? StoreResults(last.items, result.errors)
        : result);
  }

  void _scrollTo(double offset) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final position = Scrollable.maybeOf(context)?.position;
      if (position == null) return;
      position.jumpTo(offset.clamp(0, position.maxScrollExtent));
    });
  }

  void _openOffer(StoreOffer offer) => _go(_Place(offer: offer));

  Future<void> _pickCountry() async {
    final chosen = widget.config.storeCountry;
    final automatic = _automaticCountry;
    final choice = await showDialog<String>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => PickerDialog(
        title: 'Store region',
        description: 'Prices and currency follow the region. '
            'You can only buy in the region of your store account.',
        children: [
          PickerOption(
            label: 'Automatic (${storeCountries[automatic] ?? automatic})',
            leading: const SymbolIcon('public', size: 22),
            selected: chosen.isEmpty,
            onTap: () => Navigator.pop(context, ''),
          ),
          for (final MapEntry(key: code, value: name)
              in storeCountries.entries)
            PickerOption(
              label: name,
              leading: CssText(
                code,
                style: gs(14, weight: 600, color: C.onSurfaceVariant),
              ),
              selected: chosen == code,
              onTap: () => Navigator.pop(context, code),
            ),
        ],
      ),
    );
    if (choice == null || !mounted || choice == widget.config.storeCountry) {
      return;
    }
    widget.onChange(widget.config.copyWith(storeCountry: choice));
  }

  @override
  Widget build(BuildContext context) {
    final _Place(:list, :offer, :queue, :wishes) = _place;
    final front = _place.front;
    final errors =
        front ? _sections?.errors ?? const <String>[] : const <String>[];
    return Listener(
      onPointerDown: (event) {
        // The back button of the mouse.
        if (event.buttons & kBackMouseButton != 0 && !appHistory.hosted) {
          _back();
        }
      },
      child: StoreHovers(
        ask: (appid) => _store.preview(appid, _country),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListenableBuilder(
              listenable: storeCart,
              builder: (context, _) => StoreTop(child: _bar(front, wishes)),
            ),
            const SizedBox(height: 20),
            if (errors.isNotEmpty) ...[
              _errors(errors, _retrySections),
              const SizedBox(height: 24),
            ],
            if (offer != null)
              StoreGameView(
                key: ValueKey('${offer.key}:$_country'),
                offer: offer,
                country: _country,
                store: _store,
                games: widget.games,
                onHome: _home,
                onOpenGame: widget.onOpenGame,
                onBrowse: _browse,
                wishes: _account,
                onOffer: _openOffer,
                onAdded: widget.onAdded,
                queue: queue == null ? null : (queue + 1, _queue.length),
                onNext: _nextInQueue,
              )
            else if (_place.calendar)
              StoreCalendarView(
                key: ValueKey('calendar:$_country'),
                load: _calendar,
                owned: (offer) => ownedGame(offer, widget.games) != null,
                onOpen: _openOffer,
              )
            else if (list != null)
              StoreBrowse(
                key: ObjectKey(list),
                model: list,
                country: _country,
                games: widget.games,
                onOpen: _openOffer,
              )
            else
              ..._front(),
          ],
        ),
      ),
    );
  }

  Widget _bar(bool front, bool wishes) => StoreBar(
        steam: _steam,
        place: front
            ? StorePlace.front
            : _place.offer != null
                ? StorePlace.other
                : wishes
                    ? StorePlace.wishlist
                    : _place.list?.query.tags.isNotEmpty ?? false
                        ? StorePlace.category
                        : StorePlace.other,
        region: (_country, storeCountries[_country] ?? _country),
        onBack: _trail.length > 1 ? _back : null,
        onHome: _home,
        onRegion: _pickCountry,
        onBrowse: _browse,
        onPlayed: _openPlayed,
        onQueue: () => unawaited(_startQueue()),
        onAllTags: _pickTag,
        onWishes: _wishing ? _openWishes : null,
        cart: _wishing ? storeCart.items.length : 0,
        onCart: _showCart,
        extras: [
          if (_wishing) ...[
            ('Your calendar', () => _go(_Place(calendar: true))),
            // The voting is during the winter sale.
            if (DateTime.now().month case 12 || 1)
              (
                'Steam Awards',
                () => unawaited(showOwnSteam(
                      context,
                      'Steam Awards',
                      (_) => const AwardsDialog(),
                    )),
              ),
            (
              'Points Shop',
              () => unawaited(showOwnSteam(
                    context,
                    'Points Shop',
                    (user) => PointsDialog(user: user),
                  )),
            ),
          ],
        ],
        search: StoreSearch(
          key: ValueKey(widget.shop),
          controller: _search,
          hint: _steam ? 'Search Steam' : 'Search Epic Games',
          find: (words) => _store.search(words, _country, widget.shop),
          onOpen: _openOffer,
          owned: (offer) => ownedGame(offer, widget.games) != null,
          onAll: (words) => _go(_Place(list: _searchFor(words))),
        ),
      );

  Future<void> _retrySections() async {
    setState(() {});
    await _loadSections();
  }

  List<Widget> _front() {
    final sections = _sections;
    if (sections == null) return [_note('Loading the store…')];
    return [
      StoreFront(
        key: ValueKey((widget.shop, _loadedCountry)),
        shop: widget.shop,
        active: widget.active,
        sections: sections.items,
        games: widget.games,
        previews: (appids) => _store.steamPreviews(appids, _country),
        onOpen: _openOffer,
        onBrowse: _browse,
        onQueue: () => unawaited(_startQueue()),
        wished: _wishing
            ? () async => _store.steamOffers(await wishlist.load(), _country)
            : null,
        played: () => _store.mostPlayed(_country),
        picks: () => _store.curatorPicks(_country),
        hidden: (offer) => interests.ignores(offer.steamAppId),
      ),
    ];
  }

  Widget _errors(List<String> errors, VoidCallback retry) {
    return CssBox('store-notice',
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Row(
        children: [
          SymbolIcon('error', color: C.error),
          const SizedBox(width: 12),
          Expanded(
            child: CssText(
              errors.map(errorText).join('\n'),
              style: gs(14, lineHeight: 20 / 14, color: C.onSurface),
            ),
          ),
          CssButton(
            label: 'Try again',
            kind: CssButtonKind.text,
            onTap: retry,
          ),
        ],
      ),
    );
  }

  Widget _note(String text) => CssText(
        text,
        style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
      );
}
