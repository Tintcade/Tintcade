import 'package:material_ui/material_ui.dart';

import 'css.dart';
import 'notifications.dart';
import 'steam.dart';
import 'tokens.dart';
import 'widgets.dart';

enum WalletState { loading, signedOut, locked, failed, ready }

typedef WalletStatus = ({WalletState state, SteamWallet? wallet});

/// The Steam Wallet of the signed-in account, shared by the header and store.
class SteamWalletModel extends ValueNotifier<WalletStatus> {
  SteamWalletModel({
    Future<bool> Function()? signedIn,
    Future<SteamWallet?> Function()? load,
  })  : _signedIn = signedIn ?? (() async => await steamAccount() != null),
        _load = load ?? steamWallet,
        super((state: WalletState.loading, wallet: null));

  final Future<bool> Function() _signedIn;
  final Future<SteamWallet?> Function() _load;
  int _request = 0;

  Future<void> refresh() async {
    final request = ++_request;
    value = (state: WalletState.loading, wallet: value.wallet);
    WalletStatus next;
    try {
      if (await _signedIn()) {
        final wallet = await _load();
        next = (
          state: wallet == null ? WalletState.locked : WalletState.ready,
          wallet: wallet,
        );
      } else {
        next = (state: WalletState.signedOut, wallet: null);
      }
    } catch (_) {
      next = (state: WalletState.failed, wallet: null);
    }
    // A newer refresh, or dispose, made this answer worthless.
    if (request == _request) value = next;
  }

  @override
  void dispose() {
    _request++;
    super.dispose();
  }
}

const _currencySigns = {
  'USD': r'$',
  'EUR': '€',
  'GBP': '£',
  'TRY': '₺',
  'JPY': '¥',
  'CNY': '¥',
  'KRW': '₩',
  'INR': '₹',
  'UAH': '₴',
  'ILS': '₪',
  'VND': '₫',
  'PHP': '₱',
};

/// [balance] with the sign of its currency instead of its code, as on a price.
/// Steam also writes both, such as "$12.34 USD".
String shortBalance(String balance) {
  final match = RegExp(r'^(\D*?)\s*(\d[\d.,\s]*?)\s*([A-Z]{3})$')
      .firstMatch(balance.trim());
  final sign = _currencySigns[match?.group(3)];
  if (match == null || sign == null) return balance;
  final before = match.group(1)!;
  return before.isEmpty || before == sign ? '$sign${match.group(2)}' : balance;
}

/// The balance beside the profile button, in the same pill.
class WalletLabel extends StatelessWidget {
  const WalletLabel({super.key, required this.wallet, required this.onTap});

  final SteamWalletModel wallet;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: wallet,
      builder: (context, status, _) {
        if (status.state == WalletState.signedOut ||
            status.state == WalletState.locked) {
          return const SizedBox.shrink();
        }
        final (label, hint) = switch (status.state) {
          WalletState.failed => (
              'Try again',
              'Could not load your Steam Wallet',
            ),
          _ when status.wallet?.seenAt != null => (
              shortBalance(status.wallet!.balance),
              'Steam Wallet, as of '
                  '${notificationAge(status.wallet!.seenAt!, DateTime.now())}. '
                  'Click to refresh',
            ),
          _ => (
              switch (status.wallet) {
                final wallet? => shortBalance(wallet.balance),
                _ => '…',
              },
              'Steam Wallet. Click to refresh',
            ),
        };
        return CssTip(
          message: hint,
          child: Pressable(
            onTap: onTap,
            focusOutlineWidth: 2,
            focusOutlineOffset: 0,
            semanticLabel: '$label. $hint',
            builder: (context, state) => CssBox(
              'balance',
              height: 40,
              padding: const EdgeInsets.fromLTRB(14, 0, 12, 0),
              decoration: BoxDecoration(
                color: state.hovered
                    ? fade(C.onSurface, 0.08)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(S.full),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SymbolIcon('account_balance_wallet',
                      size: 18, color: C.primary),
                  const SizedBox(width: 8),
                  CssText(
                    label,
                    maxLines: 1,
                    style: gs(15, weight: 600, color: C.onSurface),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
