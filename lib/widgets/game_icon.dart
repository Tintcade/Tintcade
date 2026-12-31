import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../game_library.dart';
import '../steam.dart' show steamIconUrl;
import '../tokens.dart';
import 'cover.dart';

/// The small icon of a game, or a small cover when it has none.
class GameIcon extends StatefulWidget {
  GameIcon(this.game, {this.padding = 3, this.labelSize = 16})
      : super(key: ValueKey(game.id));

  final Game game;
  final double padding;
  final double labelSize;

  @override
  State<GameIcon> createState() => _GameIconState();
}

class _GameIconState extends State<GameIcon> {
  bool _failed = false;

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final icon = switch ((game.art.icon, game.steamId)) {
      (final icon?, _) when icon.isNotEmpty => icon,
      (_, final appid?) => steamIconUrl(appid),
      _ => null,
    };
    if (icon == null || _failed) {
      return Cover(game: game, radius: S.s, labelSize: widget.labelSize);
    }
    return CssBox(
      'search-icon',
      padding: EdgeInsets.all(widget.padding),
      decoration: BoxDecoration(
        color: widget.padding > 0 ? C.surfaceContainerHighest : null,
        borderRadius: BorderRadius.circular(S.s),
      ),
      child: ArtImage(
        url: icon,
        fit: BoxFit.contain,
        onFailed: () => setState(() => _failed = true),
      ),
    );
  }
}
