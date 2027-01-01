import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../notifications.dart';
import '../pages/dialogs/picker_dialog.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'pad.dart';
import 'scale.dart';
import 'screen.dart';

enum ScreenChoice { nothing, cancelled, chosen }

typedef ChosenScreen = ({
  ScreenChoice choice,
  String screen,
  String resolution,
});

Future<T?> _ask<T>(BuildContext context, Widget dialog) => showDialog<T>(
      context: context,
      barrierColor: fade(C.scrim, .7),
      builder: (_) => dialog,
    );

Widget _icon(String name) =>
    SymbolIcon(name, size: 24, color: C.onSurfaceVariant);

Future<ChosenScreen> chooseCouchScreen(
  BuildContext context, {
  required String screen,
  required String resolution,
  CouchScreen? on,
}) async {
  final screens = on ?? couchScreen;
  final inCouchMode = couchMode.value;
  ChosenScreen end(ScreenChoice choice, [String? name, String? size]) => (
        choice: choice,
        screen: name ?? screen,
        resolution: size ?? resolution,
      );

  final all = await screens.screens();
  if (!context.mounted) return end(ScreenChoice.cancelled);
  if (all.isEmpty || all.length == 1 && bestModes(all.single).length < 2) {
    return end(ScreenChoice.nothing);
  }
  var chosen = all.first;
  if (all.length > 1) {
    final known = all.any((one) => one.name == screen);
    final picked = await _ask<Screen>(
      context,
      Builder(
        builder: (context) => PickerDialog(
          title: 'Choose your screen',
          description: 'Couch mode opens on this one.',
          children: [
            for (final one in all)
              PickerOption(
                label: one.label,
                leading: _icon('computer'),
                selected: one.name == screen,
                autofocus: known ? one.name == screen : one == all.first,
                onTap: () => Navigator.pop(context, one),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return end(ScreenChoice.cancelled);
    chosen = picked;
    if (inCouchMode) {
      await setScreen(chosen.name);
      await setFullscreen(true);
    }
    if (!context.mounted) return end(ScreenChoice.cancelled);
  }

  final earlier = chosen.name == screen ? resolution : '';
  final modes = bestModes(chosen);
  if (modes.length < 2) return end(ScreenChoice.chosen, chosen.name, '');
  final known = modes.any((mode) => sizeOf(mode) == earlier);
  final size = await _ask<String>(
    context,
    Builder(
      builder: (context) => PickerDialog(
        title: 'Choose the resolution',
        description: 'The screen goes back to its own when you leave couch '
            'mode. A lower one lets games run faster.',
        children: [
          PickerOption(
            label: 'Same as the desktop',
            leading: _icon('computer'),
            selected: !known,
            autofocus: !known,
            onTap: () => Navigator.pop(context, ''),
          ),
          for (final mode in modes)
            PickerOption(
              label: '${mode.width} × ${mode.height}, ${mode.rate.round()} Hz',
              leading: _icon('computer'),
              selected: sizeOf(mode) == earlier,
              autofocus: sizeOf(mode) == earlier,
              onTap: () => Navigator.pop(context, sizeOf(mode)),
            ),
        ],
      ),
    ),
  );
  if (size == null) {
    return end(ScreenChoice.chosen, chosen.name, earlier);
  }
  final worked = await screens.use(chosen.name, size);
  final keep = worked &&
      (size.isEmpty ||
          size == sizeOf(chosen.current!) ||
          context.mounted &&
              (await _ask<bool>(context, const KeepScreenDialog()) ?? false));
  if (!inCouchMode) {
    await screens.restore();
  } else if (!keep) {
    await screens.use(chosen.name, earlier);
  }
  if (!worked) {
    notifications.notify(
      title: 'Couch mode screen',
      body: 'The resolution could not be changed.',
      icon: 'error',
    );
  }
  return end(ScreenChoice.chosen, chosen.name, keep ? size : earlier);
}

class KeepScreenDialog extends StatefulWidget {
  const KeepScreenDialog({super.key});

  @override
  State<KeepScreenDialog> createState() => _KeepScreenDialogState();
}

class _KeepScreenDialogState extends State<KeepScreenDialog> {
  int _left = 15;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_left > 1) return setState(() => _left--);
      _timer.cancel();
      final route = ModalRoute.of(context);
      if (route?.isCurrent ?? false) Navigator.pop(context, false);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PickerDialog(
        title: 'Keep this resolution?',
        description: 'It goes back in $_left seconds.',
        close: 'Close',
        children: [
          PickerOption(
            label: 'Go back',
            leading: _icon('arrow_back'),
            autofocus: true,
            onTap: () => Navigator.pop(context, false),
          ),
          PickerOption(
            label: 'Keep it',
            leading: _icon('check'),
            onTap: () => Navigator.pop(context, true),
          ),
        ],
      );
}
