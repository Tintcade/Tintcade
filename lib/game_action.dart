import 'package:material_ui/material_ui.dart';

import 'game_library.dart';
import 'game_process.dart';
import 'notifications.dart';
import 'platform.dart';
import 'widgets.dart';

enum _Phase { starting, running, stopping }

class _Session {
  final phase = ValueNotifier(_Phase.starting);
  GameProcess? process;
}

final _sessions = ValueNotifier(<int, _Session>{});

class GameAction extends StatelessWidget {
  const GameAction({
    super.key,
    required this.game,
    required this.onStatus,
    this.launch = startGame,
  });
  final Game game;
  final Future<GameProcess> Function(Game) launch;
  int get _key => game.epic?.installPath != null ? game.epic!.id : game.id;
  final ValueChanged<String> onStatus;

  Future<void> _start() async {
    if (_sessions.value.containsKey(_key)) return;
    final session = _Session();
    _sessions.value = {..._sessions.value, _key: session};
    try {
      onStatus('');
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
      onStatus(message);
      notifications.notify(
        title: game.name,
        body: message,
        icon: message.startsWith('Opened ') ? 'play_arrow' : 'error',
      );
    } finally {
      _sessions.value = {..._sessions.value}..remove(_key);
    }
  }

  Future<void> _stop(BuildContext context, _Session session) async {
    final force = session.phase.value == _Phase.stopping;
    if (force) {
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
    session.phase.value = _Phase.stopping;
    try {
      if (!await session.process!.signal(force) &&
          _sessions.value[_key] == session) {
        onStatus('Could not signal the game process.');
        notifications.notify(
          title: game.name,
          body: 'Could not signal the game process.',
          icon: 'error',
        );
      }
    } catch (error) {
      final message = errorText(error);
      onStatus(message);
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
        builder: (context, phase, _) => CssButton(
          label: switch (phase) {
            _Phase.starting => 'Starting…',
            _Phase.running => 'Stop',
            _Phase.stopping => 'Kill',
          },
          kind: CssButtonKind.filled,
          enabled: phase != _Phase.starting,
          onTap: () => _stop(context, session),
        ),
      );
    },
  );
}
