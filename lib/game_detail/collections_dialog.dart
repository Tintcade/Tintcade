import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../collection_actions.dart';
import '../css.dart';
import '../game_library.dart';
import '../pages/dialogs/picker_dialog.dart';
import '../shelves.dart';
import '../tokens.dart';
import '../widgets.dart';

/// Puts a game into collections, and makes and deletes them.
class CollectionsDialog extends StatefulWidget {
  const CollectionsDialog({super.key, required this.game});

  final Game game;

  @override
  State<CollectionsDialog> createState() => _CollectionsDialogState();
}

class _CollectionsDialogState extends State<CollectionsDialog> {
  final _name = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _create() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    if (shelves.problemWith(name) case final problem?) {
      setState(() => _problem = problem);
      return;
    }
    _name.clear();
    setState(() => _problem = null);
    unawaited(
      changeShelves(() => shelves.create(name, games: [widget.game]))
          .then((made) {
        // To try again without typing it once more.
        if (!made && mounted && _name.text.isEmpty) _name.text = name;
      }),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: shelves,
        builder: (context, _) {
          return PickerDialog(
            title: 'Collections',
            description: 'Each one is a filter in your library. Changes to '
                'Steam games are made in Steam too.',
            close: 'Done',
            children: [
              for (final name in shelves.names)
                Row(
                  children: [
                    Expanded(
                      child: ToggleRow(
                        label: name,
                        title: name,
                        settingsStyle: true,
                        detail: switch ((
                          shelves.isSteams(name),
                          shelves.isFilled(name),
                        )) {
                          (true, true) => 'From Steam · Filled by a rule',
                          (true, _) => 'From Steam',
                          (_, true) => 'Filled by a rule',
                          _ => null,
                        },
                        checked: shelves.contains(name, widget.game),
                        onChanged: (on) => unawaited(
                          changeShelves(
                            () => shelves.put(name, widget.game, on),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Rename $name',
                      icon: SymbolIcon('edit',
                          size: 20, color: C.onSurfaceVariant),
                      onPressed: () =>
                          unawaited(renameCollection(context, name)),
                    ),
                    IconButton(
                      tooltip: 'Delete $name',
                      icon: SymbolIcon('delete',
                          size: 20, color: C.onSurfaceVariant),
                      onPressed: () => 
                          unawaited(deleteCollection(context, name)),
                    ),
                  ],
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _name,
                      maxLength: 32,
                      style: gs(15, color: C.onSurface),
                      onSubmitted: (_) => _create(),
                      decoration: InputDecoration(
                        hintText: tr('New collection'),
                        counterText: '',
                        hintStyle: gs(15, color: C.onSurfaceVariant),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  CssButton(
                    label: 'Create',
                    kind: CssButtonKind.tonal,
                    onTap: _create,
                  ),
                ],
              ),
              if (_problem case final problem?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: CssText(problem, style: gs(13, color: C.error)),
                ),
            ],
          );
        },
      );
}
