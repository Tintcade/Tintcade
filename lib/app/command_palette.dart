import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../tokens.dart';
import '../widgets.dart';

/// Something the command palette can do.
class Command {
  const Command(
    this.label,
    this.run, {
    this.detail = '',
    this.icon = 'chevron_right',
    this.lead,
    this.always = false,
  });

  final String label;
  final VoidCallback run;

  /// What kind of thing it is, also searched.
  final String detail;
  final String icon;

  /// Drawn in place of the icon.
  final Widget? lead;

  /// Whether it is offered before anything was typed.
  final bool always;
}

/// How well [command] fits what was typed; 0 when it does not.
int commandFit(Command command, String query) {
  final wanted = query.toLowerCase().trim();
  if (wanted.isEmpty) return command.always ? 1 : 0;
  final label = command.label.toLowerCase();
  if (label == wanted) return 100;
  if (label.startsWith(wanted)) return 80;
  final words = label.split(RegExp(r'[\s:_\-]+'));
  if (words.any((word) => word.startsWith(wanted))) return 60;
  // "cs" finds "Counter Strike".
  if (wanted.length > 1 &&
      words
          .where((word) => word.isNotEmpty)
          .map((word) => word[0])
          .join()
          .startsWith(wanted)) {
    return 50;
  }
  if (label.contains(wanted)) return 40;
  final all = '$label ${command.detail.toLowerCase()}';
  return wanted.split(RegExp(r'\s+')).every(all.contains) ? 20 : 0;
}

List<Command> findCommands(List<Command> all, String query, {int most = 9}) {
  final fits = [
    for (final (at, command) in all.indexed)
      (at, commandFit(command, query), command),
  ].where((entry) => entry.$2 > 0).toList()
    ..sort((a, b) =>
        a.$2 != b.$2 ? b.$2.compareTo(a.$2) : a.$1.compareTo(b.$1));
  return [for (final entry in fits.take(most)) entry.$3];
}

Future<void> showCommandPalette(
  BuildContext context,
  List<Command> commands,
) async {
  final picked = await showGeneralDialog<Command>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: fade(C.scrim, .5),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200),
    transitionBuilder: (context, animation, _, child) {
      final eased = CurvedAnimation(parent: animation, curve: M.emphasized);
      return FadeTransition(
        opacity: eased,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, -.04), end: Offset.zero)
              .animate(eased),
          child: child,
        ),
      );
    },
    pageBuilder: (context, _, _) => CommandPalette(commands: commands),
  );
  picked?.run();
}

class CommandPalette extends StatefulWidget {
  const CommandPalette({super.key, required this.commands});

  final List<Command> commands;

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  static const _row = 48.0;

  final _text = TextEditingController();
  late List<Command> _found = findCommands(widget.commands, '');
  int _at = 0;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _run(Command command) => Navigator.of(context).pop(command);

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      _ => 0,
    };
    if (step == 0 || _found.isEmpty) return KeyEventResult.ignored;
    setState(() => _at = (_at + step) % _found.length);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Align(
          alignment: const Alignment(0, -.6),
          child: Focus(
            canRequestFocus: false,
            onKeyEvent: _onKey,
            child: Material(
              color: Colors.transparent,
              child: CssBox(
                'command-palette',
                width: 620,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: C.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(S.xl),
                  boxShadow: [
                    BoxShadow(
                      color: fade(C.scrim, .4),
                      blurRadius: 40,
                      offset: const Offset(0, 16),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _field(),
                    AnimatedSize(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      curve: M.emphasized,
                      alignment: Alignment.topCenter,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 6),
                          if (_found.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(14),
                              child: CssText(
                                'Nothing is called that.',
                                style: gs(14, color: C.onSurfaceVariant),
                              ),
                            ),
                          for (final (at, command) in _found.indexed)
                            _entry(at, command),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Widget _field() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          spacing: 12,
          children: [
            SymbolIcon('search', size: 22, color: C.onSurfaceVariant),
            Expanded(
              child: TextField(
                controller: _text,
                autofocus: true,
                cursorColor: C.primary,
                style: gs(17, color: C.onSurface),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  hintText: tr('Open a game, find a friend, go to a setting…'),
                  hintStyle: gs(17, color: C.onSurfaceVariant),
                ),
                onChanged: (text) => setState(() {
                  _found = findCommands(widget.commands, text);
                  _at = 0;
                }),
                onSubmitted: (_) {
                  if (_found.isNotEmpty) _run(_found[_at]);
                },
              ),
            ),
          ],
        ),
      );

  Widget _entry(int at, Command command) => MouseRegion(
        onHover: (_) {
          if (_at != at) setState(() => _at = at);
        },
        child: Pressable(
          onTap: () => _run(command),
          focusRadius: S.l,
          semanticLabel: command.label,
          builder: (context, _) => CssBox(
            'command',
            checked: _at == at,
            height: _row,
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: _at == at ? fade(C.primary, .16) : fade(C.primary, 0),
              borderRadius: BorderRadius.circular(S.l),
            ),
            child: Row(
              spacing: 12,
              children: [
                SizedBox.square(
                  dimension: 28,
                  child: command.lead ??
                      Center(
                        child: SymbolIcon(
                          command.icon,
                          size: 22,
                          color: C.onSurfaceVariant,
                        ),
                      ),
                ),
                Expanded(
                  child: CssText(
                    command.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(15, weight: 600, color: C.onSurface),
                  ),
                ),
                CssText(
                  command.detail,
                  style: gs(13, color: C.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      );
}
