import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../notifications.dart';
import '../steam.dart' show OverlayStore;
import '../tokens.dart';
import '../widgets.dart';
import 'recordings.dart' show showRecordings;

/// How games are recorded. The overlay keeps these next to its own settings and
/// reads them when a game starts.
class RecordingSettings extends StatefulWidget {
  const RecordingSettings({super.key, this.store});

  final OverlayStore? store;

  @override
  State<RecordingSettings> createState() => _RecordingSettingsState();
}

typedef _Row = ({
  String key,
  String title,
  String hint,
  List<(Object, String)> choices,
  Object usual,
});

class _RecordingSettingsState extends State<RecordingSettings> {
  static const _rows = <_Row>[
    (
      key: 'recordMode',
      title: 'Record while playing',
      hint: 'The last moments are kept until you save them as a clip.',
      choices: [
        (0, 'Only when I ask'),
        (1, 'The last moments'),
        (2, 'The whole session'),
      ],
      usual: 0,
    ),
    (
      key: 'clipSeconds',
      title: 'Length of a clip',
      hint: 'How much the clip shortcut saves.',
      choices: [
        (15, '15 seconds'),
        (30, '30 seconds'),
        (60, '1 minute'),
        (120, '2 minutes'),
        (300, '5 minutes'),
      ],
      usual: 30,
    ),
    (
      key: 'recordCodec',
      title: 'Video format',
      hint: 'AV1 needs the least space but a recent graphics card. H.264 plays '
          'everywhere.',
      choices: [('h264', 'H.264'), ('hevc', 'HEVC'), ('av1', 'AV1')],
      usual: 'h264',
    ),
    (
      key: 'recordFps',
      title: 'Pictures a second',
      hint: 'A picture is only recorded when the game drew a new one.',
      choices: [(30, '30 FPS'), (60, '60 FPS'), (120, '120 FPS')],
      usual: 60,
    ),
    (
      key: 'recordShutter',
      title: 'Motion blur',
      hint: 'The shutter angle of a camera. The game has to draw at least twice '
          'as many pictures as are recorded.',
      choices: [
        (0, 'Off'),
        (90, '90°'),
        (180, '180°, like films'),
        (270, '270°'),
        (360, '360°'),
      ],
      usual: 0,
    ),
    (
      key: 'recordQuality',
      title: 'Quality',
      hint: 'Better quality needs more space.',
      choices: [(1, 'Small files'), (2, 'Good'), (3, 'Best')],
      usual: 2,
    ),
    (
      key: 'recordMicrophone',
      title: 'Microphone',
      hint: 'Your voice is recorded together with the game.',
      choices: [(false, 'Off'), (true, 'On')],
      usual: false,
    ),
    (
      key: 'recordRoom',
      title: 'Space for recordings',
      hint: 'The oldest part is deleted once a session needs more.',
      choices: [
        (5, '5 GB'),
        (10, '10 GB'),
        (20, '20 GB'),
        (50, '50 GB'),
        (100, '100 GB'),
      ],
      usual: 20,
    ),
  ];

  late final _store = widget.store ?? OverlayStore();
  late Map<String, dynamic> _state = _store.readState();

  void _set(_Row row, Object value) {
    // The overlay may have changed something else since.
    final state = _store.readState()..[row.key] = value;
    setState(() => _state = state);
    unawaited(_store.writeState(state).then((saved) {
      if (saved) return;
      notifications.notify(
        title: 'Recording',
        body: 'Could not save settings.',
        icon: 'error',
      );
      if (mounted) setState(() => _state = _store.readState());
    }));
  }

  Widget _row(_Row row) {
    final now = _state[row.key] ?? row.usual;
    final known = [
      ...row.choices,
      // Chosen in the overlay.
      if (!row.choices.any((choice) => choice.$1 == now)) (now as Object, '$now'),
    ];
    return SettingRow(
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
      child: Row(
        spacing: 16,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CssText(
                  row.title,
                  style: gs(16, weight: 500, lineHeight: 22 / 16),
                ),
                CssText(
                  row.hint,
                  style: gs(14,
                      lineHeight: 20 / 14, color: C.onSurfaceVariant),
                ),
              ],
            ),
          ),
          ChoiceButton(
            width: 190,
            options: [for (final (_, name) in known) name],
            value: known.firstWhere((choice) => choice.$1 == now).$2,
            onChange: (name) => _set(
              row,
              known.firstWhere((choice) => choice.$2 == name).$1,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          for (final row in _rows) _row(row),
          Align(
            alignment: Alignment.centerLeft,
            child: CssButton(
              label: 'Show recordings',
              icon: 'movie',
              kind: CssButtonKind.tonal,
              onTap: () => unawaited(showRecordings(context)),
            ),
          ),
          CssText(
            'Changes count from the next game you start.',
            style: gs(13, color: C.onSurfaceVariant),
          ),
        ],
      );
}
