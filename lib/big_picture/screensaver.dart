import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../game_library.dart';
import '../tokens.dart';

/// The art of the user's games, one after the other, while nobody plays.
class BigScreensaver extends StatefulWidget {
  const BigScreensaver({super.key, required this.games});

  final List<Game> games;

  @override
  State<BigScreensaver> createState() => _BigScreensaverState();
}

class _BigScreensaverState extends State<BigScreensaver> {
  late final List<Game> _games;
  int _index = 0;
  late final Timer _next;

  @override
  void initState() {
    super.initState();
    _games = [
      for (final game in recentGames(widget.games, 30))
        if ((game.art.background ?? '').isNotEmpty) game,
    ]..shuffle(Random());
    _next = Timer.periodic(
      const Duration(seconds: 15),
      (_) => setState(() => _index++),
    );
  }

  @override
  void dispose() {
    _next.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final game = _games.isEmpty ? null : _games[_index % _games.length];
    // Nothing stays in one place, for the sake of the screen.
    final corner = _index.isEven ? Alignment.bottomLeft : Alignment.bottomRight;
    return CssBox(
      'big-screensaver',
      decoration: const BoxDecoration(color: Colors.black),
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 1600),
            child: game == null
                ? const SizedBox.expand()
                : SizedBox.expand(
                    key: ValueKey(_index),
                    child: ArtImage(url: game.art.background!, scaled: false),
                  ),
          ),
          Align(
            alignment: corner,
            child: Padding(
              padding: const EdgeInsets.all(56),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: corner == Alignment.bottomLeft
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.end,
                children: [
                  const BigClock(size: 64),
                  if (game != null)
                    CssText.raw(
                      game.name,
                      style: gs(22, lineHeight: 1.4, color: C.onSurface),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class BigClock extends StatefulWidget {
  const BigClock({super.key, this.size = 20});

  final double size;

  @override
  State<BigClock> createState() => _BigClockState();
}

class _BigClockState extends State<BigClock> {
  Timer? _next;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  void _wait() => _next = Timer(
        Duration(seconds: 60 - DateTime.now().second),
        () => setState(_wait),
      );

  @override
  void dispose() {
    _next?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return CssText(
      '${'${now.hour}'.padLeft(2, '0')}:${'${now.minute}'.padLeft(2, '0')}',
      style: gs(widget.size, weight: 600, color: C.onSurface),
    );
  }
}
