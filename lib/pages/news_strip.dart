import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../easings.dart';
import '../game_library.dart';
import '../notifications.dart' show notificationAge;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'reader.dart';

/// What it is called, also among the lists the library keeps open.
const newsHeading = 'What\'s new';

/// What is new in the games played last. It is only asked for once opened.
class NewsStrip extends StatefulWidget {
  const NewsStrip({
    super.key,
    required this.games,
    required this.open,
    required this.onOpen,
    this.load = steamNews,
    this.followed = const [],
  });

  /// Games the user follows, theirs or not.
  final List<int> followed;

  final bool open;
  final ValueChanged<bool> onOpen;

  final List<Game> games;
  final Future<List<SteamNews>> Function(Iterable<int> appids) load;

  @override
  State<NewsStrip> createState() => _NewsStripState();
}

class _NewsStripState extends State<NewsStrip> {
  /// Null until they were loaded.
  List<SteamNews>? _news;
  List<Game> _asked = const [];
  Set<int> _askedIds = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant NewsStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.open != oldWidget.open ||
        !identical(oldWidget.games, widget.games) ||
        !listEquals(oldWidget.followed, widget.followed)) {
      _load();
    }
  }

  List<Game> _recent() => recentGames(
        [
          for (final game in widget.games)
            if (game.installed && game.steamId != null) game,
        ],
        4,
      );

  Future<void> _load() async {
    if (!widget.open) return;
    final games = _recent();
    final appids = {
      for (final game in games) game.steamId!,
      ...widget.followed.take(12),
    };
    if (appids.isEmpty || setEquals(appids, _askedIds)) return;
    _askedIds = appids;
    _asked = games;
    var news = const <SteamNews>[];
    try {
      news = await widget.load(appids);
    } catch (_) {
      // Asked again the next time it is opened.
      if (identical(_askedIds, appids)) _askedIds = const {};
    }
    if (mounted) setState(() => _news = news.take(8).toList());
  }

  Widget _items(List<SteamNews> news) => ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: news.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final item = news[index];
          final game =
              _asked.where((game) => game.steamId == item.appid).firstOrNull;
          return SizedBox(
            width: 300,
            child: NewsItem(
              news: item,
              game: game?.name ?? '',
              picture: item.image.isEmpty ? game?.art.wide : item.image,
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    if (!widget.open && _recent().isEmpty && widget.followed.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Pressable(
            onTap: () => widget.onOpen(!widget.open),
            focusRadius: S.full,
            semanticLabel: newsHeading,
            builder: (context, state) => CssBox(
              'news-toggle',
              height: 36,
              padding: const EdgeInsets.fromLTRB(16, 0, 10, 0),
              decoration: BoxDecoration(
                color: mix(
                  C.onSurface,
                  state.pressed ? .12 : state.hovered ? .08 : 0,
                  C.surfaceContainerHigh,
                ),
                borderRadius: BorderRadius.circular(S.full),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CssText(newsHeading,
                      style: gs(14, weight: 500, color: C.onSurface)),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: widget.open ? .25 : 0,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 320),
                    curve: easeOutBack,
                    child: SymbolIcon('chevron_right',
                        size: 20, color: C.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          if (widget.open) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 76,
              child: switch (_news) {
                final news? when news.isNotEmpty => _items(news),
                final news => Align(
                    alignment: Alignment.centerLeft,
                    child: CssText(
                      news == null && _recent().isNotEmpty
                          ? 'Loading…'
                          : 'Nothing new in the games you played last.',
                      style: gs(14, color: C.onSurfaceVariant),
                    ),
                  ),
              },
            ),
          ],
        ],
      ),
    );
  }
}

class NewsItem extends StatelessWidget {
  const NewsItem({super.key, required this.news, this.game = '', this.picture});

  final SteamNews news;
  final String game;
  final String? picture;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: () => unawaited(openInside(context, news.url)),
        focusRadius: S.l,
        semanticLabel: news.title,
        builder: (context, state) => CssBox('news-item',
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: mix(
              C.onSurface,
              state.pressed ? .12 : state.hovered ? .08 : 0,
              C.surfaceContainerHigh,
            ),
            borderRadius: BorderRadius.circular(S.l),
          ),
          child: Row(
            children: [
              if (picture case final url? when url.isNotEmpty)
                SizedBox(
                  width: 96,
                  height: 76,
                  child: ArtImage(url: url, fit: BoxFit.cover),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CssText.raw(
                        news.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: gs(14,
                            weight: 500, lineHeight: 18 / 14, color: C.onSurface),
                      ),
                      const SizedBox(height: 2),
                      CssText(
                        [
                          if (game.isNotEmpty) game,
                          notificationAge(
                            DateTime.fromMillisecondsSinceEpoch(
                              news.date * 1000,
                            ),
                            DateTime.now(),
                          ),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(12, color: C.onSurfaceVariant),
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
