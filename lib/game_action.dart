import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'game_library.dart';
import 'game_process.dart';
import 'notifications.dart';
import 'pages/dialogs/picker_dialog.dart';
import 'platform.dart';
import 'steam.dart' show SteamRestartRequired;
import 'tokens.dart';
import 'widgets.dart';

enum _Phase { starting, running, stopping }

const _killDelay = Duration(seconds: 3);

class _Session {
  final phase = ValueNotifier(_Phase.starting);
  final killReady = ValueNotifier(false);
  GameProcess? process;
  Timer? _killTimer;

  void startKillDelay() {
    _killTimer?.cancel();
    killReady.value = false;
    _killTimer = Timer(_killDelay, () => killReady.value = true);
  }

  void cancelKillDelay() {
    _killTimer?.cancel();
  }
}

final _sessions = ValueNotifier(<int, _Session>{});

int _sessionKey(Game game) =>
    game.epic?.installPath != null ? game.epic!.id : game.id;

bool isGameActive(Game game) => _sessions.value.containsKey(_sessionKey(game));

class GameAction extends StatelessWidget {
  const GameAction({
    super.key,
    required this.game,
    this.launch = startGame,
    this.onInstall,
    this.compact = false,
  });
  final Game game;
  final VoidCallback? onInstall;
  final bool compact;
  final Future<GameProcess> Function(Game) launch;
  int get _key => _sessionKey(game);

  Future<void> _start(BuildContext context) async {
    if (_sessions.value.containsKey(_key)) return;
    final session = _Session();
    _sessions.value = {..._sessions.value, _key: session};
    if (game.steamOwner case final owner?) {
      notifications.notify(
        title: game.name,
        body: 'Switching Steam to ${owner.name}…',
        icon: 'play_arrow',
      );
    }
    try {
      GameProcess process;
      try {
        process = await launch(game);
      } on SteamRestartRequired catch (request) {
        if (!context.mounted) return;
        final confirmed = await showDialog<bool>(
          context: context,
          barrierColor: fade(C.scrim, 0.65),
          builder: (context) => PickerDialog(
            title: 'Restart Steam?',
            description: 'Steam needs to reload its library to play ${game.name}. '
                'Restarting closes Steam windows and may interrupt downloads.',
            children: [
              CssButton(
                label: 'Restart and play',
                kind: CssButtonKind.filled,
                onTap: () => Navigator.pop(context, true),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
        await request.closeSteam();
        process = await launch(game);
      }
      session.process = process;
      session.phase.value = _Phase.running;
      await process.exited;
      notifications.notify(
        title: game.name,
        body: 'Game closed.',
        icon: 'play_arrow',
      );
    } catch (error) {
      final message = errorText(error);
      notifications.notify(
        title: game.name,
        body: message,
        icon: message.startsWith('Opened ') ? 'play_arrow' : 'error',
      );
    } finally {
      session.cancelKillDelay();
      _sessions.value = {..._sessions.value}..remove(_key);
    }
  }

  Future<void> _stop(
    BuildContext context,
    _Session session, {
    required bool force,
  }) async {
    if (force) {
      if (!session.killReady.value) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Force quit ${game.name}?'),
          content: const Text('Are you sure? Unsaved progress may be lost.'),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Kill'),
            ),
          ],
        ),
      );
      if (confirmed != true || _sessions.value[_key] != session) return;
    }
    if (session.phase.value != _Phase.stopping) {
      session.phase.value = _Phase.stopping;
      session.startKillDelay();
    }
    try {
      if (!await session.process!.signal(force) &&
          _sessions.value[_key] == session) {
        notifications.notify(
          title: game.name,
          body: 'Could not signal the game process.',
          icon: 'error',
        );
      }
    } catch (error) {
      final message = errorText(error);
      notifications.notify(
        title: game.name,
        body: message,
        icon: 'error',
      );
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _sessions,
    builder: (context, sessions, _) {
      final session = sessions[_key];
      if (session == null) {
        if (compact && game.installed) {
          return DownloadButton('Play', 'play_arrow', () => _start(context), title: game.name);
        }
        return CssButton(
          label: game.installed ? 'Play' : 'Install',
          icon: game.installed ? 'play_arrow' : 'download',
          kind: CssButtonKind.filled,
          onTap: game.installed ? () => _start(context) : onInstall,
        );
      }
      return ValueListenableBuilder(
        valueListenable: session.phase,
        builder: (context, phase, _) {
          if (phase == _Phase.starting) {
            return CssButton(
              label: 'Launching…',
              kind: CssButtonKind.filled,
              enabled: false,
              onTap: null,
            );
          }
          if (phase == _Phase.running) {
            return CssButton(
              label: 'Stop',
              kind: CssButtonKind.filled,
              onTap: () => _stop(context, session, force: false),
            );
          }
          return ValueListenableBuilder(
            valueListenable: session.killReady,
            builder: (context, ready, _) => CssButton(
              label: 'Kill',
              kind: CssButtonKind.filled,
              enabled: ready,
              onTap: ready ? () => _stop(context, session, force: true) : null,
            ),
          );
        },
      );
    },
  );
}
