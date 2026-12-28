import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../config.dart';
import '../game_library.dart';
import '../logo.dart';
import '../notifications.dart';
import '../pages.dart';
import '../profile_sidebar.dart';
import '../tokens.dart';
import '../widgets.dart';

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
  });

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

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with SingleTickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
  );
  final FocusNode _profileButtonFocus = FocusNode();
  final ValueNotifier<String> _libraryFilter = ValueNotifier('All');
  bool _profileOpen = false;

  @override
  void initState() {
    super.initState();
    _enter.forward();
  }

  @override
  void dispose() {
    _enter.dispose();
    _profileButtonFocus.dispose();
    _libraryFilter.dispose();
    super.dispose();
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

  void _openFavorites() {
    _libraryFilter.value = 'Favorites';
    _closeProfile();
    widget.onNavigate('Library');
  }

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
    final backdrop = widget.loaded && activeLabel == 'Library' && mode != 'Card'
        ? selected?.art.background
        : null;

    final pageCurve = CurvedAnimation(
      parent: _enter,
      curve: const Interval(0.2, 0.95, curve: M.emphasized),
    );
    final dockCurve = CurvedAnimation(
      parent: _enter,
      curve: const Interval(0.25, 1.0, curve: M.emphasized),
    );

    return Stack(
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
                      showBell: widget.config.soundNotifications,
                      games: widget.games,
                      onOpenGame: widget.onOpenGame,
                      onProfile: _openProfile,
                      profileFocus: _profileButtonFocus,
                    ),
                  ),
                ),
                Expanded(
                  child: AnimatedBuilder(
                    animation: _enter,
                    builder: (context, child) {
                      final t = pageCurve.value;
                      return Opacity(
                        opacity: t,
                        child: Transform.translate(
                          offset: Offset(0, 8 * (1 - t)),
                          child: child,
                        ),
                      );
                    },
                    child: PagesSection(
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
                    ),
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
                    final t = dockCurve.value;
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
                  ),
                ),
              ),
            ),
          ),
        ),
        ProfileSidebar(
          open: _profileOpen,
          onClose: _closeProfile,
          config: widget.config,
          games: widget.games,
          onChange: widget.onChange,
          onReloadLibrary: widget.onReloadLibrary,
          onFavorites: _openFavorites,
          onSettings: _openSettings,
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.showBell,
    required this.games,
    required this.onOpenGame,
    required this.onProfile,
    required this.profileFocus,
  });

  final bool showBell;
  final List<Game> games;
  final void Function(int id, String trigger) onOpenGame;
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
                Text(
                  'Tintcade',
                  style: gs(18,
                      weight: 700, lineHeight: 28 / 18, color: C.onSurface),
                ),
              ],
            ),
          ),
        ),
        SizedBox(
          width: 540,
          child: _SearchBox(games: games, onOpenGame: onOpenGame),
        ),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showBell) ...const [
                  NotificationBell(),
                  SizedBox(width: 12),
                ],
                Pressable(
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
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: M.emphasized,
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: bg,
                        shape: BoxShape.circle,
                      ),
                      child: const SymbolIcon('person',
                          size: 22, color: C.onPrimaryContainer),
                    );
                  },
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
  const _SearchBox({required this.games, required this.onOpenGame});

  final List<Game> games;
  final void Function(int id, String trigger) onOpenGame;

  @override
  State<_SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<_SearchBox> {
  final FocusNode _focus = FocusNode();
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
    _focus.dispose();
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
    Widget box = AnimatedContainer(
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
          const SymbolIcon('search', size: 22, color: C.onSurfaceVariant),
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
                decoration: InputDecoration.collapsed(
                  hintText: 'Search games',
                  hintStyle: gs(15, color: C.onSurfaceVariant),
                ),
              ),
            ),
          ),
          if (_controller.text.isNotEmpty)
            Pressable(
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
        ],
      ),
    );
    box = CustomPaint(
      foregroundPainter: _focused
          ? const _RingPainter(width: 3, offset: 2, radius: S.full)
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
      child: Container(
        width: 540,
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.l),
        ),
        child: results.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Text(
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

  Widget _icon() {
    final icon = game.art.icon;
    if (icon != null && icon.isNotEmpty) {
      return Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: C.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(S.s),
        ),
        child: ArtImage(url: icon, fit: BoxFit.contain),
      );
    }
    return Cover(game: game, radius: S.s, labelSize: 16);
  }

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
        return AnimatedContainer(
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
              SizedBox(width: 36, height: 36, child: _icon()),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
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
  const _Dock({required this.activeIndex, required this.onSelect});

  final int activeIndex;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: L.dockWidth,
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
            tween: Tween(end: 6.0 + 56.0 * activeIndex),
            duration: M.pageSwipe,
            curve: M.emphasized,
            builder: (context, left, _) => Positioned(
              left: left,
              top: 0,
              width: L.dockItem,
              height: L.dockItem,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: C.primary,
                  borderRadius: BorderRadius.circular(L.dockItemRadius),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < pageLabels.length; i++)
                SizedBox(
                  width: 56,
                  height: L.dockItem,
                  child: Center(
                    child: _DockItem(
                      label: pageLabels[i],
                      icon: pageIcons[i],
                      active: i == activeIndex,
                      onTap: () => onSelect(pageLabels[i]),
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
  });

  final String label;
  final String icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 500),
      child: Pressable(
        onTap: onTap,
        focusRadius: L.dockItemRadius,
        semanticLabel: label,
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
          return AnimatedContainer(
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
              child: SymbolIcon(icon, size: 24),
            ),
          );
        },
      ),
    );
  }
}

