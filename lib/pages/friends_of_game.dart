import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../friends.dart';
import '../game_library.dart' show formatPlaytime;
import '../profile_sidebar/parts.dart' show ProfileAvatar;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/picker_dialog.dart';
import 'dialogs/sheet_dialog.dart';
import 'dialogs/steam_loader.dart';
import 'reader.dart';
import 'store_extras.dart';

/// Which friends play a game or have it, with a way to compare achievements.
class FriendsOfGameCard extends StatelessWidget {
  const FriendsOfGameCard({
    super.key,
    required this.appid,
    required this.title,
    this.compare = false,
    this.load = steamFriendsOfGame,
  });

  final int appid;
  final String title;

  /// Whether the user has the game too.
  final bool compare;
  final Future<FriendsOfGame> Function(int appid) load;

  static const _most = 12;

  @override
  Widget build(BuildContext context) {
    final model = readerLinks.friends;
    if (model == null) return const SizedBox.shrink();
    return LoadsNear(
      load: () async {
        final friends = await load(appid);
        final groups = [
          ('Playing now', friends.playing, false),
          ('Played lately', friends.recent, true),
          ('Played before', friends.before, false),
          ('Have it', friends.own, false),
          ('Wish for it', friends.wish, false),
        ].where((group) => group.$2.isNotEmpty).toList();
        await model.meet([
          for (final (_, people, _) in groups)
            for (final person in people.take(_most)) person.id,
        ]);
        return groups;
      },
      builder: (context, groups) => ListenableBuilder(
        listenable: model,
        builder: (context, _) => StoreCard(
          'friends-of-game',
          title: 'Friends',
          end: compare
              ? CssButton(
                  label: 'Compare achievements',
                  icon: 'emoji_events',
                  iconSize: 18,
                  kind: CssButtonKind.tonal,
                  onTap: () => unawaited(_compare(context, [
                    for (final (_, people, _) in groups.take(3))
                      for (final person in people) person.id,
                  ])),
                )
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              for (final (title, people, recent) in groups)
                _group(context, model, title, people, recent),
            ],
          ),
        ),
      ),
    );
  }

  Widget _group(
    BuildContext context,
    FriendsModel model,
    String title,
    List<FriendPlaytime> people,
    bool recent,
  ) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          CssText(
            '$title · ${people.length}',
            style: gs(13, lineHeight: 1.4, color: C.onSurfaceVariant),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final person in people.take(_most))
                CssTip(
                  message: [
                    model.nameOf(person.id),
                    if (formatPlaytime(person.total) case final time?)
                      '$time in total',
                    if (recent)
                      if (formatPlaytime(person.recent) case final time?)
                        '$time in two weeks',
                  ].join('\n'),
                  child: Pressable(
                    onTap: () =>
                        unawaited(openSteamProfile(context, person.id)),
                    focusRadius: S.full,
                    semanticLabel: model.nameOf(person.id),
                    builder: (context, state) => ProfileAvatar(
                      url: model.avatar(person.id),
                      size: 40,
                      iconSize: 22,
                      background: C.secondaryContainer,
                      foreground: C.onSecondaryContainer,
                    ),
                  ),
                ),
              if (people.length > _most)
                SizedBox(
                  height: 40,
                  child: Center(
                    widthFactor: 1,
                    child: CssText(
                      '+${people.length - _most}',
                      style: gs(14, weight: 600, color: C.onSurfaceVariant),
                    ),
                  ),
                ),
            ],
          ),
        ],
      );

  Future<void> _compare(BuildContext context, List<String> friends) async {
    final model = readerLinks.friends!;
    await model.meet(friends);
    if (!context.mounted) return;
    final friend = await showDialog<String>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => PickerDialog(
        title: 'Compare achievements',
        description: 'With whom?',
        children: [
          for (final id in friends)
            PickerOption(
              label: model.nameOf(id),
              leading: ProfileAvatar(
                url: model.avatar(id),
                size: 28,
                iconSize: 16,
              ),
              onTap: () => Navigator.pop(context, id),
            ),
        ],
      ),
    );
    if (friend == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => CompareDialog(
        appid: appid,
        title: title,
        user: model.user,
        friend: friend,
        name: model.nameOf(friend),
      ),
    );
  }
}

/// The achievements of a game: the user's beside those of a friend.
class CompareDialog extends StatelessWidget {
  const CompareDialog({
    super.key,
    required this.appid,
    required this.title,
    required this.user,
    required this.friend,
    required this.name,
    this.load = compareSteamAchievements,
  });

  final int appid;
  final String title;
  final String user;
  final String friend;
  final String name;
  final Future<List<SharedAchievement>?> Function(
    int appid,
    String user,
    String friend,
  ) load;

  Widget _bar(String who, int count, int all) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            CssText(
              '$who · $count of $all',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: gs(14, weight: 600, lineHeight: 1.4, color: C.onSurface),
            ),
            LinearProgressIndicator(
              value: all == 0 ? 0 : count / all,
              minHeight: 6,
              borderRadius: BorderRadius.circular(S.full),
              color: C.primary,
              backgroundColor: C.surfaceContainerHighest,
            ),
          ],
        ),
      );

  Widget _mark(bool on) => SizedBox(
        width: 64,
        child: SymbolIcon(
          on ? 'check_circle' : 'lock',
          size: 22,
          color: on ? C.primary : fade(C.onSurfaceVariant, .5),
        ),
      );

  @override
  Widget build(BuildContext context) => SheetDialog(
        title: title,
        children: [
          Expanded(
            child: SteamLoader(
              load: () => load(appid, user, friend),
              builder: (context, all, _) {
                if (all == null) {
                  return const Center(
                    child: SteamHint('This game has no achievements.'),
                  );
                }
                // What one has and the other does not is the interesting part.
                int rank(SharedAchievement item) => item.mine != item.theirs
                    ? 0
                    : item.mine
                        ? 1
                        : 2;
                final sorted = [...all]
                  ..sort((a, b) => rank(a).compareTo(rank(b)));
                return Column(
                  spacing: 14,
                  children: [
                    Row(
                      spacing: 20,
                      children: [
                        _bar('You', all.where((item) => item.mine).length,
                            all.length),
                        _bar(name, all.where((item) => item.theirs).length,
                            all.length),
                      ],
                    ),
                    Expanded(
                      child: ListView.builder(
                        itemCount: sorted.length,
                        itemExtent: 64,
                        itemBuilder: (context, index) {
                          final item = sorted[index];
                          final secret =
                              item.hidden && !item.mine && !item.theirs;
                          return CssBox(
                            'compare-row',
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(S.s),
                                  child: SizedBox.square(
                                    dimension: 44,
                                    child: secret
                                        ? ColoredBox(
                                            color: C.surfaceContainerHighest)
                                        : ArtImage(url: item.icon),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      CssText.raw(
                                        secret
                                            ? tr('Hidden achievement')
                                            : item.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: gs(15,
                                            weight: 600,
                                            lineHeight: 1.4,
                                            color: C.onSurface),
                                      ),
                                      if (!secret && item.about.isNotEmpty)
                                        CssText.raw(
                                          item.about,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: gs(13,
                                              lineHeight: 1.4,
                                              color: C.onSurfaceVariant),
                                        ),
                                    ],
                                  ),
                                ),
                                _mark(item.mine),
                                _mark(item.theirs),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      );
}
