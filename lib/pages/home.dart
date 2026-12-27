import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../config.dart';
import '../game_action.dart';
import '../game_detail.dart';
import '../game_library.dart';
import '../tokens.dart';
import '../widgets.dart';

class HomeView extends StatefulWidget {
  const HomeView({
    super.key,
    required this.config,
    required this.current,
    required this.games,
    required this.onOpen,
    required this.onNavigate,
  });

  final Config config;
  final Game? current;
  final List<Game> games;
  final void Function(int id, String trigger) onOpen;
  final ValueChanged<String> onNavigate;

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  String _status = '';
  String? _failedHeroLogo;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }



  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    final stores = [
      for (final entry in widget.config.stores)
        (
          entry,
          storeLabel(entry),
          widget.games.where((game) => game.stores.contains(entry)).length,
        ),
    ];
    final recent = widget.games
        .where((game) => game.lastPlayed != null && game.lastPlayed!.isNotEmpty)
        .take(5)
        .toList();

    Widget heroCard;
    if (current != null) {
      heroCard = _hero(
        overline: 'Continue playing',
        title: current.name,
        meta: current.stores.map(storeLabel).join(' · ') +
            (current.lastPlayed != null && current.lastPlayed!.isNotEmpty
                ? ' · Last played ${current.lastPlayed}'
                : ''),
        actions: [
          GameAction(game: current, onStatus: (message) {
            if (!mounted || widget.current?.id != current.id) return;
            _timer?.cancel();
            setState(() => _status = message);
            if (message.isNotEmpty) {
              _timer = Timer(const Duration(seconds: 4), () {
                if (mounted) setState(() => _status = '');
              });
            }
          }),
          CssButton(
            label: 'Details',
            kind: CssButtonKind.outlineLight,
            onTap: () => widget.onOpen(current.id, 'hero-details'),
          ),
        ],
        status: _status,
        background: current.art.background ??
            current.art.wide ??
            current.art.cover,
        logo: current.art.logo,
      );
    } else {
      heroCard = _hero(
        overline: 'Your library',
        title: 'No games yet',
        meta: 'Connect Steam or enable Epic library sync in Stores, or add a game.',
        actions: [
          CssButton(
            label: 'Log in to Steam',
            kind: CssButtonKind.filled,
            onTap: () => widget.onNavigate('Stores'),
          ),
          CssButton(
            label: 'Add a game',
            kind: CssButtonKind.outlineLight,
            onTap: () => widget.onNavigate('Add game'),
          ),
        ],
        status: '',
      );
    }

    final storesCard = Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Your stores',
            style: gs(22, weight: 500, lineHeight: 1.3, color: C.onSurface),
          ),
          if (stores.isNotEmpty) ...[
            const SizedBox(height: 16),
            for (var i = 0; i < stores.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _storeItem(stores[i].$2, stores[i].$3),
            ],
          ] else ...[
            const SizedBox(height: 8),
            Text(
              'No stores connected yet.',
              style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Home',
          style: gs(32,
              weight: 500,
              lineHeight: 1.2,
              letterSpacingEm: -0.035,
              color: C.onSurface),
        ),
        const SizedBox(height: 20),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: heroCard),
              const SizedBox(width: 24),
              SizedBox(width: 320, child: storesCard),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: Text(
                'Recently played',
                style: gs(22, weight: 500, lineHeight: 1.3, color: C.onSurface),
              ),
            ),
            CssButton(
              label: 'See all',
              kind: CssButtonKind.text,
              onTap: () => widget.onNavigate('Library'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (recent.isNotEmpty)
          Row(
            children: [
              for (var i = 0; i < recent.length; i++) ...[
                if (i > 0) const SizedBox(width: 16),
                Expanded(
                  child: _GameCard(
                    game: recent[i],
                    keyId: 'recent-${recent[i].id}',
                    wide: true,
                    onTap: () =>
                        widget.onOpen(recent[i].id, 'recent-${recent[i].id}'),
                    semanticLabel: 'Details for ${recent[i].name}',
                  ),
                ),
              ],
            ],
          )
        else
          Text(
            'No recently played games yet.',
            style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
          ),
      ],
    );
  }

  Widget _hero({
    required String overline,
    required String title,
    required String meta,
    required List<Widget> actions,
    required String status,
    String? background,
    String? logo,
  }) {
    if (background != null && background.isNotEmpty) {
      return _artHero(
        overline: overline,
        title: title,
        meta: meta,
        actions: actions,
        status: status,
        background: background,
        logo: logo,
      );
    }
    return Container(
      constraints: const BoxConstraints(minHeight: 228),
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
      decoration: BoxDecoration(
        color: C.primaryContainer,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: IntrinsicHeight(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              overline,
              style: gs(14,
                  weight: 500, lineHeight: 20 / 14, color: C.onPrimaryContainer),
            ),
            const SizedBox(height: 2),
            Text(
              title,
              style: gs(45,
                  weight: 600,
                  lineHeight: 1.05,
                  letterSpacingEm: -0.02,
                  color: C.onPrimaryContainer),
            ),
            const SizedBox(height: 6),
            Text(
              meta,
              style: gs(15, lineHeight: 22 / 15, color: C.onPrimaryContainer),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.only(top: 20),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: actions,
              ),
            ),
            if (status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  status,
                  style: gs(14,
                      lineHeight: 20 / 14, color: C.onPrimaryContainer),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _artHero({
    required String overline,
    required String title,
    required String meta,
    required List<Widget> actions,
    required String status,
    required String background,
    String? logo,
  }) {
    final logoUrl =
        logo != null && logo.isNotEmpty && _failedHeroLogo != logo ? logo : null;
    return Container(
      constraints: const BoxConstraints(minHeight: 228),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: IntrinsicHeight(
        child: Stack(
          children: [
            Positioned.fill(child: ArtImage(url: background, fit: BoxFit.cover)),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerRight,
                    end: Alignment.centerLeft,
                    stops: const [0.0, 0.35, 0.70, 1.0],
                    colors: [
                      Colors.transparent,
                      fade(C.surfaceContainerHigh, 0.30),
                      fade(C.surfaceContainerHigh, 0.90),
                      C.surfaceContainerHigh,
                    ],
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 12, 22, 12),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: 0.44,
                    heightFactor: 1.0,
                    child: logoUrl != null
                        ? ArtImage(
                            url: logoUrl,
                            fit: BoxFit.contain,
                            alignment: Alignment.centerRight,
                            onFailed: () {
                              if (mounted) {
                                setState(() => _failedHeroLogo = logo);
                              }
                            },
                          )
                        : Align(
                            alignment: Alignment.centerRight,
                            child: Text(
                              title,
                              textAlign: TextAlign.right,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: gs(28,
                                  weight: 600,
                                  lineHeight: 1.1,
                                  letterSpacingEm: -0.02,
                                  color: C.onSurface),
                            ),
                          ),
                  ),
                ),
              ),
            ),
            FractionallySizedBox(
              widthFactor: 0.64,
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(32, 24, 0, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      overline,
                      style: gs(40,
                          weight: 600,
                          lineHeight: 1.05,
                          letterSpacingEm: -0.02,
                          color: C.onSurface),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(19,
                          weight: 600, lineHeight: 24 / 19, color: C.onSurface),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: gs(14,
                          lineHeight: 20 / 14, color: C.onSurfaceVariant),
                    ),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: actions,
                      ),
                    ),
                    if (status.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          status,
                          style: gs(14,
                              lineHeight: 20 / 14, color: C.onSurfaceVariant),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _storeItem(String name, int count) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: C.surfaceContainerLow,
        borderRadius: BorderRadius.circular(S.m),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: C.surfaceContainerHighest,
              shape: BoxShape.circle,
            ),
            child: StoreIcon(name == 'Epic Games' ? 'Epic' : name, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  style: gs(15,
                      weight: 600, lineHeight: 20 / 15, color: C.onSurface),
                ),
                Text(
                  '$count games',
                  style: gs(13,
                      lineHeight: 18 / 13, color: C.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GameCard extends StatefulWidget {
  const _GameCard({
    required this.game,
    required this.keyId,
    required this.wide,
    required this.onTap,
    this.semanticLabel,
  });

  final Game game;
  final String keyId;
  final bool wide;
  final VoidCallback onTap;
  final String? semanticLabel;

  @override
  State<_GameCard> createState() => _GameCardState();
}

class _GameCardState extends State<_GameCard> {
  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: widget.onTap,
      focusRadius: S.l,
      semanticLabel: widget.semanticLabel,
      builder: (context, state) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Cover(
                game: widget.game,
                wide: widget.wide,
                radius: S.l,
                labelSize: 26,
                hovered: state.hovered,
                pressed: state.pressed,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.game.name,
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
