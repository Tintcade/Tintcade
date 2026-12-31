import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../css.dart';
import '../../game_library.dart';
import '../../game_shortcut.dart';
import '../../platform.dart' show errorText;
import '../../tokens.dart';
import '../../widgets.dart';
import 'picker_dialog.dart';

Future<void> showShortcutDialog(BuildContext context, Game game) =>
    showDialog<void>(
      context: context,
      barrierColor: fade(C.scrim, .65),
      builder: (_) => ShortcutDialog(game: game),
    );

/// Puts a game on the desktop and into the system's menu of apps, or takes it
/// away again.
class ShortcutDialog extends StatefulWidget {
  const ShortcutDialog({
    super.key,
    required this.game,
    this.change = setShortcut,
    this.exists = _exists,
  });

  final Game game;
  final Future<void> Function(Game game, ShortcutPlace place, bool on) change;
  final bool Function(Game game, ShortcutPlace place) exists;

  static bool _exists(Game game, ShortcutPlace place) =>
      shortcutFile(game, place).existsSync();

  @override
  State<ShortcutDialog> createState() => _ShortcutDialogState();
}

class _ShortcutDialogState extends State<ShortcutDialog> {
  late final _on = {
    for (final place in ShortcutPlace.values)
      if (widget.exists(widget.game, place)) place,
  };
  bool _busy = false;
  String _error = '';

  Future<void> _set(ShortcutPlace place, bool on) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await widget.change(widget.game, place, on);
      on ? _on.add(place) : _on.remove(place);
    } catch (error) {
      _error = errorText(error);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => PickerDialog(
        title: 'Shortcut to ${widget.game.name}',
        description: 'It starts the game right away, also while Tintcade is '
            'closed.',
        close: 'Done',
        children: [
          for (final (place, title) in const [
            (ShortcutPlace.desktop, 'On the desktop'),
            (ShortcutPlace.menu, 'In the menu of apps'),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ToggleRow(
                settingsStyle: true,
                label: title,
                title: title,
                checked: _on.contains(place),
                onChanged: (on) => unawaited(_set(place, on)),
              ),
            ),
          if (_error.isNotEmpty)
            CssText(_error, style: gs(14, color: C.error)),
        ],
      );
}
