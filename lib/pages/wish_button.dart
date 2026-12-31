import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../notifications.dart';
import '../platform.dart' show PlatformExceptionText, errorText;
import '../steam.dart';
import '../widgets.dart';

/// The user's wishlist on Steam, kept as long as Tintcade runs so that every
/// game's page does not ask for it.
class Wishlist extends ChangeNotifier {
  Wishlist({
    this._load = steamWishlist,
    this._set = _setWish,
    this._account = steamAccount,
    this._order = const WishOrder(),
  });

  final WishOrder _order;

  final Future<List<int>> Function(String user) _load;
  final Future<void> Function(int appid, bool on) _set;
  final Future<SteamAccount?> Function() _account;

  static Future<void> _setWish(int appid, bool on) => setSteamWish(appid, on);

  static const _age = Duration(minutes: 10);

  List<int>? _games;
  String _user = '';
  DateTime? _at;

  /// Null until Steam told.
  bool? contains(int appid) => _games?.contains(appid);

  /// Throws when Steam is closed.
  Future<List<int>> load({bool fresh = false}) async {
    final user = (await _account())?.id;
    if (user == null) throw PlatformExceptionText('Log in to Steam first.');
    final at = _at;
    final games = _games;
    if (!fresh &&
        games != null &&
        user == _user &&
        at != null &&
        DateTime.now().difference(at) < _age) {
      return games;
    }
    final loaded = await _order.of(user, await _load(user));
    _user = user;
    _at = DateTime.now();
    _games = loaded;
    notifyListeners();
    return loaded;
  }

  /// Keeps [games] in this order. Null goes back to the one on Steam.
  Future<void> arrange(List<int>? games) async {
    await _order.save(_user, games);
    if (games == null) {
      await load(fresh: true);
      return;
    }
    // Steam does not sell every one of them here, so some are not shown.
    final shown = games.toSet();
    _games = [
      ...games,
      for (final game in _games ?? const <int>[])
        if (!shown.contains(game)) game,
    ];
    notifyListeners();
  }

  Future<void> put(int appid, bool on) async {
    await _set(appid, on);
    _games = [
      if (on) appid,
      ...?_games?.where((other) => other != appid),
    ];
    notifyListeners();
  }
}

final wishlist = Wishlist();

/// Adds a game to the wishlist or takes it out. Not there when Steam is closed.
class WishButton extends StatefulWidget {
  const WishButton({super.key, required this.appid, required this.title});

  final int appid;
  final String title;

  @override
  State<WishButton> createState() => _WishButtonState();
}

class _WishButtonState extends State<WishButton> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(wishlist.load().then((_) {}, onError: (_) {}));
  }

  Future<void> _put(bool on) async {
    setState(() => _busy = true);
    try {
      await wishlist.put(widget.appid, on);
    } catch (error) {
      notifications.notify(
        title: widget.title,
        body: errorText(error),
        icon: 'error',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: wishlist,
        builder: (context, _) => switch (wishlist.contains(widget.appid)) {
          null => const SizedBox.shrink(),
          final wished => CssButton(
              label: wished ? 'On your wishlist' : 'Add to wishlist',
              icon: wished ? 'check' : 'favorite',
              iconSize: 20,
              kind: CssButtonKind.tonal,
              enabled: !_busy,
              onTap: () => unawaited(_put(!wished)),
            ),
        },
      );
}
