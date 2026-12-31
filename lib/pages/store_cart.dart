import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../platform.dart' show errorText, openExternalUrl;
import '../steam.dart';
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/gift_dialog.dart';
import 'dialogs/sheet_dialog.dart';

/// The cart of the account the running Steam is signed in to. Paying stays on
/// Steam's own page.
class StoreCart extends ChangeNotifier {
  StoreCart({
    this._load = steamCart,
    this._add = addToSteamCart,
    this._remove = removeFromSteamCart,
  });

  final Future<SteamCart> Function(String country) _load;
  final Future<SteamCart> Function(int package, String country) _add;
  final Future<SteamCart> Function(int line, String country) _remove;

  SteamCart _cart = (items: const [], total: '');

  List<SteamCartItem> get items => _cart.items;
  String get total => _cart.total;
  bool holds(int package) =>
      items.any((item) => item.package == package && item.gift == null);

  void _set(SteamCart cart) {
    _cart = cart;
    notifyListeners();
  }

  Future<void> load(String country) async {
    try {
      _set(await _load(country));
    } catch (_) {
      // Steam is closed.
    }
  }

  Future<void> add(int package, String country) async =>
      _set(await _add(package, country));

  /// Takes over a change that was made elsewhere.
  void show(SteamCart cart) => _set(cart);

  Future<void> remove(int line, String country) async =>
      _set(await _remove(line, country));
}

final storeCart = StoreCart();

class CartDialog extends StatefulWidget {
  const CartDialog({
    super.key,
    required this.store,
    required this.country,
    this.cart,
    this.openUrl = openExternalUrl,
  });

  final Storefront store;
  final String country;
  final StoreCart? cart;
  final Future<bool> Function(String url) openUrl;

  @override
  State<CartDialog> createState() => _CartDialogState();
}

class _CartDialogState extends State<CartDialog> {
  Map<int, StorePackageName> _names = const {};
  String _error = '';
  bool _busy = false;

  StoreCart get _cart => widget.cart ?? storeCart;

  @override
  void initState() {
    super.initState();
    unawaited(_loadNames());
  }

  Future<void> _loadNames() async {
    try {
      final names = await widget.store.packageNames(
        {for (final item in _cart.items) item.package},
        widget.country,
      );
      if (mounted) setState(() => _names = names);
    } catch (_) {
      // The prices are there.
    }
  }

  Future<void> _remove(int line) async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await _cart.remove(line, widget.country);
    } catch (error) {
      _error = errorText(error);
    }
    if (mounted) setState(() => _busy = false);
  }

  void _changeGift(SteamCartItem item, StorePackageName name) =>
      unawaited(showDialog<void>(
        context: context,
        barrierColor: fade(C.scrim, .65),
        builder: (context) => GiftDialog(
          appid: name.appid!,
          package: item.package,
          title: name.title,
          country: widget.country,
          item: item,
          onChanged: _cart.show,
        ),
      ));

  Future<void> _checkOut() async {
    if (await widget.openUrl(steamCartUrl)) {
      if (mounted) Navigator.pop(context);
    } else if (mounted) {
      setState(() => _error = 'Your browser did not open.');
    }
  }

  Widget _item(SteamCartItem item) {
    final name = _names[item.package];
    return CssBox(
      'cart-item',
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.m),
      ),
      child: Row(
        children: [
          if (name?.appid case final appid?) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(S.s),
              child: SizedBox(
                width: 107,
                height: 50,
                child: ArtImage(url: wideUrl(appid)),
              ),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CssText.raw(
                  name?.title ?? 'Item ${item.package}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style:
                      gs(15, weight: 600, lineHeight: 1.35, color: C.onSurface),
                ),
                if (item.gift case final gift?)
                  CssText(
                    [
                      gift.name.isEmpty ? 'Gift' : 'Gift for ${gift.name}',
                      if (gift.sendAt case final at?) 'sent on ${giftDay(at)}',
                    ].join(', '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(13, color: C.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          if (item.gift != null && name?.appid != null)
            CssButton(
              label: 'Change',
              kind: CssButtonKind.text,
              enabled: !_busy,
              onTap: () => _changeGift(item, name!),
            ),
          const SizedBox(width: 12),
          CssText(
            item.price.isEmpty ? name?.price ?? '' : item.price,
            style: gs(15, color: C.onSurface),
          ),
          const SizedBox(width: 8),
          CssButton(
            label: 'Remove',
            kind: CssButtonKind.text,
            enabled: !_busy,
            onTap: () => unawaited(_remove(item.line)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _cart,
        builder: (context, _) {
          final items = _cart.items;
          return SheetDialog(
            title: 'Your Steam cart',
            actions: [
              CssButton(
                label: 'Check out on Steam',
                icon: 'open_in_new',
                iconSize: 18,
                enabled: items.isNotEmpty,
                onTap: () => unawaited(_checkOut()),
              ),
            ],
            children: [
              Expanded(
                child: items.isEmpty
                    ? CssText('Your cart is empty.',
                        style: gs(15, color: C.onSurfaceVariant))
                    : ListView(
                        children: [for (final item in items) _item(item)],
                      ),
              ),
              if (_error.isNotEmpty)
                CssText(_error, style: gs(14, color: C.error)),
              if (_cart.total.isNotEmpty && items.isNotEmpty) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: CssText('Estimated total',
                          style: gs(15, color: C.onSurfaceVariant)),
                    ),
                    CssText(_cart.total,
                        style: gs(18, weight: 600, color: C.onSurface)),
                  ],
                ),
              ],
            ],
          );
        },
      );
}
