import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../achievements.dart';
import '../config.dart';
import '../download_queue.dart';
import '../easings.dart';
import '../epic.dart';
import '../friends.dart';
import '../game_detail.dart';
import '../game_library.dart';
import '../notifications.dart';
import '../platform.dart' show PlatformExceptionText, errorText;
import '../smooth_scroll.dart';
import '../steam_ready.dart';
import '../steam_wallet.dart';
import '../tokens.dart';
import 'add_game.dart';
import 'downloads.dart';
import 'friends.dart';
import 'home.dart';
import 'library.dart';
import 'settings.dart';
import 'store_page.dart';

typedef UpdateGames = void Function(List<Game> Function(List<Game> old) update);

const pageLabels = [
  'Home',
  'Library',
  'Stores',
  'Friends',
  'Downloads',
  'Settings',
  'Add game',
];
const pageIcons = [
  'home',
  'widgets',
  'explore',
  'group',
  'download',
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
    required this.libraryVersion,
    required this.onReloadLibrary,
    this.libraryFilter,
    required this.wallet,
    required this.storeAccounts,
    required this.friends,
    this.otherAccounts = false,
  });

  /// Another Steam account on this computer has games of its own.
  final bool otherAccounts;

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
  final int libraryVersion;
  final VoidCallback onReloadLibrary;
  final ValueNotifier<String>? libraryFilter;
  final SteamWalletModel wallet;
  final FriendsModel friends;
  final ValueNotifier<bool> storeAccounts;

  @override
  State<PagesSection> createState() => _PagesSectionState();
}

class _PagesSectionState extends State<PagesSection> {
  bool _picking = false;
  Game? _added;
  late final _downloads = DownloadQueue(onInstalled: (installed) {
    widget.updateGames((games) => [
      for (final game in games)
        if (game.id == installed.id)
          game.copyWith(
            installed: true,
            installPath: installed.installPath,
            epic: installed.epic,
          )
        else
          game,
    ]);
    notifications.notify(
      title: installed.name,
      body: 'Installation complete.',
      icon: 'download',
    );
  });
  int? _currentId;
  String _filter = 'All';
  final Set<String> _requestedDetails = {};

  void _syncFilter() {
    final value = widget.libraryFilter?.value;
    if (value == null || value == _filter) return;
    setState(() => _filter = value);
  }
  final Set<String> _requestedEpic = {};
  final Set<String> _visited = {};
  final List<SmoothScrollController> _controllers =
      List.generate(pageLabels.length, (_) => SmoothScrollController());
  Timer? _premount;

  int? get _detailId => widget.detailId;
  bool get _showProton => Platform.isLinux && widget.config.library.protonDb;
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

  void _visitPage() {
    final label = pageLabels[widget.activeIndex];
    _visited.add(label);
    if (label == 'Downloads') unawaited(_downloads.refreshSpace());
  }

  @override
  void initState() {
    super.initState();
    _filter = widget.libraryFilter?.value ?? _filter;
    widget.libraryFilter?.addListener(_syncFilter);
    _visitPage();
    _maybeRequestDetails();
    // The library is built ahead, so switching to it stays instant. The others
    // are light, and only take memory once they are opened.
    _premount = Timer(const Duration(milliseconds: 500), () {
      if (mounted) setState(() => _visited.add('Library'));
    });
  }

  @override
  void didUpdateWidget(covariant PagesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.libraryFilter != widget.libraryFilter) {
      oldWidget.libraryFilter?.removeListener(_syncFilter);
      widget.libraryFilter?.addListener(_syncFilter);
      _syncFilter();
    }
    if (oldWidget.libraryVersion != widget.libraryVersion) {
      _requestedDetails.clear();
      _requestedEpic.clear();
    }
    _maybeRequestDetails();
    if (oldWidget.activeIndex != widget.activeIndex ||
        oldWidget.detailId != widget.detailId) {
      _visitPage();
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
    });
    try {
      final game = await pickGame();
      if (!mounted) return;
      if (game != null) {
        widget.updateGames((old) => [
              game,
              ...old.where((item) => item.id != game.id),
            ]);
        widget.libraryFilter?.value = 'All';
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
      notifications.notify(
        title: 'Could not add game',
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  bool _preparingSteam = false;

  Future<void> _install(Game game) async {
    if (_downloads.contains(game)) {
      widget.onNavigate('Downloads');
      return;
    }
    final store = await chooseInstallStore(context, game);
    if (!mounted || store == null) return;
    if (store == 'Steam' && !await _readySteam(game)) return;
    if (!mounted) return;
    _downloads.install(game, store);
    widget.onNavigate('Downloads');
  }

  Future<bool> _readySteam(Game game) async {
    if (_preparingSteam) return false;
    _preparingSteam = true;
    try {
      final active = _downloads.active;
      if (game.steamOwner != null &&
          active?.store == 'Steam' &&
          active!.state == DownloadState.running) {
        throw PlatformExceptionText(
          'It belongs to another Steam account. Wait for the current download.',
        );
      }
      notifications.notify(
        title: game.name,
        body: switch (game.steamOwner) {
          final owner? => 'Switching Steam to ${owner.name}…',
          _ => 'Getting Steam ready…',
        },
        icon: 'download',
      );
      return await readySteam(context, owner: game.steamOwner);
    } catch (error) {
      notifications.notify(
        title: 'Could not install ${game.name}',
        body: errorText(error),
        icon: 'error',
      );
      return false;
    } finally {
      _preparingSteam = false;
    }
  }

  void _openFromHome(int id, String trigger) {
    setState(() => _currentId = id);
    widget.onOpenGame(id, trigger);
  }

  @override
  void dispose() {
    widget.libraryFilter?.removeListener(_syncFilter);
    _downloads.dispose();
    _premount?.cancel();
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
                allAccounts: widget.otherAccounts
                    ? widget.config.library.allSteamAccounts
                    : null,
                onAllAccounts: (value) => widget.onChange(
                  widget.config.copyWith(
                    library:
                        widget.config.library.copyWith(allSteamAccounts: value),
                  ),
                ),
                loaded: widget.loaded,
                filter: _filter,
                setFilter: (value) {
                  setState(() => _filter = value);
                  widget.libraryFilter?.value = value;
                },
                onOpen: widget.onOpenGame,
                scrollController: _controllers[index],
                showProton: _showProton,
              ),
            ),
          );
        } else if (label == 'Friends') {
          pageWidget = Padding(
            padding: const EdgeInsets.fromLTRB(L.margin, 10, L.margin, 78),
            child: FriendsView(
              model: widget.friends,
              connected: widget.config.stores.contains('Steam'),
              steamSource: widget.config.startup.steamSource,
              onStores: () => widget.onNavigate('Stores'),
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
              onInstall: _install,
              onNavigate: widget.onNavigate,
            );
          } else if (label == 'Library') {
            pageBody = widget.loaded
                ? GameDetail(
                    key: ValueKey(detailSelected!.id),
                    game: detailSelected,
                    origin: widget.detailOrigin ?? 'Library',
                    onBack: widget.onBack,
                    onInstall: _install,
                    save: _saveGame,
                    useGameBackground:
                        widget.config.appearance.gameBackgroundMode != 'Card',
                    steamGridDbKey: widget.config.library.steamGridDbKey,
                    logoOnRight: widget.config.appearance.logoOnRight,
                    showProton: _showProton,
                    onRemoved: () {
                      widget.onBack();
                      widget.onReloadLibrary();
                    },
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text('Loading game…', style: gs(16)),
                  );
          } else if (label == 'Downloads') {
            pageBody = DownloadsView(queue: _downloads);
          } else if (label == 'Stores') {
            pageBody = StorePage(
              active: active,
              config: widget.config,
              games: widget.games,
              libraryVersion: widget.libraryVersion,
              wallet: widget.wallet,
              accounts: widget.storeAccounts,
              onOpenGame: widget.onOpenGame,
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
              onChoose: _addGame,
              onViewGame: (id) => widget.onOpenGame(id, 'added-details'),
            );
          }

          final content = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [pageBody],
          );

          pageWidget = Scrollbar(
            controller: _controllers[index],
            thumbVisibility: false,
            radius: const Radius.circular(3),
            thickness: 5,
            child: SingleChildScrollView(
              controller: _controllers[index],
              child: Padding(
                padding: label == 'Downloads'
                    ? const EdgeInsets.fromLTRB(L.margin, 10, L.margin, 74)
                    : const EdgeInsets.fromLTRB(L.margin, 24, L.margin, 96),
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
                    curve: easeOutQuint,
                    builder: (context, x, child) => Transform.translate(
                      offset: Offset(x, 0),
                      child: child,
                    ),
                    child: ExcludeFocus(
                      excluding: !active,
                      child: RepaintBoundary(child: pageWidget),
                    ),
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
