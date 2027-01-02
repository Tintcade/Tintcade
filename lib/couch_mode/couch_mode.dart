import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../css.dart';
import '../download_queue.dart';
import '../friends.dart';
import '../game_action.dart';
import '../game_detail/achievement_sets.dart' show SaveGame;
import '../game_library.dart';
import '../library_filter.dart';
import '../library_sort.dart';
import '../logo.dart';
import '../notifications.dart';
import '../pages/controllers_page.dart' show PadBatterySign;
import '../pages/dialogs/picker_dialog.dart';
import '../pages/downloads.dart';
import '../pages/reader.dart' show openInside;
import '../pages/recordings.dart' show showRecordings;
import '../pages/screenshots.dart';
import '../pages/settings.dart';
import '../pages/stores.dart';
import '../shelves.dart';
import '../steam.dart' show SteamOverlaySession;
import '../steam_deck.dart';
import '../steam_wallet.dart';
import '../store_install.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'device_signs.dart';
import 'friends_page.dart';
import 'game_extras.dart';
import 'game_page.dart';
import 'hints.dart';
import 'game_options.dart';
import 'home_page.dart';
import 'library_menu.dart';
import 'library_page.dart';
import 'keyboard.dart';
import 'notices.dart';
import 'pad.dart';
import 'pointer_shield.dart';
import 'power_menu.dart';
import 'screen_dialog.dart';
import 'screensaver.dart';
import 'search_page.dart';
import 'sounds.dart';
import 'store_page.dart';
import 'tile.dart';

/// What couch mode asks of the app around it.
typedef CouchModeHost = ({
  /// Shows a page, by its name on the desktop.
  ValueChanged<String> onSelect,
  VoidCallback onExit,
  VoidCallback onQuit,
});

/// What a page does with the keys of its own. True when it used one.
typedef PadHandler = bool Function(PadKey key);

typedef _Moment = ({
  FocusNode? focus,
  int? game,
  int tab,
  String query,
  int sessions,
  bool popup,
  bool? toggle,
});

const _tabs = [
  'Home',
  'Library',
  'Stores',
  'Search',
  'Friends',
  'Downloads',
  'Settings',
];

const _tabIcons = {
  'Home': 'home',
  'Library': 'grid_view',
  'Stores': 'storefront',
  'Search': 'search',
  'Friends': 'group',
  'Downloads': 'download',
  'Settings': 'settings',
};

/// Tintcade on a television: large, and steered with a controller or the
/// arrows. It stands in the place of the desktop's pages, which are not kept
/// meanwhile.
class CouchMode extends StatefulWidget {
  const CouchMode({
    super.key,
    required this.host,
    required this.page,
    required this.games,
    required this.selected,
    required this.loaded,
    required this.onOpenGame,
    required this.onBack,
    required this.onInstall,
    required this.onUpdate,
    required this.onFavorite,
    required this.onJob,
    required this.save,
    required this.downloads,
    required this.updates,
    required this.friends,
    required this.friendsIn,
    required this.wallet,
    required this.config,
    required this.onChange,
    required this.onReloadLibrary,
    this.libraryVersion = 0,
  });

  final CouchModeHost host;

  /// The desktop's page, which decides what is shown here.
  final String page;

  /// Without the hidden ones.
  final List<Game> games;
  final Game? selected;
  final bool loaded;
  final void Function(int id, String trigger) onOpenGame;
  final VoidCallback onBack;
  final ValueChanged<Game> onInstall;
  final ValueChanged<List<Game>> onUpdate;
  final ValueChanged<Game> onFavorite;
  final void Function(Game game, InstallJob job) onJob;
  final SaveGame save;
  final DownloadQueue downloads;
  final List<Game> updates;
  final FriendsModel friends;
  final int Function(Game game) friendsIn;
  final SteamWalletModel wallet;
  final Config config;
  final ValueChanged<Config> onChange;
  final VoidCallback onReloadLibrary;
  final int libraryVersion;

  @override
  State<CouchMode> createState() => _CouchModeState();
}

class _CouchModeState extends State<CouchMode> {
  final _tabScope = FocusScopeNode(debugLabel: 'Couch mode');
  final _gameScope = FocusScopeNode(debugLabel: 'Couch mode game');

  /// The first thing on the page that is shown.
  final _first = FocusNode();

  /// Of the tabs, for a page that has nothing to choose.
  final _tabNodes = {for (final tab in _tabs) tab: FocusNode()};

  String _tab = 'Home';

  /// The game whose picture is behind the home page, once the focus rests.
  Game? _behind;
  Timer? _rest;

  /// Which games the library shows.
  String _shelf = '';
  LibraryFilter _wanted = const LibraryFilter();

  /// What to look for.
  String _query = '';

  /// The game that has the focus.
  Game? _on;
  PadHandler? _handler;
  final _settings = GlobalKey<SettingsViewState>();
  final _sounds = CouchSounds();
  late final _latest = ValueNotifier(widget);
  int _sessionCount = 0;
  bool _listening = false;

  Timer? _idle;
  bool _saving = false;

  /// The pointer is hidden until it is moved.
  bool _pointer = false;

  bool get _steam => widget.config.steamControls;

  bool _onCover = false;

  Game? get _cover {
    final context = FocusManager.instance.primaryFocus?.context;
    return context == null || !context.mounted || _game != null
        ? null
        : context.findAncestorWidgetOfExactType<BigTile>()?.game;
  }

  void _onFocus() {
    if (!mounted || _onCover == (_cover != null)) return;
    setState(() => _onCover = !_onCover);
  }

  Game? get _game => widget.page == 'Library' ? widget.selected : null;

  int _way = 1;

  void _turnTo(String tab) {
    _way = _tabs.indexOf(tab) < _tabs.indexOf(_tab) ? -1 : 1;
    _tab = tab;
  }

  static String _tabOf(String page) => _tabs.contains(page) ? page : 'Home';

  @override
  void initState() {
    super.initState();
    pads.vibrates = widget.config.vibration;
    if (_game == null) _tab = _tabOf(widget.page);
    pads.listen(_onPad);
    if (ownSession) {
      pads
        ..onSteamButton = _onSteamButton
        ..onQuickButton = _onQuickButton;
    }
    FocusManager.instance.addEarlyKeyEventHandler(_onEarlyKey);
    FocusManager.instance.addListener(_onFocus);
    if (!widget.config.tvAsked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_askScreen());
      });
    }
    _sessionCount = activeGameCount;
    gameSessions.addListener(_onSessions);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    if (onSteamDeck) unawaited(shelves.learn(widget.games));
    _focusSoon();
    _wait();
  }

  Offset? _mouse;

  void _onPointer(PointerEvent event) {
    if (!mounted || event is! PointerHoverEvent) return;
    _mouse = event.position;
    if (event.delta == Offset.zero) return;
    _wake();
    if (!_pointer) setState(() => _pointer = true);
  }

  bool _dark = false;

  Future<void> _goDark() async {
    setState(() => _dark = true);
    widget.downloads.addListener(_whileDark);
    await restScreen(true);
  }

  void _whileDark() {
    final state = widget.downloads.active?.state;
    if (state == DownloadState.running ||
        state == DownloadState.starting ||
        state == DownloadState.queued ||
        state == DownloadState.error) {
      return;
    }
    _wake();
    if (state == null && activeGameCount == 0) {
      unawaited(powerTo(PowerAction.sleep));
    }
  }

  void _light() {
    _dark = false;
    widget.downloads.removeListener(_whileDark);
    unawaited(restScreen(false));
  }

  /// Something happened, so the screensaver waits again. True when it was
  /// shown: then nothing else should come of it.
  bool _wake() {
    final saving = _saving || _dark;
    if (_dark) _light();
    if (saving) setState(() => _saving = false);
    _wait();
    return saving;
  }

  void _wait() {
    _idle?.cancel();
    final minutes = widget.config.screensaver;
    if (minutes <= 0) return;
    _idle = Timer(Duration(minutes: minutes), () {
      if (!mounted) return;
      final watched = WidgetsBinding.instance.lifecycleState;
      if (_dark ||
          widget.games.any(isGameActive) ||
          watched != null && watched != AppLifecycleState.resumed ||
          !(ModalRoute.of(context)?.isCurrent ?? true)) {
        return _wait();
      }
      setState(() => _saving = true);
    });
  }

  @override
  void didUpdateWidget(covariant CouchMode oldWidget) {
    super.didUpdateWidget(oldWidget);
    pads.vibrates = widget.config.vibration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _latest.value = widget;
    });
    if (onSteamDeck && oldWidget.games != widget.games) {
      unawaited(shelves.learn(widget.games));
    }
    if (!libraryShelves.contains(_shelf)) _shelf = '';
    if (oldWidget.config.screensaver != widget.config.screensaver) _wait();
    final gameBefore =
        oldWidget.page == 'Library' ? oldWidget.selected?.id : null;
    if (gameBefore != null) _way = 0;
    if (oldWidget.page != widget.page && _game == null && gameBefore == null) {
      // An install shows its download, wherever it was started from.
      if (_tab != 'Search' || widget.page == 'Downloads') {
        _turnTo(_tabOf(widget.page));
      }
      _focusSoon();
    } else if (gameBefore != null && widget.page == 'Downloads') {
      _turnTo('Downloads');
      _focusSoon();
    } else if (gameBefore != _game?.id) {
      _focusSoon(again: _game == null);
    } else if (!oldWidget.loaded && widget.loaded) {
      _focusSoon();
    }
  }

  @override
  void dispose() {
    pads.ignore(_onPad);
    if (ownSession) {
      pads
        ..onSteamButton = null
        ..onQuickButton = null;
    }
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    if (_dark) _light();
    FocusManager.instance.removeEarlyKeyEventHandler(_onEarlyKey);
    FocusManager.instance.removeListener(_onFocus);
    gameSessions.removeListener(_onSessions);
    _sounds.dispose();
    _latest.dispose();
    _rest?.cancel();
    _idle?.cancel();
    _tabScope.dispose();
    _gameScope.dispose();
    _first.dispose();
    for (final node in _tabNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  /// Puts the focus on the first thing of what is shown, or back to where it
  /// was [again].
  void _focusSoon({bool again = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_tabNodes[_tab]?.context case final tab? when mounted) {
        bringIntoView(tab);
      }
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      if (_game != null) {
        _gameScope.requestFocus();
        if (_gameScope.focusedChild == null) _gameScope.nextFocus();
      } else if (again && _tabScope.focusedChild != null) {
        _tabScope.requestFocus();
      } else if (_first.parent != null) {
        if (_first.hasFocus) {
          _first.unfocus();
          FocusManager.instance.applyFocusChangesIfNeeded();
        }
        _first.requestFocus();
      } else {
        _tabNodes[_tab]!.requestFocus();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _select(String tab) {
    if (tab == _tab && _game == null) return _focusSoon();
    setState(() {
      _turnTo(tab);
      _on = null;
      if (tab != 'Library') {
        _shelf = '';
        _wanted = const LibraryFilter();
      }
    });
    // Search has no page on the desktop.
    widget.host.onSelect(tab == 'Search' ? 'Library' : tab);
    _focusSoon();
  }

  void _openShelf(String shelf) {
    _select('Library');
    setState(() => _shelf = shelf);
  }

  void _open(Game game) => widget.onOpenGame(game.id, 'big-${game.id}');

  void _focused(Game game) {
    // The hints change with it.
    if (_on?.id != game.id) setState(() => _on = game);
    if (_tab != 'Home') return;
    _rest?.cancel();
    _rest = Timer(const Duration(milliseconds: 180), () {
      if (mounted) setState(() => _behind = game);
    });
  }

  void _play(Game game) {
    if (isGameActive(game)) return;
    game.installed ? unawaited(playGame(context, game)) : widget.onInstall(game);
  }

  void _back() {
    if (_game != null) return widget.onBack();
    if (_tab != 'Home') return _select('Home');
    unawaited(_menu());
  }

  String get _sort => librarySorts.contains(widget.config.library.sort)
      ? widget.config.library.sort
      : librarySorts.first;

  void _setSort(String sort) => widget.onChange(
        widget.config.copyWith(
          library: widget.config.library.copyWith(sort: sort),
        ),
      );

  void _setWanted(LibraryFilter wanted) {
    if (mounted) setState(() => _wanted = wanted);
  }

  Future<void> _libraryMenu() => showLibraryMenu(
        context,
        games: widget.games,
        shelf: _shelf,
        sort: _sort,
        wanted: _wanted,
        onShelf: (shelf) {
          if (mounted) setState(() => _shelf = shelf);
        },
        onSort: _setSort,
        onWanted: _setWanted,
      );

  Future<void> _accounts() => showDialog<void>(
        context: context,
        barrierColor: fade(C.scrim, .7),
        builder: (context) => PickerDialog(
          title: 'Accounts',
          description: 'Log in, switch or log out.',
          close: 'Close',
          children: [
            ValueListenableBuilder(
              valueListenable: _latest,
              builder: (context, latest, _) => StoresView(
                compact: true,
                config: latest.config,
                onChange: latest.onChange,
                onLibraryChange: latest.onReloadLibrary,
                libraryVersion: latest.libraryVersion,
              ),
            ),
          ],
        ),
      );

  Future<void> _options(Game game) => showGameOptions(
        context,
        game,
        save: widget.save,
        onJob: (job) => widget.onJob(game, job),
        onRemoved: () {
          if (!mounted) return;
          if (_game != null) widget.onBack();
          widget.onReloadLibrary();
        },
        onPlay:
            _game != null || isGameActive(game) ? null : () => _play(game),
        onFavorite: _game != null ? null : () => widget.onFavorite(game),
        onDetails: _game != null ? null : () => _open(game),
      );

  Future<void> _openNotice(AppNotification item) async {
    final target = item.target;
    if (target == null) return;
    notifications.remove(item.id);
    if (target.page == 'Library') {
      final game = widget.games
          .where((game) => '${game.id}' == target.id)
          .firstOrNull;
      return game == null ? _select('Library') : _open(game);
    }
    _select(target.page);
    if (target.id.isEmpty) return;
    WidgetsBinding.instance.ensureVisualUpdate();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    await switch (target.page) {
      'Friends' => showChat(context, widget.friends, target.id),
      _ => openInside(context, target.id),
    };
  }

  Future<void> _notices() async {
    final item = await showNotices(context);
    if (item != null && mounted) await _openNotice(item);
  }

  Future<void> _news() => showNews(
        context,
        recentGames(
          [
            for (final game in widget.games)
              if (game.steamId != null) game,
          ],
          8,
        ),
      );

  Future<void> _menu() async {
    Widget option(
      String label,
      String icon,
      VoidCallback onTap, {
      bool first = false,
    }) =>
        PickerOption(
          label: label,
          autofocus: first,
          leading: SymbolIcon(icon, size: 24, color: C.onSurfaceVariant),
          onTap: () {
            Navigator.pop(context);
            onTap();
          },
        );
    final playing = ownSession && activeGameCount > 0;
    await showDialog<void>(
      context: context,
      barrierColor: fade(C.scrim, .7),
      builder: (context) => PickerDialog(
        title: 'Menu',
        description: 'Couch mode',
        close: 'Close',
        children: [
          if (playing) ...[
            option('Back to the game', 'sports_esports',
                () => unawaited(showGame()),
                first: true),
            if (canCloseGames)
              option('Close the game', 'close',
                  () => unawaited(confirmCloseGames(this.context))),
          ],
          if (_steam)
            for (final MapEntry(key: tab, value: icon) in _tabIcons.entries)
              option(tab, icon, () => _select(tab),
                  first: !playing && tab == _tab),
          option(
            'Switch to the desktop',
            'fullscreen_exit',
            widget.host.onExit,
            first: !playing && !_steam,
          ),
          if (ownSession)
            option('Quick menu', 'tune',
                () => unawaited(toggleQuickSettings())),
          option('Accounts', 'person', () => unawaited(_accounts())),
          option('Notifications', 'notifications',
              () => unawaited(_notices())),
          option('News', 'newspaper', () => unawaited(_news())),
          option(
            'Screenshots',
            'photo_library',
            () => unawaited(showScreenshots(
              this.context,
              () => loadScreenshots(widget.games),
            )),
          ),
          option('Recordings', 'movie',
              () => unawaited(showRecordings(this.context))),
          option(
            'Power',
            'power_settings_new',
            () => unawaited(showPowerMenu(
              this.context,
              downloading:
                  widget.downloads.active?.state == DownloadState.running,
              onRest: () => unawaited(_goDark()),
            )),
          ),
          option(
            ownSession ? "Open Steam's Game Mode" : 'Quit Tintcade',
            ownSession ? 'swap_horiz' : 'close',
            widget.host.onQuit,
          ),
        ],
      ),
    );
  }

  void _onSteamButton() {
    if (!mounted) return;
    final fromGame = !sessionFront.value;
    if (fromGame) {
      if (SteamOverlaySession.toggleQuickMenu()) return;
      unawaited(showTintcade());
    }
    if (_wake()) return;
    if (ModalRoute.of(context)?.isCurrent ?? true) {
      unawaited(_menu());
    } else if (!fromGame) {
      steerPopup(context, PadKey.back);
    }
  }

  void _onQuickButton() {
    if (!mounted) return;
    if (!sessionFront.value) {
      if (SteamOverlaySession.toggleQuickMenu(settings: true)) return;
      unawaited(showTintcade());
    }
    if (!_wake()) unawaited(toggleQuickSettings());
  }

  void _onPad(PadKey key) {
    if (!mounted || _wake()) return;
    if (_pointer) setState(() => _pointer = false);
    _press(key);
  }

  void _press(PadKey key) {
    _listenFor(key, pad: true);
    _key(key);
  }

  void _sound(CouchSound sound) {
    if (!widget.config.soundUiSounds) return;
    unawaited(_sounds.play(sound, widget.config.volume / 100));
  }

  void _vibrate(CouchSound sound) {
    final light = sound == CouchSound.move || sound == CouchSound.type;
    unawaited(rumble(
      strong: light ? 0 : .25,
      weak: light ? .3 : .45,
      milliseconds: light ? 25 : 45,
    ));
  }

  Future<void> _askScreen() async {
    final chosen = await chooseCouchScreen(
      context,
      screen: widget.config.tvScreen,
      resolution: widget.config.tvResolution,
    );
    if (!mounted || chosen.choice == ScreenChoice.nothing) return;
    widget.onChange(widget.config.copyWith(
      tvScreen: chosen.screen,
      tvResolution: chosen.resolution,
      tvAsked: true,
    ));
  }

  void _onSessions() {
    final count = activeGameCount;
    if (count > _sessionCount) _sound(CouchSound.launch);
    _sessionCount = count;
  }

  KeyEventResult _onEarlyKey(KeyEvent event) {
    if (event is! KeyUpEvent && !_saving && !_dark) {
      _listenFor(_keyboard[event.logicalKey] ?? _steering[event.logicalKey]);
    }
    return KeyEventResult.ignored;
  }

  _Moment _moment() {
    final focus = FocusManager.instance.primaryFocus;
    final around = focus?.context;
    return (
      focus: focus,
      game: _game?.id,
      tab: _tabs.indexOf(_tab),
      query: around?.findAncestorStateOfType<TouchKeyboardState>()?.typed ??
          _query,
      sessions: activeGameCount,
      popup: !(ModalRoute.of(context)?.isCurrent ?? true) ||
          around?.findAncestorStateOfType<SelectMenuState>() != null,
      toggle: around?.findAncestorWidgetOfExactType<MdSwitch>()?.selected,
    );
  }

  void _listenFor(PadKey? key, {bool pad = false}) {
    final vibrates = pad && widget.config.vibration;
    if (_listening || !vibrates && !widget.config.soundUiSounds) return;
    _listening = true;
    final before = _moment();
    unawaited(WidgetsBinding.instance.endOfFrame
        .then((_) => Future<void>.delayed(Duration.zero))
        .then((_) {
      _listening = false;
      if (!mounted) return;
      final sound = _soundOf(key, before, _moment());
      if (sound == null) return;
      _sound(sound);
      if (vibrates && key != PadKey.leftPad && key != PadKey.rightPad) {
        _vibrate(sound);
      }
    }));
  }

  CouchSound? _soundOf(PadKey? key, _Moment before, _Moment after) {
    if (after.sessions != before.sessions) return null;
    if (after.popup != before.popup) {
      return after.popup ? CouchSound.popupOpen : CouchSound.popupClose;
    }
    if (after.game != before.game) {
      return after.game != null ? CouchSound.open : CouchSound.popupClose;
    }
    if (after.tab != before.tab) return CouchSound.open;
    if (after.query != before.query) return CouchSound.type;
    final moved = after.focus != before.focus;
    if (!moved && after.toggle != before.toggle) {
      return after.toggle! ? CouchSound.toggleOn : CouchSound.toggleOff;
    }
    return switch (key) {
      PadKey.up ||
      PadKey.down ||
      PadKey.left ||
      PadKey.right =>
        moved ? CouchSound.move : null,
      PadKey.l2 || PadKey.r2 when !moved => null,
      PadKey.l2 || PadKey.r2 when _tab == 'Settings' => CouchSound.open,
      PadKey.l2 || PadKey.r2 => CouchSound.jump,
      PadKey.north when after.game != null && !after.popup =>
        CouchSound.favorite,
      PadKey.accept => CouchSound.select,
      _ => null,
    };
  }

  bool _onSettings(PadKey key) {
    if (key != PadKey.l2 && key != PadKey.r2) return false;
    _settings.currentState?.step(key == PadKey.l2 ? -1 : 1);
    return true;
  }

  bool get _steamLibrary =>
      _steam && _game == null && _tab == 'Library' && widget.loaded;

  void _key(PadKey key) {
    if (steerPopup(context, key)) return;
    if (_game == null && (_handler?.call(key) ?? false)) return;
    if (steer(key)) return;
    switch (key) {
      case PadKey.back:
        _back();
      case PadKey.menu:
        final game = _game ?? (_steam ? _cover : null);
        unawaited(game == null ? _menu() : _options(game));
      case PadKey.view when notifications.showing != null:
        unawaited(_openNotice(notifications.showing!));
      case PadKey.view when _steam:
        unawaited(_menu());
      case PadKey.north when _steamLibrary:
        unawaited(showSort(context, _sort, _setSort));
      case PadKey.west when _steamLibrary:
        unawaited(showFilter(
          context,
          games: widget.games,
          shelf: _shelf,
          wanted: _wanted,
          onWanted: _setWanted,
        ));
      case PadKey.view
          when _game == null && _tab == 'Library' && widget.loaded:
        unawaited(_libraryMenu());
      case PadKey.l1 || PadKey.r1 when _game == null:
        final at = _tabs.indexOf(_tab) + (key == PadKey.l1 ? -1 : 1);
        if (at >= 0 && at < _tabs.length) _select(_tabs[at]);
      case PadKey.north when _game == null:
        _select('Search');
      case PadKey.north:
        widget.onFavorite(_game!);
      case PadKey.west:
        if (_game ?? _on case final game?) _play(game);
      default:
        break;
    }
  }

  static final _steering = {
    LogicalKeyboardKey.arrowUp: PadKey.up,
    LogicalKeyboardKey.arrowDown: PadKey.down,
    LogicalKeyboardKey.arrowLeft: PadKey.left,
    LogicalKeyboardKey.arrowRight: PadKey.right,
    LogicalKeyboardKey.enter: PadKey.accept,
    LogicalKeyboardKey.numpadEnter: PadKey.accept,
    LogicalKeyboardKey.space: PadKey.accept,
  };

  static final _keyboard = {
    LogicalKeyboardKey.escape: PadKey.back,
    LogicalKeyboardKey.browserBack: PadKey.back,
    LogicalKeyboardKey.f10: PadKey.menu,
    LogicalKeyboardKey.contextMenu: PadKey.menu,
    LogicalKeyboardKey.f2: PadKey.west,
    LogicalKeyboardKey.f3: PadKey.north,
    LogicalKeyboardKey.f4: PadKey.view,
    LogicalKeyboardKey.pageUp: PadKey.l1,
    LogicalKeyboardKey.pageDown: PadKey.r1,
    LogicalKeyboardKey.f7: PadKey.l2,
    LogicalKeyboardKey.f8: PadKey.r2,
  };

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (_wake()) return KeyEventResult.handled;
    pads.typed();
    if (_pointer) setState(() => _pointer = false);
    if (_keyboard[event.logicalKey] case final key?) {
      if (event is KeyDownEvent) _key(key);
      return KeyEventResult.handled;
    }
    // Nothing is chosen yet.
    if (event.logicalKey == LogicalKeyboardKey.enter &&
        FocusManager.instance.primaryFocus is FocusScopeNode) {
      steer(PadKey.accept);
      return KeyEventResult.handled;
    }
    if (_tab == 'Search' && _game == null) {
      if (event.logicalKey == LogicalKeyboardKey.backspace) {
        _type(null);
        return KeyEventResult.handled;
      }
      final letter = event.character;
      if (letter != null &&
          letter.trim().isNotEmpty &&
          !HardwareKeyboard.instance.isControlPressed &&
          !HardwareKeyboard.instance.isAltPressed) {
        _type(letter);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Future<bool> _openKeyboard() => showTouchKeyboard(
        context,
        TypedText(
          read: () => TextEditingValue(
            text: _query,
            selection: TextSelection.collapsed(offset: _query.length),
          ),
          write: (value) => setState(() => _query = value.text),
          hint: tr('Search your games'),
        ),
        dim: false,
      );

  /// Takes the last letter away with null.
  void _type(String? letter) => setState(() {
        _query = letter != null
            ? _query + letter
            : String.fromCharCodes(
                _query.runes.take(_query.runes.length - 1),
              );
      });

  List<Hint> get _hints {
    final game = _game;
    if (game != null) {
      return [
        if (_steam) (PadKey.view, 'Menu'),
        (PadKey.menu, 'Options'),
        (
          PadKey.north,
          shelves.isFavorite(game) ? 'Not a favorite' : 'Favorite',
        ),
        (PadKey.accept, 'Select'),
        (PadKey.back, 'Back'),
      ];
    }
    final on = _on;
    if (_steamLibrary) {
      return [
        (PadKey.view, 'Menu'),
        if (_onCover) (PadKey.menu, 'Options'),
        (PadKey.north, 'Sort by'),
        (
          PadKey.west,
          _wanted.isEmpty ? 'Filter' : 'Filter (${_wanted.count})',
        ),
        (PadKey.accept, 'Select'),
        (PadKey.back, 'Back'),
      ];
    }
    return [
      if (_steam) (PadKey.view, 'Menu'),
      if (_steam && _onCover) (PadKey.menu, 'Options'),
      if (!_steam) (PadKey.menu, 'Menu'),
      if (on != null) (PadKey.west, on.installed ? 'Play' : 'Install'),
      (PadKey.north, _tab == 'Search' ? 'Type' : 'Search'),
      if (_tab == 'Stores') (PadKey.r2, 'Scroll'),
      if (_tab == 'Library') (PadKey.view, 'Sort and filter'),
      if (_tab == 'Settings') (PadKey.r2, 'Next section'),
      (PadKey.accept, 'Select'),
      if (_tab != 'Home') (PadKey.back, 'Back'),
    ];
  }

  Widget _page() {
    if (!widget.loaded) {
      return Center(
        child: CssText('Loading your library…',
            style: gs(20, color: C.onSurfaceVariant)),
      );
    }
    _handler = _tab == 'Settings' ? _onSettings : null;
    return switch (_tab) {
      'Library' => LibraryPage(
          key: const ValueKey('Library'),
          games: widget.games,
          shelf: _shelf,
          onShelf: (shelf) => setState(() => _shelf = shelf),
          sort: _sort,
          wanted: _wanted,
          friendsIn: widget.friendsIn,
          onMenu: () => unawaited(_libraryMenu()),
          onOpen: _open,
          onFocus: _focused,
          first: _first,
          onHandler: (handler) => _handler = handler,
        ),
      'Stores' => BigStorePage(
          key: const ValueKey('Stores'),
          config: widget.config,
          onChange: widget.onChange,
          games: widget.games,
          wallet: widget.wallet,
          onOpenGame: widget.onOpenGame,
          onAdded: widget.onReloadLibrary,
          onHandler: (handler) => _handler = handler,
        ),
      'Search' => SearchPage(
          key: const ValueKey('Search'),
          games: widget.games,
          query: _query,
          onType: _openKeyboard,
          onClear: () => setState(() => _query = ''),
          onOpen: _open,
          onFocus: _focused,
          first: _first,
          onHandler: (handler) => _handler = handler,
        ),
      'Friends' => FriendsPage(
          key: const ValueKey('Friends'),
          model: widget.friends,
          games: widget.games,
          onOpen: _open,
          first: _first,
        ),
      'Downloads' => SingleChildScrollView(
          key: const ValueKey('Downloads'),
          padding: const EdgeInsets.fromLTRB(56, 12, 56, 24),
          child: DownloadsView(
            queue: widget.downloads,
            updates: widget.updates,
            onUpdate: widget.onUpdate,
          ),
        ),
      'Settings' => SingleChildScrollView(
          key: const ValueKey('Settings'),
          padding: const EdgeInsets.fromLTRB(56, 12, 56, 24),
          child: SettingsView(
            key: _settings,
            config: widget.config,
            onChange: widget.onChange,
            onReloadLibrary: widget.onReloadLibrary,
            first: _first,
          ),
        ),
      _ => HomePage(
          key: const ValueKey('Home'),
          games: widget.games,
          bigArt: widget.config.bigArt,
          shown: _behind,
          onOpen: _open,
          onFocus: _focused,
          onShelf: _openShelf,
          first: _first,
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final game = _game;
    final home = _tab == 'Home' && widget.loaded
        ? _behind ??
            recentGames(widget.games, 1).firstOrNull ??
            widget.games.firstOrNull
        : null;
    return TapToType(
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: CssBox(
          'couch-mode',
          decoration: BoxDecoration(color: C.surface),
          child: Stack(
            fit: StackFit.expand,
            children: [
              BigBackdrop(
                game: game ?? home,
                clear: game == null && widget.config.bigArt,
              ),
              Offstage(
                offstage: game != null,
                child: TickerMode(
                  enabled: game == null,
                  child: FocusScope(
                    node: _tabScope,
                    child: Column(
                      children: [
                        _TopBar(
                          tab: _tab,
                          nodes: _tabNodes,
                          onSelect: _select,
                          onKey: _press,
                          downloads: widget.downloads,
                          onNotices: () => unawaited(_notices()),
                        ),
                        Expanded(
                          child: FocusTraversalGroup(
                            policy: ReadingOrderTraversalPolicy(),
                            child: Arrive(
                              on: (_tab, game == null),
                              from: Offset(28.0 * _way, 0),
                              child: _page(),
                            ),
                          ),
                        ),
                        const SizedBox(height: 48),
                      ],
                    ),
                  ),
                ),
              ),
              if (game != null)
                FocusScope(
                  node: _gameScope,
                  child: GamePage(
                    key: ValueKey(game.id),
                    game: game,
                    onInstall: () => widget.onInstall(game),
                    onUpdate: () => widget.onUpdate([game]),
                    onFavorite: () => widget.onFavorite(game),
                    onOptions: () => unawaited(_options(game)),
                  ),
                ),
              Align(
                alignment: Alignment.bottomCenter,
                child: HintBar(_hints, onKey: _press),
              ),
              // Above everything, so that nothing below looks pointed at.
              Positioned.fill(
                child: PointerShield(
                  covers: (position) => !_pointer && position == _mouse,
                  child: const MouseRegion(
                    cursor: SystemMouseCursors.none,
                    hitTestBehavior: HitTestBehavior.opaque,
                  ),
                ),
              ),
              if (_saving || _dark)
                Positioned.fill(
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (_) => _wake(),
                    onPointerSignal: (_) => _wake(),
                    onPointerHover: (event) {
                      if (event.delta != Offset.zero) _wake();
                    },
                    child: _dark
                        ? const ColoredBox(color: Colors.black)
                        : Arrive(
                            on: null,
                            time: const Duration(milliseconds: 700),
                            child: BigScreensaver(games: widget.games),
                          ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatefulWidget {
  const _TopBar({
    required this.tab,
    required this.nodes,
    required this.onSelect,
    required this.onKey,
    required this.downloads,
    required this.onNotices,
  });

  final String tab;
  final Map<String, FocusNode> nodes;
  final ValueChanged<String> onSelect;
  final ValueChanged<PadKey> onKey;
  final DownloadQueue downloads;
  final VoidCallback onNotices;

  @override
  State<_TopBar> createState() => _TopBarState();
}

class _TopBarState extends State<_TopBar>
    with SingleTickerProviderStateMixin {
  final _row = GlobalKey();
  late final _slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    value: 1,
  );
  Rect? _start;

  Rect? _rectOf(String tab) {
    final row = _row.currentContext?.findRenderObject();
    final box = widget.nodes[tab]?.context?.findRenderObject();
    if (row is! RenderBox || box is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero, ancestor: row) & box.size;
  }

  Rect? _pill(String tab) {
    final end = _rectOf(tab);
    return end == null
        ? null
        : Rect.lerp(
            _start ?? end, end, M.emphasized.transform(_slide.value));
  }

  @override
  void didUpdateWidget(covariant _TopBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tab == widget.tab) return;
    _start = _pill(oldWidget.tab);
    if (MediaQuery.disableAnimationsOf(context)) {
      _slide.value = 1;
    } else {
      _slide.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CssBox(
        'big-top',
        height: 80,
        padding: const EdgeInsets.symmetric(horizontal: 56),
        child: Row(
          children: [
            const LogoMark(width: 24, height: 32),
            const SizedBox(width: 28),
            Expanded(
              child: Row(
                children: [
                  const KeyGlyph(PadKey.l1),
                  const SizedBox(width: 4),
                  Flexible(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.all(6),
                      child: CustomPaint(
                        key: _row,
                        painter: css.active
                            ? null
                            : _PillPainter(
                                _slide,
                                () => _pill(widget.tab),
                                C.secondaryContainer,
                              ),
                        child: Row(
                          children: [
                            for (final name in _tabs)
                              Pressable(
                                onTap: () => widget.onSelect(name),
                                focusNode: widget.nodes[name],
                                focusRadius: S.full,
                                semanticLabel: name,
                                builder: (context, state) => CssBox(
                                  'big-tab',
                                  id: name.toLowerCase(),
                                  checked: name == widget.tab,
                                  height: 44,
                                  padding: const EdgeInsets.symmetric(horizontal: 20),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: name == widget.tab && css.active
                                        ? C.secondaryContainer
                                        : state.hovered
                                            ? fade(C.onSurface, .08)
                                            : null,
                                    borderRadius: BorderRadius.circular(S.full),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      CssText.raw(
                                        name,
                                        style: gs(18,
                                            weight: 600,
                                            lineHeight: 1.2,
                                            color: name == widget.tab
                                                ? C.onSecondaryContainer
                                                : C.onSurfaceVariant),
                                      ),
                                      if (name == 'Downloads')
                                        ListenableBuilder(
                                          listenable: widget.downloads,
                                          builder: (context, _) =>
                                              switch (widget.downloads.active?.progress.fraction) {
                                            final done?
                                                when widget.downloads.active!.state ==
                                                    DownloadState.running =>
                                              Padding(
                                                padding: const EdgeInsets.only(left: 8),
                                                child: CssText(
                                                  '${(done * 100).floor()}%',
                                                  style: gs(15, weight: 600, color: C.primary),
                                                ),
                                              ),
                                            _ => const SizedBox.shrink(),
                                          },
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  const KeyGlyph(PadKey.r1),
                ],
              ),
            ),
            NoticeBell(onTap: widget.onNotices),
            const SizedBox(width: 20),
            const PadBatterySign(),
            const DeviceSigns(),
            const BigClock(),
          ],
        ),
      );
}

class _PillPainter extends CustomPainter {
  _PillPainter(Listenable slide, this.rect, this.color)
      : super(repaint: slide);

  final Rect? Function() rect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (rect() case final pill?) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          pill,
          Radius.circular(math.min(S.full, pill.height / 2)),
        ),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_PillPainter oldDelegate) => true;
}
