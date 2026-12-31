import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../game_library.dart';
import '../platform.dart' show errorText;
import '../storefront.dart';
import '../widgets.dart';
import 'dialogs/steam_loader.dart' show SteamHint;
import 'reader.dart';
import 'store_game.dart';
import 'store_hover.dart';

/// The game of a link to Steam's store.
int? storeLinkApp(String url) => int.tryParse(
      RegExp(r'^https?://store\.steampowered\.com/app/(\d+)(?:[/?#]|$)')
              .firstMatch(url)?[1] ??
          '',
    );

/// A game of the store, as a page of its own wherever it was linked from.
class InsideGame extends StatefulWidget {
  const InsideGame({
    super.key,
    required this.appid,
    required this.country,
    required this.games,
    required this.onOpenGame,
    this.store,
  });

  final int appid;
  final String country;
  final List<Game> games;
  final void Function(int id, String trigger) onOpenGame;
  final Storefront? store;

  @override
  State<InsideGame> createState() => _InsideGameState();
}

class _InsideGameState extends State<InsideGame> {
  StoreOffer? _offer;
  String _error = '';

  Storefront get _store => widget.store ?? storefront;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final found = await _store.steamOffers([widget.appid], widget.country);
      if (found.isEmpty) _error = 'Steam does not sell this here.';
      _offer = found.firstOrNull;
    } catch (error) {
      _error = errorText(error);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final offer = _offer;
    if (offer == null) {
      return _error.isEmpty
          ? Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Skeleton(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 16,
                  children: [
                    const Bone(width: 320, height: 30),
                    const Expanded(child: Bone(width: double.infinity)),
                    SizedBox(height: InsideScope.bottomOf(context)),
                  ],
                ),
              ),
            )
          : Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 14,
                children: [
                  SteamHint(_error),
                  CssButton(
                    label: 'Open in browser',
                    kind: CssButtonKind.tonal,
                    onTap: () => unawaited(readerLinks.openBrowser(
                      'https://store.steampowered.com/app/${widget.appid}/',
                    )),
                  ),
                ],
              ),
            );
    }
    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: InsideScope.bottomOf(context)),
      child: StoreHovers(
        ask: (appid) => _store.preview(appid, widget.country),
        child: StoreGameView(
          offer: offer,
          country: widget.country,
          store: _store,
          games: widget.games,
          wishes: true,
          onHome: () => readerLinks.onStore?.call(),
          onOpenGame: widget.onOpenGame,
          onOffer: (next) => unawaited(openInside(context, next.url)),
        ),
      ),
    );
  }
}
