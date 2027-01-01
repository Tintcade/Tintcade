import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../game_mode_start.dart';
import '../notifications.dart';
import '../platform.dart' show errorText;
import '../widgets.dart';
import 'report.dart' show SettingText;

class GameModeRows extends StatefulWidget {
  const GameModeRows({super.key});

  @override
  State<GameModeRows> createState() => _GameModeRowsState();
}

class _GameModeRowsState extends State<GameModeRows> {
  bool _opens = false;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    final opens = await replacesSteam();
    if (mounted) setState(() => _opens = opens);
  }

  Future<void> _try(Future<void> Function() work) async {
    try {
      await work();
    } catch (error) {
      notifications.notify(
        title: 'Game Mode',
        body: errorText(error),
        icon: 'error',
      );
    }
    await _read();
  }

  Future<void> _add() => _try(() async {
        if (await tintcadeShortcut() == null) await addToSteam();
        notifications.notify(
          title: 'Game Mode',
          body: 'Tintcade is in your Steam library, under Non-Steam.',
          icon: 'check',
        );
      });

  @override
  Widget build(BuildContext context) => Column(
        children: [
          SettingRow(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
            child: Row(
              children: [
                const Expanded(
                  child: SettingText(
                    title: 'Tintcade in Game Mode',
                    detail: 'Adds Tintcade to your Steam library, so that you '
                        'can open it in Game Mode. Press View and Menu '
                        'together in a game for the quick menu.',
                  ),
                ),
                const SizedBox(width: 16),
                CssButton(
                  label: 'Add to Steam',
                  kind: CssButtonKind.tonal,
                  onTap: () => unawaited(_add()),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          ToggleRow(
            settingsStyle: true,
            label: 'Tintcade instead of Steam in Game Mode',
            title: 'Tintcade instead of Steam in Game Mode',
            detail: 'Game Mode opens Tintcade, also when the device starts. '
                "Steam's own Game Mode stays in Tintcade's menu.",
            checked: _opens,
            onChanged: (on) => unawaited(_try(() => replaceSteam(on))),
          ),
        ],
      );
}
