import 'package:material_ui/material_ui.dart';

import '../game_library.dart';
import '../tokens.dart';
import '../widgets.dart';

const libraryFilters = [
  'All',
  'Installed',
  'Uninstalled',
  'Steam',
  'Epic Games',
  'Local',
  'Favorites',
];

const librarySorts = [
  'Name (A–Z)',
  'Name (Z–A)',
  'Recently played',
  'Playtime',
  'Size on disk',
];

class LibraryView extends StatefulWidget {
  const LibraryView({
    super.key,
    required this.games,
    required this.loaded,
    required this.filter,
    required this.setFilter,
    required this.onOpen,
    required this.scrollController,
    this.showProton = false,
    this.allAccounts,
    this.onAllAccounts,
  });

  /// Whether games of the other Steam accounts are shown; null hides the chip.
  final bool? allAccounts;
  final ValueChanged<bool>? onAllAccounts;
  final List<Game> games;
  final bool loaded;
  final String filter;
  final ValueChanged<String> setFilter;
  final void Function(int id, String trigger) onOpen;
  final ScrollController scrollController;
  final bool showProton;

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<LibraryView> {
  String _sort = librarySorts.first;

  bool _matchesFilter(Game game) {
    switch (widget.filter) {
      case 'All':
        return true;
      case 'Installed':
        return game.installed;
      case 'Uninstalled':
        return !game.installed;
      case 'Favorites':
        return game.favorite;
      case 'Epic Games':
        return game.stores.contains('Epic');
      default:
        return game.stores.contains(widget.filter);
    }
  }

  List<Game> get _shown {
    final games = widget.games.where(_matchesFilter).toList();
    games.sort((a, b) {
      final result = _compareGames(a, b);
      if (result != 0) return result;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return games;
  }

  int _compareGames(Game a, Game b) {
    switch (_sort) {
      case 'Name (Z–A)':
        return b.name.toLowerCase().compareTo(a.name.toLowerCase());
      case 'Recently played':
        return _playedRank(a).compareTo(_playedRank(b));
      case 'Playtime':
        return _playtimeMinutes(b).compareTo(_playtimeMinutes(a));
      case 'Size on disk':
        return _sizeBytes(b).compareTo(_sizeBytes(a));
      default:
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    }
  }

  double _playedRank(Game game) {
    final text = game.lastPlayed?.trim().toLowerCase();
    if (text == null || text.isEmpty) return double.infinity;
    if (text == 'just now') return 0;
    if (text == 'yesterday') return 24 * 60;
    final match = RegExp(r'^(\d+)\s+([a-z]+)').firstMatch(text);
    if (match == null) return double.infinity;
    final value = double.tryParse(match.group(1)!) ?? double.infinity;
    final unit = match.group(2)!;
    if (unit.startsWith('minute')) return value;
    if (unit.startsWith('hour')) return value * 60;
    if (unit.startsWith('day')) return value * 24 * 60;
    if (unit.startsWith('month')) return value * 30 * 24 * 60;
    if (unit.startsWith('year')) return value * 365 * 24 * 60;
    return double.infinity;
  }

  int _playtimeMinutes(Game game) {
    final text = game.playtime ?? '';
    final hours = RegExp(r'(\d+)\s*h').firstMatch(text);
    final minutes = RegExp(r'(\d+)\s*m').firstMatch(text);
    return (int.tryParse(hours?.group(1) ?? '') ?? 0) * 60 +
        (int.tryParse(minutes?.group(1) ?? '') ?? 0);
  }

  double _sizeBytes(Game game) {
    final match = RegExp(r'([\d.]+)\s*(KB|MB|GB|TB)', caseSensitive: false)
        .firstMatch(game.size ?? '');
    if (match == null) return 0;
    final value = double.tryParse(match.group(1)!) ?? 0;
    const factors = {
      'KB': 1024.0,
      'MB': 1024.0 * 1024,
      'GB': 1024.0 * 1024 * 1024,
      'TB': 1024.0 * 1024 * 1024 * 1024,
    };
    return value * (factors[match.group(2)!.toUpperCase()] ?? 1);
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
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final name in libraryFilters)
                          ChipButton(
                            label: name,
                            selected: widget.filter == name,
                            onTap: () => widget.setFilter(name),
                          ),
                        if (widget.allAccounts case final all?)
                          ChipButton(
                            label: 'All accounts',
                            selected: all,
                            onTap: () => widget.onAllAccounts?.call(!all),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  ChoiceButton(
                    options: librarySorts,
                    value: _sort,
                    onChange: (value) => setState(() => _sort = value),
                    width: 190,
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
                          showProton: widget.showProton,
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
    required this.showProton,
    required this.onTap,
  });

  final Game game;
  final double labelSize;
  final bool showProton;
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
                      if (game.steamOwner case final owner?)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 88),
                          child: Text(
                            owner.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: gs(12, weight: 500, color: C.onSurface),
                          ),
                        ),
                    ]),
                  )),
                if (showProton && game.steamId != null)
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: ProtonBadge(appid: game.steamId!),
                  ),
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
