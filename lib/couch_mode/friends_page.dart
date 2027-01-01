import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../friends.dart';
import '../game_library.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'tile.dart';

/// Which friends are there. One who plays a game of the user leads to it.
class FriendsPage extends StatelessWidget {
  const FriendsPage({
    super.key,
    required this.model,
    required this.games,
    required this.onOpen,
    required this.first,
  });

  final FriendsModel model;
  final List<Game> games;
  final ValueChanged<Game> onOpen;
  final FocusNode first;

  static int _rank(SteamPerson person) => person.playing
      ? 0
      : person.state == 0 || person.state == 7
          ? 2
          : 1;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: model,
        builder: (context, _) {
          final friends = [...?model.people?.friends]..sort((a, b) {
              final order = _rank(a).compareTo(_rank(b));
              return order != 0
                  ? order
                  : a.name.toLowerCase().compareTo(b.name.toLowerCase());
            });
          if (friends.isEmpty) {
            return Center(
              child: CssText(
                model.people == null
                    ? 'Your friends show up here while Steam is open.'
                    : 'Nobody is on your friends list yet.',
                style: gs(20, color: C.onSurfaceVariant),
              ),
            );
          }
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(56, 12, 56, 24),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 400,
              mainAxisExtent: 84,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
            ),
            itemCount: friends.length,
            itemBuilder: (context, index) {
              final friend = friends[index];
              final app = friend.playing ? friend.app : null;
              final game = app == null || app == 0
                  ? null
                  : games.where((game) => game.steamId == app).firstOrNull;
              final there = _rank(friend) < 2;
              return OnFocus(
                key: ValueKey(friend.id),
                onFocus: bringIntoView,
                child: Pressable(
                  onTap: () {
                    if (game != null) onOpen(game);
                  },
                  focusNode: index == 0 ? first : null,
                  focusRadius: S.m,
                  semanticLabel: friend.name,
                  builder: (context, state) => CssBox(
                    'big-friend',
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: C.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(S.m),
                    ),
                    child: Opacity(
                      opacity: there ? 1 : .55,
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(S.s),
                            child: Container(
                              width: 54,
                              height: 54,
                              alignment: Alignment.center,
                              color: C.surfaceContainerHighest,
                              child: model.avatar(friend.id).isEmpty
                                  ? SymbolIcon('person',
                                      size: 28, color: C.onSurfaceVariant)
                                  : ArtImage(url: model.avatar(friend.id)),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                CssText.raw(
                                  friend.nickname.isEmpty
                                      ? friend.name
                                      : friend.nickname,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: gs(18,
                                      weight: 600,
                                      lineHeight: 1.3,
                                      color: C.onSurface),
                                ),
                                CssText(
                                  model.status(friend),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: gs(15,
                                      lineHeight: 1.3,
                                      color: friend.playing
                                          ? C.primary
                                          : C.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
}
