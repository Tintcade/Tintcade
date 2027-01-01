import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_detail/achievements_dialog.dart';
import '../game_library.dart';
import '../pages/dialogs/sheet_dialog.dart';
import '../pages/news_strip.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';

Future<void> showAchievements(BuildContext context, ValueNotifier<Game> game) =>
    showDialog<void>(
      context: context,
      barrierColor: fade(C.scrim, .7),
      builder: (_) => PopDialog(
        backgroundColor: C.surfaceContainer,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.xl)),
        insetPadding: const EdgeInsets.all(24),
        child: SizedBox(
          width: 860,
          height: 656,
          child: AchievementsDialog(game: game),
        ),
      ),
    );

Future<void> showNews(
  BuildContext context,
  List<Game> games, {
  int each = 3,
}) =>
    showDialog<void>(
      context: context,
      barrierColor: fade(C.scrim, .7),
      builder: (_) => NewsDialog(games: games, each: each),
    );

class NewsDialog extends StatefulWidget {
  const NewsDialog({super.key, required this.games, this.each = 3, this.load});

  final List<Game> games;
  final int each;
  final Future<List<SteamNews>> Function(Iterable<int> appids)? load;

  @override
  State<NewsDialog> createState() => _NewsDialogState();
}

class _NewsDialogState extends State<NewsDialog> {
  List<SteamNews>? _news;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final appids = [for (final game in widget.games) ?game.steamId];
    var news = const <SteamNews>[];
    try {
      news = await (widget.load?.call(appids) ??
          steamNews(appids, each: widget.each));
    } catch (_) {
      news = const [];
    }
    if (mounted) setState(() => _news = news);
  }

  @override
  Widget build(BuildContext context) {
    final news = _news;
    final single = widget.games.length == 1;
    return SheetDialog(
      title: single ? 'News of ${widget.games.single.name}' : newsHeading,
      width: 860,
      children: [
        Expanded(
          child: news == null || news.isEmpty
              ? CssText(
                  news == null ? 'Loading…' : 'There is no news yet.',
                  style: gs(15, lineHeight: 1.5, color: C.onSurfaceVariant),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(5),
                  itemCount: news.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final item = news[index];
                    final game = widget.games
                        .where((game) => game.steamId == item.appid)
                        .firstOrNull;
                    return SizedBox(
                      height: 76,
                      child: NewsItem(
                        news: item,
                        game: single ? '' : game?.name ?? '',
                        picture:
                            item.image.isEmpty ? game?.art.wide : item.image,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
