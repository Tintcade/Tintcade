import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../easings.dart';
import '../game_library.dart';
import '../shelves.dart';
import '../tokens.dart';
import '../widgets.dart';

/// A game in the library. What can be done with it shows up below the mouse.
class LibraryTile extends StatefulWidget {
  const LibraryTile({
    super.key,
    required this.game,
    required this.about,
    required this.labelSize,
    required this.showProton,
    required this.showStores,
    required this.onTap,
    this.onPlay,
    this.onMenu,
    this.selected = false,
  });

  /// Whether it is one of those the user is about to do something with.
  final bool selected;

  /// How much higher than its cover it is.
  static const extra = 52.0;

  final Game game;

  /// A few words below its name.
  final String about;
  final double labelSize;
  final bool showProton;

  /// Whether to say which store it is from.
  final bool showStores;
  final VoidCallback onTap;

  /// Plays or installs it.
  final ValueChanged<Game>? onPlay;
  final void Function(Game game, Offset at)? onMenu;

  @override
  State<LibraryTile> createState() => _LibraryTileState();
}

class _LibraryTileState extends State<LibraryTile> {
  /// Most are never pointed at, and need no more than their cover.
  bool _pointed = false;

  Widget _badge(List<Widget> children) => CssBox(
        'store-badge',
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.m),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: children,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final still = MediaQuery.disableAnimationsOf(context);
    final owner = game.steamOwner;
    return GestureDetector(
      onSecondaryTapUp: (tap) =>
          widget.onMenu?.call(game, tap.globalPosition),
      // The middle button plays it at once.
      onTertiaryTapUp: (_) => widget.onPlay?.call(game),
      child: Pressable(
        onTap: widget.onTap,
        focusRadius: S.l,
        builder: (context, state) {
          final pointed = state.hovered || state.focused;
          _pointed |= pointed;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 3 / 4,
                child: AnimatedSlide(
                  offset: Offset(0, pointed && !state.pressed ? -0.018 : 0),
                  duration: still
                      ? Duration.zero
                      : const Duration(milliseconds: 320),
                  curve: easeOutBack,
                  child: AnimatedContainer(
                    duration: still
                        ? Duration.zero
                        : const Duration(milliseconds: 320),
                    curve: easeOutCubic,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(S.l),
                      boxShadow: [
                        if (pointed)
                          BoxShadow(
                            color: fade(C.scrim, 0.45),
                            blurRadius: 22,
                            offset: const Offset(0, 10),
                          ),
                      ],
                    ),
                    child: CoverSpot(
                      game: game,
                      place: CoverPlace.library,
                      radius: S.l,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Cover(
                            game: game,
                            radius: S.l,
                            labelSize: widget.labelSize,
                            hovered: pointed,
                            pressed: state.pressed,
                          ),
                          if (_pointed) _play(pointed, still),
                          if (widget.showStores && game.store != 'Local' ||
                              owner != null)
                            Positioned(
                              top: 6,
                              right: 6,
                              child: _badge([
                                for (final store in game.stores)
                                  StoreIcon(store, size: 20),
                                if (owner != null)
                                  ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 88),
                                    child: CssText.raw(
                                      owner.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: gs(12,
                                          weight: 500, color: C.onSurface),
                                    ),
                                  ),
                              ]),
                            ),
                          if (shelves.isFavorite(game) && !widget.selected)
                            Positioned(
                              top: 6,
                              left: 6,
                              child: _badge([
                                SymbolIcon('favorite',
                                    size: 16, color: C.primary),
                              ]),
                            ),
                          if (widget.selected) ...[
                            Positioned.fill(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: fade(C.primary, .22),
                                  borderRadius: BorderRadius.circular(S.l),
                                  border:
                                      Border.all(color: C.primary, width: 3),
                                ),
                              ),
                            ),
                            Positioned(
                              top: 8,
                              left: 8,
                              child: SymbolIcon('check_circle',
                                  size: 26, color: C.primary),
                            ),
                          ],
                          if (widget.showProton && game.steamId != null)
                            Positioned(
                              left: 6,
                              bottom: 6,
                              child: ProtonBadge(appid: game.steamId!),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              CssText.raw(
                game.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gs(14,
                    weight: 500, lineHeight: 20 / 14, color: C.onSurface),
              ),
              const SizedBox(height: 1),
              CssText(
                widget.about,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gs(
                  12,
                  lineHeight: 16 / 12,
                  color: game.installed && game.outdated
                      ? C.primary
                      : C.onSurfaceVariant,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _play(bool shown, bool still) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: shown ? 1 : 0),
        duration: still ? Duration.zero : const Duration(milliseconds: 300),
        curve: easeOutCubic,
        builder: (context, value, _) => IgnorePointer(
          ignoring: !shown,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(S.l),
              gradient: LinearGradient(
                begin: Alignment.center,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.black.withValues(alpha: .6 * value),
                ],
              ),
            ),
            child: widget.onPlay == null || value == 0
                ? null
                : Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Transform.scale(
                        scale: easeOutBack.transform(value),
                        child: Pressable(
                          onTap: () => widget.onPlay!(widget.game),
                          focusable: false,
                          semanticLabel: widget.game.installed
                              ? 'Play ${widget.game.name}'
                              : 'Install ${widget.game.name}',
                          builder: (context, state) => Springy(
                            scale: state.pressed
                                ? 0.9
                                : state.hovered
                                    ? 1.12
                                    : 1,
                            child: CssBox(
                              'tile-play',
                              width: 40,
                              height: 40,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: C.primary,
                                borderRadius: BorderRadius.circular(S.full),
                              ),
                              child: SymbolIcon(
                                widget.game.installed
                                    ? 'play_arrow'
                                    : 'download',
                                size: 24,
                                color: C.onPrimary,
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
