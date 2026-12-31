part of '../steam.dart';

/// The user's wishlist in their own order. Games they did not rank come last,
/// the newest first.
Future<List<int>> steamWishlist(
  String user, {
  SteamServiceCall call = SteamService.call,
}) async {
  final items = (await call('Wishlist.GetWishlist', {1: SteamId(user)}))
      .messages(1)
      .where((item) => item.number(1) > 0)
      .toList();
  int rank(ProtoFields item) =>
      item.number(2) == 0 ? 0x7fffffff : item.number(2);
  items.sort((a, b) {
    final order = rank(a).compareTo(rank(b));
    return order != 0 ? order : b.number(3).compareTo(a.number(3));
  });
  return [for (final item in items) item.number(1)];
}

Future<void> setSteamWish(
  int appid,
  bool on, {
  SteamServiceCall call = SteamService.call,
}) async {
  await call(
    on ? 'Wishlist.AddToWishlist' : 'Wishlist.RemoveFromWishlist',
    {1: appid},
  );
}

/// The order the user gave their wishlist here, by account. Steam only takes
/// one on its own page, so this one stays on this computer.
class WishOrder {
  const WishOrder([this._file = wishOrderFile]);

  final File Function() _file;

  Future<Map<String, dynamic>> _read() async {
    try {
      return _asMap(jsonDecode(await _file().readAsString()));
    } on FormatException {
      return {};
    } on FileSystemException {
      return {};
    }
  }

  /// [games], the ones that were never put anywhere first.
  Future<List<int>> of(String user, List<int> games) async {
    final order = {
      for (final (place, id)
          in (_asList((await _read())[user]) ?? const []).indexed)
        ?_asInt(id): place,
    };
    if (order.isEmpty) return games;
    final (known, fresh) = (<int>[], <int>[]);
    for (final game in games) {
      (order.containsKey(game) ? known : fresh).add(game);
    }
    known.sort((a, b) => order[a]!.compareTo(order[b]!));
    return [...fresh, ...known];
  }

  /// Null goes back to the order on Steam.
  Future<void> save(String user, List<int>? games) =>
      inTurn(_file().path, () async {
        final all = await _read();
        games == null ? all.remove(user) : all[user] = games;
        final file = _file();
        await file.parent.create(recursive: true);
        await file.writeAsString(jsonEncode(all), flush: true);
      });
}
