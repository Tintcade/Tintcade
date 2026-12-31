part of '../steam.dart';

typedef WorkshopItem = ({
  String id,
  String title,
  String text,
  String image,
  int size,
  int subscribers,
  bool subscribed,
  bool favorite,

  /// What the user thinks of it, null when they did not vote.
  bool? vote,
  int likes,

  /// How many items a collection has, null when it is none.
  int? parts,
});

extension WorkshopItemChange on WorkshopItem {
  WorkshopItem but({bool? subscribed, bool? favorite, bool? vote}) => (
        id: id,
        title: title,
        text: text,
        image: image,
        size: size,
        subscribers: subscribers,
        subscribed: subscribed ?? this.subscribed,
        favorite: favorite ?? this.favorite,
        vote: vote ?? this.vote,
        likes: likes,
        parts: parts,
      );
}

/// The number is Steam's EPublishedFileQueryType.
enum WorkshopSort {
  trend('Popular this week', 3),
  newest('Newest', 1),
  best('Top rated', 0),
  collections('Collections', 3),
  favorites('Favourites', -1),
  mine('Subscribed', -1);

  const WorkshopSort(this.label, this._query);

  final String label;
  final int _query;
}

/// What players made for a game, and which of it the user has. Steam downloads
/// what is subscribed to by itself.
class SteamWorkshop {
  const SteamWorkshop([this._call = SteamService.call]);

  static const pageSize = 24;

  /// EUCMListType
  static const _subscribed = 1;
  static const _favorites = 2;

  /// EWorkshopFileType
  static const _collection = 2;

  final SteamServiceCall _call;

  Future<({int total, List<WorkshopItem> items})> items(
    int appid, {
    required String user,
    WorkshopSort sort = WorkshopSort.trend,
    String search = '',
    int page = 1,
  }) async {
    final list = switch (sort) {
      WorkshopSort.mine => 'mysubscriptions',
      WorkshopSort.favorites => 'myfavorites',
      _ => null,
    };
    final mine = list != null;
    final reply = mine
        ? await _call('PublishedFile.GetUserFiles', {
            1: SteamId(user),
            2: appid,
            4: page,
            5: pageSize,
            6: list,
            24: true,
            32: true,
          })
        : await _call('PublishedFile.QueryFiles', {
            // Ranked by how well it fits the text.
            1: search.isEmpty ? sort._query : 12,
            2: page,
            3: pageSize,
            5: appid,
            if (search.isNotEmpty) 11: search,
            // EPublishedFileInfoMatchingFileType
            if (sort == WorkshopSort.collections) 12: 1,
            if (search.isEmpty && sort._query == 3) 14: 7,
            17: true,
            22: true,
            37: true,
            38: true,
          });
    final found = [
      for (final item in reply.messages(mine ? 3 : 2))
        if (item.number(1) == 1 && item.text(16).isNotEmpty) item,
    ];
    final wanted = search.toLowerCase();
    return (
      total: reply.number(1),
      items: await _known(appid, [
        for (final item in found)
          if (!mine || item.text(16).toLowerCase().contains(wanted)) item,
      ], sort),
    );
  }

  /// What is in [collection], which may be a lot: page by page.
  Future<List<WorkshopItem>> parts(
    int appid,
    WorkshopItem collection, {
    int page = 1,
  }) async {
    final whole = (await _call('PublishedFile.GetDetails', {
      1: [SteamId(collection.id)],
      4: true,
    }))
        .messages(1)
        .firstOrNull;
    final children = [
      for (final child in whole?.messages(53) ?? const <ProtoFields>[])
        // Other collections in it are not what is played with.
        if (child.number(3) != _collection) '${child.number(1)}',
    ].skip((page - 1) * pageSize).take(pageSize);
    if (children.isEmpty) return const [];
    final reply = await _call('PublishedFile.GetDetails', {
      1: [for (final id in children) SteamId(id)],
      6: true,
      8: true,
      14: appid,
      15: true,
    });
    return _known(appid, [
      for (final item in reply.messages(1))
        if (item.number(1) == 1 && item.text(16).isNotEmpty) item,
    ]);
  }

  /// [found] with what the user did with each. Votes and favourites are extras:
  /// the list is there without them.
  Future<List<WorkshopItem>> _known(
    int appid,
    List<ProtoFields> found, [
    WorkshopSort? sort,
  ]) async {
    if (found.isEmpty) return const [];
    final ids = [for (final item in found) SteamId('${item.number(2)}')];
    final all = {for (final item in found) item.number(2)};
    Future<Set<int>> within(int list) async => {
          for (final file in (await _call(
            'PublishedFile.AreFilesInSubscriptionList',
            {1: appid, 2: ids, 3: list},
          ))
              .messages(1))
            if (file.number(2) != 0) file.number(1),
        };
    Future<T> extra<T>(Future<T> load, T none) =>
        load.then((value) => value, onError: (_) => none);
    final (votes, favorites, have) = await (
      extra(
        _call('PublishedFile.GetUserVoteSummary', {1: ids}).then((reply) => {
              for (final vote in reply.messages(1))
                if (vote.number(2) != 0 || vote.number(3) != 0)
                  vote.number(1): vote.number(2) != 0,
            }),
        const <int, bool>{},
      ),
      sort == WorkshopSort.favorites
          ? Future.value(all)
          : extra(within(_favorites), const <int>{}),
      sort == WorkshopSort.mine ? Future.value(all) : within(_subscribed),
    ).wait;
    return [
      for (final item in found)
        (
          id: '${item.number(2)}',
          title: item.text(16),
          text: item.text(18),
          image: overlayImageUrl(item.text(11), width: 320),
          size: item.number(8),
          subscribers: item.number(36),
          subscribed: have.contains(item.number(2)),
          favorite: favorites.contains(item.number(2)),
          vote: votes[item.number(2)],
          likes: item.messages(55).firstOrNull?.number(2) ?? 0,
          parts: item.number(34) == _collection ? item.number(49) : null,
        ),
    ];
  }

  Future<void> vote(String id, bool up) async {
    await _call('PublishedFile.Vote', {1: int.parse(id), 2: up});
  }

  Future<void> favor(int appid, String id, bool on) async {
    await _call(
      on ? 'PublishedFile.Subscribe' : 'PublishedFile.Unsubscribe',
      {1: int.parse(id), 2: _favorites, 3: appid},
    );
  }

  /// Subscribes to everything in a collection. What the user has stays.
  Future<void> subscribeAll(int appid, String collection) async {
    await _call('PublishedFile.SetSubscriptionListFromCollection', {
      1: appid,
      2: _subscribed,
      3: int.parse(collection),
      4: true,
    });
  }

  Future<void> subscribe(int appid, String id, bool on) async {
    await _call(
      on ? 'PublishedFile.Subscribe' : 'PublishedFile.Unsubscribe',
      {
        1: int.parse(id),
        2: 1,
        3: appid,
        // Tells the Steam on this computer, which then downloads it.
        4: true,
        if (on) 5: true,
      },
    );
  }
}
