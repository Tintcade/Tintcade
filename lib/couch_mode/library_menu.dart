import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../collection_actions.dart';
import '../css.dart';
import '../game_library.dart';
import '../library_filter.dart';
import '../library_sort.dart';
import '../pages/dialogs/picker_dialog.dart';
import '../pages/filter_editor.dart';
import '../shelves.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'home_page.dart';

Future<T?> _show<T>(BuildContext context, Widget dialog) => showDialog<T>(
      context: context,
      barrierColor: fade(C.scrim, .7),
      builder: (_) => dialog,
    );

Widget _icon(String name) =>
    SymbolIcon(name, size: 24, color: C.onSurfaceVariant);

Future<void> showSort(
  BuildContext context,
  String sort,
  ValueChanged<String> onSort,
) async {
  final chosen = await _show<String>(context, _SortDialog(sort));
  if (chosen != null) onSort(chosen);
}

Future<void> showFilter(
  BuildContext context, {
  required List<Game> games,
  required String shelf,
  required LibraryFilter wanted,
  required ValueChanged<LibraryFilter> onWanted,
}) =>
    _show<void>(
      context,
      _FilterDialog(
        games: gamesOn(shelf, games),
        wanted: wanted,
        onWanted: onWanted,
      ),
    );

Future<void> showLibraryMenu(
  BuildContext context, {
  required List<Game> games,
  required String shelf,
  required String sort,
  required LibraryFilter wanted,
  required ValueChanged<String> onShelf,
  required ValueChanged<String> onSort,
  required ValueChanged<LibraryFilter> onWanted,
}) async {
  final collection = shelf.startsWith(collectionShelf)
      ? shelf.substring(collectionShelf.length)
      : null;
  final filled = collection != null && shelves.isFilled(collection);

  Future<void> create([LibraryFilter? filter]) async {
    final name = await newCollection(context, filter: filter);
    if (name == null) return;
    if (filter != null) onWanted(const LibraryFilter());
    onShelf('$collectionShelf$name');
  }

  final options = <(String, String, String, Future<void> Function())>[
    (
      'Sort',
      'sort',
      sort,
      () => showSort(context, sort, onSort),
    ),
    (
      'Filter',
      'tune',
      wanted.isEmpty ? '' : '${wanted.count}',
      () => showFilter(
            context,
            games: games,
            shelf: shelf,
            wanted: wanted,
            onWanted: onWanted,
          ),
    ),
    if (!wanted.isEmpty) ...[
      (
        'Clear filter',
        'close',
        '',
        () async => onWanted(const LibraryFilter()),
      ),
      ('Save as a collection', 'bolt', '', () => create(wanted)),
    ],
    ('New collection', 'add', '', create),
    if (collection != null) ...[
      (
        'Rename',
        'edit',
        '',
        () async {
          final name = await renameCollection(context, collection);
          if (name != null) onShelf('$collectionShelf$name');
        },
      ),
      if (!filled || shelves.filterOf(collection) != null)
        (
          filled ? 'Change its rule' : 'Fill it by a rule',
          'bolt',
          '',
          () => editRule(context, collection),
        ),
      if (filled)
        (
          'Stop filling it',
          'lock',
          '',
          () => changeShelves(
                () => shelves.fill(collection, null, games: games),
              ),
        ),
      (
        'Delete',
        'delete',
        '',
        () async {
          if (await deleteCollection(context, collection)) onShelf('');
        },
      ),
    ],
  ];

  final chosen = await _show<Future<void> Function()>(
    context,
    Builder(
      builder: (dialog) => PickerDialog(
        title: shelfTitle(shelf),
        description: '',
        close: 'Close',
        children: [
          for (final (at, (label, icon, value, onTap)) in options.indexed)
            PickerOption(
              label: label,
              leading: _icon(icon),
              autofocus: at == 0,
              trailing: value.isEmpty
                  ? null
                  : CssText(value,
                      style: gs(14, weight: 500, color: C.onSurfaceVariant)),
              onTap: () => Navigator.pop(dialog, onTap),
            ),
        ],
      ),
    ),
  );
  if (chosen != null && context.mounted) await chosen();
}

class _SortDialog extends StatelessWidget {
  const _SortDialog(this.sort);

  final String sort;

  @override
  Widget build(BuildContext context) => PickerDialog(
        title: 'Sort',
        description: '',
        close: 'Close',
        children: [
          for (final name in librarySorts)
            PickerOption(
              label: name,
              leading: _icon(name == sort ? 'check' : 'sort'),
              selected: name == sort,
              autofocus: name == sort,
              onTap: () => Navigator.pop(context, name),
            ),
        ],
      );
}

class _FilterDialog extends StatefulWidget {
  const _FilterDialog({
    required this.games,
    required this.wanted,
    required this.onWanted,
  });

  final List<Game> games;
  final LibraryFilter wanted;
  final ValueChanged<LibraryFilter> onWanted;

  @override
  State<_FilterDialog> createState() => _FilterDialogState();
}

class _FilterDialogState extends State<_FilterDialog> {
  late LibraryFilter _wanted = widget.wanted;

  @override
  void initState() {
    super.initState();
    unawaited(shelves.learn(widget.games));
  }

  void _change(LibraryFilter wanted) {
    setState(() => _wanted = wanted);
    widget.onWanted(wanted);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: shelves,
        builder: (context, _) {
          final count =
              widget.games.where((game) => shelves.fits(_wanted, game)).length;
          return PickerDialog(
            title: 'Filter',
            description: count == 1 ? '1 game' : '$count games',
            close: 'Close',
            width: 720,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .56,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(4),
                  child: FilterEditor(filter: _wanted, onChange: _change),
                ),
              ),
            ],
          );
        },
      );
}

Future<void> showGameCollections(BuildContext context, Game game) =>
    _show<void>(context, _CollectionsDialog(game));

class _CollectionsDialog extends StatelessWidget {
  const _CollectionsDialog(this.game);

  final Game game;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: shelves,
        builder: (context, _) => PickerDialog(
          title: 'Collections',
          description: game.name,
          close: 'Close',
          children: [
            for (final (at, name) in shelves.names.indexed)
              if (shelves.contains(name, game) case final on)
                PickerOption(
                  key: ValueKey(name),
                  label: name,
                  leading: _icon(on
                      ? 'check'
                      : shelves.isFilled(name)
                          ? 'bolt'
                          : 'folder_open'),
                  selected: on,
                  autofocus: at == 0,
                  onTap: () => unawaited(
                    changeShelves(() => shelves.put(name, game, !on)),
                  ),
                ),
            PickerOption(
              key: const ValueKey(''),
              label: 'New collection',
              leading: _icon('add'),
              autofocus: shelves.names.isEmpty,
              onTap: () => unawaited(newCollection(context, games: [game])),
            ),
          ],
        ),
      );
}
