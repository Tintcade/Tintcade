import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'achievements.dart';
import 'art_cache.dart';
import 'epic.dart';
import 'config.dart';
import 'game_detail.dart';
import 'game_library.dart';
import 'game_action.dart';
import 'notifications.dart';
import 'paths.dart';
import 'platform.dart' show errorText;
import 'smooth_scroll.dart';
import 'steam.dart';
import 'tokens.dart';
import 'widgets.dart';

typedef UpdateGames = void Function(List<Game> Function(List<Game> old) update);

const pageLabels = [
  'Home',
  'Library',
  'Downloads',
  'Stores',
  'Settings',
  'Add game',
];
const pageIcons = [
  'home',
  'widgets',
  'download',
  'storefront',
  'settings',
  'add',
];

const libraryFilters = ['All', 'Steam', 'Epic Games', 'Local', 'Favorites'];

class ShellBackdrop extends StatefulWidget {
  const ShellBackdrop({super.key, required this.url, required this.banner});

  final String url;
  final bool banner;

  @override
  State<ShellBackdrop> createState() => _ShellBackdropState();
}

class _ShellBackdropState extends State<ShellBackdrop> {
  ArtData? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ShellBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _load();
  }

  void _load() {
    final cached = ArtCache.peek(widget.url);
    if (cached != null) {
      _data = cached;
      return;
    }
    final url = widget.url;
    _data = null;
    ArtCache.load(url).then((data) {
      if (mounted && widget.url == url && data != null) {
        setState(() => _data = data);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data == null) return const SizedBox.shrink();
    if (widget.banner) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final height = constraints.maxHeight / 2;
          final dpr = MediaQuery.devicePixelRatioOf(context);
          return Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: width,
              height: height,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, 0.65, 1],
                  colors: [
                    Colors.white,
                    Colors.white,
                    Color(0x00FFFFFF),
                  ],
                ).createShader(rect),
                child: Opacity(
                  opacity: 0.48,
                  child: Image.memory(
                    data.bytes,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    width: width,
                    height: height,
                    cacheWidth: (width * dpr).round(),
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.low,
                  ),
                ),
              ),
            ),
          );
        },
      );
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final width = MediaQuery.sizeOf(context).width;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, Color(0x00FFFFFF)],
      ).createShader(rect),
      child: Opacity(
        opacity: 0.48,
        child: Image.memory(
          data.bytes,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          width: double.infinity,
          height: double.infinity,
          cacheWidth: (width * dpr).round(),
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
        ),
      ),
    );
  }
}

class PagesSection extends StatefulWidget {
  const PagesSection({
    super.key,
    required this.detailId,
    required this.detailOrigin,
    required this.detailTrigger,
    required this.onOpenGame,
    required this.onBack,
    required this.activeIndex,
    required this.previousPage,
    required this.config,
    required this.onChange,
    required this.onNavigate,
    required this.games,
    required this.updateGames,
    required this.loaded,
    required this.loadError,
    required this.steamError,
    required this.libraryVersion,
    required this.onReloadLibrary,
  });

  final int? detailId;
  final String? detailOrigin;
  final String? detailTrigger;
  final void Function(int id, String trigger) onOpenGame;
  final VoidCallback onBack;
  final int activeIndex;
  final String? previousPage;
  final Config config;
  final ValueChanged<Config> onChange;
  final ValueChanged<String> onNavigate;
  final List<Game> games;
  final UpdateGames updateGames;
  final bool loaded;
  final String loadError;
  final String steamError;
  final int libraryVersion;
  final VoidCallback onReloadLibrary;

  @override
  State<PagesSection> createState() => _PagesSectionState();
}

class _PagesSectionState extends State<PagesSection> {
  bool _picking = false;
  Game? _added;
  String _pickError = '';
  int? _currentId;
  String _filter = 'All';
  final Set<String> _requestedDetails = {};
  final Set<String> _requestedEpic = {};
  final Set<String> _visited = {};
  final List<SmoothScrollController> _controllers =
      List.generate(pageLabels.length, (_) => SmoothScrollController());
  final List<Timer> _premountTimers = [];

  int? get _detailId => widget.detailId;
  Game? get _selected {
    for (final game in widget.games) {
      if (game.id == _detailId) return game;
    }
    return null;
  }

  Game? get _current {
    for (final game in widget.games) {
      if (game.id == _currentId) return game;
    }
    return widget.games.isEmpty ? null : widget.games.first;
  }

  @override
  void initState() {
    super.initState();
    _visited.add(pageLabels[widget.activeIndex]);
    _maybeRequestDetails();
    // Pre-build hidden pages so tab switches stay instant.
    const preMountOrder = [
      'Library',
      'Downloads',
      'Stores',
      'Settings',
      'Add game',
    ];
    for (var i = 0; i < preMountOrder.length; i++) {
      final label = preMountOrder[i];
      _premountTimers.add(Timer(Duration(milliseconds: 500 + i * 150), () {
        if (!mounted) return;
        setState(() => _visited.add(label));
      }));
    }
  }

  @override
  void didUpdateWidget(covariant PagesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.libraryVersion != widget.libraryVersion) {
      _requestedDetails.clear();
      _requestedEpic.clear();
    }
    _maybeRequestDetails();
    if (oldWidget.activeIndex != widget.activeIndex ||
        oldWidget.detailId != widget.detailId) {
      _visited.add(pageLabels[widget.activeIndex]);
      final controller = _controllers[widget.activeIndex];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (controller.hasClients) controller.jumpTo(0);
      });
    }
  }

  void _maybeRequestDetails() {
    final selected = _selected;
    if (selected == null) return;
    final useSteamArt = widget.config.library.steamArtForEpic;
    final steamAppId = selected.store == 'Steam'
        ? -selected.id
        : (selected.epic != null && useSteamArt ? selected.steamAppId : null);
    if (steamAppId != null) {
      final id = selected.id;
      final key = 'steam:$id';
      if (!_requestedDetails.contains(key)) {
        _requestedDetails.add(key);
        loadSteamDetailsForApp(steamAppId).then((details) {
          if (!mounted) return;
          final items = details.achievementItems ?? const <GameAchievement>[];
          final total = details.achievementTotal ??
              (items.isNotEmpty ? items.length : null);
          final unlocked = details.achievements != null &&
                  details.achievements!.length >= 2
              ? details.achievements![0]
              : null;
          final set = (total != null || items.isNotEmpty)
              ? AchievementSet(
                  items: items,
                  unlocked: unlocked,
                  total: total,
                ).withStore('Steam')
              : null;
          widget.updateGames((old) => [
                for (final game in old)
                  if (game.id == id)
                    game.copyWith(
                      description: details.description.isNotEmpty
                          ? details.description
                          : game.description,
                      genres: details.genres.isNotEmpty
                          ? details.genres
                          : game.genres,
                      achievementTotal:
                          details.achievementTotal ?? game.achievementTotal,
                      achievements: details.achievements ?? game.achievements,
                      achievementSets: {
                        ...game.achievementSets,
                        if (set != null && set.hasAny) 'Steam': set,
                      },
                      art: mergeArt(game.art, details.art),
                    )
                  else
                    game,
              ]);
        }).catchError((_) {
          _requestedDetails.remove(key);
        });
      }
    }
    final epic = selected.epic;
    if (epic != null) {
      final key = epic.app;
      if (!_requestedEpic.contains(key)) {
        _requestedEpic.add(key);
        loadEpicAchievements(epic).then((set) {
          if (!mounted || set == null) return;
          widget.updateGames((old) => [
                for (final game in old)
                  if (game.epic?.app == key)
                    game.copyWith(
                      achievementSets: {
                        ...game.achievementSets,
                        'Epic': set.withStore('Epic'),
                      },
                      achievementTotal: game.store == 'Epic' &&
                              !(game.achievementSets['Steam']?.hasAny ??
                                  false)
                          ? (set.totalCount ?? game.achievementTotal)
                          : game.achievementTotal,
                      achievements: game.store == 'Epic' &&
                              !(game.achievementSets['Steam']?.hasAny ??
                                  false) &&
                              set.unlockedCount != null &&
                              set.totalCount != null
                          ? [set.unlockedCount!, set.totalCount!]
                          : game.achievements,
                    )
                  else
                    game,
              ]);
        });
      }
    }
  }

  Future<void> _saveGame(Game next) async {
    await saveGame(next);
    if (!mounted) return;
    widget.updateGames((old) => [
          for (final game in old)
            if (game.id == next.id) next else game,
        ]);
  }

  Future<void> _addGame() async {
    setState(() {
      _picking = true;
      _pickError = '';
    });
    try {
      final game = await pickGame();
      if (!mounted) return;
      if (game != null) {
        widget.updateGames((old) => [
              game,
              ...old.where((item) => item.id != game.id),
            ]);
        setState(() {
          _added = game;
          _currentId = game.id;
          _filter = 'All';
        });
        notifications.notify(
          title: 'Game added',
          body: '${game.name} is in your library.',
          icon: 'add',
        );
      }
    } catch (error) {
      if (mounted) setState(() => _pickError = errorText(error));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _openFromHome(int id, String trigger) {
    setState(() => _currentId = id);
    widget.onOpenGame(id, trigger);
  }

  @override
  void dispose() {
    for (final timer in _premountTimers) {
      timer.cancel();
    }
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final detailSelected = _selected;
    final libraryListMode = !(_detailId != null && detailSelected != null);

    final pages = <Widget>[];
    for (var index = 0; index < pageLabels.length; index++) {
      final label = pageLabels[index];
      final active = index == widget.activeIndex;
      final visible = active || label == widget.previousPage;
      final showContent = visible || _visited.contains(label);
      final offset = active ? 0.0 : (index - widget.activeIndex).sign * 40.0;

      Widget pageWidget = const SizedBox.shrink();
      if (showContent) {
        if (label == 'Library' && libraryListMode) {
          pageWidget = Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 80),
            child: Scrollbar(
              controller: _controllers[index],
              thumbVisibility: false,
              radius: const Radius.circular(3),
              thickness: 5,
              child: LibraryView(
                games: widget.games,
                loaded: widget.loaded,
                steamError: widget.steamError,
                loadError: active ? widget.loadError : '',
                filter: _filter,
                setFilter: (value) => setState(() => _filter = value),
                onOpen: widget.onOpenGame,
                scrollController: _controllers[index],
              ),
            ),
          );
        } else {
          Widget pageBody;
          if (label == 'Home') {
            pageBody = HomeView(
              config: widget.config,
              current: _current,
              games: widget.games,
              onOpen: _openFromHome,
              onNavigate: widget.onNavigate,
            );
          } else if (label == 'Library') {
            pageBody = widget.loaded
                ? GameDetail(
                    key: ValueKey(detailSelected!.id),
                    game: detailSelected,
                    origin: widget.detailOrigin ?? 'Library',
                    onBack: widget.onBack,
                    save: _saveGame,
                    useGameBackground:
                        widget.config.appearance.gameBackgroundMode != 'Card',
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text('Loading game…', style: gs(16)),
                  );
          } else if (label == 'Downloads') {
            pageBody = const DownloadsView();
          } else if (label == 'Stores') {
            pageBody = StoresView(
              config: widget.config,
              onChange: widget.onChange,
              onLibraryChange: widget.onReloadLibrary,
            );
          } else if (label == 'Settings') {
            pageBody = SettingsView(
              config: widget.config,
              onChange: widget.onChange,
              onReloadLibrary: widget.onReloadLibrary,
            );
          } else {
            pageBody = AddGameView(
              loaded: widget.loaded,
              loadError: widget.loadError,
              picking: _picking,
              added: _added == null
                  ? null
                  : widget.games.firstWhere(
                      (game) => game.id == _added!.id,
                      orElse: () => _added!,
                    ),
              pickError: _pickError,
              onChoose: _addGame,
              onViewGame: (id) => widget.onOpenGame(id, 'added-details'),
            );
          }

          final List<Widget> children = [];
          if (active && widget.loadError.isNotEmpty) {
            children.add(Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'Could not load the library. ${widget.loadError}',
                style: gs(16),
              ),
            ));
          }
          children.add(pageBody);
          final content = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          );

          pageWidget = Scrollbar(
            controller: _controllers[index],
            thumbVisibility: false,
            radius: const Radius.circular(3),
            thickness: 5,
            child: SingleChildScrollView(
              controller: _controllers[index],
              child: Padding(
                padding: const EdgeInsets.fromLTRB(L.margin, 24, L.margin, 96),
                child: content,
              ),
            ),
          );
        }
      }

      pages.add(
        Positioned.fill(
          child: Offstage(
            offstage: !visible,
            child: IgnorePointer(
              ignoring: !active,
              child: ExcludeSemantics(
                excluding: !active,
                child: AnimatedOpacity(
                  opacity: active ? 1 : 0,
                  duration: active
                      ? const Duration(milliseconds: 240)
                      : const Duration(milliseconds: 140),
                  curve: active ? M.easeOut : M.easeIn,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: offset),
                    duration: M.pageSwipe,
                    curve: M.emphasized,
                    builder: (context, x, child) => Transform.translate(
                      offset: Offset(x, 0),
                      child: child,
                    ),
                    child: RepaintBoundary(child: pageWidget),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Stack(children: pages);
  }
}

class HomeView extends StatefulWidget {
  const HomeView({
    super.key,
    required this.config,
    required this.current,
    required this.games,
    required this.onOpen,
    required this.onNavigate,
  });

  final Config config;
  final Game? current;
  final List<Game> games;
  final void Function(int id, String trigger) onOpen;
  final ValueChanged<String> onNavigate;

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  String _status = '';
  String? _failedHeroLogo;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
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
    final recent = widget.games
        .where((game) => game.lastPlayed != null && game.lastPlayed!.isNotEmpty)
        .take(5)
        .toList();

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
          GameAction(game: current, onStatus: (message) {
            if (!mounted || widget.current?.id != current.id) return;
            _timer?.cancel();
            setState(() => _status = message);
            if (message.isNotEmpty) {
              _timer = Timer(const Duration(seconds: 4), () {
                if (mounted) setState(() => _status = '');
              });
            }
          }),
          CssButton(
            label: 'Details',
            kind: CssButtonKind.outlineLight,
            onTap: () => widget.onOpen(current.id, 'hero-details'),
          ),
        ],
        status: _status,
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
            label: 'Log in to Steam',
            kind: CssButtonKind.filled,
            onTap: () => widget.onNavigate('Stores'),
          ),
          CssButton(
            label: 'Add a game',
            kind: CssButtonKind.outlineLight,
            onTap: () => widget.onNavigate('Add game'),
          ),
        ],
        status: '',
      );
    }

    final storesCard = Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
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
            Text(
              'No stores connected yet.',
              style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Home',
          style: gs(32,
              weight: 500,
              lineHeight: 1.2,
              letterSpacingEm: -0.035,
              color: C.onSurface),
        ),
        const SizedBox(height: 20),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: heroCard),
              const SizedBox(width: 24),
              SizedBox(width: 320, child: storesCard),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: Text(
                'Recently played',
                style: gs(22, weight: 500, lineHeight: 1.3, color: C.onSurface),
              ),
            ),
            CssButton(
              label: 'See all',
              kind: CssButtonKind.text,
              onTap: () => widget.onNavigate('Library'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (recent.isNotEmpty)
          Row(
            children: [
              for (var i = 0; i < recent.length; i++) ...[
                if (i > 0) const SizedBox(width: 16),
                Expanded(
                  child: _GameCard(
                    game: recent[i],
                    keyId: 'recent-${recent[i].id}',
                    wide: true,
                    onTap: () =>
                        widget.onOpen(recent[i].id, 'recent-${recent[i].id}'),
                    semanticLabel: 'Details for ${recent[i].name}',
                  ),
                ),
              ],
            ],
          )
        else
          Text(
            'No recently played games yet.',
            style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
          ),
      ],
    );
  }

  Widget _hero({
    required String overline,
    required String title,
    required String meta,
    required List<Widget> actions,
    required String status,
    String? background,
    String? logo,
  }) {
    if (background != null && background.isNotEmpty) {
      return _artHero(
        overline: overline,
        title: title,
        meta: meta,
        actions: actions,
        status: status,
        background: background,
        logo: logo,
      );
    }
    return Container(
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
            Text(
              overline,
              style: gs(14,
                  weight: 500, lineHeight: 20 / 14, color: C.onPrimaryContainer),
            ),
            const SizedBox(height: 2),
            Text(
              title,
              style: gs(45,
                  weight: 600,
                  lineHeight: 1.05,
                  letterSpacingEm: -0.02,
                  color: C.onPrimaryContainer),
            ),
            const SizedBox(height: 6),
            Text(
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
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  status,
                  style: gs(14,
                      lineHeight: 20 / 14, color: C.onPrimaryContainer),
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
    required String status,
    required String background,
    String? logo,
  }) {
    final logoUrl =
        logo != null && logo.isNotEmpty && _failedHeroLogo != logo ? logo : null;
    return Container(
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
              child: DecoratedBox(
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
                            onFailed: () {
                              if (mounted) {
                                setState(() => _failedHeroLogo = logo);
                              }
                            },
                          )
                        : Align(
                            alignment: Alignment.centerRight,
                            child: Text(
                              title,
                              textAlign: TextAlign.right,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: gs(28,
                                  weight: 600,
                                  lineHeight: 1.1,
                                  letterSpacingEm: -0.02,
                                  color: C.onSurface),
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
                    Text(
                      overline,
                      style: gs(40,
                          weight: 600,
                          lineHeight: 1.05,
                          letterSpacingEm: -0.02,
                          color: C.onSurface),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(19,
                          weight: 600, lineHeight: 24 / 19, color: C.onSurface),
                    ),
                    const SizedBox(height: 2),
                    Text(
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
                    if (status.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          status,
                          style: gs(14,
                              lineHeight: 20 / 14, color: C.onSurfaceVariant),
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: C.surfaceContainerLow,
        borderRadius: BorderRadius.circular(S.m),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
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
                Text(
                  name,
                  style: gs(15,
                      weight: 600, lineHeight: 20 / 15, color: C.onSurface),
                ),
                Text(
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
    this.semanticLabel,
  });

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
    return Pressable(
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
            Text(
              widget.game.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: gs(14,
                  weight: 500, lineHeight: 20 / 14, color: C.onSurface),
            ),
          ],
        );
      },
    );
  }
}

class LibraryView extends StatefulWidget {
  const LibraryView({
    super.key,
    required this.games,
    required this.loaded,
    required this.steamError,
    required this.loadError,
    required this.filter,
    required this.setFilter,
    required this.onOpen,
    required this.scrollController,
  });

  final List<Game> games;
  final bool loaded;
  final String steamError;
  final String loadError;
  final String filter;
  final ValueChanged<String> setFilter;
  final void Function(int id, String trigger) onOpen;
  final ScrollController scrollController;

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<LibraryView> {
  List<Game> get _shown {
    if (widget.filter == 'All') return widget.games;
    return widget.games.where((game) {
      if (widget.filter == 'Favorites') return game.favorite;
      if (widget.filter == 'Epic Games') return game.stores.contains('Epic');
      return game.stores.contains(widget.filter);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final labelSize = clampNum(0.022 * viewportWidth, 22, 34);

    return CustomScrollView(
      controller: widget.scrollController,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(L.margin, 24, L.margin, 0),
          sliver: SliverList.list(
            children: [
              Text(
                'Library',
                style: gs(32,
                    weight: 500,
                    lineHeight: 1.2,
                    letterSpacingEm: -0.035,
                    color: C.onSurface),
              ),
              const SizedBox(height: 20),
              if (widget.loadError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(
                    'Could not load the library. ${widget.loadError}',
                    style: gs(16),
                  ),
                ),
              if (widget.steamError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(widget.steamError, style: gs(16)),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final name in libraryFilters)
                    ChipButton(
                      label: name,
                      selected: widget.filter == name,
                      onTap: () => widget.setFilter(name),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              if (!widget.loaded)
                Text(
                  'Loading games…',
                  style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
                )
              else if (shown.isEmpty)
                Text(
                  widget.games.isEmpty
                      ? 'Your library is empty. Connect Steam or enable Epic library sync in Stores, or add a game.'
                      : 'No games match this filter.',
                  style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
                ),
            ],
          ),
        ),
        if (widget.loaded && shown.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(L.margin, 0, L.margin, 32),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                const spacing = 16.0;
                final itemWidth =
                    (constraints.crossAxisExtent - spacing * 5) / 6;
                final itemHeight = itemWidth * 4 / 3 + 29;
                return SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 6,
                    crossAxisSpacing: spacing,
                    mainAxisSpacing: 20,
                    mainAxisExtent: itemHeight,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final game = shown[index];
                      return RepaintBoundary(
                        child: _LibraryItem(
                          game: game,
                          labelSize: labelSize,
                          onTap: () =>
                              widget.onOpen(game.id, 'library-${game.id}'),
                        ),
                      );
                    },
                    childCount: shown.length,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _LibraryItem extends StatelessWidget {
  const _LibraryItem({
    required this.game,
    required this.labelSize,
    required this.onTap,
  });

  final Game game;
  final double labelSize;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      focusRadius: S.l,
      builder: (context, state) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 3 / 4,
              child: Stack(fit: StackFit.expand, children: [
                Cover(game: game, radius: S.l, labelSize: labelSize,
                    hovered: state.hovered, pressed: state.pressed),
                if (game.store != 'Local')
                  Positioned(top: 6, right: 6, child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(color: C.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(S.m)),
                    child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
                      for (final store in game.stores) StoreIcon(store, size: 20),
                    ]),
                  )),
              ]),
            ),
            const SizedBox(height: 8),
            Text(
              game.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: gs(14,
                  weight: 500, lineHeight: 20 / 14, color: C.onSurface),
            ),
          ],
        );
      },
    );
  }
}

class DownloadsView extends StatelessWidget {
  const DownloadsView({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Downloads',
          style: gs(32,
              weight: 500,
              lineHeight: 1.2,
              letterSpacingEm: -0.035,
              color: C.onSurface),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: C.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(S.xl),
          ),
          child: Text(
            'Nothing here yet.',
            style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

class StoresView extends StatefulWidget {
  const StoresView({
    super.key,
    required this.config,
    required this.onChange,
    required this.onLibraryChange,
  });

  final Config config;
  final ValueChanged<Config> onChange;
  final VoidCallback onLibraryChange;

  @override
  State<StoresView> createState() => _StoresViewState();
}

class _StoresViewState extends State<StoresView> {
  String? _busy;
  SteamAccount? _steam;
  String _steamError = '';
  EpicAccount? _epic;
  String _epicError = '';
  String _epicStatus = '';
  List<SteamAccount> _steamAccounts = [];
  List<EpicAccount> _epicAccounts = [];

  @override
  void initState() {
    super.initState();
    steamAccount().then((account) {
      if (!mounted) return;
      setState(() => _steam = account);
      _setStore('Steam', account != null);
    }).catchError((Object error) {
      if (mounted) setState(() => _steamError = errorText(error));
    });
    epicAccount().then((account) {
      if (!mounted) return;
      setState(() => _epic = account);
      _setStore('Epic', account != null);
    }).catchError((Object error) {
      if (mounted) setState(() => _epicError = errorText(error));
    });
    _refreshSavedAccounts();
  }

  Future<void> _refreshSavedAccounts() async {
    try {
      final steam = await steamSavedAccounts();
      final epic = await epicSavedAccounts();
      if (!mounted) return;
      setState(() {
        _steamAccounts = steam;
        _epicAccounts = epic;
      });
    } catch (_) {}
  }

  void _setStore(String id, bool connected) {
    final current = widget.config;
    final list = current.stores;
    final next = connected
        ? (list.contains(id) ? list : [...list, id])
        : list.where((store) => store != id).toList();
    if (next.length == list.length) return;
    widget.onChange(current.copyWith(stores: next));
  }

  Future<void> _logIn() async {
    if (_busy != null) return;
    setState(() {
      _busy = 'Steam-login';
      _steamError = '';
    });
    try {
      final account = await steamLogin();
      if (!mounted) return;
      setState(() => _steam = account);
      _setStore('Steam', true);
      await _refreshSavedAccounts();
      if (!mounted) return;
      widget.onLibraryChange();
      notifications.notify(
        title: 'Steam',
        body: 'Signed in as ${account.name}.',
        icon: 'storefront',
      );
    } catch (error) {
      final message = errorText(error);
      if (mounted) setState(() => _steamError = message);
      notifications.notify(
        title: 'Steam sign in failed',
        body: message,
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _logOut() async {
    if (_busy != null) return;
    setState(() {
      _busy = 'Steam-logout';
      _steamError = '';
    });
    try {
      await steamLogout();
      if (!mounted) return;
      setState(() => _steam = null);
      _setStore('Steam', false);
      await _refreshSavedAccounts();
      if (!mounted) return;
      widget.onLibraryChange();
      notifications.notify(
        title: 'Steam',
        body: 'Signed out.',
        icon: 'storefront',
      );
    } catch (error) {
      if (mounted) setState(() => _steamError = errorText(error));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _switchSteamAccount() async {
    if (_busy != null) return;
    final accounts = await steamSavedAccounts();
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => _AccountPickerDialog(
        title: 'Switch Steam account',
        store: 'Steam',
        accounts: [
          for (final account in accounts)
            _AccountChoice(
              id: account.id,
              name: account.name,
              avatar: account.avatar,
            ),
        ],
        currentId: _steam?.id ?? '',
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == _AccountPickerDialog.addAccount) {
      await _logIn();
      return;
    }
    if (choice == _steam?.id) return;
    setState(() {
      _busy = 'Steam-switch';
      _steamError = '';
    });
    try {
      final account = await switchSteamAccount(choice);
      if (!mounted) return;
      setState(() => _steam = account);
      _setStore('Steam', true);
      await _refreshSavedAccounts();
      if (!mounted) return;
      widget.onLibraryChange();
      notifications.notify(
        title: 'Steam',
        body: 'Switched to ${account.name}.',
        icon: 'storefront',
      );
    } catch (error) {
      if (mounted) setState(() => _steamError = errorText(error));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _afterEpicLogin(EpicAccount account) async {
    if (!mounted) return;
    setState(() {
      _epic = account;
      _epicStatus = 'Syncing Epic library with Legendary…';
    });
    _setStore('Epic', true);
    try {
      await refreshLegendaryLibrary();
      if (!mounted) return;
      setState(() => _epicStatus = 'Epic library synced with Legendary');
      notifications.notify(
        title: 'Epic Games',
        body: 'Epic library synced with Legendary.',
        icon: 'storefront',
      );
    } catch (error) {
      if (mounted) setState(() => _epicStatus = errorText(error));
    }
    await _refreshSavedAccounts();
    if (mounted) widget.onLibraryChange();
  }

  Future<void> _switchEpicAccount() async {
    if (_busy != null) return;
    final accounts = await epicSavedAccounts();
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => _AccountPickerDialog(
        title: 'Switch Epic Games account',
        store: 'Epic',
        accounts: [
          for (final account in accounts)
            _AccountChoice(id: account.id, name: account.name),
        ],
        currentId: _epic?.id ?? '',
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == _AccountPickerDialog.addAccount) {
      await _logInEpic();
      return;
    }
    if (choice == _epic?.id) return;
    setState(() {
      _busy = 'Epic-switch';
      _epicError = '';
      _epicStatus = '';
    });
    try {
      final account = await switchEpicAccount(choice);
      await _afterEpicLogin(account);
    } catch (error) {
      if (mounted) setState(() => _epicError = errorText(error));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _logInEpic() async {
    if (_busy != null) return;
    setState(() {
      _busy = 'Epic-login';
      _epicError = '';
      _epicStatus = '';
    });
    try {
      final account = await epicLogin();
      await _afterEpicLogin(account);
    } catch (error) {
      if (mounted) setState(() => _epicError = errorText(error));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _logInEpicWithCode() async {
    if (_busy != null) return;
    setState(() => _epicError = '');
    await openEpicLoginPage();
    if (!mounted) return;
    final account = await showDialog<EpicAccount>(
      context: context,
      barrierDismissible: false,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => const _EpicCodeDialog(),
    );
    if (account == null || !mounted) return;
    setState(() {
      _busy = 'Epic-sync';
      _epicError = '';
      _epicStatus = '';
    });
    try {
      await _afterEpicLogin(account);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _logOutEpic() async {
    if (_busy != null) return;
    setState(() {
      _busy = 'Epic-logout';
      _epicError = '';
      _epicStatus = '';
    });
    try {
      await epicLogout();
      if (!mounted) return;
      setState(() => _epic = null);
      _setStore('Epic', false);
      await _refreshSavedAccounts();
      if (!mounted) return;
      widget.onLibraryChange();
    } catch (error) {
      if (mounted) setState(() => _epicError = errorText(error));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _refreshEpic() async {
    if (_busy != null || _epic == null) return;
    setState(() {
      _busy = 'Epic-refresh';
      _epicError = '';
      _epicStatus = '';
    });
    try {
      await refreshLegendaryLibrary();
      if (!mounted) return;
      widget.onLibraryChange();
      setState(() => _epicStatus = 'Epic library synced with Legendary');
    } catch (error) {
      if (mounted) setState(() => _epicError = errorText(error));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final steam = _steam;
    final steamBusy = _busy == 'Steam-login' ||
        _busy == 'Steam-logout' ||
        _busy == 'Steam-switch';
    final steamStatus = _busy == 'Steam-login'
        ? 'Waiting for the Steam login window…'
        : _busy == 'Steam-logout'
            ? 'Logging out…'
            : _busy == 'Steam-switch'
                ? 'Switching account…'
                : (steam != null
                    ? 'Logged in as ${steam.name}'
                    : 'Not connected');
    final steamBusyLabel = _busy == 'Steam-login'
        ? 'Opening Steam…'
        : _busy == 'Steam-logout'
            ? 'Logging out…'
            : 'Switching…';
    final steamActions = <Widget>[
      if (steamBusy)
        CssButton(
          label: steamBusyLabel,
          kind: CssButtonKind.tonal,
          enabled: false,
          onTap: null,
        )
      else ...[
        if (steam != null || _steamAccounts.isNotEmpty) ...[
          CssButton(
            label: 'Switch account',
            kind: CssButtonKind.tonal,
            enabled: _busy == null,
            onTap: _switchSteamAccount,
          ),
          const SizedBox(width: 8),
        ],
        CssButton(
          label: steam != null ? 'Log out' : 'Log in',
          kind: CssButtonKind.tonal,
          enabled: _busy == null,
          onTap: steam != null ? _logOut : _logIn,
        ),
      ],
    ];

    final rows = <Widget>[];
    rows.add(_row(
      leading: steam != null && steam.avatar.isNotEmpty
          ? ClipRRect(
              borderRadius: BorderRadius.circular(S.m),
              child: ArtImage(url: steam.avatar, fit: BoxFit.cover),
            )
          : const StoreIcon('Steam', size: 26),
      title: 'Steam',
      status: steamStatus,
      button: Row(mainAxisSize: MainAxisSize.min, children: steamActions),
    ));
    if (_steamError.isNotEmpty) {
      rows.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(_steamError, style: gs(16)),
      ));
    }
    {
      final epic = _epic;
      final epicBusy = _busy == 'Epic-login' ||
          _busy == 'Epic-logout' ||
          _busy == 'Epic-refresh' ||
          _busy == 'Epic-sync' ||
          _busy == 'Epic-switch';
      final status = _busy == 'Epic-login'
          ? 'Waiting for the Epic login window…'
          : _busy == 'Epic-logout'
              ? 'Logging out…'
              : _busy == 'Epic-refresh'
                  ? 'Refreshing…'
                  : _busy == 'Epic-sync'
                      ? 'Syncing Epic library with Legendary…'
                      : _busy == 'Epic-switch'
                          ? (_epicStatus.isNotEmpty
                              ? _epicStatus
                              : 'Switching Epic account…')
                          : epic != null
                              ? (_epicStatus.isNotEmpty
                                  ? _epicStatus
                                  : 'Logged in as ${epic.name}')
                              : 'Not connected';
      final actions = <Widget>[
        if (epic != null && !epicBusy) ...[
          CssButton(
            label: 'Refresh',
            kind: CssButtonKind.tonal,
            enabled: _busy == null,
            onTap: _refreshEpic,
          ),
          const SizedBox(width: 8),
          CssButton(
            label: 'Switch account',
            kind: CssButtonKind.tonal,
            enabled: _busy == null,
            onTap: _switchEpicAccount,
          ),
          const SizedBox(width: 8),
        ],
        if (epicBusy)
          CssButton(
            label: _busy == 'Epic-login'
                ? 'Opening Epic…'
                : _busy == 'Epic-logout'
                    ? 'Logging out…'
                    : _busy == 'Epic-refresh'
                        ? 'Refreshing…'
                        : _busy == 'Epic-switch'
                            ? 'Switching…'
                            : 'Syncing…',
            kind: CssButtonKind.tonal,
            enabled: false,
            onTap: null,
          )
        else ...[
          if (epic == null) ...[
            if (_epicAccounts.isNotEmpty) ...[
              CssButton(
                label: 'Switch account',
                kind: CssButtonKind.text,
                enabled: _busy == null,
                onTap: _switchEpicAccount,
              ),
              const SizedBox(width: 4),
            ],
            CssButton(
              label: 'Use a code',
              kind: CssButtonKind.text,
              enabled: _busy == null,
              onTap: _logInEpicWithCode,
            ),
            const SizedBox(width: 4),
          ],
          CssButton(
            label: epic != null ? 'Log out' : 'Log in',
            kind: CssButtonKind.tonal,
            enabled: _busy == null,
            onTap: epic != null ? _logOutEpic : _logInEpic,
          ),
        ],
      ];
      rows.add(_row(
        leading: const StoreIcon('Epic', size: 26),
        title: 'Epic Games',
        status: status,
        button: Row(mainAxisSize: MainAxisSize.min, children: actions),
      ));
      if (_epicError.isNotEmpty) {
        rows.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(_epicError, style: gs(16)),
        ));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Stores',
          style: gs(32,
              weight: 500,
              lineHeight: 1.2,
              letterSpacingEm: -0.035,
              color: C.onSurface),
        ),
        const SizedBox(height: 20),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              rows[i],
            ],
          ],
        ),
      ],
    );
  }

  Widget _row({
    required Widget leading,
    required String title,
    required String status,
    required Widget button,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: C.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(S.m),
            ),
            child: leading,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: gs(18,
                      weight: 600, lineHeight: 24 / 18, color: C.onSurface),
                ),
                const SizedBox(height: 2),
                Text(
                  status,
                  style: gs(14,
                      lineHeight: 20 / 14, color: C.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          button,
        ],
      ),
    );
  }
}

class _EpicCodeDialog extends StatefulWidget {
  const _EpicCodeDialog();

  @override
  State<_EpicCodeDialog> createState() => _EpicCodeDialogState();
}

class _EpicCodeDialogState extends State<_EpicCodeDialog> {
  final TextEditingController _code = TextEditingController();
  bool _busy = false;
  String _error = '';

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_code.text.trim().isEmpty) {
      setState(() => _error = 'Paste the authorizationCode value first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final account = await epicLoginWithCode(_code.text);
      if (!mounted) return;
      Navigator.of(context).pop(account);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Dialog(
        backgroundColor: C.surfaceContainer,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(S.xl),
        ),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Alternative Epic login',
                  style: gs(24, weight: 700, color: C.onSurface),
                ),
                const SizedBox(height: 8),
                Text(
                  'Log in to Epic in your browser. Copy the authorizationCode value from the page, then paste it here.',
                  style: gs(14,
                      lineHeight: 20 / 14, color: C.onSurfaceVariant),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        epicLoginPageUrl,
                        style: gs(13, color: C.primary),
                      ),
                    ),
                    CssButton(
                      label: 'Open browser',
                      kind: CssButtonKind.text,
                      height: 36,
                      enabled: !_busy,
                      onTap: () => openEpicLoginPage(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _code,
                  enabled: !_busy,
                  autofocus: true,
                  maxLines: 1,
                  textAlignVertical: TextAlignVertical.center,
                  style: gs(14, color: C.onSurface),
                  cursorColor: C.primary,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: C.surfaceContainerHigh,
                    hintText: 'authorizationCode',
                    hintStyle: gs(14, color: C.onSurfaceVariant),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 14),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(S.m),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(S.m),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(S.m),
                      borderSide: const BorderSide(color: C.primary, width: 2),
                    ),
                  ),
                ),
                if (_error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      _error,
                      style: gs(13, color: C.error),
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    CssButton(
                      label: 'Cancel',
                      kind: CssButtonKind.text,
                      enabled: !_busy,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 8),
                    CssButton(
                      label: _busy ? 'Signing in…' : 'Log in',
                      enabled: !_busy,
                      onTap: _submit,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AccountChoice {
  const _AccountChoice({required this.id, required this.name, this.avatar = ''});

  final String id;
  final String name;
  final String avatar;
}

class _AccountPickerDialog extends StatelessWidget {
  const _AccountPickerDialog({
    required this.title,
    required this.store,
    required this.accounts,
    required this.currentId,
  });

  static const addAccount = '__add_account__';
  final String title;
  final String store;
  final List<_AccountChoice> accounts;
  final String currentId;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: C.surfaceContainer,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(S.xl),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: gs(24, weight: 700, color: C.onSurface),
              ),
              const SizedBox(height: 8),
              Text(
                'Pick a saved account or add another one.',
                style: gs(14,
                    lineHeight: 20 / 14, color: C.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              if (accounts.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    'No saved accounts yet.',
                    style: gs(14, color: C.onSurfaceVariant),
                  ),
                )
              else
                for (final account in accounts)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Pressable(
                      onTap: () => Navigator.of(context).pop(account.id),
                      focusRadius: S.l,
                      semanticLabel: account.name,
                      builder: (context, state) {
                        final current = account.id == currentId;
                        final bg = current
                            ? C.secondaryContainer
                            : state.pressed
                                ? mix(C.onSurface, 0.12, C.surfaceContainerHigh)
                                : state.hovered
                                    ? mix(C.onSurface, 0.08, C.surfaceContainerHigh)
                                    : C.surfaceContainerHigh;
                        final fg = current
                            ? C.onSecondaryContainer
                            : C.onSurface;
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: bg,
                            borderRadius: BorderRadius.circular(S.l),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                clipBehavior: Clip.antiAlias,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: C.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(S.m),
                                ),
                                child: account.avatar.isNotEmpty
                                    ? ArtImage(
                                        url: account.avatar,
                                        fit: BoxFit.cover,
                                      )
                                    : StoreIcon(store, size: 24),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  account.name,
                                  overflow: TextOverflow.ellipsis,
                                  style: gs(16, weight: 600,
                                      lineHeight: 22 / 16, color: fg),
                                ),
                              ),
                              if (current) ...[
                                const SizedBox(width: 8),
                                SymbolIcon(
                                  'check',
                                  size: 20,
                                  color: C.onSecondaryContainer,
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              const SizedBox(height: 4),
              CssButton(
                label: 'Add another account',
                kind: CssButtonKind.tonal,
                icon: 'add',
                onTap: () =>
                    Navigator.of(context).pop(_AccountPickerDialog.addAccount),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  CssButton(
                    label: 'Cancel',
                    kind: CssButtonKind.text,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const _settingsTabs = [
  ('appearance', 'Appearance'),
  ('library', 'Library'),
  ('sound', 'Sound'),
  ('startup', 'Startup'),
];

class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    required this.config,
    required this.onChange,
    required this.onReloadLibrary,
  });

  final Config config;
  final ValueChanged<Config> onChange;
  final VoidCallback onReloadLibrary;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView>
    with TickerProviderStateMixin {
  String _tab = 'appearance';
  bool _leaving = false;
  bool _importing = false;
  String _libraryStatus = '';
  Timer? _leaveTimer;
  late final AnimationController _tabIn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..forward();
  late final AnimationController _leave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
  );

  @override
  void dispose() {
    _leaveTimer?.cancel();
    _tabIn.dispose();
    _leave.dispose();
    super.dispose();
  }

  void _go(String next) {
    if (next == _tab || _leaving) return;
    setState(() => _leaving = true);
    _leave.forward(from: 0);
    _leaveTimer?.cancel();
    _leaveTimer = Timer(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      setState(() {
        _tab = next;
        _leaving = false;
      });
      _leave.value = 0;
      _tabIn.forward(from: 0);
    });
  }

  Future<void> _importSteamGames() async {
    if (_importing) return;
    setState(() {
      _importing = true;
      _libraryStatus = '';
    });
    try {
      final games = await importInstalledSteamGames();
      if (!mounted) return;
      final message = games.isEmpty
          ? 'No installed Steam games found.'
          : 'Imported ${games.length} installed Steam game${games.length == 1 ? '' : 's'}.';
      setState(() => _libraryStatus = message);
      notifications.notify(
        title: games.isEmpty ? 'Steam import' : 'Steam games imported',
        body: message,
        icon: 'download',
      );
      widget.onReloadLibrary();
    } catch (error) {
      final message = errorText(error);
      if (mounted) setState(() => _libraryStatus = message);
      notifications.notify(
        title: 'Steam import failed',
        body: message,
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _openAppsFolder() async {
    try {
      await openTintcadeAppsFolder();
    } catch (error) {
      if (mounted) setState(() => _libraryStatus = errorText(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.config;
    final void Function(Config) change = widget.onChange;

    final rows = <Widget>[];
    Widget gap() => const SizedBox(height: 8);

    if (_tab == 'appearance') {
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Dynamic color',
        title: 'Dynamic color',
        detail: 'Use colors from your wallpaper.',
        checked: config.appearance.accentSource == 'Wallpaper',
        onChanged: (_) {
          change(config.copyWith(
            appearance: config.appearance.copyWith(
              accentSource: config.appearance.accentSource == 'Wallpaper'
                  ? 'Custom color'
                  : 'Wallpaper',
            ),
          ));
        },
      ));
      rows.add(gap());
      rows.add(Choice(
        label: 'Game background',
        options: gameBackgroundModes,
        value: config.appearance.gameBackgroundMode,
        onChange: (mode) {
          change(config.copyWith(
            appearance:
                config.appearance.copyWith(gameBackgroundMode: mode),
          ));
        },
      ));
      rows.add(gap());
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Use Steam art for Epic games',
        title: 'Use Steam art for Epic games',
        detail: 'Use Steam covers, backgrounds, and game details when the game is on Steam.',
        checked: config.library.steamArtForEpic,
        onChanged: (value) {
          change(config.copyWith(
            library: config.library.copyWith(steamArtForEpic: value),
          ));
        },
      ));
    } else if (_tab == 'library') {
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Ignore Tintcade system',
        title: 'Ignore Tintcade system',
        detail:
            'Hide the Tintcade library and use games installed by Steam and Epic with their launchers.',
        checked: config.library.ignoreTintcadeSystem,
        onChanged: (value) {
          change(config.copyWith(
            library: config.library.copyWith(ignoreTintcadeSystem: value),
          ));
        },
      ));
      rows.add(gap());
      rows.add(SettingRow(
        padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Installed Steam games',
                      style: gs(16, weight: 500, lineHeight: 22 / 16)),
                  const SizedBox(height: 2),
                  Text(
                    'Import games installed in Steam. Tintcade uses their Steam folder and launches them with Steam.',
                    style: gs(14,
                        lineHeight: 20 / 14, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            CssButton(
              label: _importing ? 'Importing…' : 'Import installed Steam games',
              kind: CssButtonKind.tonal,
              enabled: !_importing,
              onTap: _importSteamGames,
            ),
          ],
        ),
      ));
      rows.add(gap());
      rows.add(SettingRow(
        padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Tintcade games folder',
                      style: gs(16, weight: 500, lineHeight: 22 / 16)),
                  const SizedBox(height: 2),
                  Text(
                    'Downloads will use this folder. Installed Steam games keep using their Steam folder.',
                    style: gs(14,
                        lineHeight: 20 / 14, color: C.onSurfaceVariant),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tintcadeAppsDir().path,
                    style: gs(13, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            CssButton(
              label: 'Open folder',
              kind: CssButtonKind.tonal,
              onTap: _openAppsFolder,
            ),
          ],
        ),
      ));
      if (_libraryStatus.isNotEmpty) {
        rows.add(Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(_libraryStatus, style: gs(14)),
        ));
      }
    } else if (_tab == 'sound') {
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Background music',
        title: 'Background music',
        detail: 'Play music while you browse.',
        checked: config.home.backgroundMusic,
        onChanged: (value) {
          change(config.copyWith(
            home: config.home.copyWith(backgroundMusic: value),
          ));
        },
      ));
      rows.add(gap());
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'UI sounds',
        title: 'UI sounds',
        detail: 'Play quiet sounds for clicks and toggles.',
        checked: config.soundUiSounds,
        onChanged: (value) {
          change(config.copyWith(soundUiSounds: value));
        },
      ));
      rows.add(gap());
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Notifications',
        title: 'Notifications',
        detail: 'Show alerts for game launches, imports, and account changes.',
        checked: config.soundNotifications,
        onChanged: (value) {
          change(config.copyWith(soundNotifications: value));
        },
      ));
    } else {
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Start with computer',
        title: 'Start with computer',
        detail: 'Open Tintcade when you sign in.',
        checked: config.startup.openAtLogin,
        onChanged: (value) {
          change(config.copyWith(
            startup: config.startup.copyWith(openAtLogin: value),
          ));
        },
      ));
      rows.add(gap());
      rows.add(ToggleRow(
        settingsStyle: true,
        label: 'Start in Big Picture',
        title: 'Start in Big Picture',
        detail: 'Open straight into couch mode.',
        checked: config.startInBigPicture,
        onChanged: (value) {
          change(config.copyWith(startInBigPicture: value));
        },
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Settings',
          style: gs(32,
              weight: 500,
              lineHeight: 1.2,
              letterSpacingEm: -0.035,
              color: C.onSurface),
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tab in _settingsTabs)
              ChipButton(
                label: tab.$2,
                selected: _tab == tab.$1,
                onTap: () => _go(tab.$1),
              ),
          ],
        ),
        const SizedBox(height: 20),
        AnimatedBuilder(
          animation: Listenable.merge([_tabIn, _leave]),
          builder: (context, child) {
            final opacity = _leaving
                ? 1 - M.easeIn.transform(_leave.value)
                : M.easeOut.transform(_tabIn.value);
            return Opacity(
              opacity: opacity.clamp(0.0, 1.0),
              child: IgnorePointer(ignoring: _leaving, child: child),
            );
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          ),
        ),
      ],
    );
  }
}

class AddGameView extends StatelessWidget {
  const AddGameView({
    super.key,
    required this.loaded,
    required this.loadError,
    required this.picking,
    required this.added,
    required this.pickError,
    required this.onChoose,
    required this.onViewGame,
  });

  final bool loaded;
  final String loadError;
  final bool picking;
  final Game? added;
  final String pickError;
  final VoidCallback onChoose;
  final ValueChanged<int> onViewGame;

  @override
  Widget build(BuildContext context) {
    final added = this.added;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Add game',
          style: gs(32,
              weight: 500,
              lineHeight: 1.2,
              letterSpacingEm: -0.035,
              color: C.onSurface),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: C.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(S.xl),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Select the executable for an installed game.',
                style:
                    gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    CssButton(
                      label: picking ? 'Choosing…' : 'Choose executable',
                      kind: CssButtonKind.filled,
                      enabled: !(!loaded || loadError.isNotEmpty || picking),
                      onTap: onChoose,
                    ),
                    if (added != null)
                      CssButton(
                        label: 'View game',
                        kind: CssButtonKind.tonal,
                        onTap: () => onViewGame(added.id),
                      ),
                  ],
                ),
              ),
              if (added != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(
                    '${added.name} is in your library.',
                    style: gs(16),
                  ),
                ),
              if (pickError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(pickError, style: gs(16)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
