import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'art_cache.dart';
import 'config.dart';
import 'game_detail.dart';
import 'game_library.dart';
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
  'library_books',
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
    _data = null;
    ArtCache.load(widget.url).then((data) {
      if (mounted && data != null) setState(() => _data = data);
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
          final ratio = (data.width ?? 16) / (data.height ?? 9);
          final height = width / ratio;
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
  final Set<int> _requestedDetails = {};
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
    if (selected == null || selected.store != 'Steam') return;
    final id = selected.id;
    if (_requestedDetails.contains(id)) return;
    _requestedDetails.add(id);
    loadSteamDetails(selected).then((details) {
      if (!mounted) return;
      widget.updateGames((old) => [
            for (final game in old)
              if (game.id == id)
                game.copyWith(
                  description: details.description,
                  genres: details.genres,
                  achievementTotal:
                      details.achievementTotal ?? game.achievementTotal,
                  achievements: details.achievements ?? game.achievements,
                  art: mergeArt(game.art, details.art),
                )
              else
                game,
          ]);
    }).catchError((_) {
      _requestedDetails.remove(id);
    });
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
              onSteamChange: widget.onReloadLibrary,
            );
          } else if (label == 'Settings') {
            pageBody = SettingsView(
              config: widget.config,
              onChange: widget.onChange,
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
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _play() async {
    final current = widget.current;
    if (current == null) return;
    _timer?.cancel();
    try {
      final result = await playGame(current);
      if (!mounted) return;
      setState(() => _status = result);
      _timer = Timer(const Duration(milliseconds: 1600), () {
        if (mounted) setState(() => _status = '');
      });
    } catch (error) {
      if (mounted) setState(() => _status = errorText(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    final stores = [
      for (final entry in widget.config.stores)
        (
          entry,
          storeLabel(entry),
          widget.games.where((game) => game.store == entry).length,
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
        meta: storeLabel(current.store) +
            (current.lastPlayed != null && current.lastPlayed!.isNotEmpty
                ? ' · Last played ${current.lastPlayed}'
                : ''),
        actions: [
          CssButton(
            label: current.installed ? 'Play' : 'Install',
            kind: CssButtonKind.filled,
            onTap: _play,
          ),
          CssButton(
            label: 'Details',
            kind: CssButtonKind.outlineLight,
            onTap: () => widget.onOpen(current.id, 'hero-details'),
          ),
        ],
        status: _status,
      );
    } else {
      heroCard = _hero(
        overline: 'Your library',
        title: 'No games yet',
        meta: 'Log in to Steam on the Stores page to load your games, or add a game.',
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
  }) {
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
            child: const SymbolIcon('storefront', size: 20, color: C.primary),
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
      if (widget.filter == 'Epic Games') return game.store == 'Epic';
      return game.store == widget.filter;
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
                      ? 'Your library is empty. Log in to Steam on the Stores page to load your games, or add a game.'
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
              child: Cover(
                game: game,
                radius: S.l,
                labelSize: labelSize,
                hovered: state.hovered,
                pressed: state.pressed,
              ),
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

class _StoreRowDef {
  const _StoreRowDef(this.id, this.name, this.soon);
  final String id;
  final String name;
  final bool soon;
}

const _storeRows = [
  _StoreRowDef('Steam', 'Steam', false),
  _StoreRowDef('Epic', 'Epic Games', false),
  _StoreRowDef('GOG', 'GOG Galaxy', true),
];

class StoresView extends StatefulWidget {
  const StoresView({
    super.key,
    required this.config,
    required this.onChange,
    required this.onSteamChange,
  });

  final Config config;
  final ValueChanged<Config> onChange;
  final VoidCallback onSteamChange;

  @override
  State<StoresView> createState() => _StoresViewState();
}

class _StoresViewState extends State<StoresView> {
  String? _busy;
  SteamAccount? _steam;
  String _steamError = '';
  Timer? _epicTimer;

  @override
  void initState() {
    super.initState();
    steamAccount().then((account) {
      if (!mounted) return;
      setState(() => _steam = account);
      _setSteamStore(account != null);
    }).catchError((Object error) {
      if (mounted) setState(() => _steamError = errorText(error));
    });
  }

  @override
  void dispose() {
    _epicTimer?.cancel();
    super.dispose();
  }

  void _setSteamStore(bool connected) {
    final current = widget.config;
    final list = current.stores;
    final next = connected
        ? (list.contains('Steam') ? list : [...list, 'Steam'])
        : list.where((store) => store != 'Steam').toList();
    if (next.length == list.length) return;
    widget.onChange(current.copyWith(stores: next));
  }

  Future<void> _logIn() async {
    if (_busy != null) return;
    setState(() {
      _busy = 'Steam';
      _steamError = '';
    });
    try {
      final account = await steamLogin();
      if (!mounted) return;
      setState(() => _steam = account);
      _setSteamStore(true);
      widget.onSteamChange();
    } catch (error) {
      if (mounted) setState(() => _steamError = errorText(error));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _logOut() async {
    if (_busy != null) return;
    setState(() {
      _busy = 'Steam';
      _steamError = '';
    });
    try {
      await steamLogout();
      if (!mounted) return;
      setState(() => _steam = null);
      _setSteamStore(false);
      widget.onSteamChange();
    } catch (error) {
      if (mounted) setState(() => _steamError = errorText(error));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  void _manageEpic() {
    if (_busy != null) return;
    const id = 'Epic';
    final stores = widget.config.stores;
    if (stores.contains(id)) {
      widget.onChange(widget.config.copyWith(
        stores: stores.where((store) => store != id).toList(),
      ));
      return;
    }
    setState(() => _busy = id);
    _epicTimer?.cancel();
    _epicTimer = Timer(const Duration(seconds: 1), () {
      if (!mounted) return;
      if (widget.config.stores.contains(id)) {
        setState(() => _busy = null);
        return;
      }
      widget.onChange(widget.config.copyWith(
        stores: [...widget.config.stores, id],
      ));
      setState(() => _busy = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final stores = widget.config.stores;
    final steam = _steam;
    final steamStatus = _busy == 'Steam'
        ? (steam != null
            ? 'Logging out…'
            : 'Waiting for the Steam login window…')
        : (steam != null
            ? 'Logged in as ${steam.name}'
            : 'Not connected');
    final steamButtonLabel = _busy == 'Steam'
        ? (steam != null ? 'Logging out…' : 'Opening Steam…')
        : (steam != null ? 'Log out' : 'Log in');

    final rows = <Widget>[];
    rows.add(_row(
      leading: steam != null && steam.avatar.isNotEmpty
          ? ClipRRect(
              borderRadius: BorderRadius.circular(S.m),
              child: ArtImage(url: steam.avatar, fit: BoxFit.cover),
            )
          : const SymbolIcon('storefront', size: 26, color: C.primary),
      title: 'Steam',
      status: steamStatus,
      button: CssButton(
        label: steamButtonLabel,
        kind: CssButtonKind.tonal,
        enabled: _busy != 'Steam',
        onTap: steam != null ? _logOut : _logIn,
      ),
    ));
    if (_steamError.isNotEmpty) {
      rows.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(_steamError, style: gs(16)),
      ));
    }
    for (final store in _storeRows.where((s) => s.id != 'Steam')) {
      final connected = !store.soon && stores.contains(store.id);
      final status = store.soon
          ? 'Soon'
          : _busy == store.id
              ? 'Connecting…'
              : connected
                  ? 'Connected'
                  : 'Not connected';
      rows.add(_row(
        leading:
            const SymbolIcon('storefront', size: 26, color: C.primary),
        title: store.name,
        status: status,
        button: CssButton(
          label: 'Manage',
          kind: CssButtonKind.tonal,
          enabled: !(store.soon || _busy == store.id),
          onTap: _manageEpic,
        ),
      ));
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

const _settingsTabs = [
  ('appearance', 'Appearance'),
  ('sound', 'Sound'),
  ('startup', 'Startup'),
];

class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    required this.config,
    required this.onChange,
  });

  final Config config;
  final ValueChanged<Config> onChange;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView>
    with TickerProviderStateMixin {
  String _tab = 'appearance';
  bool _leaving = false;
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
