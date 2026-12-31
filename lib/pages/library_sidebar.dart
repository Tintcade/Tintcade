import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../easings.dart';
import '../game_library.dart';
import '../shelves.dart';
import '../tokens.dart';
import '../widgets.dart';

/// Some of the games in the library, under a name of their own.
typedef LibraryCategory = ({
  String filter,
  String label,

  /// Or that of a store.
  String icon,

  /// Whether its games can be listed below it. The large ones are only shown
  /// as covers.
  bool lists,
  List<Game> games,
});

typedef _Row = ({
  double height,

  /// What it has once nothing moves.
  double full,

  /// A heading, a category or a game of the one above.
  Object what,
});

/// The section that can be opened itself, to see all in it.
const collectionsHeading = 'Collections';

/// The categories of the library.
class LibrarySidebar extends StatefulWidget {
  const LibrarySidebar({
    super.key,
    required this.sections,
    required this.chosen,
    required this.onChoose,
    required this.opened,
    required this.onOpened,
    required this.onGame,
    this.onMenu,
    this.allAccounts,
    this.onAllAccounts,
    this.onDrop,
    this.onCategoryMenu,
    this.onNew,
    required this.width,
    this.narrow = false,
    this.onNarrow,
    this.closed = const [],
    this.onClosed,
  });

  /// How wide it is with names.
  final double width;

  /// How wide it is with nothing but icons.
  static const narrowWidth = 60.0;
  final bool narrow;
  final ValueChanged<bool>? onNarrow;

  /// The headings whose categories are folded away.
  final List<String> closed;
  final ValueChanged<List<String>>? onClosed;

  /// Games were dragged to a collection.
  final void Function(LibraryCategory category, List<Game> games)? onDrop;

  /// Shows what can be done with a collection, at that place.
  final void Function(LibraryCategory category, Offset at)? onCategoryMenu;

  /// Makes a collection of these games.
  final ValueChanged<List<Game>>? onNew;

  final List<(String, List<LibraryCategory>)> sections;

  /// The filter of the category that is shown.
  final String chosen;
  final ValueChanged<String> onChoose;

  /// The filters of those whose games are listed.
  final List<String> opened;
  final ValueChanged<List<String>> onOpened;
  final ValueChanged<Game> onGame;
  final void Function(Game game, Offset at)? onMenu;

  /// Whether games of the other Steam accounts are shown; null when there are
  /// none.
  final bool? allAccounts;
  final ValueChanged<bool>? onAllAccounts;

  @override
  State<LibrarySidebar> createState() => _LibrarySidebarState();
}

class _LibrarySidebarState extends State<LibrarySidebar>
    with TickerProviderStateMixin {
  static const _categoryHeight = 40.0;
  static const _gameHeight = 32.0;
  static const _padding = 8.0;

  final _scroll = ScrollController();

  /// Brings the highlight from [_before] to the chosen category.
  late final _slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
    value: 1,
  );
  late String _before = widget.chosen;

  /// Opens or closes [_moving].
  late final _unfold = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    value: 1,
  );
  String _moving = '';
  bool _opening = false;

  @override
  void didUpdateWidget(covariant LibrarySidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chosen == widget.chosen) return;
    _before = oldWidget.chosen;
    MediaQuery.disableAnimationsOf(context)
        ? _slide.value = 1
        : _slide.forward(from: 0);
  }

  @override
  void dispose() {
    _nudge?.cancel();
    _slide.dispose();
    _unfold.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Timer? _nudge;

  /// Brings more into view while games are held at the upper or lower end.
  void _dragged(Offset at) {
    _nudge?.cancel();
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final y = box.globalToLocal(at).dy;
    final step = y < 56
        ? -7.0
        : y > box.size.height - 56
            ? 7.0
            : 0.0;
    if (step == 0) return;
    _nudge = Timer.periodic(const Duration(milliseconds: 16), (timer) {
      if (!mounted || !_scroll.hasClients) return timer.cancel();
      final position = _scroll.position;
      final next = (position.pixels + step)
          .clamp(position.minScrollExtent, position.maxScrollExtent);
      if (next == position.pixels) return timer.cancel();
      _scroll.jumpTo(next);
    });
  }

  /// Lets what is below [what] unfold or fold.
  void _move(String what, bool open) {
    _moving = what;
    _opening = open;
    MediaQuery.disableAnimationsOf(context)
        ? _unfold.value = 1
        : _unfold.forward(from: 0);
  }

  void _toggle(String filter) {
    _move(filter, !widget.opened.contains(filter));
    widget.onOpened([
      for (final other in widget.opened)
        if (other != filter) other,
      if (_opening) filter,
    ]);
  }

  void _toggleSection(String heading) {
    _move('$_section$heading', widget.closed.contains(heading));
    widget.onClosed?.call([
      for (final other in widget.closed)
        if (other != heading) other,
      if (!_opening) heading,
    ]);
  }

  /// Before the heading in [_moving], so it is not taken for a category.
  static const _section = 'section:';

  List<_Row> _rows() {
    final rows = <_Row>[];
    final shown = easeInOutCubic.transform(_unfold.value);
    final part = _opening ? shown : 1 - shown;
    for (final (heading, categories) in widget.sections) {
      final height = widget.narrow ? 17.0 : 38.0;
      if (heading.isNotEmpty) {
        rows.add((height: height, full: height, what: heading));
      }
      final moves = _unfold.isAnimating && _moving == '$_section$heading';
      if (!widget.narrow && widget.closed.contains(heading) && !moves) {
        continue;
      }
      final share = moves ? part : 1.0;
      for (final category in categories) {
        rows.add((
          height: _categoryHeight * share,
          full: _categoryHeight,
          what: category,
        ));
        if (!category.lists || widget.narrow) continue;
        if (category.filter == _moving && _unfold.isAnimating) {
          // More than fit into view need not move.
          rows.addAll([
            for (final game in category.games.take(20))
              (height: _gameHeight * part, full: _gameHeight, what: game),
          ]);
        } else if (widget.opened.contains(category.filter)) {
          rows.addAll([
            for (final game in moves ? category.games.take(20) : category.games)
              (height: _gameHeight * share, full: _gameHeight, what: game),
          ]);
        }
      }
    }
    return rows;
  }

  double? _topOf(List<_Row> rows, String filter) {
    var top = _padding;
    for (final (:height, full: _, :what) in rows) {
      if (what is LibraryCategory && what.filter == filter) return top;
      top += height;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => CssBox(
        'library-sidebar',
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: C.surfaceContainer,
          borderRadius: BorderRadius.circular(S.xl),
        ),
        child: Column(
          children: [
            Expanded(
              child: AnimatedBuilder(
                animation: _unfold,
                builder: (context, _) => _list(_rows()),
              ),
            ),
            if (widget.allAccounts case final all?) _accounts(all),
            if (widget.onNarrow != null) _narrower(),
          ],
        ),
      );

  Widget _list(List<_Row> rows) => Stack(
        children: [
          AnimatedBuilder(
            animation: Listenable.merge([_slide, _scroll]),
            builder: (context, _) {
              final to = _topOf(rows, widget.chosen);
              if (to == null) return const SizedBox.shrink();
              final from = _topOf(rows, _before) ?? to;
              final top = from + (to - from) * M.dock.transform(_slide.value);
              return Positioned(
                left: _padding,
                right: _padding,
                top: top - (_scroll.hasClients ? _scroll.offset : 0),
                height: _categoryHeight,
                child: CssBox(
                  'category-marker',
                  decoration: BoxDecoration(
                    color: C.secondaryContainer,
                    borderRadius: BorderRadius.circular(S.m),
                  ),
                ),
              );
            },
          ),
          // Only what is in view is made, however many games are listed.
          ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.all(_padding),
            itemCount: rows.length,
            itemExtentBuilder: (index, _) =>
                index < rows.length ? rows[index].height : null,
            itemBuilder: (context, index) {
              final (:height, :full, :what) = rows[index];
              final row = switch (what) {
                String _ when widget.narrow => Center(
                    child: Container(
                      width: 20,
                      height: 1,
                      color: C.outlineVariant,
                    ),
                  ),
                final String heading => _heading(heading),
                final Game game => _game(game),
                final Object other => switch (other as LibraryCategory) {
                    final it when it.lists && widget.onDrop != null => _target(
                        (games) => widget.onDrop!(it, games),
                        _category(it),
                      ),
                    final it => _category(it),
                  },
              };
              return height == full
                  ? row
                  : ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        minHeight: full,
                        maxHeight: full,
                        child: row,
                      ),
                    );
            },
          ),
        ],
      );

  /// Keeps [child] as wide as it is with names, so that nothing in it moves
  /// while the sidebar gets narrower. [taken] is the space at its sides.
  Widget _wide(double taken, Widget child) => ClipRect(
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          minWidth: widget.width - taken,
          maxWidth: widget.width - taken,
          child: child,
        ),
      );

  /// Takes games that are dragged onto [child].
  Widget _target(ValueChanged<List<Game>> onDrop, Widget child) =>
      DragTarget<List<Game>>(
        onMove: (details) => _dragged(details.offset),
        onLeave: (_) => _nudge?.cancel(),
        onAcceptWithDetails: (details) {
          _nudge?.cancel();
          onDrop(details.data);
        },
        builder: (context, held, _) => AnimatedScale(
          scale: held.isEmpty ? 1 : 1.03,
          duration: const Duration(milliseconds: 200),
          curve: easeOutBack,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(S.m),
              border: held.isEmpty
                  ? null
                  : Border.all(color: C.primary, width: 2),
            ),
            child: child,
          ),
        ),
      );

  /// Folds the section away. That of the collections also shows them all, and
  /// makes new ones.
  Widget _heading(String heading) {
    final collections = heading == collectionsHeading;
    final closed = widget.closed.contains(heading);
    final chosen = collections && widget.chosen == collectionsHeading;
    Widget tool(String icon, String label, VoidCallback onTap, double turns) =>
        CssTip(
          message: label,
          child: Pressable(
            onTap: onTap,
            focusOutlineOffset: 0,
            semanticLabel: label,
            builder: (context, state) => SizedBox(
              width: 30,
              height: 30,
              child: Springy(
                scale: state.pressed
                    ? .85
                    : state.hovered
                        ? 1.2
                        : 1,
                child: AnimatedRotation(
                  turns: turns,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 320),
                  curve: easeOutBack,
                  child: SymbolIcon(
                    icon,
                    size: 19,
                    color: state.hovered ? C.primary : C.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        );
    final row = _wide(
      2 * _padding,
      Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Pressable(
              onTap: () => collections
                  ? widget.onChoose(collectionsHeading)
                  : _toggleSection(heading),
              focusRadius: S.s,
              focusInside: true,
              semanticLabel: collections ? 'All collections' : heading,
              builder: (context, state) => Padding(
                padding: const EdgeInsets.fromLTRB(12, 7, 4, 7),
                child: CssText(
                  heading,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(
                    12,
                    weight: 600,
                    color: chosen || state.hovered
                        ? C.primary
                        : C.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
          if (collections && widget.onNew != null)
            tool('add', 'New collection', () => widget.onNew!(const []), 0),
          if (widget.onClosed != null)
            tool(
              'chevron_right',
              closed ? 'Unfold $heading' : 'Fold $heading',
              () => _toggleSection(heading),
              closed ? 0 : .25,
            ),
          const SizedBox(width: 4),
        ],
      ),
    );
    return !collections || widget.onNew == null
        ? row
        : _target(widget.onNew!, row);
  }

  Widget _category(LibraryCategory category) {
    final chosen = category.filter == widget.chosen;
    final open = widget.opened.contains(category.filter);
    final color = chosen ? C.onSecondaryContainer : C.onSurface;
    final opens =
        category.lists && category.games.isNotEmpty && !widget.narrow;
    final row = Stack(
      alignment: Alignment.centerLeft,
      children: [
        GestureDetector(
          onSecondaryTapUp: category.lists
              ? (tap) =>
                  widget.onCategoryMenu?.call(category, tap.globalPosition)
              : null,
          child: Pressable(
            onTap: () => widget.onChoose(category.filter),
            focusRadius: S.m,
            focusInside: true,
            semanticLabel: '${category.label}, ${category.games.length}',
            builder: (context, state) => CssBox(
              'category',
              checked: chosen,
              duration: const Duration(milliseconds: 160),
              curve: M.emphasized,
              height: _categoryHeight,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: state.hovered && !chosen
                    ? fade(C.onSurface, 0.08)
                    : fade(C.onSurface, 0),
                borderRadius: BorderRadius.circular(S.m),
              ),
              child: _wide(2 * _padding + 24, Row(
                children: [
                  SizedBox(
                    width: 20,
                    child: opens
                        ? null
                        : Springy(
                            scale: state.pressed
                                ? 0.85
                                : chosen || state.hovered
                                    ? 1.12
                                    : 1,
                            child: category.icon == 'Steam' ||
                                    category.icon == 'Epic'
                                ? StoreIcon(category.icon, size: 18)
                                : SymbolIcon(
                                    category.icon,
                                    size: 19,
                                    color: chosen ? color : C.onSurfaceVariant,
                                  ),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: CssText(
                      category.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(14, weight: chosen ? 600 : 500, color: color),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (category.lists && shelves.isFilled(category.label)) ...[
                    SymbolIcon('bolt', size: 15, color: C.primary),
                    const SizedBox(width: 6),
                  ],
                  CssText(
                    '${category.games.length}',
                    style:
                        gs(12, color: chosen ? color : C.onSurfaceVariant),
                  ),
                ],
              )),
            ),
          ),
        ),
        if (opens)
          Positioned(
            left: 6,
            child: Pressable(
              onTap: () => _toggle(category.filter),
              focusRadius: S.s,
              focusOutlineOffset: 0,
              semanticLabel: open
                  ? 'Close ${category.label}'
                  : 'List ${category.label}',
              builder: (context, state) => SizedBox(
                width: 32,
                height: _categoryHeight,
                child: Springy(
                  scale: state.hovered ? 1.15 : 1,
                  child: AnimatedRotation(
                    turns: open ? 0.25 : 0,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 320),
                    curve: easeOutBack,
                    child: SymbolIcon(
                      'chevron_right',
                      size: 20,
                      color: chosen || state.hovered
                          ? color
                          : C.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    return widget.narrow
        ? CssTip(
            message: '${category.label} (${category.games.length})',
            child: row,
          )
        : row;
  }

  Widget _game(Game game) => GestureDetector(
        onSecondaryTapUp: (tap) =>
            widget.onMenu?.call(game, tap.globalPosition),
        child: Pressable(
          onTap: () => widget.onGame(game),
          focusRadius: S.s,
          focusInside: true,
          builder: (context, state) => CssBox(
            'category-game',
            height: _gameHeight,
            padding: const EdgeInsets.fromLTRB(44, 0, 12, 0),
            decoration: BoxDecoration(
              color: fade(C.onSurface, state.hovered ? 0.08 : 0),
              borderRadius: BorderRadius.circular(S.s),
            ),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 20,
                  child: GameIcon(game, padding: 0, labelSize: 9),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: CssText.raw(
                    game.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(
                      13,
                      color: game.installed || state.hovered
                          ? C.onSurface
                          : C.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _accounts(bool all) => Pressable(
        onTap: () => widget.onAllAccounts?.call(!all),
        focusRadius: S.m,
        focusInside: true,
        semanticLabel: 'Games of all accounts, ${all ? 'on' : 'off'}',
        builder: (context, state) => Container(
          height: 48,
          padding: const EdgeInsets.only(left: 20, right: 12),
          decoration: BoxDecoration(
            color: fade(C.onSurface, state.hovered ? 0.08 : 0),
            border: Border(top: BorderSide(color: C.outlineVariant)),
          ),
          child: _wide(32, Row(
            children: [
              SymbolIcon(
                'group',
                size: 19,
                color: all && widget.narrow ? C.primary : C.onSurfaceVariant,
              ),
              const SizedBox(width: 13),
              Expanded(
                child: CssText(
                  'All accounts',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(14, weight: 500, color: C.onSurface),
                ),
              ),
              ExcludeSemantics(
                child: ExcludeFocus(
                  child: IgnorePointer(
                    child: SizedBox(
                      width: 52 * .72,
                      child: OverflowBox(
                        maxWidth: 52,
                        maxHeight: 32,
                        child: Transform.scale(
                          scale: .72,
                          child: MdSwitch(selected: all, onChanged: (_) {}),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          )),
        ),
      );

  Widget _narrower() {
    final label = widget.narrow ? 'Show the names' : 'Only show icons';
    return CssTip(
      message: '$label (Ctrl+B)',
      child: Pressable(
        onTap: () => widget.onNarrow!(!widget.narrow),
        focusRadius: S.m,
        focusInside: true,
        semanticLabel: label,
        builder: (context, state) => Container(
          height: 42,
          padding: const EdgeInsets.only(left: 20, right: 12),
          decoration: BoxDecoration(
            color: fade(C.onSurface, state.hovered ? 0.08 : 0),
            border: widget.allAccounts == null
                ? Border(top: BorderSide(color: C.outlineVariant))
                : null,
          ),
          child: _wide(32, Row(
            children: [
              AnimatedRotation(
                turns: widget.narrow ? .5 : 0,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 420),
                curve: easeOutBack,
                child: SymbolIcon(
                  'chevron_left',
                  size: 20,
                  color: C.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 12),
              CssText('Collapse', style: gs(13, color: C.onSurfaceVariant)),
            ],
          )),
        ),
      ),
    );
  }
}
