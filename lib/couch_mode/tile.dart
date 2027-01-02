import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../easings.dart';
import '../game_library.dart';
import '../shelves.dart';
import '../steam_deck.dart';
import '../tokens.dart';
import '../widgets.dart';

/// Brings what got the focus to the middle of everything it can be scrolled in.
void bringIntoView(BuildContext context, {double alignment = .5}) {
  if (Scrollable.maybeOf(context) == null) return;
  unawaited(Scrollable.ensureVisible(
    context,
    alignment: alignment,
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260),
    curve: easeOutCubic,
  ));
}

/// Tells when something inside gets the focus.
class OnFocus extends StatelessWidget {
  const OnFocus({super.key, required this.onFocus, required this.child});

  final void Function(BuildContext context) onFocus;
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onFocusChange: (focused) {
          if (focused && context.mounted) onFocus(context);
        },
        child: child,
      );
}

/// A cover that grows while it has the focus.
class BigTile extends StatelessWidget {
  const BigTile({
    super.key,
    required this.game,
    required this.onOpen,
    required this.onFocus,
    this.focusNode,
  });

  final Game game;
  final VoidCallback onOpen;
  final VoidCallback onFocus;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => OnFocus(
        onFocus: (context) {
          bringIntoView(context);
          onFocus();
        },
        child: Pressable(
          onTap: onOpen,
          focusNode: focusNode,
          focusRadius: S.m,
          focusOutlineWidth: 4,
          focusOutlineOffset: 3,
          semanticLabel: game.name,
          builder: (context, state) => Springy(
            scale: state.focused ? 1.04 : 1,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Cover(game: game, radius: S.m, labelSize: 40),
                if (onSteamDeck) _DeckBadge(game),
                if (!game.installed)
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: fade(C.scrim, .7),
                        shape: BoxShape.circle,
                      ),
                      child: const SymbolIcon('download',
                          size: 17, color: Colors.white),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}

class _DeckBadge extends StatelessWidget {
  const _DeckBadge(this.game);
  final Game game;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: shelves,
        builder: (context, _) {
          final sign = switch (shelves.facts[game.steamId]?.deck) {
            3 => (Icons.verified_rounded, const Color(0xff7bd88f), 'Verified'),
            2 => (Icons.info_rounded, const Color(0xffffd166), 'Playable'),
            1 => (Icons.block_rounded, C.error, 'Unsupported'),
            _ => null,
          };
          if (sign == null) return const SizedBox.shrink();
          final (icon, color, label) = sign;
          return Align(
            alignment: Alignment.bottomLeft,
            child: Container(
              width: 28,
              height: 28,
              margin: const EdgeInsets.all(8),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: fade(C.scrim, .7),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 19, color: color, semanticLabel: label),
            ),
          );
        },
      );
}

/// The large picture behind everything, dark where text is.
class BigBackdrop extends StatefulWidget {
  const BigBackdrop({super.key, required this.game, this.clear = false});

  final Game? game;

  /// Whether the art itself is what to look at.
  final bool clear;

  @override
  State<BigBackdrop> createState() => _BigBackdropState();
}

class _BigBackdropState extends State<BigBackdrop> {
  late String _wanted = _pictureOf(widget.game);
  late String _shown = _wanted;
  Timer? _late;

  static String _pictureOf(Game? game) =>
      game?.art.background ?? game?.art.wide ?? '';

  @override
  void didUpdateWidget(covariant BigBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _pictureOf(widget.game);
    if (next == _wanted) return;
    _wanted = next;
    _late?.cancel();
    if (next.isEmpty || next == _shown) {
      _shown = next;
      return;
    }
    void show() {
      if (!mounted || _wanted != next) return;
      _late?.cancel();
      setState(() => _shown = next);
    }

    _late = Timer(const Duration(milliseconds: 900), show);
    final size =
        MediaQuery.sizeOf(context) * MediaQuery.devicePixelRatioOf(context);
    unawaited(precacheImage(
      ArtPicture(next, width: size.width, height: size.height, grow: true),
      context,
      onError: (_, _) {},
    ).then((_) => show()));
  }

  @override
  void dispose() {
    _late?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 320),
            switchOutCurve: const Threshold(0),
            child: SizedBox.expand(
              key: ValueKey(_shown),
              child: _shown.isEmpty
                  ? ColoredBox(color: C.surface)
                  : ArtImage(
                      url: _shown,
                      alignment: Alignment.topCenter,
                      scaled: false,
                    ),
            ),
          ),
          RepaintBoundary(
            child: CustomPaint(
              isComplex: true,
              painter: _ShadePainter([
                LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0, .3, 1],
                  colors: [
                    fade(C.surface, .55),
                    fade(C.surface, widget.clear ? 0 : .35),
                    fade(C.surface, widget.clear ? .7 : .8),
                  ],
                ),
                LinearGradient(
                  stops: const [0, .65],
                  colors: [fade(C.surface, .85), fade(C.surface, 0)],
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShadePainter extends CustomPainter {
  const _ShadePainter(this.shades);

  final List<Gradient> shades;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    for (final shade in shades) {
      canvas.drawRect(all, Paint()..shader = shade.createShader(all));
    }
  }

  @override
  bool shouldRepaint(_ShadePainter oldDelegate) =>
      !listEquals(oldDelegate.shades, shades);
}

/// How long and when a game was played.
String playedLine(Game game) => [
      if (game.playtime case final time? when time.isNotEmpty) time,
      if (game.lastPlayed case final last? when last.isNotEmpty)
        'Last played $last',
      if (!game.installed) 'Not installed',
      if (game.installed && game.outdated) 'Update available',
    ].join('  ·  ');
