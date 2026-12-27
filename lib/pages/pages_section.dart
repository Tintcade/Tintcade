import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../achievements.dart';
import '../config.dart';
import '../epic.dart';
import '../game_detail.dart';
import '../game_library.dart';
import '../notifications.dart';
import '../platform.dart' show errorText;
import '../smooth_scroll.dart';
import '../tokens.dart';
import 'add_game.dart';
import 'home.dart';
import 'library.dart';
import 'settings.dart';
import 'stores.dart';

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
