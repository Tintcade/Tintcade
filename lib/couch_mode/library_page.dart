import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../easings.dart';
import '../game_library.dart';
import '../library_filter.dart';
import '../library_sort.dart';
import '../shelves.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'couch_mode.dart' show PadHandler;
import 'home_page.dart';
import 'pad.dart';
import 'tile.dart';

/// All games as a grid, or those of a shelf. The lower shoulder buttons go to
/// the next letter.
class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.games,
    required this.shelf,
    required this.onShelf,
    required this.sort,
    required this.wanted,
    required this.friendsIn,
    required this.onMenu,
    required this.onOpen,
    required this.onFocus,
    required this.first,
    required this.onHandler,
  });

  final List<Game> games;
  final String shelf;
  final ValueChanged<String> onShelf;
  final String sort;
  final LibraryFilter wanted;
  final int Function(Game game) friendsIn;
  final VoidCallback onMenu;
  final ValueChanged<Game> onOpen;
  final ValueChanged<Game> onFocus;
  final FocusNode first;
  final ValueChanged<PadHandler> onHandler;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  static const _gap = 20.0;
  static const _side = 56.0;

  final _scroll = ScrollController();
  final _chips = <String, GlobalKey>{};
  final _nodes = <int, FocusNode>{};
  final _menu = FocusNode();
  List<Game> _shown = const [];
  int _at = 0;
  int _columns = 1;
  double _rowHeight = 1;

  @override
  void initState() {
    super.initState();
    shelves.addListener(_shelved);
    _learn();
    _sort();
  }

  @override
  void didUpdateWidget(covariant LibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final other = oldWidget.shelf != widget.shelf ||
        oldWidget.sort != widget.sort ||
        !identical(oldWidget.wanted, widget.wanted);
    if (other) _learn();
    if (other ||
        widget.sort == friendsSort ||
        !identical(oldWidget.games, widget.games)) {
      _sort();
    }
    if (oldWidget.shelf != widget.shelf) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final chip = _chips[widget.shelf]?.currentContext;
        if (mounted && chip != null) bringIntoView(chip);
      });
    }
    if (other) {
      _at = 0;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  void _learn() {
    if (shelves.fills ||
        !widget.wanted.isEmpty ||
        factSorts.contains(widget.sort)) {
      unawaited(shelves.learn(widget.games));
    }
    unawaited(shelves.learnOwned(widget.wanted));
    learnSort(widget.sort, widget.games);
  }

  void _shelved() => setState(_sort);

  void _keepFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      final scope = FocusScope.of(context);
      if (!scope.hasFocus || scope.focusedChild != null) return;
      (_shown.isEmpty ? _menu : widget.first).requestFocus();
    });
  }

  @override
  void dispose() {
    shelves.removeListener(_shelved);
    _menu.dispose();
    _scroll.dispose();
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  static String _key(Game game) => game.name.trim().toLowerCase();

  void _sort() => _shown = sortGames(
        [
          for (final game in gamesOn(widget.shelf, widget.games))
            if (widget.wanted.isEmpty || shelves.fits(widget.wanted, game))
              game,
        ]..sort((a, b) => _key(a).compareTo(_key(b))),
        widget.sort,
        friendsIn: widget.friendsIn,
      );

  static String _letter(Game game) {
    final key = _key(game);
    if (key.isEmpty) return '#';
    final first = String.fromCharCode(key.runes.first);
    return RegExp(r'[0-9\W_]', unicode: true).hasMatch(first) &&
            !RegExp(r'\p{L}', unicode: true).hasMatch(first)
        ? '#'
        : first;
  }

  bool _onPad(PadKey key) {
    if (key != PadKey.l2 && key != PadKey.r2 || _shown.isEmpty) return false;
    final at = _at.clamp(0, _shown.length - 1);
    if (!widget.sort.startsWith('Name')) {
      final rows = _columns * (key == PadKey.r2 ? 3 : -3);
      _focus((at + rows).clamp(0, _shown.length - 1));
      return true;
    }
    final letter = _letter(_shown[at]);
    var to = at;
    if (key == PadKey.r2) {
      while (to < _shown.length - 1 && _letter(_shown[to]) == letter) {
        to++;
      }
    } else {
      // To the beginning of this one first, then to the one before.
      if (to > 0) to--;
      final wanted = _letter(_shown[to]);
      while (to > 0 && _letter(_shown[to - 1]) == wanted) {
        to--;
      }
    }
    _focus(to);
    return true;
  }

  void _focus(int index) {
    // Far away it is not there yet.
    final row = index ~/ _columns;
    _scroll.jumpTo(math.min(
      math.max(0, row * _rowHeight - 60),
      _scroll.position.maxScrollExtent,
    ));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nodeAt(index).requestFocus();
    });
    // Nothing may have moved.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  FocusNode _nodeAt(int index) =>
      index == 0 ? widget.first : _nodes[index] ??= FocusNode();

  @override
  Widget build(BuildContext context) {
    widget.onHandler(_onPad);
    _keepFocus();
    final names = libraryShelves;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 60,
          child: Row(
            children: [
              Expanded(
                child: ListView.separated(
            scrollDirection: Axis.horizontal,
            scrollCacheExtent: const ScrollCacheExtent.pixels(10000),
            padding: const EdgeInsets.fromLTRB(_side, 9, 20, 9),
            itemCount: names.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final name = names[index];
              final chosen = name == widget.shelf;
              return OnFocus(
                key: _chips.putIfAbsent(name, GlobalKey.new),
                onFocus: bringIntoView,
                child: Pressable(
                  onTap: () => widget.onShelf(name),
                  focusRadius: S.full,
                  semanticLabel: shelfTitle(name),
                  builder: (context, state) => CssBox(
                    'big-shelf',
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? null
                        : const Duration(milliseconds: 180),
                    curve: easeOutCubic,
                    checked: chosen,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: chosen ? C.primary : C.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(S.full),
                    ),
                    child: CssText(
                      shelfTitle(name),
                      style: gs(16,
                          weight: 600,
                          lineHeight: 1.2,
                          color: chosen ? C.onPrimary : C.onSurface),
                    ),
                  ),
                ),
              );
            },
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: _side),
                child: CssButton(
                  label: widget.wanted.isEmpty
                      ? 'Sort and filter'
                      : 'Filter (${widget.wanted.count})',
                  icon: 'tune',
                  kind: widget.wanted.isEmpty
                      ? CssButtonKind.tonal
                      : CssButtonKind.filled,
                  focusNode: _menu,
                  onTap: widget.onMenu,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Arrive(
            on: (widget.shelf, widget.sort, widget.wanted),
            atFirst: false,
            time: const Duration(milliseconds: 200),
            child: _shown.isEmpty
                ? Center(
                    child: CssText(
                      'No games here.',
                      style: gs(20, color: C.onSurfaceVariant),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth - _side * 2;
                      _columns = math.max(1, ((width + _gap) / 186).round());
                      final tile = (width - _gap * (_columns - 1)) / _columns;
                      _rowHeight = tile * 1.5 + _gap;
                      return GridView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(_side, 14, _side, 28),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: _columns,
                          mainAxisSpacing: _gap,
                          crossAxisSpacing: _gap,
                          childAspectRatio: 2 / 3,
                        ),
                        // The next row has to be there to be gone to.
                        scrollCacheExtent: ScrollCacheExtent.pixels(_rowHeight),
                        itemCount: _shown.length,
                        itemBuilder: (context, index) => BigTile(
                          key: ValueKey(_shown[index].id),
                          game: _shown[index],
                          focusNode: _nodeAt(index),
                          onOpen: () => widget.onOpen(_shown[index]),
                          onFocus: () {
                            _at = index;
                            widget.onFocus(_shown[index]);
                          },
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}
