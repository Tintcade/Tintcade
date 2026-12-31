import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../collection_actions.dart' show showAddMenu;
import '../css.dart';
import '../art_cache.dart';
import '../game_action.dart';
import '../game_library.dart';
import '../game_menu.dart';
import '../notifications.dart';
import '../pages/friends_of_game.dart';
import '../pages/plugins.dart' show PluginCards;
import '../pages/reader.dart' show openSheet;
import '../pages/community_card.dart';
import '../pages/dialogs/shortcut_dialog.dart' show ShortcutDialog;
import '../pages/notes_card.dart';
import '../pages/screenshots.dart';
import '../pages/recordings.dart' show RecordingsPage;
import '../pages/servers.dart' show ServersPage;
import '../pages/store_extras.dart';
import '../pages/steam_panel.dart';
import '../platform.dart' show errorText;
import '../shelves.dart';
import '../steam.dart';
import '../steam_ready.dart';
import '../store_install.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'achievement_progress.dart';
import 'achievement_sets.dart';
import 'achievements_dialog.dart';
import 'art_editor_dialog.dart';
import 'collections_dialog.dart';
import 'contained_art.dart';
import 'controller_dialog.dart';
import 'manage_dialog.dart';
import 'remote_play_dialog.dart';
import 'settings_dialog.dart';
import 'steam_cards.dart';
import 'store_showcase.dart';
import 'workshop_dialog.dart';

class GameDetail extends StatefulWidget {
  const GameDetail({
    super.key,
    required this.game,
    required this.origin,
    required this.onBack,
    required this.onInstall,
    required this.save,
    required this.useGameBackground,
    this.steamGridDbKey = '',
    this.logoOnRight = false,
    this.showProton = false,
    this.storeCountry,
    this.onRemoved,
    this.onJob,
    this.showNews = true,
  });

  /// Updates, checks or moves the game.
  final void Function(Game game, InstallJob job)? onJob;
  final bool showNews;

  final Game game;
  final String origin;
  final VoidCallback onBack;
  final ValueChanged<Game> onInstall;
  final SaveGame save;
  final bool useGameBackground;
  final String steamGridDbKey;
  final bool logoOnRight;
  final bool showProton;

  /// Where Steam's store is asked about the game. Null asks nothing.
  final String? storeCountry;
  final VoidCallback? onRemoved;

  @override
  State<GameDetail> createState() => _GameDetailState();
}

class _GameDetailState extends State<GameDetail> {
  bool _editing = false;
  bool _achievementsOpening = false;
  bool _busy = false;
  bool _logoFailed = false;
  bool _menuOpen = false;
  bool _uninstalling = false;
  bool _menuHovered = false;
  final bool _menuPressed = false;
  final OverlayPortalController _menuPortal = OverlayPortalController();
  final LayerLink _menuLink = LayerLink();
  final _menuButton = GlobalKey();
  final Object _menuTapGroup = Object();
  final GlobalKey _achievementsKey = GlobalKey();
  late final ValueNotifier<Game> _gameNotifier;

  @override
  void initState() {
    super.initState();
    _gameNotifier = ValueNotifier<Game>(widget.game);
  }

  @override
  void dispose() {
    _gameNotifier.dispose();
    super.dispose();
  }

  /// Whether the game has a Workshop, asked when the menu is opened.
  bool _workshop = false;

  /// Whether there are servers to choose from, asked at the same time.
  bool _servers = false;

  Future<void> _findServers() async {
    final appid = widget.game.steamId;
    if (appid == null || widget.game.store != 'Steam' || !widget.game.installed) {
      return;
    }
    final servers = await hasGameServers(appid);
    if (mounted && servers != _servers) setState(() => _servers = servers);
  }

  Future<void> _findWorkshop() async {
    final appid = widget.game.steamId;
    if (appid == null || widget.game.store != 'Steam') return;
    final workshop = (await steamApps.info(appid))?.workshop ?? false;
    if (mounted && workshop != _workshop) setState(() => _workshop = workshop);
  }

  /// Computers that have the game ready, also asked when the menu is opened.
  List<RemoteComputer> _elsewhere = const [];

  Future<void> _findComputers() async {
    final appid = widget.game.steamId;
    if (appid == null || widget.game.store != 'Steam') return;
    final computers = (await steamRemote.look(appid))?.computers ?? const [];
    if (!mounted) return;
    setState(() => _elsewhere = [
          for (final computer in computers)
            if (computer.ready) computer,
        ]);
  }

  Future<void> _showMenuDialog(Widget dialog) {
    _setMenu(false);
    return showDialog<void>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (_) => dialog,
    );
  }

  void _toggleHidden() {
    _setMenu(false);
    unawaited(toggleHidden(widget.game));
  }

  void _setMenu(bool open) {
    if (open == _menuOpen) return;
    if (open) unawaited(_findWorkshop());
    if (open) unawaited(_findServers());
    if (open) unawaited(_findComputers());
    setState(() => _menuOpen = open);
    if (open) {
      _menuPortal.show();
    } else {
      _menuPortal.hide();
    }
  }

  @override
  void didUpdateWidget(covariant GameDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.game != widget.game) {
      _gameNotifier.value = widget.game;
    }
    if (oldWidget.game.id != widget.game.id) {
      _logoFailed = false;
    }
    if (oldWidget.game.art.logo != widget.game.art.logo) {
      _logoFailed = false;
    }
  }



  Future<void> _toggleFavorite() async {
    setState(() => _busy = true);
    try {
      await shelves.favor(
        [widget.game],
        !shelves.isFavorite(widget.game),
        widget.save,
      );
    } catch (error) {
      notifications.notify(
        title: widget.game.name,
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _uninstall() async {
    final game = widget.game;
    final method = uninstallMethod(game);
    _setMenu(false);
    if (_uninstalling || method == null) return;
    void notify(String body, {String icon = 'delete'}) =>
        notifications.notify(title: game.name, body: body, icon: icon);
    if (isGameActive(game)) {
      notify('Close the game first.', icon: 'error');
      return;
    }
    // Steam asks by itself, when it has a window to do so.
    if (method != UninstallMethod.steam || await steamBrowserOff()) {
      if (!mounted) return;
      final local = method == UninstallMethod.local;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: CssText(
            local ? 'Remove ${game.name}?' : 'Uninstall ${game.name}?',
          ),
          content: CssText(
            local
                ? 'It will only disappear from Tintcade. The game files stay on your computer.'
                : 'The game files will be deleted. Saves that are not in the cloud may be lost.',
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const CssText('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: CssText(local ? 'Remove' : 'Uninstall'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    } else {
      notify('Confirm in the Steam window that opens.');
    }
    _uninstalling = true;
    try {
      if (method == UninstallMethod.steam && await steamBrowserOff()) {
        if (!mounted || !await readySteam(context, owner: game.steamOwner)) {
          return;
        }
      }
      if (await uninstallGame(game)) {
        notify(method == UninstallMethod.local
            ? 'Removed from Tintcade.'
            : 'Uninstalled.');
        if (mounted) widget.onRemoved?.call();
      }
    } catch (error) {
      notify(errorText(error), icon: 'error');
    } finally {
      _uninstalling = false;
    }
  }

  Future<void> _openArtEditor() async {
    if (_editing) return;
    _setMenu(false);
    setState(() => _editing = true);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => ArtEditorDialog(
        game: widget.game,
        save: widget.save,
        steamGridDbKey: widget.steamGridDbKey,
      ),
    );
    if (mounted) setState(() => _editing = false);
  }

  Future<void> _setAchievementPriority(String priority) async {
    try {
      await widget.save(widget.game.copyWith(achievementPriority: priority));
    } catch (_) {
      notifications.notify(
        title: widget.game.name,
        body: 'Could not save settings.',
        icon: 'error',
      );
    }
  }

  Future<void> _openSettings() async {
    if (_editing) return;
    _setMenu(false);
    setState(() => _editing = true);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => GameSettingsDialog(
        game: _gameNotifier,
        onPriority: _setAchievementPriority,
      ),
    );
    if (mounted) setState(() => _editing = false);
  }

  Future<void> _openAchievements() async {
    if (_achievementsOpening) return;
    final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final box =
        _achievementsKey.currentContext?.findRenderObject() as RenderBox?;
    Rect? startRect;
    if (box != null && box.hasSize) {
      startRect = placeInLayer(context, box) & box.size;
    }
    setState(() => _achievementsOpening = true);
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close achievements',
      barrierColor: fade(C.scrim, 0.65),
      transitionDuration:
          reduced ? Duration.zero : M.achievementsExpandDuration,
      pageBuilder: (context, animation, secondaryAnimation) =>
          AchievementsDialog(game: _gameNotifier),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        double revealAt(double value, double start, double end) {
          final x = ((value - start) / (end - start)).clamp(0.0, 1.0);
          return M.achievementsText.transform(x);
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final width =
                (constraints.maxWidth - 48).clamp(0.0, 760.0).toDouble();
            final height =
                (constraints.maxHeight - 48).clamp(0.0, 640.0).toDouble();
            final endRect = Rect.fromCenter(
              center: Offset(
                  constraints.maxWidth / 2, constraints.maxHeight / 2),
              width: width,
              height: height,
            );
            final from = startRect ??
                Rect.fromCenter(
                  center: endRect.center,
                  width: 200,
                  height: 120,
                );
            return AnimatedBuilder(
              animation: animation,
              builder: (context, _) {
                final raw = animation.value;
                final closing = animation.status == AnimationStatus.reverse;
                final curve =
                    closing ? M.achievementsShrink : M.achievementsExpand;
                final t = reduced ? 1.0 : curve.transform(raw);
                final rect = reduced ? endRect : Rect.lerp(from, endRect, t)!;
                final reveal = reduced
                    ? 1.0
                    : closing
                        ? revealAt(raw, 0.55, 0.88)
                        : revealAt(raw, 0.30, 0.68);
                final color =
                    Color.lerp(C.surfaceContainerHigh, C.surfaceContainer,
                        curve.transform(reduced ? 1.0 : raw)) ??
                        C.surfaceContainer;
                return SizedBox.expand(
                  child: Stack(
                    children: [
                      Positioned.fromRect(
                        rect: rect,
                        child: CssBox('game-card',
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(S.xl),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: OverflowBox(
                            alignment: Alignment.center,
                            minWidth: width,
                            maxWidth: width,
                            minHeight: height,
                            maxHeight: height,
                            child: Transform.scale(
                              scale: reduced ? 1.0 : 0.97 + 0.03 * reveal,
                              child: Opacity(
                                opacity: reveal,
                                child: child,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
    if (!mounted) return;
    if (!reduced) {
      await Future<void>.delayed(M.achievementsExpandDuration);
      if (!mounted) return;
    }
    setState(() => _achievementsOpening = false);
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final hasBackdrop = !widget.useGameBackground &&
        game.art.background != null &&
        game.art.background!.isNotEmpty;

    final stats = <(String, String?, String)>[
      ('Playtime', game.playtime, 'schedule'),
      ('Last played', game.lastPlayed, 'calendar_month'),
      ('Size on disk', game.size, 'storage'),
    ].where((entry) => entry.$2 != null && entry.$2!.isNotEmpty).toList();

    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          if (_menuOpen) {
            _setMenu(false);
          } else {
            widget.onBack();
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth <= 680;
          final height = hasBackdrop ? (narrow ? 220.0 : 300.0) : 150.0;
          final cover = SizedBox(
            width: narrow ? 140 : 230,
            child: AspectRatio(
              aspectRatio: 300 / 420,
              child: CoverSpot(
                game: game,
                place: CoverPlace.page,
                radius: S.xl,
                rises: true,
                child: _EditableCover(
                  onEdit: () => unawaited(_openArtEditor()),
                  onMenu: (at) => unawaited(showPopMenu(context, at, [
                    (
                      'image',
                      'Change art…',
                      () => unawaited(_openArtEditor()),
                    ),
                    ...coverEntries(game, widget.save),
                    (
                      'favorite',
                      shelves.isFavorite(game)
                          ? 'Remove from favorites'
                          : 'Add to favorites',
                      () => unawaited(_toggleFavorite()),
                    ),
                    (
                      'add',
                      'Add to…',
                      () => unawaited(showAddMenu(context, at, [game])),
                    ),
                  ])),
                  child: Cover(
                    game: game,
                    radius: S.xl,
                    labelSize: L.coverType,
                  ),
                ),
              ),
            ),
          );
          final tabs = _tabs(game);
          final tab = tabs.contains(_tab) ? _tab : tabs.first;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Stack(
                children: [
                  if (hasBackdrop)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: height,
                      child: _banner(game),
                    ),
                  Positioned(
                    left: 16,
                    top: 16,
                    child: CssButton(
                      label: 'Back to ${widget.origin}',
                      kind: CssButtonKind.tonal,
                      icon: 'arrow_back',
                      iconSize: 20,
                      height: 36,
                      onTap: widget.onBack,
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      height - 148 < 60 ? 60 : height - 148,
                      narrow ? 16 : 28,
                      0,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        cover,
                        SizedBox(width: narrow ? 16 : 28),
                        Expanded(
                          child: RiseIn(
                            order: 1,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  height: 132,
                                  child: Align(
                                    alignment: widget.logoOnRight
                                        ? Alignment.bottomRight
                                        : Alignment.bottomLeft,
                                    child: _title(game),
                                  ),
                                ),
                                const SizedBox(height: 32),
                                _buildActions(game),
                                const SizedBox(height: 14),
                                Wrap(
                                  spacing: 28,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    for (final (label, value, icon) in stats)
                                      _stat(label, value!, icon),
                                    CssText(
                                      '${game.stores.map(storeLabel).join(' · ')} · ${game.installed ? 'Installed' : 'Not installed'}',
                                      style: gs(14, color: C.onSurfaceVariant),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (tabs.length > 1) ...[
                const SizedBox(height: 20),
                PageTabs(
                  tabs: tabs,
                  current: tab,
                  onPick: (tab) => setState(() => _tab = tab),
                ),
              ],
              const SizedBox(height: 4),
              RiseIn(
                key: ValueKey(tab),
                order: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _tabCards(game, tab),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  String _tab = 'Overview';

  /// Only games Steam knows have more than one.
  List<String> _tabs(Game game) => [
        'Overview',
        if (game.steamId != null && widget.storeCountry != null) ...[
          'Community',
          'Details',
        ],
      ];

  List<Widget> _tabCards(Game game, String tab) {
    final appid = widget.storeCountry == null ? null : game.steamId;
    final country = widget.storeCountry ?? '';
    final own = appid != null && game.store == 'Steam';
    switch (tab) {
      case 'Community':
        return [
          if (!css.hidden('friends-of-game'))
            FriendsOfGameCard(
              key: ValueKey('friends-$appid'),
              appid: appid!,
              title: game.name,
              compare: game.store == 'Steam',
            ),
          if (!css.hidden('community-card')) CommunityCard(appid: appid!),
        ];
      case 'Details':
        return [
          if (!css.hidden('steam-panel'))
            SteamPanel(
              key: ValueKey(appid),
              appid: appid!,
              title: game.name,
              country: country,
              topGap: 12,
            ),
          GameExtras(
            key: ValueKey('extras-$appid'),
            appid: appid!,
            country: country,
          ),
        ];
    }
    final about = game.description.isNotEmpty;
    final achieve = hasAchievements(game);
    return [
      if (about || achieve) ...[
        const SizedBox(height: 12),
        if (about && achieve)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: _aboutCard(game)),
              const SizedBox(width: 12),
              Expanded(flex: 1, child: _achievementsCard(game)),
            ],
          )
        else if (about)
          _aboutCard(game)
        else
          _achievementsCard(game),
      ],
      if (!css.hidden('game-notes'))
        NotesCard(key: ValueKey('notes-${game.id}'), game: game),
      if (!css.hidden('screenshots'))
        ScreenshotsCard(key: ValueKey('shots-${game.id}'), game: game),
      if (!css.hidden('plugin-card'))
        PluginCards(key: ValueKey('plugins-${game.id}'), game: game),
      if (own)
        SteamCards(
          key: ValueKey('cards-$appid-${game.installed}'),
          game: game,
          showNews: widget.showNews && !css.hidden('news-item'),
        ),
      if (appid != null && !css.hidden('store-showcase'))
        StoreShowcase(
          key: ValueKey('showcase-$appid'),
          appid: appid,
          country: country,
          described: about,
        ),
    ];
  }

  Widget _banner(Game game) => CssBox(
        'game-banner',
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(S.xl)),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Settles into place, like the camera at the start of a scene.
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 1.06, end: 1),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 900),
              curve: M.emphasized,
              builder: (context, scale, child) =>
                  Transform.scale(scale: scale, child: child),
              child: ArtImage(url: game.art.background, fit: BoxFit.cover),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [.25, 1],
                  colors: [fade(C.scrim, 0), fade(C.scrim, .72)],
                ),
              ),
            ),
          ],
        ),
      );

  Widget _title(Game game) {
    if (game.art.logo != null && game.art.logo!.isNotEmpty && !_logoFailed) {
      return ContainedArt(
        url: game.art.logo,
        maxWidth: 320,
        maxHeight: 108,
        onFailed: () {
          if (mounted) setState(() => _logoFailed = true);
        },
      );
    }
    final onArt = !widget.useGameBackground &&
        (game.art.background?.isNotEmpty ?? false);
    return CssText.raw(
      game.name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: gs(40,
          weight: 600,
          lineHeight: 1.15,
          letterSpacingEm: -0.035,
          color: onArt ? C.artTitle : C.onSurface),
    );
  }

  static const _menuRowHeight = 38.0;

  /// Below its button, or beside it and higher where that would not fit.
  Offset _menuPlace(BuildContext context, Game game) {
    final button = _menuButton.currentContext?.findRenderObject();
    if (button is! RenderBox || !button.hasSize) return const Offset(0, 6);
    final groups =
        _menuGroups(game).where((group) => group.isNotEmpty).toList();
    final rows = groups.fold(0, (all, group) => all + group.length);
    final height = rows * _menuRowHeight + (groups.length - 1) * 13 + 12;
    final below =
        placeInLayer(context, button, Offset(0, button.size.height)).dy;
    final free = MediaQuery.sizeOf(context).height - below - 12;
    if (free >= height + 6) return const Offset(0, 6);
    return Offset(
      button.size.width + 6,
      (free - height).clamp(8 - below, 6).toDouble(),
    );
  }

  Widget _menuRow(String label, String icon, VoidCallback onTap) => Pressable(
        onTap: onTap,
        focusRadius: S.m,
        semanticLabel: label,
        builder: (context, state) => CssBox(
          'game-menu-item',
          height: _menuRowHeight,
          padding: const EdgeInsets.only(left: 12, right: 18),
          decoration: BoxDecoration(
            color: fade(C.onSurface, state.hovered || state.focused ? .08 : 0),
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: Row(
            spacing: 12,
            children: [
              SymbolIcon(icon, size: 20, color: C.onSurfaceVariant),
              CssText(
                label,
                style: gs(14, weight: 600, color: C.onSurface),
              ),
            ],
          ),
        ),
      );

  /// What belongs together stays together.
  List<List<(String, String, VoidCallback)>> _menuGroups(Game game) {
    final steam = game.store == 'Steam' && game.steamId != null;
    return [
      [
        ('Settings', 'settings', _openSettings),
        ('Manage Art', 'image', _openArtEditor),
        if (widget.onJob != null && installedStore(game) != null)
          (
            'Manage',
            'storage',
            () => unawaited(_showMenuDialog(ManageDialog(
                  game: game,
                  onJob: (job) => widget.onJob!(game, job),
                ))),
          ),
      ],
      [
        if (steam) ...[
          for (final computer in _elsewhere)
            (
              'Stream from ${computer.name}',
              'computer',
              () => unawaited(_showMenuDialog(RemotePlayDialog(
                    appid: game.steamId!,
                    title: game.name,
                    start: computer,
                  ))),
            ),
          if (_elsewhere.isEmpty)
            (
              'Remote Play',
              'computer',
              () => unawaited(_showMenuDialog(RemotePlayDialog(
                    appid: game.steamId!,
                    title: game.name,
                  ))),
            ),
          (
            'Controller',
            'sports_esports',
            () => _openPage(
                  'Controller',
                  ControllerDialog(appid: game.steamId!, title: game.name),
                ),
          ),
        ],
        if (_workshop)
          (
            'Workshop',
            'widgets',
            () => _openPage(
                  'Workshop',
                  WorkshopDialog(appid: game.steamId!, title: game.name),
                ),
          ),
        if (_servers && steam && game.installed)
          (
            'Servers',
            'public',
            () => _openPage('Servers', ServersPage(game: game)),
          ),
        if (game.installed)
          (
            'Recordings',
            'movie',
            () => _openPage('Recordings', RecordingsPage(game: game)),
          ),
      ],
      [
        (
          'Collections',
          'add',
          () => unawaited(_showMenuDialog(CollectionsDialog(game: game))),
        ),
        if (game.installed)
          (
            'Shortcut',
            'open_in_new',
            () => unawaited(_showMenuDialog(ShortcutDialog(game: game))),
          ),
        (
          shelves.isHidden(game) ? 'Unhide' : 'Hide',
          shelves.isHidden(game) ? 'visibility' : 'visibility_off',
          _toggleHidden,
        ),
      ],
      [
        if (uninstallMethod(game) case final method?)
          (
            method == UninstallMethod.local
                ? 'Remove from Tintcade'
                : 'Uninstall',
            'delete',
            _uninstall,
          ),
      ],
    ];
  }

  void _openPage(String name, Widget page) {
    _setMenu(false);
    unawaited(openSheet(context, name, (_) => page));
  }

  Widget _buildActions(Game game) {
    final favoriteBg = shelves.isFavorite(game)
        ? C.primary
        : _busy
            ? C.surfaceContainerHighest
            : C.secondaryContainer;
    final favoriteFg = shelves.isFavorite(game)
        ? C.onPrimary
        : _busy
            ? C.onSurfaceVariant
            : C.onSecondaryContainer;

    Widget moreMenu() {
      return CompositedTransformTarget(
        link: _menuLink,
        child: TapRegion(
          groupId: _menuTapGroup,
          child: OverlayPortal(
            controller: _menuPortal,
            overlayChildBuilder: (context) {
              return Align(
                alignment: Alignment.topLeft,
                child: CompositedTransformFollower(
                  link: _menuLink,
                  showWhenUnlinked: false,
                  targetAnchor: Alignment.bottomLeft,
                  offset: _menuPlace(context, game),
                  child: TapRegion(
                    groupId: _menuTapGroup,
                    onTapOutside: (_) => _setMenu(false),
                    child: IntrinsicWidth(
                      child: CssBox('game-menu',
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: C.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(S.l),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final (at, group) in _menuGroups(game).indexed)
                              if (group.isNotEmpty) ...[
                                if (at > 0)
                                  Container(
                                    height: 1,
                                    margin: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 6),
                                    color: fade(C.onSurface, .1),
                                  ),
                                for (final (label, icon, onTap) in group)
                                  _menuRow(label, icon, onTap),
                              ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
            child: CssTip(
              message: 'More options',
              child: Pressable(
                key: _menuButton,
                onTap: () => _setMenu(!_menuOpen),
                focusRadius: S.full,
                semanticLabel: 'More options',
                builder: (context, state) {
                  final hovered = _menuHovered || state.hovered;
                  final pressed = _menuPressed || state.pressed;
                  final bg = pressed
                      ? mix(C.onSecondaryContainer, 0.12, C.secondaryContainer)
                      : hovered
                          ? mix(C.onSecondaryContainer, 0.08,
                              C.secondaryContainer)
                          : C.secondaryContainer;
                  return MouseRegion(
                    onEnter: (_) => setState(() => _menuHovered = true),
                    onExit: (_) => setState(() => _menuHovered = false),
                    child: CssBox('icon-button',
                      duration: const Duration(milliseconds: 160),
                      curve: M.emphasized,
                      width: 42,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(S.full),
                      ),
                      child: SymbolIcon('more_horiz',
                          size: 22, color: C.onSecondaryContainer),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        GameAction(
          game: game,
          onInstall: () => widget.onInstall(game),
          onUpdate: widget.onJob == null || installedStore(game) == null
              ? null
              : () => widget.onJob!(game, InstallJob.update),
        ),
        CssTip(
          message: shelves.isFavorite(game)
              ? 'Remove from favorites'
              : 'Add to favorites',
          child: Pressable(
            onTap: _busy ? null : _toggleFavorite,
            enabled: !_busy,
            focusRadius: S.full,
            semanticLabel: 'Favorite',
            builder: (context, state) {
              final bg = shelves.isFavorite(game)
                  ? favoriteBg
                  : state.pressed
                      ? (shelves.isFavorite(game)
                          ? favoriteBg
                          : mix(C.onSecondaryContainer, 0.12,
                              C.secondaryContainer))
                      : state.hovered && !_busy
                          ? mix(C.onSecondaryContainer, 0.08,
                              C.secondaryContainer)
                          : C.secondaryContainer;
              final inner = CssBox('icon-button',
                duration: const Duration(milliseconds: 160),
                curve: M.emphasized,
                width: 42,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: shelves.isFavorite(game) ? C.primary : bg,
                  borderRadius: BorderRadius.circular(S.full),
                ),
                child: SymbolIcon(
                  'favorite',
                  size: 22,
                  color: shelves.isFavorite(game) ? favoriteFg : C.onSecondaryContainer,
                ),
              );
              return inner;
            },
          ),
        ),
        if (game.installed)
          CssTip(
            message: 'Open folder',
            child: Pressable(
              onTap: () => unawaited(openGameFolder(game)),
              focusRadius: S.full,
              semanticLabel: 'Open folder',
              builder: (context, state) {
                final bg = state.pressed
                    ? mix(C.onSecondaryContainer, 0.12, C.secondaryContainer)
                    : state.hovered
                        ? mix(C.onSecondaryContainer, 0.08, C.secondaryContainer)
                        : C.secondaryContainer;
                return CssBox('icon-button',
                  duration: const Duration(milliseconds: 160),
                  curve: M.emphasized,
                  width: 42,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(S.full),
                  ),
                  child: SymbolIcon('folder_open',
                      size: 22, color: C.onSecondaryContainer),
                );
              },
            ),
          ),
        moreMenu(),
        if (widget.showProton && game.steamId != null)
          ProtonChip(appid: game.steamId!),
        if (game.steamId case final appid?) SteamDbChip(appid: appid),
      ],
    );
  }

  Widget _stat(String label, String value, String icon) => CssBox(
        'stat-card',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            SymbolIcon(icon, size: 24, color: C.onSurfaceVariant),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                CssText(label, style: gs(12, color: C.onSurfaceVariant)),
                CssText(
                  value,
                  style: gs(15, weight: 700, color: C.onSurface),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _aboutCard(Game game) {
    return CssBox('about-card',
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CssText(
            'About',
            style: gs(22, weight: 500, lineHeight: 1.3, color: C.onSurface),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: LinkText.raw(
              game.description,
              style: gs(16, color: C.onSurfaceVariant),
            ),
          ),
          if (game.genres.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final genre in game.genres)
                    CssBox('genre',
                      constraints: const BoxConstraints(minHeight: 24),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: C.secondaryContainer,
                        borderRadius: BorderRadius.circular(S.full),
                      ),
                      child: Align(
                        widthFactor: 1,
                        child: CssText(
                          genre,
                          style: gs(11,
                              weight: 500,
                              lineHeight: 16 / 11,
                              color: C.onSecondaryContainer),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _achievementsCard(Game game) {
    final summary = priorityAchievementSet(game);
    if (summary == null) return const SizedBox.shrink();
    final unlocked = summary.unlockedCount;
    final total = summary.totalCount;
    final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final duration = Duration(milliseconds: reduced ? 0 : 140);
    final curve = M.achievementsCard;

    return Pressable(
      key: _achievementsKey,
      onTap: _achievementsOpening ? null : _openAchievements,
      focusRadius: S.xl,
      semanticLabel: 'Open achievements',
      builder: (context, state) {
        return CssBox('achievements-card',
          duration: Duration(milliseconds: reduced ? 0 : 160),
          curve: curve,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          decoration: BoxDecoration(
            color: state.hovered
                ? mix(C.onSurface, 0.06, C.surfaceContainerHigh)
                : C.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(S.xl),
          ),
          child: AnimatedOpacity(
            opacity: _achievementsOpening ? 0 : 1,
            duration: duration,
            curve: curve,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CssText(
                  'Achievements',
                  style: gs(22,
                      weight: 500, lineHeight: 1.3, color: C.onSurface),
                ),
                if (unlocked != null && total != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 2, bottom: 10),
                    child: CssText(
                      '$unlocked / $total',
                      style: gs(28,
                          weight: 600, lineHeight: 1.2, color: C.onSurface),
                    ),
                  ),
                  AchievementProgress(value: unlocked, max: total),
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: CssText(
                      '${(100 * unlocked / (total == 0 ? 1 : total)).round()}% complete',
                      style: gs(16, color: C.onSurfaceVariant),
                    ),
                  ),
                ] else if (total != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: CssText(
                      '$total achievements',
                      style: gs(16, color: C.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The cover of the page, which can be changed where it is.
class _EditableCover extends StatefulWidget {
  const _EditableCover({
    required this.onEdit,
    required this.onMenu,
    required this.child,
  });

  final VoidCallback onEdit;
  final ValueChanged<Offset> onMenu;
  final Widget child;

  @override
  State<_EditableCover> createState() => _EditableCoverState();
}

class _EditableCoverState extends State<_EditableCover> {
  bool _pointed = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _pointed = true),
        onExit: (_) => setState(() => _pointed = false),
        child: GestureDetector(
          onSecondaryTapUp: (tap) => widget.onMenu(tap.globalPosition),
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.child,
              Positioned(
                right: 12,
                bottom: 12,
                child: Springy(
                  scale: _pointed ? 1 : 0,
                  child: CssTip(
                    message: 'Change art',
                    child: Pressable(
                      onTap: widget.onEdit,
                      semanticLabel: 'Change art',
                      builder: (context, state) => CssBox(
                        'cover-edit',
                        width: 42,
                        height: 42,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: state.hovered
                              ? C.primary
                              : C.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(S.full),
                        ),
                        child: SymbolIcon(
                          'edit',
                          size: 20,
                          color: state.hovered ? C.onPrimary : C.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}
