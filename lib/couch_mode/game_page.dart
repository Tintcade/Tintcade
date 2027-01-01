import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../game_action.dart';
import '../game_detail/achievement_sets.dart' show achievementStores;
import '../game_library.dart';
import '../pages/recordings.dart' show showRecordings;
import '../pages/screenshots.dart';
import '../shelves.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'game_extras.dart';
import 'tile.dart';

/// A game over its own picture, ready to be played.
class GamePage extends StatefulWidget {
  const GamePage({
    super.key,
    required this.game,
    required this.onInstall,
    required this.onUpdate,
    required this.onFavorite,
    required this.onOptions,
  });

  final Game game;
  final VoidCallback onInstall;
  final VoidCallback onUpdate;
  final VoidCallback onFavorite;
  final VoidCallback onOptions;

  @override
  State<GamePage> createState() => _GamePageState();
}

class _GamePageState extends State<GamePage> {
  bool _noLogo = false;
  late final _game = ValueNotifier(widget.game);

  @override
  void didUpdateWidget(covariant GamePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _game.value = widget.game;
    });
  }

  @override
  void dispose() {
    _game.dispose();
    super.dispose();
  }

  Widget _extra(String label, String icon, VoidCallback onTap) => CssButton(
        label: label,
        icon: icon,
        kind: CssButtonKind.text,
        onTap: onTap,
      );

  Widget _title(Game game) {
    final logo = game.art.logo ?? '';
    if (logo.isEmpty || _noLogo) {
      return CssText.raw(
        game.name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: gs(56,
            weight: 700,
            lineHeight: 1.12,
            letterSpacingEm: -.02,
            color: C.onSurface),
      );
    }
    return SizedBox(
      width: 480,
      height: 170,
      child: ArtImage(
        url: logo,
        fit: BoxFit.contain,
        alignment: Alignment.bottomLeft,
        trimTransparent: true,
        onFailed: () => setState(() => _noLogo = true),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final done = game.achievements;
    final facts = [
      if (playedLine(game) case final line when line.isNotEmpty) line,
      if (done != null && done.length >= 2 && done[1] > 0)
        '${done[0]} of ${done[1]} achievements',
      if (game.size case final size? when game.installed && size.isNotEmpty)
        size,
    ].join('  ·  ');
    return Stack(
      fit: StackFit.expand,
      children: [
        BigBackdrop(game: game),
        Padding(
          padding: const EdgeInsets.fromLTRB(72, 72, 72, 76),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: SizedBox(
              width: 760,
              child: RiseIn(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _title(game),
                    const SizedBox(height: 18),
                    if (facts.isNotEmpty)
                      CssText(facts,
                          style: gs(18,
                              weight: 500,
                              lineHeight: 1.4,
                              color: C.onSurface)),
                    if (game.genres.isNotEmpty)
                      CssText(game.genres.take(5).join(', '),
                          style: gs(16,
                              lineHeight: 1.5, color: C.onSurfaceVariant)),
                    if (game.description.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      CssText.raw(
                        game.description,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: gs(17, lineHeight: 1.5, color: C.onSurface),
                      ),
                    ],
                    const SizedBox(height: 26),
                    Wrap(
                      spacing: 16,
                      runSpacing: 16,
                      children: [
                        // The desktop's own buttons, only larger.
                        SizedBox(
                          height: 58,
                          child: FittedBox(
                            child: GameAction(
                              game: game,
                              onInstall: widget.onInstall,
                              onUpdate: widget.onUpdate,
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 58,
                          child: FittedBox(
                            child: CssButton(
                              label: shelves.isFavorite(game)
                                  ? 'Remove from favorites'
                                  : 'Add to favorites',
                              icon: 'favorite',
                              kind: CssButtonKind.tonal,
                              onTap: widget.onFavorite,
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 58,
                          child: FittedBox(
                            child: CssButton(
                              label: 'Options',
                              icon: 'settings',
                              kind: CssButtonKind.tonal,
                              onTap: widget.onOptions,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (achievementStores(game).isNotEmpty)
                          _extra('Achievements', 'emoji_events',
                              () => unawaited(showAchievements(context, _game))),
                        _extra(
                          'Screenshots',
                          'photo_library',
                          () => unawaited(showScreenshots(
                            context,
                            () => loadScreenshots(const [], only: game),
                          )),
                        ),
                        _extra('Recordings', 'movie',
                            () => unawaited(showRecordings(context, game: game))),
                        if (game.steamId != null)
                          _extra('News', 'newspaper',
                              () => unawaited(showNews(context, [game], each: 5))),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
