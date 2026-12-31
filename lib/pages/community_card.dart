import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'reader.dart';

/// What players make and talk about around a game. It opens over the page.
class CommunityCard extends StatelessWidget {
  const CommunityCard({super.key, required this.appid});

  final int appid;

  @override
  Widget build(BuildContext context) => CssBox(
        'community-card',
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.l),
        ),
        child: Row(
          children: [
            Expanded(
              child: CssText('Community',
                  style: gs(16, weight: 600, lineHeight: 22 / 16)),
            ),
            for (final (icon, label, part) in const [
              ('menu_book', 'Guides', 'guides'),
              ('forum', 'Discussions', 'discussions'),
              ('image', 'Art and screenshots', 'images'),
            ])
              CssButton(
                label: label,
                icon: icon,
                iconSize: 18,
                kind: CssButtonKind.text,
                onTap: () => unawaited(openInside(
                  context,
                  'https://steamcommunity.com/app/$appid/$part/',
                )),
              ),
          ],
        ),
      );
}

/// The market price under an item that can be sold.
class MarketPriceText extends StatefulWidget {
  const MarketPriceText({super.key, required this.url, this.prices});

  final String url;
  final MarketPrices? prices;

  @override
  State<MarketPriceText> createState() => _MarketPriceTextState();
}

class _MarketPriceTextState extends State<MarketPriceText> {
  String _price = '';
  void Function()? _stop;

  @override
  void initState() {
    super.initState();
    final asked = (widget.prices ?? marketPrices)
        .ask(widget.url, readerLinks.country);
    _stop = asked.stop;
    unawaited(asked.price.then((price) {
      if (!mounted || price == null) return;
      setState(() => _price =
          price.lowest.isEmpty ? price.median : price.lowest);
    }));
  }

  @override
  void dispose() {
    _stop?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _price.isEmpty
      ? const SizedBox(height: 18)
      : CssText(
          _price,
          style: gs(13, weight: 600, lineHeight: 18 / 13, color: C.primary),
        );
}
