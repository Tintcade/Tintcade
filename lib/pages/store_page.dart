import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../easings.dart';
import '../config.dart';
import '../game_library.dart';
import '../steam_wallet.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'discover.dart';
import 'stores.dart';

class StorePage extends StatefulWidget {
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
  State<StorePage> createState() => _StorePageState();
}

class _StorePageState extends State<StorePage> {
  late String _shop = widget.config.stores.contains('Epic') &&
          !widget.config.stores.contains('Steam')
      ? 'Epic'
      : 'Steam';

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: widget.accounts,
        builder: (context, showAccounts, _) => _page(showAccounts),
      );

  void _show(String shop) {
    widget.accounts.value = shop.isEmpty;
    if (shop.isNotEmpty) setState(() => _shop = shop);
  }

  Widget _page(bool showAccounts) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: CssText(
                'Stores',
                style: gs(32,
                    weight: 500,
                    lineHeight: 1.2,
                    letterSpacingEm: -0.035,
                    color: C.onSurface),
              ),
            ),
            _ShopPicker(shop: showAccounts ? '' : _shop, onChange: _show),
          ],
        ),
        const SizedBox(height: 20),
        // Both stay alive: a login or a search survives switching tabs.
        Offstage(
          offstage: !showAccounts,
          child: StoresView(
            libraryVersion: widget.libraryVersion,
            config: widget.config,
            onChange: widget.onChange,
            onLibraryChange: widget.onLibraryChange,
          ),
        ),
        Offstage(
          offstage: showAccounts,
          child: DiscoverView(
            shop: _shop,
            active: widget.active && !showAccounts,
            config: widget.config,
            onChange: widget.onChange,
            games: widget.games,
            wallet: widget.wallet,
            onOpenGame: widget.onOpenGame,
            onAdded: widget.onLibraryChange,
          ),
        ),
      ],
    );
  }
}

/// Steam, Epic Games or the accounts, with a highlight that moves to the
/// choice. The accounts are the one without a name.
class _ShopPicker extends StatelessWidget {
  const _ShopPicker({required this.shop, required this.onChange});

  final String shop;
  final ValueChanged<String> onChange;

  static const _width = 148.0;
  static const _shops = [
    ('Steam', 'Steam'),
    ('Epic', 'Epic Games'),
    ('', 'Accounts'),
  ];

  @override
  Widget build(BuildContext context) {
    final place = _shops.indexWhere((entry) => entry.$1 == shop);
    return CssBox(
      'shop-picker',
      width: _width * _shops.length,
      height: 48,
      decoration: BoxDecoration(
        color: C.surfaceContainer,
        borderRadius: BorderRadius.circular(S.full),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            alignment: Alignment(place - 1, 0),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 420),
            curve: easeOutQuint,
            child: Container(
              width: _width,
              height: 48,
              decoration: BoxDecoration(
                color: C.secondaryContainer,
                borderRadius: BorderRadius.circular(S.full),
              ),
            ),
          ),
          Row(
            children: [
              for (final (index, (id, label)) in _shops.indexed)
                Pressable(
                  onTap: () => onChange(id),
                  focusRadius: S.full,
                  semanticLabel: label,
                  builder: (context, state) {
                    final color = index == place
                        ? C.onSecondaryContainer
                        : state.hovered
                            ? C.onSurface
                            : C.onSurfaceVariant;
                    return SizedBox(
                      width: _width,
                      height: 48,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: 9,
                        children: [
                          if (id.isEmpty)
                            SymbolIcon('person', size: 20, color: color)
                          else
                            StoreIcon(id, size: 20),
                          CssText(
                            label,
                            style: gs(14, weight: 600, color: color),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}
