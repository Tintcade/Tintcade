import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_library.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'couch_mode.dart' show PadHandler;
import 'keyboard.dart';
import 'pad.dart';
import 'tile.dart';

/// A bar that opens the letters, above the games it finds.
class SearchPage extends StatefulWidget {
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
  final Future<bool> Function() onType;
  final VoidCallback onClear;
  final ValueChanged<Game> onOpen;
  final ValueChanged<Game> onFocus;
  final FocusNode first;
  final ValueChanged<PadHandler> onHandler;

  static const _most = 40;
  static const _offered = 24;

  static List<Game> offer(List<Game> games) => {
        ...recentGames(games, _offered),
        ...games.where((game) => game.installed),
        ...games,
      }.take(_offered).toList();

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

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _top = FocusNode();

  @override
  void dispose() {
    _top.dispose();
    super.dispose();
  }

  Future<void> _type() async {
    if (!await widget.onType()) return;
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && _top.context != null) _top.requestFocus();
  }

  void _leaveBar(TraversalDirection direction) {
    if (direction == TraversalDirection.down && _top.context != null) {
      _top.requestFocus();
    } else {
      widget.first.focusInDirection(direction);
    }
  }

  bool _onPad(PadKey key) {
    if (key != PadKey.north) return false;
    unawaited(_type());
    return true;
  }

  Widget _bar() => Row(
        children: [
          Expanded(
            child: Pressable(
              onTap: () => unawaited(_type()),
              focusNode: widget.first,
              extraActions: {
                DirectionalFocusIntent: CallbackAction<DirectionalFocusIntent>(
                  onInvoke: (intent) => _leaveBar(intent.direction),
                ),
              },
              focusRadius: S.full,
              semanticLabel: 'Search your games',
              builder: (context, state) => CssBox(
                'big-search',
                height: 64,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                decoration: BoxDecoration(
                  color: state.hovered || state.focused
                      ? C.surfaceContainerHighest
                      : C.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(S.full),
                ),
                child: Row(
                  children: [
                    SymbolIcon('search', size: 26, color: C.onSurfaceVariant),
                    const SizedBox(width: 16),
                    Expanded(
                      child: CssText.raw(
                        widget.query.isEmpty ? tr('Search your games') : widget.query,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(22,
                            lineHeight: 1.2,
                            color: widget.query.isEmpty
                                ? C.onSurfaceVariant
                                : C.onSurface),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (widget.query.isNotEmpty) ...[
            const SizedBox(width: 14),
            SizedBox.square(
              dimension: 64,
              child: BigKey('', widget.onClear, icon: 'close', says: 'Clear'),
            ),
          ],
        ],
      );

  @override
  Widget build(BuildContext context) {
    widget.onHandler(_onPad);
    final searching = widget.query.trim().isNotEmpty;
    final found = searching ? SearchPage.find(widget.games, widget.query) : SearchPage.offer(widget.games);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(56, 12, 56, 0),
          child: _bar(),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(56, 18, 56, 4),
          child: CssText(
            found.isEmpty
                ? searching
                    ? 'No game is called that.'
                    : 'Your library is empty.'
                : searching
                    ? 'Found in your library'
                    : 'Pick up where you left off',
            style: gs(18, weight: 600, color: C.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(56, 8, 56, 24),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 180,
              mainAxisSpacing: 20,
              crossAxisSpacing: 20,
              childAspectRatio: 2 / 3,
            ),
            itemCount: found.length,
            itemBuilder: (context, index) => BigTile(
              key: ValueKey(found[index].id),
              game: found[index],
              focusNode: index == 0 ? _top : null,
              onOpen: () => widget.onOpen(found[index]),
              onFocus: () => widget.onFocus(found[index]),
            ),
          ),
        ),
      ],
    );
  }
}
