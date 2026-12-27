import 'package:material_ui/material_ui.dart';

import '../game_library.dart';
import '../tokens.dart';
import '../widgets.dart';

const libraryFilters = ['All', 'Steam', 'Epic Games', 'Local', 'Favorites'];

class LibraryView extends StatefulWidget {
  const LibraryView({
    super.key,
    required this.games,
    required this.loaded,
    required this.steamError,
    required this.loadError,
    required this.filter,
    required this.setFilter,
    required this.onOpen,
    required this.scrollController,
  });

  final List<Game> games;
  final bool loaded;
  final String steamError;
  final String loadError;
  final String filter;
  final ValueChanged<String> setFilter;
  final void Function(int id, String trigger) onOpen;
  final ScrollController scrollController;

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<LibraryView> {
  List<Game> get _shown {
    if (widget.filter == 'All') return widget.games;
    return widget.games.where((game) {
      if (widget.filter == 'Favorites') return game.favorite;
      if (widget.filter == 'Epic Games') return game.stores.contains('Epic');
      return game.stores.contains(widget.filter);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final labelSize = clampNum(0.022 * viewportWidth, 22, 34);

    return CustomScrollView(
      controller: widget.scrollController,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(L.margin, 24, L.margin, 0),
          sliver: SliverList.list(
            children: [
              Text(
                'Library',
                style: gs(32,
                    weight: 500,
                    lineHeight: 1.2,
                    letterSpacingEm: -0.035,
                    color: C.onSurface),
              ),
              const SizedBox(height: 20),
              if (widget.loadError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(
                    'Could not load the library. ${widget.loadError}',
                    style: gs(16),
                  ),
                ),
              if (widget.steamError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(widget.steamError, style: gs(16)),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final name in libraryFilters)
                    ChipButton(
                      label: name,
                      selected: widget.filter == name,
                      onTap: () => widget.setFilter(name),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              if (!widget.loaded)
                Text(
                  'Loading games…',
                  style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
                )
              else if (shown.isEmpty)
                Text(
                  widget.games.isEmpty
                      ? 'Your library is empty. Connect Steam or enable Epic library sync in Stores, or add a game.'
                      : 'No games match this filter.',
                  style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
                ),
            ],
          ),
        ),
        if (widget.loaded && shown.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(L.margin, 0, L.margin, 32),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                const spacing = 16.0;
                final itemWidth =
                    (constraints.crossAxisExtent - spacing * 5) / 6;
                final itemHeight = itemWidth * 4 / 3 + 29;
                return SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 6,
                    crossAxisSpacing: spacing,
                    mainAxisSpacing: 20,
                    mainAxisExtent: itemHeight,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final game = shown[index];
                      return RepaintBoundary(
                        child: _LibraryItem(
                          game: game,
                          labelSize: labelSize,
                          onTap: () =>
                              widget.onOpen(game.id, 'library-${game.id}'),
                        ),
                      );
                    },
                    childCount: shown.length,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _LibraryItem extends StatelessWidget {
  const _LibraryItem({
    required this.game,
    required this.labelSize,
    required this.onTap,
  });

  final Game game;
  final double labelSize;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      focusRadius: S.l,
      builder: (context, state) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 3 / 4,
              child: Stack(fit: StackFit.expand, children: [
                Cover(game: game, radius: S.l, labelSize: labelSize,
                    hovered: state.hovered, pressed: state.pressed),
                if (game.store != 'Local')
                  Positioned(top: 6, right: 6, child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(color: C.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(S.m)),
                    child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
                      for (final store in game.stores) StoreIcon(store, size: 20),
                    ]),
                  )),
              ]),
            ),
            const SizedBox(height: 8),
            Text(
              game.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: gs(14,
                  weight: 500, lineHeight: 20 / 14, color: C.onSurface),
            ),
          ],
        );
      },
    );
  }
}

class DownloadsView extends StatelessWidget {
  const DownloadsView({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Downloads',
          style: gs(32,
              weight: 500,
              lineHeight: 1.2,
              letterSpacingEm: -0.035,
              color: C.onSurface),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: C.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(S.xl),
          ),
          child: Text(
            'Nothing here yet.',
            style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}
