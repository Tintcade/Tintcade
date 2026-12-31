import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'css.dart';
import 'game_library.dart';
import 'library_filter.dart';
import 'notifications.dart';
import 'pages/dialogs/picker_dialog.dart';
import 'pages/filter_editor.dart';
import 'platform.dart' show errorText;
import 'shelves.dart';
import 'tokens.dart';
import 'widgets.dart';

/// False, and the user is told, when [change] did not work.
Future<bool> changeShelves(Future<void> Function() change) async {
  try {
    await change();
    return true;
  } catch (error) {
    notifications.notify(
      title: 'Collections',
      body: errorText(error),
      icon: 'error',
    );
    return false;
  }
}

Future<T?> _show<T>(BuildContext context, Widget dialog) => showDialog<T>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (_) => dialog,
    );

/// Asks for a name and makes a collection. Gives that name, or null.
Future<String?> newCollection(
  BuildContext context, {
  List<Game> games = const [],
  LibraryFilter? filter,
}) async {
  final made = await _show<(String, LibraryFilter?)>(
    context,
    CollectionDialog(games: games.length, filter: filter),
  );
  if (made == null) return null;
  final (name, rule) = made;
  final done = await changeShelves(
    () => shelves.create(name, games: games, filter: rule),
  );
  return done ? name : null;
}

/// Gives the new name, or null.
Future<String?> renameCollection(BuildContext context, String name) async {
  final made = await _show<(String, LibraryFilter?)>(
    context,
    CollectionDialog(name: name),
  );
  if (made == null) return null;
  return await changeShelves(() => shelves.rename(name, made.$1))
      ? made.$1
      : null;
}

/// Lets the user choose which games come into it by themselves.
Future<void> editRule(BuildContext context, String name) async {
  final made = await _show<(String, LibraryFilter?)>(
    context,
    CollectionDialog(
      name: name,
      ruleOnly: true,
      filter: shelves.filterOf(name) ?? const LibraryFilter(),
    ),
  );
  if (made?.$2 case final filter?) {
    await changeShelves(() => shelves.fill(name, filter));
  }
}

Future<bool> deleteCollection(BuildContext context, String name) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: CssText('Delete $name?'),
      content: CssText(
        shelves.isSteams(name)
            ? 'It is deleted in Steam too, on all your computers. The games '
                'stay in your library.'
            : 'The games stay in your library.',
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: const CssText('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const CssText('Delete'),
        ),
      ],
    ),
  );
  return confirmed == true && await changeShelves(() => shelves.delete(name));
}

/// Offers the collections for [games], with a check at those they all are in.
Future<void> showAddMenu(
  BuildContext context,
  Offset at,
  List<Game> games,
) =>
    showPopMenu(context, at, [
      for (final name in shelves.names)
        if (games.every((game) => shelves.contains(name, game)))
          (
            'check',
            name,
            () => unawaited(
                  changeShelves(() => shelves.putAll(name, games, false)),
                ),
          )
        else
          (
            shelves.isFilled(name) ? 'bolt' : 'folder_open',
            name,
            () => unawaited(
                  changeShelves(() => shelves.putAll(name, games, true)),
                ),
          ),
      (
        'add',
        'New collection…',
        () => unawaited(newCollection(context, games: games)),
      ),
    ]);

/// Asks for the name of a collection, for its rule, or for both.
class CollectionDialog extends StatefulWidget {
  const CollectionDialog({
    super.key,
    this.name,
    this.filter,
    this.games = 0,
    this.ruleOnly = false,
  });

  /// Null for a new one.
  final String? name;
  final LibraryFilter? filter;

  /// How many games it starts with.
  final int games;
  final bool ruleOnly;

  @override
  State<CollectionDialog> createState() => _CollectionDialogState();
}

class _CollectionDialogState extends State<CollectionDialog> {
  late final _name = TextEditingController(text: widget.name ?? '');
  late LibraryFilter _filter = widget.filter ?? const LibraryFilter();
  late bool _filled = widget.filter != null;
  String? _problem;

  bool get _new => widget.name == null;

  /// What was looked for in the library already is a rule.
  bool get _known => _new && widget.filter != null;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim();
    final problem = widget.ruleOnly
        ? null
        : shelves.problemWith(name, before: widget.name);
    final missing = _filled && _filter.isEmpty
        ? 'Choose what its games have in common.'
        : null;
    if (problem ?? missing case final text?) {
      setState(() => _problem = text);
      return;
    }
    Navigator.pop(context, (name, _filled ? _filter : null));
  }

  @override
  Widget build(BuildContext context) {
    final (title, about, action) = widget.ruleOnly
        ? (
            'Rule of ${widget.name}',
            'Games that fit are in it by themselves.',
            'Save',
          )
        : !_new
            ? ('Rename ${widget.name}', '', 'Rename')
            : (
                'New collection',
                widget.games > 0
                    ? widget.games == 1
                        ? 'It starts with the game you chose.'
                        : 'It starts with the ${widget.games} games you chose.'
                    : _known
                        ? 'Every game that fits your filter is in it, also '
                            'those you get later.'
                        : 'Steam gets it too when it is open.',
                'Create',
              );
    return PickerDialog(
      title: title,
      description: about,
      width: _filled && !_known ? 640 : 440,
      children: [
        if (!widget.ruleOnly)
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: 32,
            style: gs(15, color: C.onSurface),
            onSubmitted: (_) => _done(),
            decoration: InputDecoration(
              hintText: tr('Name'),
              counterText: '',
              hintStyle: gs(15, color: C.onSurfaceVariant),
            ),
          ),
        if (_new && widget.games == 0 && !_known) ...[
          const SizedBox(height: 10),
          ToggleRow(
            label: 'Fill it by a rule',
            title: 'Fill it by a rule',
            detail: 'Every game that fits is in it, also those you get later.',
            settingsStyle: true,
            checked: _filled,
            onChanged: (on) => setState(() => _filled = on),
          ),
        ],
        if (_filled && !_known) ...[
          const SizedBox(height: 14),
          // Leaves the button below it in view.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .46,
            ),
            child: SingleChildScrollView(
              child: FilterEditor(
                filter: _filter,
                onChange: (filter) => setState(() => _filter = filter),
              ),
            ),
          ),
        ],
        if (_problem case final problem?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: CssText(problem, style: gs(13, color: C.error)),
          ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: CssButton(label: action, onTap: _done),
        ),
      ],
    );
  }
}
