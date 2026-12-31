import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_library.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'big_picture.dart' show PadHandler;
import 'pad.dart';
import 'tile.dart';

/// Letters to choose from beside what they find. A real keyboard works too.
class SearchPage extends StatelessWidget {
  const SearchPage({
    super.key,
    required this.games,
    required this.query,
    required this.onType,
    required this.onClear,
    required this.onOpen,
    required this.onFocus,
    required this.first,
    required this.onHandler,
  });

  final List<Game> games;
  final String query;

  /// Null takes the last letter away.
  final ValueChanged<String?> onType;
  final VoidCallback onClear;
  final ValueChanged<Game> onOpen;
  final ValueChanged<Game> onFocus;
  final FocusNode first;
  final ValueChanged<PadHandler> onHandler;

  static const _letters = 'abcdefghijklmnopqrstuvwxyz0123456789';
  static const _most = 40;

  /// Those that begin with it come first.
  static List<Game> find(List<Game> games, String query) {
    final wanted = query.trim().toLowerCase();
    if (wanted.isEmpty) return const [];
    final begin = <Game>[], inside = <Game>[];
    for (final game in games) {
      final at = game.name.toLowerCase().indexOf(wanted);
      if (at >= 0) (at == 0 ? begin : inside).add(game);
    }
    return [...begin, ...inside].take(_most).toList();
  }

  bool _onPad(PadKey key) {
    if (key == PadKey.west) {
      onType(null);
    } else if (key == PadKey.north) {
      onType(' ');
    } else {
      return false;
    }
    return true;
  }

  Widget _key(String label, VoidCallback onTap,
          {FocusNode? node, String? icon, String? says}) =>
      Pressable(
        onTap: onTap,
        focusNode: node,
        focusRadius: S.s,
        semanticLabel: says ?? label,
        builder: (context, state) => CssBox(
          'big-key',
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: state.pressed || state.focused
                ? C.secondaryContainer
                : C.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(S.s),
          ),
          child: icon != null
              ? SymbolIcon(icon, size: 22, color: C.onSurface)
              : CssText(
                  label,
                  style: gs(20,
                      weight: 600, lineHeight: 1.2, color: C.onSurface),
                ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    onHandler(_onPad);
    final found = find(games, query);
    return Padding(
      padding: const EdgeInsets.fromLTRB(56, 12, 0, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 384,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CssBox(
                  'big-search',
                  height: 60,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  alignment: Alignment.centerLeft,
                  decoration: BoxDecoration(
                    color: C.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(S.m),
                  ),
                  child: CssText.raw(
                    query.isEmpty ? tr('Search your games') : query,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(22,
                        weight: 500,
                        lineHeight: 1.3,
                        color:
                            query.isEmpty ? C.onSurfaceVariant : C.onSurface),
                  ),
                ),
                const SizedBox(height: 14),
                GridView.count(
                  crossAxisCount: 6,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1.12,
                  children: [
                    for (var i = 0; i < _letters.length; i++)
                      _key(
                        _letters[i].toUpperCase(),
                        () => onType(_letters[i]),
                        node: i == 0 ? first : null,
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 48,
                  child: Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        flex: 2,
                        child: _key('Space', () => onType(' ')),
                      ),
                      Expanded(
                        child: _key('', () => onType(null),
                            icon: 'arrow_back', says: 'Delete'),
                      ),
                      Expanded(
                        child: _key('', onClear, icon: 'close', says: 'Clear'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 40),
          Expanded(
            child: found.isEmpty
                ? Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: CssText(
                      query.trim().isEmpty
                          ? 'What you look for shows up here.'
                          : 'No game is called that.',
                      style: gs(18, color: C.onSurfaceVariant),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.fromLTRB(8, 8, 56, 24),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 180,
                      mainAxisSpacing: 20,
                      crossAxisSpacing: 20,
                      childAspectRatio: 2 / 3,
                    ),
                    itemCount: found.length,
                    itemBuilder: (context, index) => BigTile(
                      key: ValueKey(found[index].id),
                      game: found[index],
                      onOpen: () => onOpen(found[index]),
                      onFocus: () => onFocus(found[index]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
