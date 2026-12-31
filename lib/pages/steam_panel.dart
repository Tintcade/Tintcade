import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../platform.dart' show openExternalUrl;
import '../steam.dart' show steamPlayersNow;
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/gift_dialog.dart';
import 'dialogs/reviews_dialog.dart';

/// Steam's categories and reviews of a game, and giving it to a friend. Shows
/// nothing until Steam answered, and loads no review before they are opened.
class SteamPanel extends StatefulWidget {
  const SteamPanel({
    super.key,
    required this.appid,
    required this.title,
    required this.country,
    this.store,
    this.onTag,
    this.openUrl = openExternalUrl,
    this.topGap = 0,
    this.players = steamPlayersNow,
  });

  final int appid;
  final String title;
  final String country;
  final Storefront? store;
  final ValueChanged<StoreTag>? onTag;
  final Future<bool> Function(String url) openUrl;
  final double topGap;

  /// How many play it right now, in words.
  final Future<String> Function(int appid) players;

  @override
  State<SteamPanel> createState() => _SteamPanelState();
}

class _SteamPanelState extends State<SteamPanel> {
  SteamStoreInfo? _info;
  String _players = '';

  Storefront get _store => widget.store ?? storefront;

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(_loadPlayers());
  }

  @override
  void didUpdateWidget(covariant SteamPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.country != widget.country) _load();
  }

  Future<void> _loadPlayers() async {
    final players = await widget.players(widget.appid);
    if (mounted) setState(() => _players = players);
  }

  Future<void> _load() async {
    final country = widget.country;
    SteamStoreInfo? info;
    try {
      info = await _store.steamInfo(widget.appid, country);
    } catch (_) {
      // The page is complete without it.
    }
    if (mounted && country == widget.country) setState(() => _info = info);
  }

  void _show(Widget dialog) => showDialog<void>(
        context: context,
        barrierColor: fade(C.scrim, 0.65),
        builder: (context) => dialog,
      );

  @override
  Widget build(BuildContext context) {
    final info = _info;
    if (info == null) return const SizedBox.shrink();
    final gift = info.giftPackage;
    return CssBox('steam-panel',
      margin: EdgeInsets.only(top: widget.topGap),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SymbolIcon('rate_review',
                  size: 28, color: C.onSurfaceVariant),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CssText(
                      info.rating.isEmpty ? 'Steam reviews' : info.rating,
                      style: gs(16,
                          weight: 600,
                          lineHeight: 22 / 16,
                          color: C.onSurface),
                    ),
                    CssText(
                      [
                        info.reviews == 0
                            ? 'Nobody reviewed it yet'
                            : '${info.positive}% of '
                                '${thousands(info.reviews)} reviews recommend it',
                        if (_players.isNotEmpty) _players,
                      ].join(' · '),
                      style: gs(14,
                          lineHeight: 20 / 14, color: C.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (gift != null) ...[
                CssButton(
                  label: 'Gift',
                  icon: 'redeem',
                  iconSize: 18,
                  kind: CssButtonKind.text,
                  onTap: () => _show(GiftDialog(
                    appid: widget.appid,
                    package: gift,
                    title: widget.title,
                    country: widget.country,
                    openUrl: widget.openUrl,
                  )),
                ),
                const SizedBox(width: 8),
              ],
              CssButton(
                label: 'Reviews',
                kind: CssButtonKind.tonal,
                onTap: () => _show(ReviewsDialog(
                  appid: widget.appid,
                  title: widget.title,
                  country: widget.country,
                  store: _store,
                  openUrl: widget.openUrl,
                )),
              ),
            ],
          ),
          if (info.tags.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tag in info.tags)
                  _Tag(
                    tag.name,
                    onTap: widget.onTag == null
                        ? null
                        : () => widget.onTag!(tag),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

String thousands(int value) => '$value'.replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'),
      (match) => '${match[1]},',
    );

class _Tag extends StatelessWidget {
  const _Tag(this.name, {this.onTap});

  final String name;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        enabled: onTap != null,
        focusRadius: S.full,
        semanticLabel: name,
        builder: (context, state) => CssBox('tag',
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: mix(
              C.onSurface,
              state.pressed ? .12 : state.hovered ? .08 : 0,
              C.surfaceContainerHighest,
            ),
            borderRadius: BorderRadius.circular(S.full),
          ),
          child: CssText(
            name,
            style: gs(13, lineHeight: 18 / 13, color: C.onSurfaceVariant),
          ),
        ),
      );
}
