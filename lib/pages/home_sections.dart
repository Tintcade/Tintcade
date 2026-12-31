import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../achievements.dart';
import '../art_cache.dart';
import '../css.dart';
import '../download_queue.dart';
import '../friends.dart';
import '../game_library.dart';
import '../playtime/log.dart';
import '../playtime/stats.dart';
import '../profile_sidebar/parts.dart' show ProfileFriendRow;
import '../steam.dart';
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import '../wish_sales.dart';
import 'friends.dart' show showFriendMenu, steamPersonName;
import 'news_strip.dart' show NewsItem;
import 'reader.dart';
import 'statistics.dart' show PlayedChart, openStatistics, playedText;
import 'store_offer_card.dart';

/// What the home page can show, by the name it has in the settings.
const homeSections = {
  'friends': 'Friends online',
  'downloads': 'Current download',
  'recent': 'Recently played',
  'week': 'Your week',
  'sales': 'Wishlist sales',
  'achievements': 'New achievements',
  'news': 'News',
  'stores': 'Your stores',
};

/// A heading with what belongs below it.
class HomeSection extends StatelessWidget {
  const HomeSection({
    super.key,
    required this.title,
    required this.child,
    this.action = '',
    this.onAction,
    this.order = 0,
  });

  final String title;
  final Widget child;
  final String action;
  final VoidCallback? onAction;
  final int order;

  @override
  Widget build(BuildContext context) => RiseIn(
        order: order,
        child: Padding(
          padding: const EdgeInsets.only(top: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 40,
                child: Row(
                  children: [
                    Expanded(
                      child: CssText(
                        title,
                        style: gs(22,
                            weight: 500, lineHeight: 1.3, color: C.onSurface),
                      ),
                    ),
                    if (onAction != null)
                      CssButton(
                        label: action,
                        kind: CssButtonKind.text,
                        onTap: onAction,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              child,
            ],
          ),
        ),
      );
}

/// Who is there right now, those who play first.
class HomeFriends extends StatelessWidget {
  const HomeFriends({super.key, required this.model, required this.onAll});

  final FriendsModel model;
  final VoidCallback onAll;

  static List<SteamPerson> around(FriendsModel model) {
    final there = [
      for (final person in model.people?.friends ?? const <SteamPerson>[])
        if (person.playing || person.status != 'Offline') person,
    ];
    return there
      ..sort((a, b) => a.playing != b.playing
          ? (a.playing ? -1 : 1)
          : steamPersonName(a)
              .toLowerCase()
              .compareTo(steamPersonName(b).toLowerCase()));
  }

  @override
  Widget build(BuildContext context) {
    final there = around(model);
    return CssBox(
      'home-friends',
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 10),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Row(
              children: [
                Expanded(
                  child: CssText(
                    'Friends online',
                    style: gs(18,
                        weight: 500, lineHeight: 1.3, color: C.onSurface),
                  ),
                ),
                CssButton(
                  label: there.length > 3 ? 'All ${there.length}' : 'Open',
                  kind: CssButtonKind.text,
                  height: 32,
                  onTap: onAll,
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          for (final person in there.take(3))
            ProfileFriendRow(
              key: ValueKey(person.id),
              name: steamPersonName(person),
              status: model.status(person),
              avatar: model.avatar(person.id),
              unread: model.isUnread(person.id),
              onTap: () => readerLinks.onChat?.call(person.id),
              onMenu: (at) {
                final invite = FriendsModel.inviteOf(person);
                unawaited(showFriendMenu(
                  context,
                  at,
                  id: person.id,
                  onMessage: () => readerLinks.onChat?.call(person.id),
                  onJoin: invite == null
                      ? null
                      : () => unawaited(model.join(invite, person.id)),
                ));
              },
            ),
        ],
      ),
    );
  }
}

/// The download that is on its way.
class HomeDownload extends StatelessWidget {
  const HomeDownload({super.key, required this.queue, required this.onOpen});

  final DownloadQueue queue;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: queue,
        builder: (context, _) {
          final item = queue.active;
          return AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 320),
            curve: M.emphasized,
            alignment: Alignment.topCenter,
            child: item == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 20),
                    child: _card(context, item),
                  ),
          );
        },
      );

  Widget _card(BuildContext context, Download item) => Pressable(
        onTap: onOpen,
        focusRadius: S.xl,
        semanticLabel: 'Downloading ${item.title}',
        builder: (context, state) => CssBox(
          'home-download',
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: mix(
              C.onSurface,
              state.hovered ? .06 : 0,
              C.surfaceContainerHigh,
            ),
            borderRadius: BorderRadius.circular(S.xl),
          ),
          child: Row(
            spacing: 16,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(S.m),
                child: SizedBox(
                  width: 120,
                  height: 56,
                  child: ArtImage(url: item.game.art.wide, fit: BoxFit.cover),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [
                    CssText.raw(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(16, weight: 600, color: C.onSurface),
                    ),
                    LinearProgressIndicator(
                      value: item.progress.fraction ?? 0,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(S.full),
                      trackGap: 0,
                      stopIndicatorRadius: 0,
                      backgroundColor: C.surfaceContainerHighest,
                      color: C.primary,
                    ),
                    CssText(
                      item.detail.isEmpty ? item.progress.phase : item.detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(13, color: C.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              SymbolIcon('chevron_right', size: 22, color: C.onSurfaceVariant),
              const SizedBox(width: 4),
            ],
          ),
        ),
      );
}

/// How much was played this week, with the days as bars.
class HomeWeek extends StatefulWidget {
  const HomeWeek({super.key, required this.games, this.store});

  final List<Game> games;
  final PlaytimeStore? store;

  @override
  State<HomeWeek> createState() => _HomeWeekState();
}

class _HomeWeekState extends State<HomeWeek> {
  PlaytimeLog? _log;

  PlaytimeStore get _store => widget.store ?? playtimeStore;

  @override
  void initState() {
    super.initState();
    _store.addListener(_load);
    unawaited(_load());
  }

  @override
  void dispose() {
    _store.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final log = await _store.read();
      if (mounted) setState(() => _log = log);
    } catch (_) {
      // The page is whole without it.
    }
  }

  @override
  Widget build(BuildContext context) {
    final log = _log;
    if (log == null) return const SizedBox.shrink();
    final now = _store.now();
    final week =
        PlayStats.of(log, widget.games, span: StatsSpan.week, now: now);
    if (week.seconds < 60) return const SizedBox.shrink();
    final most = week.games.firstOrNull;
    return HomeSection(
      title: 'Your week',
      action: 'Statistics',
      onAction: () => unawaited(openStatistics(context, widget.games)),
      child: CssBox(
        'home-week',
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.xl),
        ),
        child: Row(
          spacing: 28,
          children: [
            SizedBox(
              width: 220,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CssText(
                    playedText(week.seconds),
                    style: gs(34,
                        weight: 700, lineHeight: 1.2, color: C.onSurface),
                  ),
                  CssText(
                    'played this week',
                    style: gs(14, color: C.onSurfaceVariant),
                  ),
                  if (most != null) ...[
                    const SizedBox(height: 10),
                    CssText(
                      'Mostly ${most.name}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: gs(14, weight: 600, color: C.onSurface),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: PlayedChart(
                span: StatsSpan.week,
                slots: week.slots,
                today: now,
                height: 110,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Games of the wishlist that are cheaper right now.
class HomeSales extends StatelessWidget {
  const HomeSales({super.key, required this.games});

  final List<Game> games;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: wishSales.onSale,
        builder: (context, offers, _) => offers.isEmpty
            ? const SizedBox.shrink()
            : HomeSection(
                title: 'On sale from your wishlist',
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 16,
                  children: [
                    for (var i = 0; i < 4; i++)
                      Expanded(
                        child: switch (offers.elementAtOrNull(i)) {
                          final StoreOffer offer => StoreOfferCard(
                              offer: offer,
                              owned: false,
                              onTap: () =>
                                  unawaited(openInside(context, offer.url)),
                            ),
                          null => const SizedBox.shrink(),
                        },
                      ),
                  ],
                ),
              ),
      );
}

typedef FreshAchievement = ({Game game, GameAchievement achievement});

/// The latest achievements in the games played last.
Future<List<FreshAchievement>> freshAchievements(
  List<Game> games, {
  Future<SteamAchievementData?> Function(int appid) load =
      localSteamAchievements,
}) async {
  final found = <FreshAchievement>[];
  for (final game in games) {
    final appid = game.steamId;
    if (appid == null) continue;
    final data = await load(appid);
    for (final item in data?.items ?? const <GameAchievement>[]) {
      if (item.unlocked && item.unlockedAt != null) {
        found.add((game: game, achievement: item));
      }
    }
  }
  found.sort((a, b) =>
      b.achievement.unlockedAt!.compareTo(a.achievement.unlockedAt!));
  return found.take(6).toList();
}

class HomeAchievements extends StatelessWidget {
  const HomeAchievements({super.key, required this.items, required this.onOpen});

  final List<FreshAchievement> items;
  final ValueChanged<Game> onOpen;

  Widget _item(FreshAchievement item) => Pressable(
        onTap: () => onOpen(item.game),
        focusRadius: S.l,
        semanticLabel: item.achievement.title,
        builder: (context, state) => CssBox(
          'home-achievement',
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: mix(
              C.onSurface,
              state.hovered ? .06 : 0,
              C.surfaceContainerHigh,
            ),
            borderRadius: BorderRadius.circular(S.l),
          ),
          child: Row(
            spacing: 12,
            children: [
              Springy(
                scale: state.hovered ? 1.08 : 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(S.s),
                  child: SizedBox.square(
                    dimension: 48,
                    child: ArtImage(url: item.achievement.icon),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText.raw(
                      item.achievement.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(14, weight: 600, color: C.onSurface),
                    ),
                    CssText.raw(
                      item.game.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(13, color: C.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => HomeSection(
        title: 'New achievements',
        child: _Thirds([for (final item in items) _item(item)]),
      );
}

class HomeNews extends StatelessWidget {
  const HomeNews({super.key, required this.news, required this.games});

  final List<SteamNews> news;
  final List<Game> games;

  @override
  Widget build(BuildContext context) => HomeSection(
        title: 'News',
        child: _Thirds([
          for (final item in news)
            if (games.where((game) => game.steamId == item.appid).firstOrNull
                case final game)
              NewsItem(
                news: item,
                game: game?.name ?? '',
                picture: item.image.isEmpty ? game?.art.wide : item.image,
              ),
        ]),
      );
}

/// Three beside each other, in as many rows as it takes.
class _Thirds extends StatelessWidget {
  const _Thirds(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
        spacing: 12,
        children: [
          for (var row = 0; row < children.length; row += 3)
            Row(
              spacing: 12,
              children: [
                for (var i = row; i < row + 3; i++)
                  Expanded(
                    child: i < children.length
                        ? children[i]
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
        ],
      );
}
