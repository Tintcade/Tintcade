import 'package:material_ui/material_ui.dart';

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

/// The balance in small print, sized to sit under the profile button.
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
              status.wallet!.balance,
              'Steam Wallet, as of '
                  '${notificationAge(status.wallet!.seenAt!, DateTime.now())}. '
                  'Click to refresh',
            ),
          _ => (status.wallet?.balance ?? '…', 'Steam Wallet. Click to refresh'),
        };
        return Tooltip(
          message: hint,
          child: Pressable(
            onTap: onTap,
            focusRadius: S.xs,
            focusOutlineWidth: 2,
            focusOutlineOffset: 0,
            semanticLabel: '$label. $hint',
            builder: (context, state) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                label,
                maxLines: 1,
                style: gs(
                  12,
                  weight: 600,
                  lineHeight: 16 / 12,
                  color: state.hovered ? C.primary : C.onSurface,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
