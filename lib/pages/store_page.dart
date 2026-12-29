import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../game_library.dart';
import '../steam_wallet.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'discover.dart';
import 'stores.dart';

class StorePage extends StatelessWidget {
  const StorePage({
    super.key,
    required this.active,
    required this.config,
    required this.onChange,
    required this.games,
    required this.libraryVersion,
    required this.wallet,
    required this.accounts,
    required this.onOpenGame,
    required this.onLibraryChange,
  });

  final bool active;
  final Config config;
  final ValueChanged<Config> onChange;
  final List<Game> games;
  final int libraryVersion;
  final SteamWalletModel wallet;

  /// Whether the accounts are shown instead of the catalog.
  final ValueNotifier<bool> accounts;
  final void Function(int id, String trigger) onOpenGame;
  final VoidCallback onLibraryChange;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: accounts,
        builder: (context, showAccounts, _) => _page(showAccounts),
      );

  Widget _page(bool showAccounts) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Stores',
                style: gs(32,
                    weight: 500,
                    lineHeight: 1.2,
                    letterSpacingEm: -0.035,
                    color: C.onSurface),
              ),
            ),
            ChipButton(
              label: 'Discover',
              selected: !showAccounts,
              onTap: () => accounts.value = false,
            ),
            const SizedBox(width: 8),
            ChipButton(
              label: 'Accounts',
              selected: showAccounts,
              onTap: () => accounts.value = true,
            ),
          ],
        ),
        const SizedBox(height: 20),
        // Both stay alive: a login or a search survives switching tabs.
        Offstage(
          offstage: !showAccounts,
          child: StoresView(
            libraryVersion: libraryVersion,
            config: config,
            onChange: onChange,
            onLibraryChange: onLibraryChange,
          ),
        ),
        Offstage(
          offstage: showAccounts,
          child: DiscoverView(
            active: active && !showAccounts,
            config: config,
            onChange: onChange,
            games: games,
            wallet: wallet,
            onOpenGame: onOpenGame,
          ),
        ),
      ],
    );
  }
}
