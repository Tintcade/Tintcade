import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../art_cache.dart';
import '../config.dart';
import '../game_action.dart';
import '../game_detail.dart';
import '../game_library.dart';
import '../download_queue.dart';
import '../friends.dart';
import '../steam.dart' show SteamNews, steamNews;
import '../tokens.dart';
import '../widgets.dart';
import '../wish_sales.dart';
import 'home_sections.dart';

class HomeView extends StatefulWidget {
  const HomeView({
    super.key,
    required this.config,
    required this.current,
    required this.games,
    required this.onOpen,
    required this.onInstall,
    required this.onNavigate,
    required this.onAdd,
    this.onUpdate,
    this.onMenu,
    this.onChange,
    this.friends,
    this.downloads,
    this.country,
    this.news = steamNews,
  });

  final ValueChanged<Config>? onChange;
  final FriendsModel? friends;
  final DownloadQueue? downloads;

  /// Where prices are asked for; null without Steam.
  final String? country;

  final Future<List<SteamNews>> Function(Iterable<int> appids) news;

  /// Shows what can be done with a game, at that place.
  final void Function(Game game, Offset at)? onMenu;

  final VoidCallback onAdd;
  final ValueChanged<Game>? onUpdate;

  final Config config;
  final Game? current;
  final List<Game> games;
  final void Function(int id, String trigger) onOpen;
  final ValueChanged<String> onNavigate;
  final ValueChanged<Game> onInstall;

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  String? _failedHeroLogo;
  Timer? _later;
  List<SteamNews> _news = const [];
  List<FreshAchievement> _achievements = const [];

  bool _shows(String section) =>
      !widget.config.home.hidden.contains(section);

  @override
  void initState() {
    super.initState();
    // The start comes first.
    _later = Timer(const Duration(milliseconds: 1200), _load);
  }

  @override
  void dispose() {
    _later?.cancel();
    super.dispose();
  }

  void _load() {
    final country = widget.country;
    if (country == null || country.isEmpty) return;
    final steam = [
      for (final game in recentGames(widget.games, 12))
        if (game.steamId != null) game,
    ].take(5).toList();
    if (_shows('sales')) unawaited(wishSales.look(country));
    if (_shows('achievements')) unawaited(_loadAchievements(steam));
    if (_shows('news') && widget.config.library.news) {
      unawaited(_loadNews(steam));
    }
  }

  Future<void> _loadNews(List<Game> games) async {
    if (games.isEmpty) return;
    try {
      final news = await widget.news(games.map((game) => game.steamId!));
      if (mounted) setState(() => _news = news.take(3).toList());
    } catch (_) {
      // The page is whole without them.
    }
  }

  Future<void> _loadAchievements(List<Game> games) async {
    final found = await freshAchievements(games);
    if (mounted) setState(() => _achievements = found);
  }

  void _toggle(String section) {
    final hidden = [...widget.config.home.hidden];
    if (!hidden.remove(section)) hidden.add(section);
    widget.onChange?.call(widget.config.copyWith(
      home: widget.config.home.copyWith(hidden: hidden),
    ));
    _later?.cancel();
    _later = Timer(const Duration(milliseconds: 200), _load);
  }

  final _customize = GlobalKey();

  void _choose() {
    final box = _customize.currentContext!.findRenderObject()! as RenderBox;
    unawaited(showPopMenu(
      context,
      box.localToGlobal(box.size.bottomRight(const Offset(0, 6))),
      [
        for (final MapEntry(key: id, value: name) in homeSections.entries)
          (
            _shows(id) ? 'visibility' : 'visibility_off',
            name,
            () => _toggle(id),
          ),
      ],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    final stores = [
      for (final entry in widget.config.stores)
        (
          entry,
          storeLabel(entry),
          widget.games.where((game) => game.stores.contains(entry)).length,
        ),
    ];
    final recent = recentGames(widget.games);

    Widget heroCard;
    if (current != null) {
      heroCard = _hero(
        overline: 'Continue playing',
        title: current.name,
        meta: current.stores.map(storeLabel).join(' · ') +
            (current.lastPlayed != null && current.lastPlayed!.isNotEmpty
                ? ' · Last played ${current.lastPlayed}'
                : ''),
        actions: [
          GameAction(
            game: current,
            onInstall: () => widget.onInstall(current),
            onUpdate: widget.onUpdate == null
                ? null
                : () => widget.onUpdate!(current),
          ),
          CssButton(
            label: 'Details',
            kind: CssButtonKind.outlineLight,
            onTap: () => widget.onOpen(current.id, 'hero-details'),
          ),
        ],
        background: current.art.background ??
            current.art.wide ??
            current.art.cover,
        logo: current.art.logo,
      );
    } else {
      heroCard = _hero(
        overline: 'Your library',
        title: 'No games yet',
        meta: 'Connect Steam or enable Epic library sync in Stores, or add a game.',
        actions: [
          CssButton(
            label: 'Connect Steam',
            kind: CssButtonKind.filled,
            onTap: () => widget.onNavigate('Stores'),
          ),
          CssButton(
            label: 'Add a game',
            kind: CssButtonKind.outlineLight,
            onTap: () => widget.onAdd(),
          ),
        ],
      );
    }

    final storesCard = CssBox('stores-card',
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          CssText(
            'Your stores',
            style: gs(22, weight: 500, lineHeight: 1.3, color: C.onSurface),
          ),
          if (stores.isNotEmpty) ...[
            const SizedBox(height: 16),
            for (var i = 0; i < stores.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _storeItem(stores[i].$2, stores[i].$3),
            ],
          ] else ...[
            const SizedBox(height: 8),
            CssText(
              'No stores connected yet.',
              style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );

    final model = widget.friends;
    if (model == null) return _page(heroCard, storesCard, recent);
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => _page(
        heroCard,
        _shows('friends') && HomeFriends.around(model).isNotEmpty
            ? HomeFriends(
                model: model,
                onAll: () => widget.onNavigate('Friends'),
              )
            : _shows('stores')
                ? storesCard
                : null,
        recent,
      ),
    );
  }

  Widget _page(Widget heroCard, Widget? side, List<Game> recent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: CssText(
                'Home',
                style: gs(32,
                    weight: 500,
                    lineHeight: 1.2,
                    letterSpacingEm: -0.035,
                    color: C.onSurface),
              ),
            ),
            if (widget.onChange != null)
              CssButton(
                key: _customize,
                label: 'Customize',
                icon: 'tune',
                iconSize: 18,
                kind: CssButtonKind.text,
                onTap: _choose,
              ),
          ],
        ),
        const SizedBox(height: 20),
        RiseIn(
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: heroCard),
                if (side != null) ...[
                  const SizedBox(width: 24),
                  SizedBox(width: 320, child: side),
                ],
              ],
            ),
          ),
        ),
        if ((widget.downloads, _shows('downloads')) case (final queue?, true))
          HomeDownload(
            queue: queue,
            onOpen: () => widget.onNavigate('Downloads'),
          ),
        if (_shows('recent'))
          HomeSection(
            title: 'Recently played',
            action: 'See all',
            onAction: () => widget.onNavigate('Library'),
            child: recent.isNotEmpty
                ? _recent(recent)
                : CssText(
                    'No recently played games yet.',
                    style:
                        gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
                  ),
          ),
        if (_shows('week')) HomeWeek(games: widget.games),
        if (widget.country != null && _shows('sales'))
          HomeSales(games: widget.games),
        if (_achievements.isNotEmpty && _shows('achievements'))
          HomeAchievements(
            items: _achievements,
            onOpen: (game) => widget.onOpen(game.id, 'recent-${game.id}'),
          ),
        if (_news.isNotEmpty && _shows('news'))
          HomeNews(news: _news, games: widget.games),
      ],
    );
  }

  Widget _recent(List<Game> recent) => Row(
            children: [
              for (var i = 0; i < recent.length; i++) ...[
                if (i > 0) const SizedBox(width: 16),
                Expanded(
                  child: RiseIn(
                    order: i + 1,
                    child: _GameCard(
                      game: recent[i],
                      keyId: 'recent-${recent[i].id}',
                      wide: true,
                      onTap: () => widget.onOpen(
                          recent[i].id, 'recent-${recent[i].id}'),
                      onMenu: widget.onMenu,
                      semanticLabel: 'Details for ${recent[i].name}',
                    ),
                  ),
                ),
              ],
            ],
          );

  Widget _hero({
    required String overline,
    required String title,
    required String meta,
    required List<Widget> actions,
    String? background,
    String? logo,
  }) {
    if (background != null && background.isNotEmpty) {
      return _artHero(
        overline: overline,
        title: title,
        meta: meta,
        actions: actions,
        background: background,
        logo: logo,
      );
    }
    return CssBox('welcome-card',
      constraints: const BoxConstraints(minHeight: 228),
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
      decoration: BoxDecoration(
        color: C.primaryContainer,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: IntrinsicHeight(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CssText(
              overline,
              style: gs(14,
                  weight: 500, lineHeight: 20 / 14, color: C.onPrimaryContainer),
            ),
            const SizedBox(height: 2),
            CssText(
              title,
              style: gs(45,
                  weight: 600,
                  lineHeight: 1.05,
                  letterSpacingEm: -0.02,
                  color: C.onPrimaryContainer),
            ),
            const SizedBox(height: 6),
            CssText(
              meta,
              style: gs(15, lineHeight: 22 / 15, color: C.onPrimaryContainer),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.only(top: 20),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: actions,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _artHero({
    required String overline,
    required String title,
    required String meta,
    required List<Widget> actions,
    required String background,
    String? logo,
  }) {
    final logoUrl =
        logo != null && logo.isNotEmpty && _failedHeroLogo != logo ? logo : null;
    return CssBox('hero-card',
      constraints: const BoxConstraints(minHeight: 228),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: IntrinsicHeight(
        child: Stack(
          children: [
            Positioned.fill(child: ArtImage(url: background, fit: BoxFit.cover)),
            Positioned.fill(
              child: CssBox('hero-shade',
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerRight,
                    end: Alignment.centerLeft,
                    stops: const [0.0, 0.35, 0.70, 1.0],
                    colors: [
                      Colors.transparent,
                      fade(C.surfaceContainerHigh, 0.30),
                      fade(C.surfaceContainerHigh, 0.90),
                      C.surfaceContainerHigh,
                    ],
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 12, 22, 12),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: 0.44,
                    heightFactor: 1.0,
                    child: logoUrl != null
                        ? ArtImage(
                            url: logoUrl,
                            fit: BoxFit.contain,
                            alignment: Alignment.centerRight,
                            trimTransparent: true,
                            onFailed: () {
                              if (mounted) {
                                setState(() => _failedHeroLogo = logo);
                              }
                            },
                          )
                        : Align(
                            alignment: Alignment.centerRight,
                            child: CssText(
                              title,
                              textAlign: TextAlign.right,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              // It is on the picture, light app or not.
                              style: gs(28,
                                      weight: 600,
                                      lineHeight: 1.1,
                                      letterSpacingEm: -0.02,
                                      color:
                                          C.light ? C.artTitle : C.onSurface)
                                  .copyWith(
                                shadows: C.light
                                    ? [
                                        Shadow(
                                          color: fade(C.shadow, .7),
                                          blurRadius: 10,
                                        ),
                                      ]
                                    : null,
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
            FractionallySizedBox(
              widthFactor: 0.64,
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(32, 24, 0, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText(
                      overline,
                      style: gs(40,
                          weight: 600,
                          lineHeight: 1.05,
                          letterSpacingEm: -0.02,
                          color: C.onSurface),
                    ),
                    const SizedBox(height: 6),
                    CssText(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(19,
                          weight: 600, lineHeight: 24 / 19, color: C.onSurface),
                    ),
                    const SizedBox(height: 2),
                    CssText(
                      meta,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: gs(14,
                          lineHeight: 20 / 14, color: C.onSurfaceVariant),
                    ),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: actions,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _storeItem(String name, int count) {
    return CssBox('store-item',
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: C.surfaceContainerLow,
        borderRadius: BorderRadius.circular(S.m),
      ),
      child: Row(
        children: [
          CssBox('store-icon',
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: C.surfaceContainerHighest,
              shape: BoxShape.circle,
            ),
            child: StoreIcon(name == 'Epic Games' ? 'Epic' : name, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                CssText(
                  name,
                  style: gs(15,
                      weight: 600, lineHeight: 20 / 15, color: C.onSurface),
                ),
                CssText(
                  '$count games',
                  style: gs(13,
                      lineHeight: 18 / 13, color: C.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GameCard extends StatefulWidget {
  const _GameCard({
    required this.game,
    required this.keyId,
    required this.wide,
    required this.onTap,
    this.onMenu,
    this.semanticLabel,
  });

  final void Function(Game game, Offset at)? onMenu;
  final Game game;
  final String keyId;
  final bool wide;
  final VoidCallback onTap;
  final String? semanticLabel;

  @override
  State<_GameCard> createState() => _GameCardState();
}

class _GameCardState extends State<_GameCard> {
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onSecondaryTapUp: (tap) =>
          widget.onMenu?.call(widget.game, tap.globalPosition),
      child: Pressable(
        onTap: widget.onTap,
        focusRadius: S.l,
        semanticLabel: widget.semanticLabel,
        builder: (context, state) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Cover(
                  game: widget.game,
                  wide: widget.wide,
                  radius: S.l,
                  labelSize: 26,
                  hovered: state.hovered,
                  pressed: state.pressed,
                ),
              ),
              const SizedBox(height: 8),
              CssText.raw(
                widget.game.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gs(14,
                    weight: 500, lineHeight: 20 / 14, color: C.onSurface),
              ),
            ],
          );
        },
      ),
    );
  }
}
