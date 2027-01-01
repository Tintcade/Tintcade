import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../easings.dart';
import '../game_library.dart';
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

/// The large picture behind everything, dark where text is.
class BigBackdrop extends StatelessWidget {
  const BigBackdrop({super.key, required this.game, this.clear = false});

  final Game? game;

  /// Whether the art itself is what to look at.
  final bool clear;

  @override
  Widget build(BuildContext context) {
    final game = this.game;
    final url = game?.art.background ?? game?.art.wide;
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 320),
            child: url == null || url.isEmpty
                ? const SizedBox.expand()
                : SizedBox.expand(
                    key: ValueKey(url),
                    child: ArtImage(
                      url: url,
                      alignment: Alignment.topCenter,
                      scaled: false,
                    ),
                  ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: clear ? const [0, .3, 1] : const [0, .35, .8],
                colors: [
                  fade(C.surface, .55),
                  fade(C.surface, clear ? 0 : .35),
                  C.surface,
                ],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                stops: const [0, .65],
                colors: [fade(C.surface, .85), fade(C.surface, 0)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How long and when a game was played.
String playedLine(Game game) => [
      if (game.playtime case final time? when time.isNotEmpty) time,
      if (game.lastPlayed case final last? when last.isNotEmpty)
        'Last played $last',
      if (!game.installed) 'Not installed',
      if (game.installed && game.outdated) 'Update available',
    ].join('  ·  ');
