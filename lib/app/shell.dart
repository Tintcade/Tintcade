import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../game_library.dart';
import '../logo.dart';
import '../notifications.dart';
import '../pages.dart';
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
    required this.steamError,
    required this.libraryVersion,
    required this.onReloadLibrary,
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
  final String steamError;
  final int libraryVersion;
  final VoidCallback onReloadLibrary;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with SingleTickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 400),
  );

  @override
  void initState() {
    super.initState();
    _enter.forward();
  }

  @override
  void dispose() {
    _enter.dispose();
    super.dispose();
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
        Column(
          children: [
            const SizedBox(height: 32),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: L.margin),
              child: SizedBox(
                height: 56,
                child: _Header(showBell: widget.config.soundNotifications),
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
                  steamError: widget.steamError,
                  libraryVersion: widget.libraryVersion,
                  onReloadLibrary: widget.onReloadLibrary,
                ),
              ),
            ),
          ],
        ),
        Align(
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
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.showBell});

  final bool showBell;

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
        const SizedBox(width: 540, child: _SearchBox()),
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
                Semantics(
                  label: 'Profile',
                  image: true,
                  child: Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: C.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: const SymbolIcon('person',
                        size: 22, color: C.onPrimaryContainer),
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
  const _SearchBox();

  @override
  State<_SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<_SearchBox> {
  final FocusNode _focus = FocusNode();
  bool _hovered = false;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_focused != _focus.hasFocus) {
        setState(() => _focused = _focus.hasFocus);
      }
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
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
                focusNode: _focus,
                style: gs(15, color: C.onSurface),
                cursorColor: C.primary,
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration.collapsed(
                  hintText: 'Search games',
                  hintStyle: gs(15, color: C.onSurfaceVariant),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (_focused) {
      box = CustomPaint(
        foregroundPainter: _RingPainter(width: 3, offset: 2, radius: S.full),
        child: box,
      );
    }
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _focus.requestFocus(),
        child: box,
      ),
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

