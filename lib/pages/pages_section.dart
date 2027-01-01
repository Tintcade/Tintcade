import 'dart:async';
import 'dart:io';
import 'dart:math' show min;

import 'package:material_ui/material_ui.dart';

import '../app_history.dart';
import '../art_cache.dart';
import '../css.dart';
import '../achievements.dart';
import '../background.dart';
import '../couch_mode/couch_mode.dart';
import '../config.dart';
import '../cover_actions.dart';
import '../device_care.dart';
import '../download_queue.dart';
import '../easings.dart';
import '../epic.dart';
import '../friends.dart';
import '../game_action.dart' show isGameActive, playGame;
import '../game_detail.dart';
import '../game_detail/pinned_bar.dart';
import '../game_library.dart';
import '../game_menu.dart';
import '../interests.dart';
import '../library_filter.dart';
import '../notifications.dart';
import '../platform.dart'
    show PlatformExceptionText, errorText, releaseFreedMemory;
import '../smooth_scroll.dart';
import '../shelves.dart';
import '../steam.dart' show SteamGame, coverUrl, wideUrl;
import '../steam_ready.dart';
import '../steam_wallet.dart';
import '../store_install.dart';
import '../theme/look.dart';
import '../tokens.dart';
import '../widgets.dart';
import '../wish_sales.dart';
import 'dialogs/install_dialog.dart';
import 'dialogs/key_dialog.dart';
import 'dialogs/soundtracks_dialog.dart';
import 'discover.dart' show walletCountry;
import 'reader.dart';
import 'resting_page.dart';
import 'downloads.dart';
import 'friends.dart';
import 'home.dart';
import 'inside_game.dart';
import 'library.dart';
import 'screenshots.dart';
import 'settings.dart';
import 'storage.dart' show openStorage;
import 'store_bundle.dart';
import 'store_page.dart';

typedef UpdateGames = void Function(List<Game> Function(List<Game> old) update);

const pageLabels = [
  'Home',
  'Library',
  'Stores',
  'Friends',
  'Downloads',
  'Settings',
];
const pageIcons = [
  'home',
  'widgets',
  'explore',
  'group',
  'download',
  'settings',
];

String pageId(String label) => label.toLowerCase().replaceAll(' ', '-');

/// Whether the user's style sheet takes a page out. Settings always stay.
bool pageHidden(int index) =>
    pageLabels[index] != 'Settings' &&
    css.hidden('page', id: pageId(pageLabels[index]));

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
    this.onDownloads,
    required this.friends,
    this.otherAccounts = false,
    this.couchMode,
  });

  /// Set while couch mode stands in the place of the pages.
  final CouchModeHost? couchMode;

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

  /// Told once what is downloaded, which is also shown outside the pages.
  final ValueChanged<DownloadQueue>? onDownloads;

  @override
  State<PagesSection> createState() => _PagesSectionState();
}

class _PagesSectionState extends State<PagesSection> {
  bool _picking = false;
  late final _downloads = DownloadQueue(
    waitUntil: () => widget.config.downloadHours.wait(DateTime.now()),
    onInstalled: _installed,
  );

  late final _care = DeviceCare(
    _downloads,
    config: () => widget.config,
    onCards: () => widget.onReloadLibrary(),
  );

  void _installed(Download item) {
    final installed = item.game;
    widget.updateGames((games) => [
      for (final game in games)
        if (game.id == installed.id)
          game.copyWith(
            installed: true,
            outdated: installed.outdated,
            installPath: installed.installPath,
            epic: installed.epic,
          )
        else
          game,
    ]);
    notifications.notify(
      title: installed.name,
      body: item.job.kind.message,
      icon: 'download',
      target: (page: 'Library', id: '${installed.id}'),
    );
  }

  double _libraryAt = 0;

  /// Where each page was left, for the way back to it.
  final _left = <int, double>{};

  /// Which games of the library are looked for, until Tintcade is closed.
  LibraryFilter _wanted = const LibraryFilter();

  /// The library is built ahead; its news are only loaded once it is seen.
  bool _newsWanted = false;

  (List<Game>, int)? _visibleFor;
  List<Game> _visible = const [];

  /// The library without what the user hid.
  List<Game> get _visibleGames {
    if (_visibleFor case (final games, final shelved)
        when identical(games, widget.games) && shelved == shelves.version) {
      return _visible;
    }
    _visibleFor = (widget.games, shelves.version);
    return _visible = widget.games.any(shelves.isHidden)
        ? [
            for (final game in widget.games)
              if (!shelves.isHidden(game)) game,
          ]
        : widget.games;
  }

  void _shelved() => setState(() {});

  void _loadShelves() => unawaited(
        shelves.load(steam: widget.config.stores.contains('Steam')),
      );
  final Object _downloading = Object();

  void _trackDownloads() => backgroundWork.set(
        _downloading,
        _downloads.active?.state == DownloadState.running,
      );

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
  Timer? _asking;

  int? get _detailId => widget.detailId;
  bool get _showProton => Platform.isLinux && widget.config.library.protonDb;
  /// Where Steam's prices are asked for; null without Steam.
  String? get _steamCountry => !widget.config.stores.contains('Steam')
      ? null
      : widget.config.storeCountry.isEmpty
          ? walletCountry(widget.wallet)
          : widget.config.storeCountry;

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
    return recentGames(_visibleGames, 1).firstOrNull ??
        _visibleGames.firstOrNull;
  }

  /// The pages whose pictures were let go of.
  final Set<String> _asleep = {};
  Timer? _sleep;

  void _visitPage() {
    final label = pageLabels[widget.activeIndex];
    _visited.add(label);
    _asleep.remove(label);
    _sleep?.cancel();
    _sleep = Timer(const Duration(seconds: 15), () {
      if (!mounted) return;
      setState(() {
        _asleep.addAll(_visited);
        _asleep.remove(pageLabels[widget.activeIndex]);
      });
      // Only what is not on screen.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ArtCache.releaseMemory();
        unawaited(releaseFreedMemory());
      });
    });
    if (label == 'Downloads') unawaited(_downloads.refreshSpace());
  }

  @override
  void initState() {
    super.initState();
    _filter = widget.libraryFilter?.value ?? _filter;
    _downloads.addListener(_trackDownloads);
    widget.onDownloads?.call(_downloads);
    shelves.addListener(_shelved);
    _loadShelves();
    _care;
    widget.libraryFilter?.addListener(_syncFilter);
    _visitPage();
    _maybeRequestDetails();
    // The library is built ahead, so switching to it stays instant. The others
    // are light, and only take memory once they are opened.
    _premount = Timer(const Duration(milliseconds: 500), () {
      if (mounted) setState(() => _visited.add('Library'));
    });
    readerLinks
      ..storage = _openStorage
      ..onStore = (() => widget.onNavigate('Stores'))
      ..storeGame = ((appid) => InsideGame(
            key: ValueKey(appid),
            appid: appid,
            country: _steamCountry ?? walletCountry(widget.wallet),
            games: widget.games,
            onOpenGame: widget.onOpenGame,
          ))
      ..storeBundle = ((id, package) => StoreBundleView(
            key: ValueKey((id, package)),
            id: id,
            package: package,
            country: _steamCountry ?? walletCountry(widget.wallet),
            games: widget.games,
          ))
      ..install = ((game) => unawaited(_install(game)));
    interests.addListener(_interested);
    _asking = Timer(const Duration(seconds: 4), _askSteam);
    _followSales();
    widget.wallet.addListener(_followSales);
  }

  @override
  void didUpdateWidget(covariant PagesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.libraryFilter != widget.libraryFilter) {
      oldWidget.libraryFilter?.removeListener(_syncFilter);
      widget.libraryFilter?.addListener(_syncFilter);
      _syncFilter();
    }
    if (oldWidget.config.downloadHours != widget.config.downloadHours) {
      _downloads.hoursChanged();
    }
    if (oldWidget.wallet != widget.wallet) {
      oldWidget.wallet.removeListener(_followSales);
      widget.wallet.addListener(_followSales);
    }
    if (oldWidget.config != widget.config) _followSales();
    if (oldWidget.libraryVersion != widget.libraryVersion) {
      _loadShelves();
      _requestedDetails.clear();
      _requestedEpic.clear();
    }
    _maybeRequestDetails();
    if (oldWidget.detailId != widget.detailId) {
      _fly(oldWidget);
    }
    if (oldWidget.activeIndex != widget.activeIndex ||
        oldWidget.detailId != widget.detailId) {
      _visitPage();
      final controller = _controllers[widget.activeIndex];
      final library = _controllers[pageLabels.indexOf('Library')];
      final before = _controllers[oldWidget.activeIndex];
      if (before.hasClients) _left[oldWidget.activeIndex] = before.offset;
      if (pageLabels[oldWidget.activeIndex] == 'Library' &&
          oldWidget.detailId == null &&
          library.hasClients) {
        _libraryAt = library.offset;
      }
      // The library is where it was left, a game's own page starts at its top.
      final at = controller == library && widget.detailId == null
          ? _libraryAt
          : appHistory.moving && widget.detailId == null
              ? _left[widget.activeIndex] ?? 0.0
              : 0.0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!controller.hasClients) return;
        controller.jumpTo(min(at, controller.position.maxScrollExtent));
      });
    }
  }

  CoverFlight? _flight;

  bool _flewIn = false;

  /// Lets the cover go from the library to the game's page, or back.
  void _fly(PagesSection before) {
    _flight = null;
    final closing = before.detailId != null && widget.detailId == null;
    final id = widget.detailId ?? before.detailId;
    final game = widget.games.where((game) => game.id == id).firstOrNull;
    final box = context.findRenderObject();
    if (game == null ||
        before.detailId != null && widget.detailId != null ||
        pageLabels[widget.activeIndex] != 'Library' ||
        widget.couchMode != null ||
        before.activeIndex != widget.activeIndex ||
        MediaQuery.disableAnimationsOf(context) ||
        box is! RenderBox ||
        !box.hasSize) {
      if (closing) _flewIn = false;
      return;
    }
    if (closing && !_flewIn) return;
    _flight = CoverFlight.start(
      game,
      widget.detailId == null ? CoverPlace.library : CoverPlace.page,
      MatrixUtils.transformRect(
        box.getTransformTo(null),
        Offset.zero & box.size,
      ),
    );
    if (closing) {
      _flewIn = false;
    } else if (widget.detailId != null) {
      _flewIn = _flight != null;
    }
  }

  void _maybeRequestDetails() {
    if (look.followsGames) {
      final art = (_selected ?? _current)?.art;
      look.showGame(art?.cover ?? art?.background ?? art?.wide);
    }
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

  bool get _canAdd =>
      widget.loaded && widget.loadError.isEmpty && !_picking;

  bool get _onSteam => widget.config.stores.contains('Steam');

  void _addMenu(Offset at) {
    if (!_onSteam) {
      unawaited(_addGame());
      return;
    }
    unawaited(showPopMenu(context, at, [
      ('folder_open', 'A program on this computer…', () {
        if (_canAdd) unawaited(_addGame());
      }),
      ('key', 'Activate a Steam key…', () => unawaited(_activateKey())),
    ]));
  }

  Future<void> _activateKey() async {
    final names = await showDialog<List<String>>(
      context: context,
      barrierColor: fade(C.scrim, .65),
      builder: (context) => const KeyDialog(),
    );
    if (names == null) return;
    notifications.notify(
      title: 'Key activated',
      body: names.isEmpty
          ? 'It is in your Steam library now.'
          : '${names.join(', ')} is in your Steam library now.',
      icon: 'key',
    );
    if (mounted) widget.onReloadLibrary();
  }

  void _moreMenu(Offset at) => unawaited(showPopMenu(context, at, [
        (
          'photo_library',
          'Screenshots',
          () => unawaited(showScreenshots(
                context,
                () => loadScreenshots(widget.games),
              )),
        ),
        if (_onSteam)
          (
            'music_note',
            'Soundtracks',
            () => unawaited(showDialog<void>(
                  context: context,
                  barrierColor: fade(C.scrim, .65),
                  builder: (dialog) => SoundtracksDialog(
                    onInstall: (album) {
                      Navigator.of(dialog).pop();
                      unawaited(_install(steamGame(SteamGame(
                        appid: album.appid,
                        name: album.name,
                        playtimeMinutes: 0,
                        cover: coverUrl(album.appid),
                        wide: wideUrl(album.appid),
                      ))));
                    },
                  ),
                )),
          ),
      ]));

  List<int> _followed = const [];

  void _interested() => setState(
        () => _followed = _onSteam ? [...interests.followed] : const [],
      );

  /// What only the running Steam knows, once the start is over.
  void _askSteam() {
    if (!_onSteam) return;
    unawaited(interests.load());
    unawaited(privateGames.load());
  }

  void _followSales() => wishSales.follow(
        !_onSteam || !widget.config.wishNotices
            ? null
            : widget.config.storeCountry.isEmpty
                ? walletCountry(widget.wallet)
                : widget.config.storeCountry,
      );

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
          _currentId = game.id;
          _filter = 'All';
        });
        notifications.notify(
          title: 'Game added',
          body: '${game.name} is in your library.',
          icon: 'add',
        );
        widget.onOpenGame(game.id, 'library-${game.id}');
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

  List<Game> get _updates => [
        for (final game in widget.games)
          if (game.outdated && installedStore(game) != null) game,
      ];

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
    final job = await chooseInstallPlace(context, game, store);
    if (!mounted || job == null) return;
    _downloads.install(game, store, job);
    widget.onNavigate('Downloads');
  }

  Future<void> _job(Game game, InstallJob job) => _jobs([game], job);

  void _openStorage() => unawaited(
        openStorage(
          context,
          games: () => widget.games,
          queue: _downloads,
          onJobs: _jobs,
          onRemoved: widget.onReloadLibrary,
        ),
      );

  Future<void> _jobs(List<Game> games, InstallJob job) async {
    var ready = false, refused = 0;
    for (final game in games) {
      final store = installedStore(game);
      if (store == null || _downloads.contains(game)) continue;
      if (isGameActive(game)) {
        notifications.notify(
          title: game.name,
          body: 'Close the game first.',
          icon: 'error',
        );
        refused++;
        continue;
      }
      // Steam is only made ready once, unless another account has the game.
      if (store == 'Steam' &&
          job.kind != JobKind.backup &&
          (!ready || game.steamOwner != null)) {
        if (!await _readySteam(game)) return;
        ready = true;
      }
      if (!mounted) return;
      _downloads.install(game, store, job);
    }
    // Nothing is there to see when none of them began.
    if (refused == 0 || refused < games.length) widget.onNavigate('Downloads');
  }

  Future<bool> _readySteam(Game game) async {
    if (_preparingSteam) {
      notifications.notify(
        title: game.name,
        body: 'Steam is still getting ready. Try again in a moment.',
        icon: 'error',
      );
      return false;
    }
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
        title: game.name,
        body: errorText(error),
        icon: 'error',
      );
      return false;
    } finally {
      _preparingSteam = false;
    }
  }

  void _keepLook({
    String? filter,
    String? sort,
    String? covers,
    List<String>? opened,
    List<String>? closed,
    bool? narrow,
  }) =>
      widget.onChange(
        widget.config.copyWith(
          library: widget.config.library.copyWith(
            filter: filter,
            sort: sort,
            covers: covers,
            opened: opened,
            closed: closed,
            narrow: narrow,
          ),
        ),
      );

  void _menu(
    Game game,
    Offset at,
    String trigger, [
    VoidCallback? onSelect,
  ]) => unawaited(showGameMenu(
        context,
        at,
        game,
        onOpen: () => widget.onOpenGame(game.id, trigger),
        onInstall: (game) => unawaited(_install(game)),
        onUpdate: (game) => unawaited(_job(game, InstallJob.update)),
        onFavorite: (game) =>
            unawaited(_favor([game], !shelves.isFavorite(game))),
        from: trigger.startsWith('library-') ? _collection : null,
        onSelect: onSelect,
        onArt: () => unawaited(editArt(
          context,
          game,
          _saveGame,
          widget.config.library.steamGridDbKey,
        )),
        save: _saveGame,
      ));

  /// The collection that is shown, if one is.
  String? get _collection => _filter.startsWith(collectionFilter)
      ? _filter.substring(collectionFilter.length)
      : null;

  int _friendsIn(Game game) {
    final app = game.steamId;
    if (app == null) return 0;
    return (widget.friends.people?.friends ?? const [])
        .where((friend) => friend.app == app)
        .length;
  }

  Future<void> _favor(List<Game> games, bool on) async {
    if (games.isEmpty) return;
    try {
      await shelves.favor(games, on, _saveGame);
    } catch (error) {
      notifications.notify(
        title: games.length == 1 ? games[0].name : 'Favorites',
        body: errorText(error),
        icon: 'error',
      );
    }
  }

  void _openFromHome(int id, String trigger) {
    setState(() => _currentId = id);
    widget.onOpenGame(id, trigger);
  }

  @override
  void dispose() {
    widget.libraryFilter?.removeListener(_syncFilter);
    shelves.removeListener(_shelved);
    _care.dispose();
    _downloads.dispose();
    backgroundWork.set(_downloading, false);
    _premount?.cancel();
    _asking?.cancel();
    _sleep?.cancel();
    interests.removeListener(_interested);
    widget.wallet.removeListener(_followSales);
    wishSales.follow(null);
    readerLinks
      ..onStore = null
      ..storeGame = null
      ..storeBundle = null
      ..install = null
      ..storage = null;
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final detailSelected = _selected;
    if (widget.couchMode case final host?) {
      return CouchMode(
        host: host,
        page: pageLabels[widget.activeIndex],
        games: _visibleGames,
        selected: detailSelected,
        loaded: widget.loaded,
        onOpenGame: widget.onOpenGame,
        onBack: widget.onBack,
        onInstall: (game) => unawaited(_install(game)),
        onUpdate: (games) => unawaited(_jobs(games, InstallJob.update)),
        onFavorite: (game) =>
            unawaited(_favor([game], !shelves.isFavorite(game))),
        onJob: (game, job) => unawaited(_job(game, job)),
        save: _saveGame,
        downloads: _downloads,
        updates: _updates,
        friends: widget.friends,
        friendsIn: _friendsIn,
        wallet: widget.wallet,
        config: widget.config,
        onChange: widget.onChange,
        onReloadLibrary: widget.onReloadLibrary,
        libraryVersion: widget.libraryVersion,
      );
    }
    final libraryListMode = !(_detailId != null && detailSelected != null);

    final pages = <Widget>[];
    for (var index = 0; index < pageLabels.length; index++) {
      final label = pageLabels[index];
      final active = index == widget.activeIndex;
      final visible = active || label == widget.previousPage;
      final showContent = !pageHidden(index) &&
          (visible || css.keepsPages && _visited.contains(label));
      final offset = active ? 0.0 : (index - widget.activeIndex).sign * 40.0;

      Widget pageWidget = const SizedBox.shrink();
      if (showContent) {
        if (label == 'Library' && libraryListMode) {
          pageWidget = Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 80),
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
                _keepLook(filter: value);
              },
              sort: widget.config.library.sort,
              covers: widget.config.library.covers,
              opened: widget.config.library.opened,
              closed: widget.config.library.closed,
              narrow: widget.config.library.narrow,
              onAdd: _canAdd ? _addMenu : null,
              onMore: _moreMenu,
              followed: _followed,
              onLook: _keepLook,
              onPlay: (game) => unawaited(
                game.installed ? playGame(context, game) : _install(game),
              ),
              onMenu: (game, at, onSelect) =>
                  _menu(game, at, 'library-${game.id}', onSelect),
              onManyMenu: (games, at) => unawaited(showGamesMenu(
                context,
                at,
                games,
                onUpdate: (games) =>
                    unawaited(_jobs(games, InstallJob.update)),
                onFavorite: (games, on) => unawaited(_favor(games, on)),
                from: _collection,
              )),
              onFavorite: (games, on) => unawaited(_favor(games, on)),
              wanted: _wanted,
              onWanted: (filter) => setState(() => _wanted = filter),
              friendsIn: _friendsIn,
              onOpen: widget.onOpenGame,
              scrollController: _controllers[index],
              showProton: _showProton,
              news: (_newsWanted |= active) &&
                  widget.config.library.news &&
                  widget.config.stores.contains('Steam') &&
                  !css.hidden('news-item'),
              onUpdateAll: () => unawaited(_jobs(
                [
                  for (final game in widget.games)
                    if (game.installed && game.outdated) game,
                ],
                InstallJob.update,
              )),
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
              games: _visibleGames,
              onOpen: _openFromHome,
              onMenu: (game, at) => _menu(game, at, 'recent-${game.id}'),
              onInstall: _install,
              onUpdate: (game) => unawaited(_job(game, InstallJob.update)),
              onNavigate: widget.onNavigate,
              onChange: widget.onChange,
              friends:
                  widget.config.stores.contains('Steam') ? widget.friends : null,
              downloads: _downloads,
              country: _steamCountry,
              onAdd: () {
                if (_canAdd) unawaited(_addGame());
              },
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
                    onJob: (game, job) => unawaited(_job(game, job)),
                    showNews: widget.config.library.news,
                    storeCountry: _steamCountry,
                    onRemoved: () {
                      widget.onBack();
                      widget.onReloadLibrary();
                    },
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: CssText('Loading game…', style: gs(16)),
                  );
          } else if (label == 'Downloads') {
            pageBody = DownloadsView(
              queue: _downloads,
              updates: _updates,
              onUpdate: (games) =>
                  unawaited(_jobs(games, InstallJob.update)),
              computers: active && widget.config.stores.contains('Steam'),
              onStorage: _openStorage,
            );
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
          } else {
            pageBody = SettingsView(
              config: widget.config,
              onChange: widget.onChange,
              onReloadLibrary: widget.onReloadLibrary,
            );
          }

          final content = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [pageBody],
          );

          final onPage = label == 'Library' && widget.loaded
              ? detailSelected
              : null;
          pageWidget = Scrollbar(
            controller: _controllers[index],
            thumbVisibility: false,
            radius: Radius.circular(S.xs * .75),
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
          if (onPage != null && !css.hidden('pinned-game')) {
            pageWidget = Stack(
              fit: StackFit.expand,
              children: [
                pageWidget,
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: PinnedGame(
                    key: ValueKey('pinned-${onPage.id}'),
                    game: onPage,
                    scroll: _controllers[index],
                    onInstall: () => _install(onPage),
                    onUpdate: installedStore(onPage) == null
                        ? null
                        : () => unawaited(_job(onPage, InstallJob.update)),
                  ),
                ),
              ],
            );
          }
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
                      child: RestingPage(
                        awake: visible || !_asleep.contains(label),
                        child: CssPart(
                          'page',
                          id: pageId(label),
                          child: pageWidget,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Stack(
      children: [
        ...pages,
        Positioned.fill(child: CoverFlightLayer(flight: _flight)),
      ],
    );
  }
}
