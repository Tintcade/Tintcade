import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../easings.dart';
import '../game_library.dart';
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import '../widgets/near_view.dart';
import 'steam_panel.dart' show thousands;
import 'store_extras.dart';
import 'store_offer_card.dart';

/// The categories on Steam's front page, by the number of their tag.
const List<StoreTag> _categories = [
  (id: 19, name: 'Action'),
  (id: 122, name: 'RPG'),
  (id: 9, name: 'Strategy'),
  (id: 21, name: 'Adventure'),
  (id: 599, name: 'Simulation'),
  (id: 1667, name: 'Horror'),
  (id: 1695, name: 'Open World'),
  (id: 1685, name: 'Co-op'),
  (id: 1662, name: 'Survival'),
  (id: 1774, name: 'Shooter'),
  (id: 1716, name: 'Roguelike'),
  (id: 1664, name: 'Puzzle'),
  (id: 492, name: 'Indie'),
  (id: 699, name: 'Racing'),
  (id: 701, name: 'Sports'),
  (id: 597, name: 'Casual'),
  (id: 113, name: 'Free to Play'),
  (id: 21978, name: 'VR'),
];

const _gap = 14.0;

/// The front page of a store, laid out the way that store does it.
class StoreFront extends StatelessWidget {
  const StoreFront({
    super.key,
    required this.shop,
    required this.active,
    required this.sections,
    required this.games,
    required this.previews,
    required this.onOpen,
    required this.onBrowse,
    this.onQueue,
    this.wished,
    this.played,
    this.picks,
    this.hidden,
  });

  final String shop;

  /// Whether it is in view, so that what moves by itself does.
  final bool active;
  final List<StoreSection> sections;
  final List<Game> games;
  final Stream<Map<int, StorePreview>> Function(Iterable<int> appids) previews;
  final ValueChanged<StoreOffer> onOpen;
  final ValueChanged<StoreQuery> onBrowse;

  /// Shows new games one after the other.
  final VoidCallback? onQueue;

  /// The games on the user's wishlist, if they have one.
  final Future<List<StoreOffer>> Function()? wished;

  /// What is played the most right now.
  final Future<List<PlayedGame>> Function()? played;

  /// What curators recommend.
  final Future<List<CuratedOffer>> Function()? picks;

  /// Whether the user does not want to see a game.
  final bool Function(StoreOffer offer)? hidden;

  bool _shows(StoreOffer offer) => !(hidden?.call(offer) ?? false);

  List<StoreOffer> _of(StoreList list) => [
        for (final section in sections)
          if (section.list == list) ...section.offers.where(_shows),
      ];

  bool _owned(StoreOffer offer) => ownedGame(offer, games) != null;

  Widget _cards(
    String title,
    List<StoreOffer> offers, {
    VoidCallback? onMore,
  }) =>
      _Pager(
        title: title,
        onMore: onMore,
        count: offers.length,
        least: 270,
        builder: (index) => StoreOfferCard(
          offer: offers[index],
          owned: _owned(offers[index]),
          onTap: () => onOpen(offers[index]),
        ),
      );

  List<Widget> _steam() {
    final specials = _of(StoreList.specials);
    var featured = _of(StoreList.featured);
    if (featured.isEmpty) featured = _of(StoreList.sellers);
    return [
      if (featured.isNotEmpty)
        _SteamSpotlight(
          active: active,
          offers: featured,
          owned: _owned,
          previews: previews,
          onOpen: onOpen,
        ),
      if (specials.isNotEmpty)
        _cards(
          StoreList.specials.title,
          specials,
          onMore: () => onBrowse(
              const StoreQuery(specials: true, chart: StoreChart.sellers)),
        ),
      if (onQueue case final onQueue? when !css.hidden('store-queue'))
        _QueueCard(onTap: onQueue),
      if (wished case final wished?)
        _Wished(load: wished, builder: (offers) =>
            _cards('On your wishlist, for less', offers)),
      _Pager(
        title: 'Browse by category',
        count: _categories.length,
        least: 170,
        builder: (index) => _CategoryTile(
          tag: _categories[index],
          hue: 360 / _categories.length * (index * 5 % _categories.length),
          onTap: () => onBrowse(StoreQuery(tags: [_categories[index]])),
        ),
      ),
      if (played case final played? when !css.hidden('most-played'))
        LoadsNear(
          load: played,
          builder: (context, games) => _MostPlayed(
            games: [
              for (final game in games)
                if (_shows(game.offer)) game,
            ],
            owned: _owned,
            onOpen: onOpen,
          ),
        ),
      if (picks case final picks? when !css.hidden('curators'))
        LoadsNear(
          load: () async => [
            for (final pick in await picks())
              if (_shows(pick.offer)) pick,
          ],
          builder: (context, picks) => _Pager(
            title: 'Curators recommend',
            count: picks.length,
            least: 270,
            builder: (index) => _Pick(
              picks[index],
              owned: _owned(picks[index].offer),
              onTap: () => onOpen(picks[index].offer),
            ),
          ),
        ),
      _SteamLists(
        lists: [
          for (final list in const [
            StoreList.releases,
            StoreList.sellers,
            StoreList.upcoming,
            StoreList.specials,
          ])
            if (_of(list) case final offers when offers.isNotEmpty)
              (list.title, offers.take(10).toList()),
        ],
        owned: _owned,
        previews: previews,
        onOpen: onOpen,
        onBrowse: onBrowse,
      ),
    ];
  }

  List<Widget> _epic() {
    final free = _of(StoreList.free);
    final sale = _of(StoreList.specials);
    final fresh = _of(StoreList.releases);
    final spotlight = <String, StoreOffer>{
      for (final offer in [
        ...free.where((offer) => offer.freeUntil != null),
        ...sale.take(4),
        ...fresh,
      ])
        offer.id: offer,
    }.values.take(6).toList();
    final columns = [
      for (final list in const [
        StoreList.releases,
        StoreList.freeToPlay,
        StoreList.upcoming,
      ])
        if (_of(list) case final offers when offers.isNotEmpty)
          (list, offers.take(6).toList()),
    ];
    return [
      if (spotlight.isNotEmpty)
        _EpicSpotlight(
          active: active,
          offers: spotlight,
          owned: _owned,
          onOpen: onOpen,
        ),
      if (free.isNotEmpty)
        CssBox(
          'free-games',
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: C.surfaceContainer,
            borderRadius: BorderRadius.circular(S.xl),
          ),
          child: _Pager(
            title: StoreList.free.title,
            count: free.length,
            least: 250,
            // A few of them fill the row as well.
            most: free.length.clamp(2, 4),
            builder: (index) => _FreeCard(
              offer: free[index],
              owned: _owned(free[index]),
              onTap: () => onOpen(free[index]),
            ),
          ),
        ),
      if (sale.isNotEmpty)
        _Pager(
          title: 'Epic savings',
          count: sale.length,
          least: 180,
          builder: (index) => _TallCard(
            offer: sale[index],
            owned: _owned(sale[index]),
            onTap: () => onOpen(sale[index]),
          ),
        ),
      if (columns.isNotEmpty)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 28,
          children: [
            for (final (list, offers) in columns)
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Heading(list == StoreList.releases
                        ? 'New releases'
                        : list == StoreList.upcoming
                            ? 'Coming soon'
                            : list.title),
                    const SizedBox(height: 8),
                    for (final offer in offers)
                      _SmallRow(
                        offer: offer,
                        owned: _owned(offer),
                        onTap: () => onOpen(offer),
                      ),
                  ],
                ),
              ),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 36,
        children: [
          for (final (index, part)
              in (shop == 'Epic' ? _epic() : _steam()).indexed)
            RiseIn(
              order: math.min(index, 4),
              child: PicturesNear(child: part),
            ),
        ],
      );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => CssText(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: gs(20, weight: 600, lineHeight: 1.3, color: C.onSurface),
      );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        enabled: onTap != null,
        focusRadius: S.full,
        semanticLabel: label,
        builder: (context, state) => CssBox(
          'store-arrow',
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: mix(
              C.onSurface,
              state.pressed ? .16 : state.hovered ? .1 : 0,
              C.surfaceContainerHigh,
            ),
            borderRadius: BorderRadius.circular(S.full),
          ),
          child: SymbolIcon(
            icon,
            size: 22,
            color: onTap == null ? C.outlineVariant : C.onSurface,
          ),
        ),
      );
}

/// Slides [child] in over what was there before it.
class _Swap extends StatelessWidget {
  const _Swap({required this.child, this.forward = true, this.fill = true});

  final bool forward;

  /// Whether the place has its size from around it.
  final bool fill;

  /// Another key makes it move.
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 420),
        switchInCurve: easeOutCubic,
        switchOutCurve: easeInCubic,
        layoutBuilder: (current, before) => Stack(
          fit: fill ? StackFit.expand : StackFit.loose,
          alignment: Alignment.topLeft,
          children: [...before, ?current],
        ),
        transitionBuilder: (next, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(
              begin: Offset(
                (next.key == child.key) == forward ? .05 : -.05,
                0,
              ),
              end: Offset.zero,
            ).animate(animation),
            child: next,
          ),
        ),
        child: child,
      );
}

/// A row of cards with more beside it. Only those in view are made.
class _Pager extends StatefulWidget {
  const _Pager({
    required this.title,
    required this.count,
    required this.least,
    required this.builder,
    this.most = 6,
    this.onMore,
  });

  final String title;
  final int count;

  /// How narrow a card may get, and how many there are at once.
  final int least;
  final int most;
  final Widget Function(int index) builder;

  /// Lists all of them.
  final VoidCallback? onMore;

  @override
  State<_Pager> createState() => _PagerState();
}

class _PagerState extends State<_Pager> {
  int _page = 0;
  bool _forward = true;

  void _go(int page) => setState(() {
        _forward = page > _page;
        _page = page;
      });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final size = ((box.maxWidth + _gap) / (widget.least + _gap))
              .floor()
              .clamp(2, widget.most);
          final pages = (widget.count / size).ceil();
          final page = _page.clamp(0, math.max<int>(0, pages - 1));
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 34,
                child: Row(
                  children: [
                    Expanded(child: _Heading(widget.title)),
                    if (widget.onMore case final onMore?) ...[
                      _More(onMore),
                      const SizedBox(width: 8),
                    ],
                    if (pages > 1) ...[
                      _RoundButton(
                        icon: 'chevron_left',
                        label: 'Back in ${widget.title}',
                        onTap: page > 0 ? () => _go(page - 1) : null,
                      ),
                      const SizedBox(width: 6),
                      _RoundButton(
                        icon: 'chevron_right',
                        label: 'More of ${widget.title}',
                        onTap: page < pages - 1 ? () => _go(page + 1) : null,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _Swap(
                forward: _forward,
                fill: false,
                child: Row(
                  key: ValueKey((page, size)),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: _gap,
                  children: [
                    for (var i = page * size; i < (page + 1) * size; i++)
                      Expanded(
                        child: i < widget.count
                            ? widget.builder(i)
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      );
}

class _More extends StatelessWidget {
  const _More(this.onTap);

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        focusRadius: S.s,
        semanticLabel: 'Browse more',
        builder: (context, state) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: CssText(
            'Browse more',
            style: gs(13,
                weight: 600,
                color: state.hovered ? C.onSurface : C.onSurfaceVariant),
          ),
        ),
      );
}

class _QueueCard extends StatelessWidget {
  const _QueueCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => CssBox(
        'store-queue',
        padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
        decoration: BoxDecoration(
          color: C.surfaceContainer,
          borderRadius: BorderRadius.circular(S.l),
        ),
        child: Row(
          children: [
            SymbolIcon('explore', size: 28, color: C.primary),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CssText('Your discovery queue',
                      style: gs(16,
                          weight: 600, lineHeight: 1.4, color: C.onSurface)),
                  CssText(
                    'New and popular games you do not have yet, '
                    'one after the other.',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(14, lineHeight: 1.4, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            CssButton(
              label: 'Explore',
              kind: CssButtonKind.tonal,
              onTap: onTap,
            ),
          ],
        ),
      );
}

/// Shows one after the other for as long as nobody points at it.
mixin _Rotating<T extends StatefulWidget> on State<T> {
  static const pause = Duration(seconds: 7);

  int shown = 0;
  bool forward = true;
  bool held = false;
  Timer? _timer;

  int get count;
  bool get active;

  @override
  void initState() {
    super.initState();
    _restart();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  bool get _focused => identical(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorStateOfType<_Rotating>(),
        this,
      );

  void _restart() {
    _timer?.cancel();
    _timer = Timer.periodic(pause, (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (!active ||
          held ||
          _focused ||
          count < 2 ||
          state != null && state != AppLifecycleState.resumed ||
          MediaQuery.disableAnimationsOf(context)) {
        return;
      }
      setState(() {
        forward = true;
        shown = (shown + 1) % count;
      });
    });
  }

  void go(int next) {
    _restart();
    setState(() {
      forward = next > shown;
      shown = next % count;
    });
  }

  Widget hold(Widget child) => MouseRegion(
        onEnter: (_) => held = true,
        onExit: (_) => held = false,
        child: child,
      );
}

class _SteamSpotlight extends StatefulWidget {
  const _SteamSpotlight({
    required this.active,
    required this.offers,
    required this.owned,
    required this.previews,
    required this.onOpen,
  });

  final bool active;
  final List<StoreOffer> offers;
  final bool Function(StoreOffer) owned;
  final Stream<Map<int, StorePreview>> Function(Iterable<int>) previews;
  final ValueChanged<StoreOffer> onOpen;

  @override
  State<_SteamSpotlight> createState() => _SteamSpotlightState();
}

class _SteamSpotlightState extends State<_SteamSpotlight> with _Rotating {
  Map<int, StorePreview> _previews = const {};

  /// The screenshot pointed at, shown large meanwhile.
  String _shot = '';

  @override
  int get count => widget.offers.length;
  @override
  bool get active => widget.active;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final appids = [for (final offer in widget.offers) ?offer.steamAppId];
      await for (final previews in widget.previews(appids)) {
        if (!mounted) return;
        setState(() => _previews = previews);
      }
    } catch (_) {
      // The large picture is enough.
    }
  }

  Widget _screenshot(String? url) => Expanded(
        child: MouseRegion(
          onEnter: (_) => setState(() => _shot = url ?? ''),
          onExit: (_) => setState(() => _shot = ''),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(S.s),
            child: ColoredBox(
              color: C.surfaceContainerHigh,
              child: SizedBox.expand(
                child: url == null ? null : ArtImage(url: url),
              ),
            ),
          ),
        ),
      );

  Widget _panel(StoreOffer offer) {
    final preview = _previews[offer.steamAppId];
    final shots = preview?.screenshots ?? const [];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CssText.raw(
            offer.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: gs(23, weight: 600, lineHeight: 1.3, color: C.onSurface),
          ),
          const SizedBox(height: 12),
          for (final row in const [0, 2]) ...[
            Expanded(
              child: Row(
                spacing: 8,
                children: [
                  _screenshot(shots.elementAtOrNull(row)),
                  _screenshot(shots.elementAtOrNull(row + 1)),
                ],
              ),
            ),
            SizedBox(height: row == 0 ? 8 : 12),
          ],
          SizedBox(height: 24, child: _Tags(preview?.info.tags ?? const [])),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: CssText(
                  widget.owned(offer)
                      ? 'In your library'
                      : preview?.info.rating ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(14, color: C.primary),
                ),
              ),
              PriceBlock(offer: preview?.offer ?? offer),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final index = math.min(shown, count - 1);
    final offer = widget.offers[index];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(StoreList.featured.title),
        const SizedBox(height: 12),
        hold(LayoutBuilder(
          builder: (context, box) {
            final height = (box.maxWidth * .31).clamp(270.0, 460.0);
            return Pressable(
              onTap: () => widget.onOpen(offer),
              focusRadius: S.l,
              semanticLabel: offer.title,
              builder: (context, state) => CssBox(
                'store-spotlight',
                height: height,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: C.surfaceContainer,
                  borderRadius: BorderRadius.circular(S.l),
                ),
                child: _Swap(
                  forward: forward,
                  child: Row(
                    key: ValueKey(offer.key),
                    children: [
                      SizedBox(
                        width: math.min(height * 616 / 353, box.maxWidth * .6),
                        height: height,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            OfferArt(offer: offer, shape: OfferShape.large),
                            if (_shot.isNotEmpty) ArtImage(url: _shot),
                          ],
                        ),
                      ),
                      Expanded(child: _panel(offer)),
                    ],
                  ),
                ),
              ),
            );
          },
        )),
        if (count > 1) ...[
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 6,
            children: [
              _RoundButton(
                icon: 'chevron_left',
                label: 'Previous featured game',
                onTap: () => go((index - 1 + count) % count),
              ),
              for (var i = 0; i < count; i++)
                Pressable(
                  onTap: () => go(i),
                  focusable: false,
                  semanticLabel: widget.offers[i].title,
                  builder: (context, state) => SizedBox(
                    height: 34,
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 260),
                        curve: easeOutCubic,
                        width: i == index ? 26 : 14,
                        height: 8,
                        decoration: BoxDecoration(
                          color: i == index
                              ? C.primary
                              : state.hovered
                                  ? C.outline
                                  : C.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(S.full),
                        ),
                      ),
                    ),
                  ),
                ),
              _RoundButton(
                icon: 'chevron_right',
                label: 'Next featured game',
                onTap: () => go((index + 1) % count),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// As many tags as fit into one line.
class _Tags extends StatelessWidget {
  const _Tags(this.tags);

  final List<StoreTag> tags;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: Wrap(
          spacing: 6,
          runSpacing: 40,
          children: [
            for (final tag in tags)
              CssBox(
                'store-tag',
                height: 24,
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: fade(C.onSurface, .1),
                  borderRadius: BorderRadius.circular(S.s),
                ),
                child: CssText.raw(
                  tag.name,
                  style: gs(12, lineHeight: 1.4, color: C.onSurfaceVariant),
                ),
              ),
          ],
        ),
      );
}

class _Wished extends StatefulWidget {
  const _Wished({required this.load, required this.builder});

  final Future<List<StoreOffer>> Function() load;
  final Widget Function(List<StoreOffer> offers) builder;

  @override
  State<_Wished> createState() => _WishedState();
}

class _WishedState extends State<_Wished> {
  List<StoreOffer> _offers = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final offers = await widget.load();
      if (!mounted) return;
      setState(() => _offers = [
            for (final offer in offers)
              if (offer.price?.onSale ?? false) offer,
          ]);
    } catch (_) {
      // Steam is closed.
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedSize(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 380),
        curve: easeOutCubic,
        alignment: Alignment.topLeft,
        child: _offers.isEmpty
            ? const SizedBox(width: double.infinity)
            : widget.builder(_offers),
      );
}

/// The games most people play now, by rank.
class _MostPlayed extends StatefulWidget {
  const _MostPlayed({
    required this.games,
    required this.owned,
    required this.onOpen,
  });

  final List<PlayedGame> games;
  final bool Function(StoreOffer offer) owned;
  final ValueChanged<StoreOffer> onOpen;

  @override
  State<_MostPlayed> createState() => _MostPlayedState();
}

class _MostPlayedState extends State<_MostPlayed> {
  bool _all = false;

  Widget _row(int index) {
    final game = widget.games[index];
    return Pressable(
      onTap: () => widget.onOpen(game.offer),
      focusRadius: S.m,
      semanticLabel: game.offer.title,
      builder: (context, state) => CssBox(
        'most-played',
        height: 58,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: fade(
            C.onSurface,
            state.pressed ? .1 : state.hovered ? .06 : 0,
          ),
          borderRadius: BorderRadius.circular(S.m),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 34,
              child: CssText(
                '${index + 1}',
                style: gs(17, weight: 600, color: C.onSurfaceVariant),
              ),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(S.s),
              child: SizedBox(
                width: 92,
                height: 43,
                child: OfferArt(offer: game.offer),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CssText.raw(
                    game.offer.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(14,
                        weight: 600, lineHeight: 1.4, color: C.onSurface),
                  ),
                  if (widget.owned(game.offer))
                    CssText('In your library',
                        style: gs(13, lineHeight: 1.4, color: C.primary))
                  else
                    PriceTag(offer: game.offer, size: 13),
                ],
              ),
            ),
            const SizedBox(width: 12),
            CssText(
              '${thousands(game.now)} playing',
              style: gs(13, color: C.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = _all ? widget.games.length : math.min(10, widget.games.length);
    final half = (count / 2).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: _Heading('Most played right now')),
            if (widget.games.length > 10)
              CssButton(
                label: _all ? 'Show less' : 'Show more',
                kind: CssButtonKind.text,
                onTap: () => setState(() => _all = !_all),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 28,
          children: [
            for (final (from, to) in [(0, half), (half, count)])
              Expanded(
                child: Column(
                  children: [
                    for (var index = from; index < to; index++) _row(index),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// A game with what a curator wrote about it.
class _Pick extends StatelessWidget {
  const _Pick(this.pick, {required this.owned, required this.onTap});

  final CuratedOffer pick;
  final bool owned;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StoreOfferCard(offer: pick.offer, owned: owned, onTap: onTap),
          const SizedBox(height: 10),
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(S.xs),
                child: SizedBox.square(
                  dimension: 22,
                  child: ArtImage(url: pick.curator.avatar),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: CssText.raw(
                  pick.curator.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(13, weight: 600, color: C.onSurface),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          CssText.raw(
            pick.text,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: gs(13, lineHeight: 1.45, color: C.onSurfaceVariant),
          ),
        ],
      );
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    required this.tag,
    required this.hue,
    required this.onTap,
  });

  final StoreTag tag;
  final double hue;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Color shade(double turn, double light) =>
        HSLColor.fromAHSL(1, (hue + turn) % 360, .42, light).toColor();
    return Pressable(
      onTap: onTap,
      focusRadius: S.l,
      semanticLabel: tag.name,
      builder: (context, state) => Springy(
        scale: state.pressed
            ? .97
            : state.hovered
                ? 1.03
                : 1,
        child: CssBox(
          'store-category',
          height: 92,
          alignment: Alignment.bottomLeft,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [shade(0, .46), shade(40, .2)],
            ),
            borderRadius: BorderRadius.circular(S.l),
          ),
          child: CssText.raw(
            tag.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: gs(16, weight: 700, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

/// Steam's lists under tabs, with more about the game pointed at.
class _SteamLists extends StatefulWidget {
  const _SteamLists({
    required this.lists,
    required this.owned,
    required this.previews,
    required this.onOpen,
    required this.onBrowse,
  });

  final List<(String, List<StoreOffer>)> lists;
  final bool Function(StoreOffer) owned;
  final Stream<Map<int, StorePreview>> Function(Iterable<int>) previews;
  final ValueChanged<StoreOffer> onOpen;
  final ValueChanged<StoreQuery> onBrowse;

  @override
  State<_SteamLists> createState() => _SteamListsState();
}

class _SteamListsState extends State<_SteamLists> {
  static final _queries = {
    StoreList.releases.title: const StoreQuery(chart: StoreChart.releases),
    StoreList.sellers.title: const StoreQuery(chart: StoreChart.sellers),
    StoreList.upcoming.title: const StoreQuery(chart: StoreChart.upcoming),
    StoreList.specials.title:
        const StoreQuery(specials: true, chart: StoreChart.sellers),
  };

  int _tab = 0;
  int _pointed = 0;
  final _previews = <int, StorePreview>{};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (widget.lists.isEmpty) return;
    final wanted = [
      for (final offer in widget.lists[_tab].$2)
        if (offer.steamAppId case final id? when !_previews.containsKey(id)) id,
    ];
    if (wanted.isEmpty) return;
    try {
      await for (final previews in widget.previews(wanted)) {
        if (!mounted) return;
        setState(() => _previews.addAll(previews));
      }
    } catch (_) {
      // The names and prices are there.
    }
  }

  void _choose(int tab) {
    setState(() {
      _tab = tab;
      _pointed = 0;
    });
    unawaited(_load());
  }

  Widget _row(int index, StoreOffer offer) {
    final preview = _previews[offer.steamAppId];
    return MouseRegion(
      onEnter: (_) => setState(() => _pointed = index),
      child: Pressable(
        onTap: () => widget.onOpen(offer),
        focusRadius: S.m,
        semanticLabel: offer.title,
        builder: (context, state) => CssBox(
          'store-row',
          height: 72,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: index == _pointed
                ? C.surfaceContainerHighest
                : C.surfaceContainer,
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 154,
                height: 72,
                child: OfferArt(offer: offer),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText.raw(
                      offer.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(15,
                          weight: 600, lineHeight: 1.4, color: C.onSurface),
                    ),
                    CssText(
                      widget.owned(offer)
                          ? 'In your library'
                          : (preview?.info.tags ?? const [])
                              .map((tag) => tag.name)
                              .join(', '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(13,
                          lineHeight: 1.4,
                          color: widget.owned(offer)
                              ? C.primary
                              : C.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              PriceBlock(offer: preview?.offer ?? offer),
              const SizedBox(width: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _about(StoreOffer offer) {
    final preview = _previews[offer.steamAppId];
    final info = preview?.info;
    return Column(
      key: ValueKey((offer.key, preview != null)),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CssText.raw(
          offer.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: gs(19, weight: 600, lineHeight: 1.3, color: C.onSurface),
        ),
        if (info != null && info.rating.isNotEmpty) ...[
          const SizedBox(height: 4),
          CssText(
            // With only a few, that is all Steam says as well.
            info.reviews < 10
                ? info.rating
                : '${info.rating} · ${info.positive}% of ${info.reviews}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: gs(13, lineHeight: 1.4, color: C.primary),
          ),
        ],
        const SizedBox(height: 12),
        SizedBox(height: 24, child: _Tags(info?.tags ?? const [])),
        const SizedBox(height: 12),
        CssText.raw(
          preview?.description ?? '',
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: gs(13, lineHeight: 1.5, color: C.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        for (final shot in (preview?.screenshots ?? const <String>[]).take(3))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(S.s),
                child: ArtImage(url: shot),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.lists.isEmpty) return const SizedBox.shrink();
    final offers = widget.lists[_tab].$2;
    final about = offers[math.min(_pointed, offers.length - 1)];
    final height = offers.length * 78.0 - 6;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          spacing: 8,
          children: [
            for (final (index, (title, _)) in widget.lists.indexed)
              ChipButton(
                label: title,
                selected: index == _tab,
                onTap: () => _choose(index),
              ),
            const Spacer(),
            _More(() => widget.onBrowse(_queries[widget.lists[_tab].$1]!)),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                spacing: 6,
                children: [
                  for (final (index, offer) in offers.indexed)
                    KeyedSubtree(
                      key: ValueKey((_tab, offer.key)),
                      child: _row(index, offer),
                    ),
                ],
              ),
            ),
            const SizedBox(width: _gap),
            CssBox(
              'store-preview',
              width: 320,
              height: math.max(height, 300),
              padding: const EdgeInsets.all(18),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: C.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(S.l),
              ),
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: _Swap(fill: false, child: _about(about)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _EpicSpotlight extends StatefulWidget {
  const _EpicSpotlight({
    required this.active,
    required this.offers,
    required this.owned,
    required this.onOpen,
  });

  final bool active;
  final List<StoreOffer> offers;
  final bool Function(StoreOffer) owned;
  final ValueChanged<StoreOffer> onOpen;

  @override
  State<_EpicSpotlight> createState() => _EpicSpotlightState();
}

class _EpicSpotlightState extends State<_EpicSpotlight> with _Rotating {
  @override
  int get count => widget.offers.length;
  @override
  bool get active => widget.active;

  Widget _large(StoreOffer offer) {
    final until = offer.freeUntil;
    return Stack(
      key: ValueKey(offer.key),
      fit: StackFit.expand,
      children: [
        OfferArt(offer: offer, shape: OfferShape.large),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomLeft,
              end: Alignment.topRight,
              colors: [Color(0xE6000000), Color(0x00000000)],
              stops: [.05, .75],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(28),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CssText.raw(
                    offer.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: gs(30,
                        weight: 700, lineHeight: 1.2, color: Colors.white),
                  ),
                  if (offer.description.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    CssText.raw(
                      offer.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: gs(14,
                          lineHeight: 1.5, color: const Color(0xDDFFFFFF)),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CssButton(
                        label: widget.owned(offer)
                            ? 'In your library'
                            : until != null
                                ? 'Get for free'
                                : 'See game',
                        focusable: false,
                        onTap: () => widget.onOpen(offer),
                      ),
                      const SizedBox(width: 16),
                      if (until != null)
                        CssText(
                          'Free until ${storeDate(until)}',
                          style: gs(14, color: Colors.white),
                        )
                      else
                        PriceBlock(offer: offer, color: Colors.white),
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

  Widget _choice(int index, StoreOffer offer, bool chosen) => Pressable(
        onTap: () => go(index),
        focusRadius: S.m,
        semanticLabel: offer.title,
        builder: (context, state) => CssBox(
          'store-choice',
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: chosen
                ? C.surfaceContainerHighest
                : state.hovered
                    ? C.surfaceContainerHigh
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // How long it is until the next one.
              if (chosen && active && !MediaQuery.disableAnimationsOf(context))
                TweenAnimationBuilder<double>(
                  key: ValueKey(shown),
                  tween: Tween(begin: 0, end: 1),
                  duration: _Rotating.pause,
                  builder: (context, part, child) => FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: part,
                    child: child,
                  ),
                  child: ColoredBox(color: fade(C.onSurface, .1)),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(S.s),
                      child: SizedBox(
                        width: 36,
                        height: 46,
                        child: OfferArt(offer: offer, shape: OfferShape.tall),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: CssText.raw(
                        offer.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: gs(13,
                            weight: chosen ? 600 : 400,
                            lineHeight: 1.3,
                            color: C.onSurface),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final index = math.min(shown, count - 1);
    final offer = widget.offers[index];
    return hold(LayoutBuilder(
      builder: (context, box) => SizedBox(
        height: ((box.maxWidth - 246) * .43).clamp(300.0, 460.0),
        child: Row(
          spacing: 16,
          children: [
            Expanded(
              child: Pressable(
                onTap: () => widget.onOpen(offer),
                focusRadius: S.xl,
                semanticLabel: offer.title,
                builder: (context, state) => CssBox(
                  'store-spotlight',
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: C.surfaceContainer,
                    borderRadius: BorderRadius.circular(S.xl),
                  ),
                  child: _Swap(forward: forward, child: _large(offer)),
                ),
              ),
            ),
            SizedBox(
              width: 230,
              child: Column(
                spacing: 4,
                children: [
                  for (final (i, other) in widget.offers.indexed)
                    Expanded(child: _choice(i, other, i == index)),
                ],
              ),
            ),
          ],
        ),
      ),
    ));
  }
}

/// A giveaway, with when it is written across its lower edge.
class _FreeCard extends StatelessWidget {
  const _FreeCard({
    required this.offer,
    required this.owned,
    required this.onTap,
  });

  final StoreOffer offer;
  final bool owned;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final until = offer.freeUntil;
    final from = offer.freeFrom;
    final (color, ink) = until != null
        ? discountColors('Epic')
        : (C.surfaceContainerHighest, C.onSurface);
    return Pressable(
      onTap: onTap,
      focusRadius: S.l,
      semanticLabel: offer.title,
      builder: (context, state) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(S.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRect(
                    child: Springy(
                      scale: state.hovered ? 1.04 : 1,
                      child: OfferArt(offer: offer, shape: OfferShape.large),
                    ),
                  ),
                ),
                CssBox(
                  'free-label',
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: color),
                  child: CssText(
                    until != null ? 'FREE NOW' : 'COMING SOON',
                    style: gs(13, weight: 700, color: ink),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          CssText.raw(
            offer.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: gs(15, weight: 600, lineHeight: 1.4, color: C.onSurface),
          ),
          CssText(
            owned
                ? 'In your library'
                : until != null
                    ? 'Free until ${storeDate(until)}'
                    : from != null
                        ? 'Free from ${storeDate(from)}'
                        : '',
            style: gs(13,
                lineHeight: 1.4,
                color: owned ? C.primary : C.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// Upright, as Epic shows its games.
class _TallCard extends StatelessWidget {
  const _TallCard({
    required this.offer,
    required this.owned,
    required this.onTap,
  });

  final StoreOffer offer;
  final bool owned;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        focusRadius: S.l,
        semanticLabel: offer.title,
        builder: (context, state) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 3 / 4,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(S.l),
                child: Springy(
                  scale: state.hovered ? 1.05 : 1,
                  child: OfferArt(offer: offer, shape: OfferShape.tall),
                ),
              ),
            ),
            const SizedBox(height: 10),
            CssText.raw(
              offer.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: gs(14, weight: 600, lineHeight: 1.4, color: C.onSurface),
            ),
            const SizedBox(height: 2),
            if (owned)
              CssText('In your library',
                  style: gs(14, lineHeight: 1.4, color: C.primary))
            else
              PriceTag(offer: offer, size: 13),
          ],
        ),
      );
}

class _SmallRow extends StatelessWidget {
  const _SmallRow({
    required this.offer,
    required this.owned,
    required this.onTap,
  });

  final StoreOffer offer;
  final bool owned;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        focusRadius: S.m,
        semanticLabel: offer.title,
        builder: (context, state) => CssBox(
          'store-row',
          height: 80,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: fade(
              C.onSurface,
              state.pressed ? .1 : state.hovered ? .06 : 0,
            ),
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(S.s),
                child: SizedBox(
                  width: 48,
                  height: 64,
                  child: OfferArt(offer: offer, shape: OfferShape.tall),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText.raw(
                      offer.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(14,
                          weight: 600, lineHeight: 1.4, color: C.onSurface),
                    ),
                    if (owned)
                      CssText('In your library',
                          style: gs(13, lineHeight: 1.4, color: C.primary))
                    else
                      PriceTag(offer: offer, size: 13),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}
