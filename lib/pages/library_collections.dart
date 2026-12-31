import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../easings.dart';
import '../game_library.dart';
import '../shelves.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'library_sidebar.dart';

/// What follows the mouse while games are dragged to a collection.
class DraggedGames extends StatelessWidget {
  const DraggedGames(this.games, {super.key});

  final List<Game> games;

  @override
  Widget build(BuildContext context) => Transform.translate(
        offset: const Offset(12, 8),
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 54,
                height: 72,
                child: Cover(game: games.first, radius: S.s, labelSize: 11),
              ),
              const SizedBox(width: 8),
              Container(
                constraints: const BoxConstraints(maxWidth: 220),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: C.primary,
                  borderRadius: BorderRadius.circular(S.full),
                ),
                child: CssText(
                  games.length == 1
                      ? games.first.name
                      : '${games.length} games',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(13, weight: 600, color: C.onPrimary),
                ),
              ),
            ],
          ),
        ),
      );
}

/// A collection among all of them, with some of its covers.
class CollectionCard extends StatelessWidget {
  const CollectionCard({
    super.key,
    required this.category,
    required this.onTap,
    this.onMenu,
  });

  static const height = 196.0;

  final LibraryCategory category;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onMenu;

  @override
  Widget build(BuildContext context) {
    final games = category.games;
    return GestureDetector(
      onSecondaryTapUp: (tap) => onMenu?.call(tap.globalPosition),
      child: Pressable(
        onTap: onTap,
        focusRadius: S.xl,
        semanticLabel: '${category.label}, ${games.length}, collection',
        builder: (context, state) => CssBox(
          'collection-card',
          duration: const Duration(milliseconds: 200),
          curve: M.emphasized,
          height: height,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: state.hovered ? C.surfaceContainerHigh : C.surfaceContainer,
            borderRadius: BorderRadius.circular(S.xl),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: games.isEmpty
                    ? Center(
                        child: SymbolIcon(
                          category.icon,
                          size: 36,
                          color: C.outline,
                        ),
                      )
                    : Row(
                        spacing: 8,
                        children: [
                          for (var i = 0; i < 3; i++)
                            Expanded(
                              child: i >= games.length
                                  ? const SizedBox.shrink()
                                  : AnimatedSlide(
                                      offset:
                                          Offset(0, state.hovered ? -.03 : 0),
                                      duration: MediaQuery
                                              .disableAnimationsOf(context)
                                          ? Duration.zero
                                          : Duration(
                                              milliseconds: 260 + 70 * i,
                                            ),
                                      curve: easeOutBack,
                                      child: SizedBox.expand(
                                        child: Cover(
                                          game: games[i],
                                          radius: S.m,
                                          labelSize: 14,
                                        ),
                                      ),
                                    ),
                            ),
                        ],
                      ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: CssText(
                      category.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(15, weight: 600, color: C.onSurface),
                    ),
                  ),
                  if (shelves.isFilled(category.label)) ...[
                    const SizedBox(width: 8),
                    SymbolIcon('bolt', size: 17, color: C.primary),
                  ],
                  const SizedBox(width: 8),
                  CssText(
                    '${games.length}',
                    style: gs(13, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
