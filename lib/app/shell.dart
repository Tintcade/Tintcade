import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show kBackMouseButton, kForwardMouseButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_history.dart';
import '../art_cache.dart';
import '../big_picture/big_picture.dart';
import '../config.dart';
import '../css.dart';
import '../download_queue.dart';
import '../friends.dart';
import '../game_action.dart' show playGame;
import '../game_library.dart';
import '../logo.dart';
import '../notifications.dart';
import '../pages.dart';
import '../pages/app_update.dart' show showAppUpdate;
import '../pages/paired_devices.dart' show openPairedDevices;
import '../pages/plugins.dart' show runPluginCommand, showPlugins;
import '../pages/reader.dart';
import '../pages/recordings.dart' show showRecordings;
import '../pages/report.dart' show showReport;
import '../pages/screenshots.dart' show loadScreenshots, showScreenshots;
import '../pages/statistics.dart' show openStatistics;
import '../plugins/games.dart' show pluginCommands;
import '../profile_sidebar.dart';
import '../shelves.dart';
import '../steam.dart';
import '../steam_wallet.dart';
import '../store_install.dart' show installedStore;
import '../tokens.dart';
import '../widgets.dart';
import 'command_palette.dart';
import 'downloads_button.dart';
import 'history_buttons.dart';
import 'inside_host.dart';

class Shell extends StatefulWidget {
  const Shell({
    super.key,
    required this.config,
    required this.games,
    required this.activeIndex,
    required this.previousPage,
    required this.detailId,
    required this.detailOrigin,
    required this.detailTrigger,
    required this.onOpenGame,
    required this.onBack,
    required this.onChange,
    required this.onNavigate,
    required this.onSelectDock,
    required this.updateGames,
    required this.loaded,
    required this.loadError,
    required this.libraryVersion,
    required this.onReloadLibrary,
    this.onProfileOpenChanged,
    this.wallet,
    this.friends,
    this.otherAccounts = false,
    this.bigPicture,
    this.onBigPicture,
    this.inside,
  });

  /// The page that is shown in the place of the app's own.
  final InsideEntry? inside;

  /// Set while Big Picture is shown instead.
  final BigPictureHost? bigPicture;
  final VoidCallback? onBigPicture;

  final bool otherAccounts;

  final Config config;
  final List<Game> games;
  final int activeIndex;
  final String? previousPage;
  final int? detailId;
  final String? detailOrigin;
  final String? detailTrigger;
  final void Function(int id, String trigger) onOpenGame;
  final VoidCallback onBack;
  final ValueChanged<Config> onChange;
  final ValueChanged<String> onNavigate;
  final ValueChanged<String> onSelectDock;
  final UpdateGames updateGames;
  final bool loaded;
  final String loadError;
  final int libraryVersion;
  final VoidCallback onReloadLibrary;
  final ValueChanged<bool>? onProfileOpenChanged;

  /// Created and owned here when absent.
  final SteamWalletModel? wallet;
  final FriendsModel? friends;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with SingleTickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
  );
  final FocusNode _profileButtonFocus = FocusNode();
  late final ValueNotifier<String> _libraryFilter =
      ValueNotifier(widget.config.library.filter);
  final FocusNode _searchFocus = FocusNode();
  late final SteamWalletModel _wallet = widget.wallet ?? SteamWalletModel();
  late final ValueNotifier<bool> _storeAccounts =
      ValueNotifier(widget.config.stores.isEmpty);
  late final FriendsModel _friends = widget.friends ?? FriendsModel();
  bool _profileOpen = false;

  /// Downloads go on when Big Picture takes the place of the pages.
  final _pages = GlobalKey();
  DownloadQueue? _downloads;

  /// The pages are only being built when they tell.
  void _onDownloads(DownloadQueue queue) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _downloads = queue);
      });

  /// The user's picture on Steam.
  String _avatar = '';

  void _watchFriends() => _friends.watch(
        shown: pageLabels[widget.activeIndex] == 'Friends',
        glimpsed: pageLabels[widget.activeIndex] == 'Home' &&
            widget.bigPicture == null &&
            !widget.config.home.hidden.contains('friends'),
        connected: widget.config.stores.contains('Steam') &&
            !css.hidden('page', id: 'friends'),
        // With its web helper Steam tells about them itself.
        notify: widget.config.startup.steamWebHelperOff,
        friendNotices: widget.config.friendNotices,
      );

  @override
  void initState() {
    super.initState();
    _watchFriends();
    readerLinks
      ..friends = _friends
      ..onChat = _openChat;
    insidePages.onShow = _closeProfile;
    appHistory.hosted = true;
    _refreshWallet();
    unawaited(_loadAvatar());
    HardwareKeyboard.instance.addHandler(_onKey);
    _enter.forward();
  }

  @override
  void didUpdateWidget(covariant Shell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _watchFriends();
    // Every login, logout and account switch reloads the library.
    if (oldWidget.libraryVersion != widget.libraryVersion) {
      _refreshWallet();
      unawaited(_loadAvatar());
    }
  }

  Future<void> _loadAvatar() async {
    var url = '';
    try {
      final account = await steamAccount();
      if (mounted && account != null) _friends.know(account.id);
      url = account?.avatar ?? '';
      if (account != null && url.isEmpty) {
        url = (await steamAvatars([account.id]))[account.id] ?? '';
      }
    } catch (_) {
      // There is a sign in its place.
    }
    if (mounted && url != _avatar) setState(() => _avatar = url);
  }

  void _refreshWallet() {
    if (!css.hidden('wallet')) unawaited(_wallet.refresh());
  }

  @override
  void dispose() {
    if (readerLinks.friends == _friends) {
      readerLinks
        ..friends = null
        ..onChat = null;
      insidePages.onShow = null;
      appHistory.hosted = false;
    }
    if (widget.wallet == null) _wallet.dispose();
    if (widget.friends == null) _friends.dispose();
    _storeAccounts.dispose();
    _pageCurve.dispose();
    _dockCurve.dispose();
    _dockFade.dispose();
    _enter.dispose();
    _profileButtonFocus.dispose();
    HardwareKeyboard.instance.removeHandler(_onKey);
    _searchFocus.dispose();
    _libraryFilter.dispose();
    super.dispose();
  }

  /// Wherever the focus is, but not below a dialog.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        _profileOpen ||
        widget.bigPicture != null ||
        !(ModalRoute.of(context)?.isCurrent ?? true)) {
      return false;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.f5) {
      widget.onReloadLibrary();
      return true;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isAltPressed && !keys.isControlPressed) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        _goBack();
        return true;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        appHistory.forward();
        return true;
      }
    }
    if (key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.escape && widget.inside != null) {
      _goBack();
      return true;
    }
    if (!keys.isControlPressed || keys.isAltPressed || keys.isShiftPressed) {
      return false;
    }
    if (key == LogicalKeyboardKey.keyK) {
      unawaited(showCommandPalette(context, _commands()));
      return true;
    }
    if (key == LogicalKeyboardKey.keyF) {
      _searchFocus.requestFocus();
      return true;
    }
    final page = key.keyId - LogicalKeyboardKey.digit1.keyId;
    if (page < 0 || page >= pageLabels.length || pageHidden(page)) return false;
    widget.onSelectDock(pageLabels[page]);
    return true;
  }

  /// All that can be reached with Ctrl+K, the most used first.
  List<Command> _commands() {
    final games = [...widget.games]
      ..sort((a, b) => b.lastPlayedAt.compareTo(a.lastPlayedAt));
    void page(String name) => widget.onNavigate(name);
    void settings(String tab) {
      settingsTab.value = tab;
      page('Settings');
    }

    return [
      for (final (at, game) in games.indexed)
        if (!shelves.isHidden(game))
          Command(
            game.name,
            () => widget.onOpenGame(game.id, 'search-${game.id}'),
            detail: game.installed ? 'Game' : 'Not installed',
            lead: GameIcon(game),
            always: at < 5,
          ),
      for (final game in games)
        if (game.installed && !shelves.isHidden(game))
          Command(
            'Play ${game.name}',
            () => unawaited(playGame(context, game)),
            detail: 'Start now',
            icon: 'play_arrow',
          ),
      for (final person in _friends.people?.friends ?? const <SteamPerson>[]) ...[
        Command(
          steamPersonName(person),
          () => _openChat(person.id),
          detail: 'Send a message',
          icon: 'forum',
        ),
        Command(
          'Profile of ${steamPersonName(person)}',
          () => unawaited(openSteamProfile(context, person.id)),
          detail: 'Friend',
          icon: 'account_circle',
        ),
      ],
      for (final (at, name) in pageLabels.indexed)
        if (!pageHidden(at))
          Command(name, () => page(name),
              detail: 'Page', icon: pageIcons[at], always: true),
      for (final (tab, name) in const [
        ('appearance', 'Appearance'),
        ('downloads', 'Download settings'),
        ('library', 'Library settings'),
        ('sound', 'Sound'),
        ('accessibility', 'Accessibility'),
        ('notifications', 'Notification settings'),
        ('controllers', 'Controllers'),
        ('recording', 'Recording settings'),
        ('assistant', 'AI assistant'),
        ('startup', 'Startup'),
      ])
        Command(name, () => settings(tab), detail: 'Settings', icon: 'settings'),
      Command('Paired devices', () => unawaited(openPairedDevices(context)),
          detail: 'Settings', icon: 'devices'),
      if (widget.onBigPicture case final open?)
        Command('Big Picture', open, detail: 'Action', icon: 'sports_esports'),
      Command(
        'Screenshots',
        () => unawaited(showScreenshots(
          context,
          () => loadScreenshots(widget.games),
        )),
        detail: 'Action',
        icon: 'image',
      ),
      Command('Reload library', widget.onReloadLibrary,
          detail: 'Action', icon: 'refresh'),
      for (final command in pluginCommands())
        Command(
          command.title,
          () => unawaited(runPluginCommand(context, command)),
          detail: command.detail,
          icon: 'extension',
        ),
      Command('Plugins', () => unawaited(showPlugins(context)),
          detail: 'Settings', icon: 'extension'),
      Command('Statistics',
          () => unawaited(openStatistics(context, widget.games)),
          detail: 'Your playtime', icon: 'schedule'),
      Command('Recordings', () => unawaited(showRecordings(context)),
          detail: 'Sessions and clips', icon: 'movie'),
      if (readerLinks.storage case final open?)
        Command('Storage', open, detail: 'Your disks', icon: 'storage'),
      Command('Report a problem', () => unawaited(showReport(context)),
          detail: 'Action', icon: 'bug_report'),
      Command('Check for updates', () => unawaited(showAppUpdate(context)),
          detail: 'Action', icon: 'download'),
      Command('Your profile', _openProfile,
          detail: 'Action', icon: 'account_circle'),
    ];
  }

  void _goBack() {
    if (appHistory.canBack) {
      appHistory.back();
    } else if (widget.detailId != null) {
      // Opened in Big Picture, which keeps no history.
      widget.onBack();
    }
  }

  void _openProfile() {
    if (_profileOpen) return;
    setState(() => _profileOpen = true);
    widget.onProfileOpenChanged?.call(true);
  }

  void _closeProfile() {
    if (!_profileOpen) return;
    setState(() => _profileOpen = false);
    widget.onProfileOpenChanged?.call(false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _profileButtonFocus.requestFocus();
    });
  }

  Future<void> _onWallet() async {
    await _wallet.refresh();
  }

  void _openFavorites() {
    _libraryFilter.value = 'Favorites';
    _closeProfile();
    widget.onNavigate('Library');
  }

  void _openChat(String friend) {
    _friends.open(friend);
    _closeProfile();
    widget.onNavigate('Friends');
  }

  late final _pageCurve = CurvedAnimation(
    parent: _enter,
    curve: const Interval(0.2, 0.95, curve: M.emphasized),
  );
  late final _dockCurve = CurvedAnimation(
    parent: _enter,
    curve: const Interval(0.25, 1.0, curve: M.emphasized),
  );

  late final _dockFade = CurvedAnimation(
    parent: _enter,
    curve: const Interval(0.25, 1.0, curve: Curves.easeOut),
  );

  void _openSettings() {
    _closeProfile();
    widget.onNavigate('Settings');
  }

  @override
  Widget build(BuildContext context) {
    final activeLabel = pageLabels[widget.activeIndex];
    Game? selected;
    if (widget.detailId != null) {
      for (final game in widget.games) {
        if (game.id == widget.detailId) {
          selected = game;
          break;
        }
      }
    }
    final mode = widget.config.appearance.gameBackgroundMode;
    final backdrop = widget.loaded &&
            activeLabel == 'Library' &&
            widget.inside == null &&
            mode != 'Card'
        ? selected?.art.background
        : null;

    final pages = PagesSection(
      key: _pages,
      detailId: widget.detailId,
      detailOrigin: widget.detailOrigin,
      detailTrigger: widget.detailTrigger,
      onOpenGame: widget.onOpenGame,
      onBack: widget.onBack,
      activeIndex: widget.activeIndex,
      previousPage: widget.previousPage,
      config: widget.config,
      onChange: widget.onChange,
      onNavigate: widget.onNavigate,
      games: widget.games,
      updateGames: widget.updateGames,
      loaded: widget.loaded,
      loadError: widget.loadError,
      libraryVersion: widget.libraryVersion,
      onReloadLibrary: widget.onReloadLibrary,
      libraryFilter: _libraryFilter,
      wallet: _wallet,
      storeAccounts: _storeAccounts,
      onDownloads: _onDownloads,
      friends: _friends,
      otherAccounts: widget.otherAccounts,
      bigPicture: widget.bigPicture,
    );
    if (widget.bigPicture != null) return pages;

    return Listener(
      onPointerDown: (event) {
        // The buttons on the side of the mouse.
        if (_profileOpen) return;
        if (event.buttons & kBackMouseButton != 0) _goBack();
        if (event.buttons & kForwardMouseButton != 0) appHistory.forward();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (backdrop != null && backdrop.isNotEmpty)
            Positioned.fill(
              child: IgnorePointer(
                child: ShellBackdrop(
                  url: backdrop,
                  banner: mode == 'Half-height banner',
                ),
              ),
            ),
          IgnorePointer(
            ignoring: _profileOpen,
            child: ExcludeFocus(
              excluding: _profileOpen,
              child: Column(
                children: [
                  const SizedBox(height: 32),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: L.margin),
                    child: SizedBox(
                      height: 56,
                      child: _Header(
                        games: widget.games,
                        onOpenGame: widget.onOpenGame,
                        wallet: _wallet,
                        onWallet: _onWallet,
                        avatar: _avatar,
                        onProfile: _openProfile,
                        profileFocus: _profileButtonFocus,
                        searchFocus: _searchFocus,
                        onBigPicture: widget.onBigPicture,
                      ),
                    ),
                  ),
                  Expanded(
                    child: AnimatedBuilder(
                      animation: _enter,
                      builder: (context, child) {
                        final t = _pageCurve.value;
                        return Opacity(
                          opacity: t,
                          child: Transform.translate(
                            offset: Offset(0, 8 * (1 - t)),
                            child: child,
                          ),
                        );
                      },
                      child: InsideHost(entry: widget.inside, child: pages),
                    ),
                  ),
                ],
              ),
            ),
          ),
          IgnorePointer(
            ignoring: _profileOpen,
            child: ExcludeFocus(
              excluding: _profileOpen,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: AnimatedBuilder(
                    animation: _enter,
                    builder: (context, child) {
                      final t = _dockCurve.value;
                      return Opacity(
                        opacity: t,
                        child: Transform.translate(
                          offset: Offset(0, 12 * (1 - t)),
                          child: child,
                        ),
                      );
                    },
                    child: _Dock(
                      activeIndex: widget.activeIndex,
                      onSelect: widget.onSelectDock,
                      friends: _friends,
                    ),
                  ),
                ),
              ),
            ),
          ),
          // Hidden together with its page.
          if (!pageHidden(pageLabels.indexOf('Downloads')))
            Positioned(
              left: 24,
              bottom: 24,
              child: IgnorePointer(
                ignoring: _profileOpen,
                child: ExcludeFocus(
                  excluding: _profileOpen,
                  child: FadeTransition(
                    opacity: _dockFade,
                    child: DownloadsButton(
                      queue: _downloads,
                      updates: widget.games
                          .where((game) =>
                              game.outdated && installedStore(game) != null)
                          .length,
                      active: activeLabel == 'Downloads',
                      onTap: () => widget.onSelectDock('Downloads'),
                    ),
                  ),
                ),
              ),
            ),
          ProfileSidebar(
            open: _profileOpen,
            avatar: _avatar,
            onClose: _closeProfile,
            config: widget.config,
            games: widget.games,
            libraryVersion: widget.libraryVersion,
            onChange: widget.onChange,
            onReloadLibrary: widget.onReloadLibrary,
            onFavorites: _openFavorites,
            onChat: _openChat,
            onSettings: _openSettings,
            onStatistics: () {
              _closeProfile();
              unawaited(openStatistics(context, widget.games));
            },
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.games,
    required this.onOpenGame,
    required this.wallet,
    required this.onWallet,
    required this.avatar,
    required this.onProfile,
    required this.profileFocus,
    required this.searchFocus,
    this.onBigPicture,
  });

  final VoidCallback? onBigPicture;

  final FocusNode searchFocus;

  final List<Game> games;
  final void Function(int id, String trigger) onOpenGame;
  final SteamWalletModel wallet;
  final VoidCallback onWallet;
  final String avatar;
  final VoidCallback onProfile;
  final FocusNode profileFocus;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LogoMark(width: 21, height: 28),
                const SizedBox(width: 10),
                CssText(
                  'Tintcade',
                  style: gs(18,
                      weight: 700, lineHeight: 28 / 18, color: C.onSurface),
                ),
                const SizedBox(width: 14),
                const HistoryButtons(),
              ],
            ),
          ),
        ),
        SizedBox(
          width: 540,
          child: CssPart(
            'search',
            child: _SearchBox(
              games: games,
              onOpenGame: onOpenGame,
              focus: searchFocus,
            ),
          ),
        ),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onBigPicture case final open?) ...[
                  CssPart(
                    'big-picture-button',
                    child: CssTip(
                      message: 'Big Picture (F11)',
                      child: Pressable(
                        onTap: open,
                        focusRadius: S.full,
                        semanticLabel: 'Big Picture',
                        builder: (context, state) => CssBox(
                          'big-picture-button',
                          duration: const Duration(milliseconds: 160),
                          curve: M.emphasized,
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: mix(
                              C.onSurface,
                              state.pressed
                                  ? .12
                                  : state.hovered
                                      ? .08
                                      : 0,
                              C.surfaceContainer,
                            ),
                            shape: BoxShape.circle,
                          ),
                          child: SymbolIcon('sports_esports',
                              size: 22, color: C.onSurfaceVariant),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                const CssPart('bell', child: NotificationBell()),
                const SizedBox(width: 12),
                CssBox(
                  'account',
                  decoration: BoxDecoration(
                    color: C.surfaceContainer,
                    borderRadius: BorderRadius.circular(S.full),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CssPart(
                        'wallet',
                        child: WalletLabel(wallet: wallet, onTap: onWallet),
                      ),
                      CssTip(
                        message: 'Open profile',
                        child: Pressable(
                          onTap: onProfile,
                          focusNode: profileFocus,
                          focusRadius: S.full,
                          semanticLabel: 'Open profile',
                          builder: (context, state) {
                            final bg = state.pressed
                                ? mix(C.onPrimaryContainer, 0.14, C.primaryContainer)
                                : state.hovered
                                    ? mix(C.onPrimaryContainer, 0.08, C.primaryContainer)
                                    : C.primaryContainer;
                            return CssBox('profile-button',
                              duration: const Duration(milliseconds: 160),
                              curve: M.emphasized,
                              width: 40,
                              height: 40,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: bg,
                                shape: BoxShape.circle,
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: avatar.isEmpty
                                  ? SymbolIcon('person',
                                      size: 22, color: C.onPrimaryContainer)
                                  : Opacity(
                                      opacity: state.pressed
                                          ? .7
                                          : state.hovered
                                              ? .85
                                              : 1,
                                      child: ArtImage(url: avatar),
                                    ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SearchBox extends StatefulWidget {
  const _SearchBox({
    required this.games,
    required this.onOpenGame,
    required this.focus,
  });

  final FocusNode focus;
  final List<Game> games;
  final void Function(int id, String trigger) onOpenGame;

  @override
  State<_SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<_SearchBox> {
  FocusNode get _focus => widget.focus;
  final TextEditingController _controller = TextEditingController();
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  bool _hovered = false;
  bool _focused = false;
  bool _portalOpen = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    _controller.addListener(_onText);
  }

  @override
  void dispose() {
    _controller.removeListener(_onText);
    _controller.dispose();
    _focus.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() {
    if (!mounted) return;
    final focused = _focus.hasFocus;
    if (_focused == focused) return;
    setState(() => _focused = focused);
    _syncPortal();
  }

  void _onText() {
    if (!mounted) return;
    final next = _controller.text;
    if (next == _query) return;
    setState(() => _query = next);
    _syncPortal();
  }

  void _syncPortal() {
    final shouldOpen = _focused && _query.trim().isNotEmpty;
    if (shouldOpen == _portalOpen) return;
    setState(() => _portalOpen = shouldOpen);
    if (shouldOpen) {
      _portal.show();
    } else {
      _portal.hide();
    }
  }

  void _focusSearch() {
    if (_focus.hasFocus) return;
    _controller.selection =
        TextSelection.collapsed(offset: _controller.text.length);
    _focus.requestFocus();
  }

  void _clear() {
    _controller.clear();
    _controller.selection = const TextSelection.collapsed(offset: 0);
    _focus.requestFocus();
  }

  List<Game> get _matches {
    final terms = _query
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty)
        .toList();
    if (terms.isEmpty) return const [];
    final games = widget.games.where((game) {
      final haystack = [
        game.name,
        ...game.genres,
        ...game.stores.map((store) => store == 'Epic' ? 'Epic Games' : store),
      ].join(' ').toLowerCase();
      return terms.every(haystack.contains);
    }).toList();
    games.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return games;
  }

  void _select(Game game) {
    _portal.hide();
    _portalOpen = false;
    _focus.unfocus();
    _controller.clear();
    widget.onOpenGame(game.id, 'search-${game.id}');
  }

  @override
  Widget build(BuildContext context) {
    final bg = _hovered
        ? mix(C.onSurface, 0.06, C.surfaceContainer)
        : C.surfaceContainer;
    Widget box = CssBox(
      'search-box',
      duration: const Duration(milliseconds: 180),
      curve: M.emphasized,
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(S.full),
      ),
      child: Row(
        children: [
          SymbolIcon('search', size: 22, color: C.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Transform.translate(
              offset: const Offset(0, -3),
              child: TextField(
                controller: _controller,
                focusNode: _focus,
                style: gs(15, color: C.onSurface),
                cursorColor: C.primary,
                textAlignVertical: TextAlignVertical.center,
                onTapOutside: (_) => _focus.unfocus(),
                onSubmitted: (_) {
                  if (_matches.firstOrNull case final game?) _select(game);
                },
                decoration: InputDecoration.collapsed(
                  hintText: tr('Search games'),
                  hintStyle: gs(15, color: C.onSurfaceVariant),
                ),
              ),
            ),
          ),
          if (_controller.text.isNotEmpty)
            CssTip(
              message: 'Clear search',
              child: Pressable(
                onTap: _clear,
                focusRadius: S.full,
                semanticLabel: 'Clear search',
                builder: (context, state) => Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: SymbolIcon(
                    'close',
                    size: 18,
                    color: state.hovered ? C.onSurface : C.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    box = CustomPaint(
      foregroundPainter: _focused
          ? _RingPainter(width: 3, offset: 2, radius: S.full)
          : null,
      child: box,
    );
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: TextFieldTapRegion(
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => _focusSearch(),
          child: OverlayPortal(
            controller: _portal,
            overlayChildBuilder: (context) => Align(
              alignment: Alignment.topLeft,
              child: CompositedTransformFollower(
                link: _link,
                showWhenUnlinked: false,
                targetAnchor: Alignment.bottomLeft,
                followerAnchor: Alignment.topLeft,
                offset: const Offset(0, 6),
                child: _resultsPanel(),
              ),
            ),
            child: CompositedTransformTarget(link: _link, child: box),
          ),
        ),
      ),
    );
  }

  Widget _resultsPanel() {
    final results = _matches;
    return TextFieldTapRegion(
      child: CssBox(
        'search-results',
        width: 540,
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.l),
        ),
        child: results.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: CssText(
                  'No games match your search.',
                  style: gs(14, color: C.onSurfaceVariant),
                ),
              )
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(6),
                  itemCount: results.length,
                  itemBuilder: (context, index) => _SearchResult(
                    game: results[index],
                    onTap: () => _select(results[index]),
                  ),
                ),
              ),
      ),
    );
  }
}

class _SearchResult extends StatelessWidget {
  const _SearchResult({required this.game, required this.onTap});

  final Game game;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      focusRadius: S.s,
      builder: (context, state) {
        final bg = state.pressed
            ? fade(C.onSurface, 0.12)
            : state.hovered
                ? fade(C.onSurface, 0.08)
                : Colors.transparent;
        return CssBox('search-result',
          duration: const Duration(milliseconds: 120),
          curve: Curves.linear,
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(S.s),
          ),
          child: Row(
            children: [
              SizedBox(width: 36, height: 36, child: GameIcon(game)),
              const SizedBox(width: 12),
              Expanded(
                child: CssText.raw(
                  game.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(15, weight: 500, color: C.onSurface),
                ),
              ),
              if (game.store != 'Local') ...[
                const SizedBox(width: 12),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    for (final store in game.stores)
                      StoreIcon(store, size: 20),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.width,
    required this.offset,
    required this.radius,
  });

  final double width;
  final double offset;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final delta = -(offset + width / 2);
    final rect = Rect.fromLTWH(
      delta,
      delta,
      size.width - delta * 2,
      size.height - delta * 2,
    );
    final r = radius >= S.full
        ? rect.shortestSide / 2
        : (radius + offset).clamp(0.0, rect.shortestSide / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(r)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = C.primary,
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) =>
      oldDelegate.width != width ||
      oldDelegate.offset != offset ||
      oldDelegate.radius != radius;
}

class _Dock extends StatelessWidget {
  const _Dock({
    required this.activeIndex,
    required this.onSelect,
    required this.friends,
  });

  final FriendsModel friends;
  final int activeIndex;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    // What the user took out needs no place.
    final shown = [
      for (var i = 0; i < pageLabels.length; i++)
        // The downloads have a button of their own.
        if (!pageHidden(i) && pageLabels[i] != 'Downloads') i,
    ];
    final here = shown.contains(activeIndex);
    final place = here
        ? shown.indexOf(activeIndex)
        : shown.where((page) => page < activeIndex).length;
    return CssBox(
      'dock',
      width: 20 + 56.0 * shown.length,
      height: L.dockHeight,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(L.dockRadius),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(end: 6.0 + 56.0 * place),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 460),
            curve: M.dock,
            builder: (context, left, _) => Positioned(
              // It must not swing out of the dock.
              left: left.clamp(
                0.0,
                12.0 + 56.0 * math.max(0, shown.length - 1),
              ),
              top: 0,
              width: L.dockItem,
              height: L.dockItem,
              child: AnimatedOpacity(
                opacity: here ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: CssBox(
                  'dock-marker',
                  decoration: BoxDecoration(
                    color: C.primary,
                    borderRadius: BorderRadius.circular(L.dockItemRadius),
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (final i in shown)
                SizedBox(
                  width: 56,
                  height: L.dockItem,
                  child: Center(
                    child: ListenableBuilder(
                      listenable: friends,
                      builder: (context, _) => _DockItem(
                        label: pageLabels[i],
                        icon: pageIcons[i],
                        active: i == activeIndex,
                        dot: pageLabels[i] == 'Friends' && friends.hasUnread,
                        onTap: () => onSelect(pageLabels[i]),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DockItem extends StatelessWidget {
  const _DockItem({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
    this.dot = false,
  });

  /// Something new is waiting there.
  final bool dot;
  final String label;
  final String icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CssTip(
      message: label,
      waitDuration: const Duration(milliseconds: 500),
      child: Pressable(
        onTap: onTap,
        focusRadius: L.dockItemRadius,
        semanticLabel: dot ? '$label, new messages' : label,
        builder: (context, state) {
          final Color bg;
          if (active) {
            bg = state.pressed
                ? fade(C.onPrimary, 0.12)
                : state.hovered
                    ? fade(C.onPrimary, 0.08)
                    : Colors.transparent;
          } else {
            bg = state.pressed
                ? fade(C.onSurface, 0.12)
                : state.hovered
                    ? fade(C.onSurface, 0.08)
                    : Colors.transparent;
          }
          final fg = active
              ? C.onPrimary
              : (state.hovered ? C.onSurface : C.onSurfaceVariant);
          return CssBox(
            'dock-item',
            id: pageId(label),
            checked: active,
            duration: const Duration(milliseconds: 180),
            curve: M.emphasized,
            width: L.dockItem,
            height: L.dockItem,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(L.dockItemRadius),
            ),
            child: TweenColor(
              color: fg,
              duration: const Duration(milliseconds: 180),
              child: Springy(
                scale: state.pressed
                    ? 0.88
                    : active
                        ? 1.08
                        : 1,
                child: Badge(
                  isLabelVisible: dot,
                  backgroundColor: C.tertiary,
                  smallSize: 8,
                  child: SymbolIcon(icon, size: 24),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

