import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/steam_loader.dart';

/// Asks for a place in the playtest of a game.
class PlaytestCard extends StatefulWidget {
  const PlaytestCard({
    super.key,
    required this.appid,
    required this.playtest,
    required this.title,
    this.asked = steamPlaytestAsked,
    this.ask = askForPlaytest,
  });

  final int appid;
  final int playtest;
  final String title;
  final Future<bool> Function(int game, int playtest) asked;
  final Future<void> Function(int game, int playtest) ask;

  @override
  State<PlaytestCard> createState() => _PlaytestCardState();
}

class _PlaytestCardState extends State<PlaytestCard> {
  bool _asked = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final asked = await widget.asked(widget.appid, widget.playtest);
      if (mounted) setState(() => _asked = asked);
    } catch (_) {
      // Asking tells what is wrong.
    }
  }

  Future<void> _ask() async {
    setState(() => _busy = true);
    final done = await steamChange(
        widget.title, () => widget.ask(widget.appid, widget.playtest));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _asked = _asked || done;
    });
  }

  @override
  Widget build(BuildContext context) => CssBox(
        'playtest',
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.l),
        ),
        child: Row(
          spacing: 12,
          children: [
            Expanded(
              child: CssText(
                _asked
                    ? 'You asked to join the playtest. Steam tells you when '
                        'you can play.'
                    : 'Join the playtest of ${widget.title}',
                style: gs(16, weight: 500, lineHeight: 1.4, color: C.onSurface),
              ),
            ),
            CssButton(
              label: _asked
                  ? 'Asked'
                  : _busy
                      ? 'Asking…'
                      : 'Ask to join',
              kind: CssButtonKind.tonal,
              enabled: !_asked && !_busy,
              onTap: () => unawaited(_ask()),
            ),
          ],
        ),
      );
}
