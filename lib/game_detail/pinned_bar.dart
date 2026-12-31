import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_action.dart';
import '../game_library.dart';
import '../tokens.dart';
import '../widgets.dart';

/// The game and its button, at the top once the page was scrolled past them.
class PinnedGame extends StatefulWidget {
  const PinnedGame({
    super.key,
    required this.game,
    required this.scroll,
    this.onInstall,
    this.onUpdate,
    this.after = 330,
  });

  final Game game;
  final ScrollController scroll;
  final VoidCallback? onInstall;
  final VoidCallback? onUpdate;

  /// How far that is.
  final double after;

  @override
  State<PinnedGame> createState() => _PinnedGameState();
}

class _PinnedGameState extends State<PinnedGame> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    widget.scroll.addListener(_look);
  }

  @override
  void didUpdateWidget(PinnedGame old) {
    super.didUpdateWidget(old);
    if (old.scroll == widget.scroll) return;
    old.scroll.removeListener(_look);
    widget.scroll.addListener(_look);
  }

  @override
  void dispose() {
    widget.scroll.removeListener(_look);
    super.dispose();
  }

  void _look() {
    final scroll = widget.scroll;
    final shown = scroll.hasClients && scroll.offset > widget.after;
    if (shown != _shown) setState(() => _shown = shown);
  }

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
    return ClipRect(
      child: IgnorePointer(
        ignoring: !_shown,
        child: ExcludeFocus(
          excluding: !_shown,
          child: ExcludeSemantics(
            excluding: !_shown,
            child: AnimatedSlide(
              offset: Offset(0, _shown ? 0 : -1.1),
              duration: duration,
              curve: M.emphasized,
              child: AnimatedOpacity(
                opacity: _shown ? 1 : 0,
                duration: duration,
                child: _bar(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bar() => Padding(
        padding: const EdgeInsets.fromLTRB(L.margin, 6, L.margin, 6),
        child: CssBox(
          'pinned-game',
          height: 60,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: C.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(S.xl),
            boxShadow: [
              BoxShadow(
                color: fade(C.scrim, .3),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            spacing: 12,
            children: [
              SizedBox.square(dimension: 36, child: GameIcon(widget.game)),
              Expanded(
                child: CssText.raw(
                  widget.game.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(18, weight: 600, color: C.onSurface),
                ),
              ),
              GameAction(
                game: widget.game,
                onInstall: widget.onInstall,
                onUpdate: widget.onUpdate,
              ),
            ],
          ),
        ),
      );
}
