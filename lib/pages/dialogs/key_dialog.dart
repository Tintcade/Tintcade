import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../css.dart';
import '../../platform.dart' show errorText;
import '../../steam.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import 'picker_dialog.dart';

/// Adds a game to the Steam account by its key. Closes with the names of what
/// was added.
class KeyDialog extends StatefulWidget {
  const KeyDialog({super.key, this.activate = activateSteamKey});

  final Future<List<String>> Function(String key) activate;

  @override
  State<KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<KeyDialog> {
  final _key = TextEditingController();
  bool _busy = false;
  String _error = '';

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _activate() async {
    if (_busy || !isSteamKey(_key.text)) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final names = await widget.activate(_key.text);
      if (mounted) Navigator.of(context).pop(names);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = errorText(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => PickerDialog(
        title: 'Activate a Steam key',
        description: 'The game is added to the Steam account you are signed '
            'in to, for good. By activating a key you agree to the Steam '
            'Subscriber Agreement.',
        children: [
          CssBox(
            'key-field',
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: C.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(S.m),
            ),
            child: TextField(
              controller: _key,
              autofocus: true,
              enabled: !_busy,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[a-zA-Z0-9-]')),
                LengthLimitingTextInputFormatter(40),
              ],
              textCapitalization: TextCapitalization.characters,
              style: gs(17, weight: 500, color: C.onSurface),
              cursorColor: C.primary,
              decoration: InputDecoration.collapsed(
                hintText: 'AAAAA-BBBBB-CCCCC',
                hintStyle: gs(17, color: C.onSurfaceVariant),
              ),
              onChanged: (_) => setState(() => _error = ''),
              onSubmitted: (_) => unawaited(_activate()),
            ),
          ),
          if (_error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: CssText(_error,
                  style: gs(14, lineHeight: 20 / 14, color: C.error)),
            ),
          const SizedBox(height: 16),
          CssButton(
            label: _busy ? 'Activating…' : 'Activate',
            enabled: !_busy && isSteamKey(_key.text),
            onTap: () => unawaited(_activate()),
          ),
        ],
      );
}
