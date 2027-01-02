import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_library.dart';
import '../shelves.dart';
import '../steam_deck.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'tile.dart';

/// The games of a shelf: everything, one of these, or a collection's name
/// behind [collectionShelf].
const installedShelf = 'Installed';
const favoriteShelf = 'Favorites';
const collectionShelf = 'collection:';
const deckShelf = 'Great on Deck';
const cardShelf = 'card:';

bool runsWell(Game game) => shelves.facts[game.steamId]?.deck == 3;

List<String> get libraryShelves => [
      '',
      installedShelf,
      favoriteShelf,
      if (onSteamDeck) deckShelf,
      for (final card in device.value.cards) '$cardShelf$card',
      for (final name in shelves.names) '$collectionShelf$name',
    ];

String shelfTitle(String shelf) => shelf.isEmpty
    ? 'All games'
    : shelf.startsWith(cardShelf)
        ? 'SD card'
        : shelf.startsWith(collectionShelf)
            ? shelf.substring(collectionShelf.length)
            : shelf;

List<Game> gamesOn(String shelf, List<Game> games) => switch (shelf) {
      '' => games,
      installedShelf => [
          for (final game in games)
            if (game.installed) game,
        ],
      favoriteShelf => [
          for (final game in games)
            if (shelves.isFavorite(game)) game,
        ],
      deckShelf => [
          for (final game in games)
            if (runsWell(game)) game,
        ],
      _ when shelf.startsWith(cardShelf) => [
          for (final game in games)
            if (game.installPath?.startsWith(
                  '${shelf.substring(cardShelf.length)}/',
                ) ??
                false)
              game,
        ],
      _ => [
          for (final game in games)
            if (shelves.contains(
              shelf.substring(collectionShelf.length),
              game,
            ))
              game,
        ],
    };

/// The game that has the focus, and rows of covers below it.
class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.games,
    required this.shown,
    required this.onOpen,
    required this.onFocus,
    required this.onShelf,
    required this.first,
    this.bigArt = false,
  });

  final List<Game> games;
  final Game? shown;
  final ValueChanged<Game> onOpen;
  final ValueChanged<Game> onFocus;
  final ValueChanged<String> onShelf;
  final FocusNode first;

  /// Leaves the screen to the art behind it, and one row of games.
  final bool bigArt;

  /// More are in the library.
  static const _most = 24;
  static const _rowHeight = 296.0;

  @override
  Widget build(BuildContext context) {
    final recent = recentGames(games, 12);
    final rows = [
      if (recent.isNotEmpty) ('Continue playing', null, recent),
      for (final shelf in [
        favoriteShelf,
        installedShelf,
        if (onSteamDeck) deckShelf,
        for (final name in shelves.names) '$collectionShelf$name',
        '',
      ])
        if (gamesOn(shelf, games) case final on when on.isNotEmpty)
          (shelfTitle(shelf), shelf, on),
    ];
    if (rows.isEmpty) {
      return Center(
        child: CssText(
          'Your library is empty. Add games on the desktop.',
          style: gs(20, color: C.onSurfaceVariant),
        ),
      );
    }
    final hero = shown ?? recent.firstOrNull ?? games.first;
    return LayoutBuilder(
      builder: (context, box) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          // Enough stays for a row to be in the middle of what is left.
          height: bigArt ? max(150, box.maxHeight - _rowHeight - 48) : 150,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 56),
            child: Arrive(
              on: hero.id,
              atFirst: false,
              from: const Offset(0, 6),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CssText.raw(
                    hero.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(44,
                        weight: 700,
                        lineHeight: 1.15,
                        letterSpacingEm: -.02,
                        color: C.onSurface),
                  ),
                  const SizedBox(height: 6),
                  CssText(
                    playedLine(hero),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(17, lineHeight: 1.4, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemExtent: _rowHeight,
            // The next row has to be there to be gone to.
            scrollCacheExtent: const ScrollCacheExtent.pixels(_rowHeight),
            itemBuilder: (context, row) {
              final (title, shelf, games) = rows[row];
              final more = shelf != null && games.length > _most;
              return CssBox(
                'big-row',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(56, 8, 56, 0),
                      child: CssText(
                        title,
                        style: gs(19,
                            weight: 600, lineHeight: 26 / 19,
                            color: C.onSurface),
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 56,
                          vertical: 14,
                        ),
                        itemCount: (more ? _most : games.length) + (more ? 1 : 0),
                        separatorBuilder: (_, _) => const SizedBox(width: 18),
                        itemBuilder: (context, index) => AspectRatio(
                          aspectRatio: 2 / 3,
                          child: index == _most
                              ? _More(
                                  count: games.length - _most,
                                  onTap: () => onShelf(shelf!),
                                )
                              : BigTile(
                                  game: games[index],
                                  focusNode:
                                      row == 0 && index == 0 ? first : null,
                                  onOpen: () => onOpen(games[index]),
                                  onFocus: () => onFocus(games[index]),
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
      ),
    );
  }
}

class _More extends StatelessWidget {
  const _More({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OnFocus(
        onFocus: bringIntoView,
        child: Pressable(
          onTap: onTap,
          focusRadius: S.m,
          focusOutlineWidth: 4,
          focusOutlineOffset: 3,
          semanticLabel: '$count more',
          builder: (context, state) => CssBox(
            'big-more',
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: C.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(S.m),
            ),
            child: CssText(
              '$count more',
              style: gs(18, weight: 600, color: C.onSurface),
            ),
          ),
        ),
      );
}
