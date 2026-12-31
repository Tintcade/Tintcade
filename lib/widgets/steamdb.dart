import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../pages/reader.dart';
import '../storefront.dart';
import '../tokens.dart';
import 'buttons.dart';
import 'icons.dart';
import 'pressable.dart';

// SteamDB has no API and does not allow programs to read its pages. Its address
// stands for the page Tintcade makes of the same kind of numbers from Steam and
// CheapShark; the site itself is one click away from there.
String steamDbUrl(int appid) => 'https://steamdb.info/app/$appid/';

/// Opens what the game costs and who plays it.
class SteamDbChip extends StatelessWidget {
  const SteamDbChip({super.key, required this.appid});

  final int appid;

  @override
  Widget build(BuildContext context) => CssTip(
        message: 'Prices in all stores, the lowest ever and players now',
        child: Pressable(
          onTap: () => openInside(context, steamDbUrl(appid)),
          semanticLabel: 'Prices and players',
          focusRadius: S.full,
          builder: (context, state) => CssBox('prices-chip',
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: mix(
                C.onSurface,
                state.pressed ? .12 : state.hovered ? .08 : 0,
                C.surfaceContainerHigh,
              ),
              borderRadius: BorderRadius.circular(S.full),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
              SymbolIcon('show_chart', size: 16, color: C.onSurfaceVariant),
              CssText('Prices & players',
                  style: gs(14, weight: 600, color: C.onSurfaceVariant)),
            ]),
          ),
        ),
      );
}

String _month(DateTime day) {
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June', //
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  return '${months[day.month - 1]} ${day.year}';
}

/// What the game cost at its cheapest, and the way to everything before that.
class SteamDbRow extends StatelessWidget {
  const SteamDbRow({
    super.key,
    required this.appid,
    this.lowest,
  });

  final int appid;
  final LowestPrice? lowest;

  @override
  Widget build(BuildContext context) {
    final lowest = this.lowest;
    return CssBox(
      'prices-row',
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Row(children: [
        SymbolIcon('show_chart', size: 28, color: C.onSurfaceVariant),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CssText(
                lowest == null
                    ? 'Prices and players'
                    : 'Lowest price ever: ${lowest.price.label}',
                style: gs(16,
                    weight: 600, lineHeight: 22 / 16, color: C.onSurface),
              ),
              CssText(
                lowest == null
                    ? 'What it costs elsewhere and who plays it'
                    : '${_month(lowest.day)} · US price at any store, '
                        'from CheapShark',
                style: gs(14, lineHeight: 20 / 14, color: C.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(width: 20),
        CssButton(
          label: 'Prices & players',
          icon: 'show_chart',
          iconSize: 18,
          kind: CssButtonKind.tonal,
          onTap: () => openInside(context, steamDbUrl(appid)),
        ),
      ]),
    );
  }
}
