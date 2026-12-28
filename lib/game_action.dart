import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'game_library.dart';
import 'game_process.dart';
import 'notifications.dart';
import 'platform.dart';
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
  });
  final Game game;
  final Future<GameProcess> Function(Game) launch;
  int get _key => _sessionKey(game);

  Future<void> _start() async {
    if (_sessions.value.containsKey(_key)) return;
    final session = _Session();
    _sessions.value = {..._sessions.value, _key: session};
    try {
      final process = await launch(game);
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
        return CssButton(
          label: game.installed ? 'Play' : 'Install',
          icon: game.installed ? 'play_arrow' : 'download',
          kind: CssButtonKind.filled,
          onTap: _start,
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
