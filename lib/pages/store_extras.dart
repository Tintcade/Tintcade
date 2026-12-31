import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../art_cache.dart';
import '../css.dart';
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import '../widgets/near_view.dart';
import 'reader.dart' show openInside;
import 'steam_panel.dart' show thousands;
import 'store_offer_card.dart';

/// What a game needs, what curators say about it and what is like it. Each
/// part is asked for when the page is scrolled close to it.
class GameExtras extends StatelessWidget {
  const GameExtras({
    super.key,
    required this.appid,
    required this.country,
    this.store,
    this.onOpen,
    this.owned,
  });

  final int appid;
  final String country;
  final Storefront? store;

  /// Null opens the store page over this one.
  final ValueChanged<StoreOffer>? onOpen;
  final bool Function(StoreOffer offer)? owned;

  @override
  Widget build(BuildContext context) {
    final store = this.store ?? storefront;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!css.hidden('requirements'))
          LoadsNear(
            load: () => store.requirements(appid),
            builder: (context, needs) => RequirementsCard(needs),
          ),
        if (!css.hidden('curators'))
          LoadsNear(
            load: () async => [
              for (final curator in await store.curators(appid: appid))
                if (curator.picks.any((pick) => pick.appid == appid)) curator,
            ],
            builder: (context, curators) => CuratorsCard(curators, appid),
          ),
        if (!css.hidden('similar-games'))
          LoadsNear(
            load: () => store.similar(appid, country),
            builder: (context, offers) => SimilarGames(
              offers,
              onOpen: onOpen ??
                  (offer) => unawaited(openInside(context, offer.url)),
              owned: owned,
            ),
          ),
      ],
    );
  }
}

/// Asks for a list once it is close to what can be seen, and shows nothing for
/// an empty one. The page is complete without it.
class LoadsNear<T> extends StatefulWidget {
  const LoadsNear({super.key, required this.load, required this.builder});

  final Future<List<T>> Function() load;
  final Widget Function(BuildContext context, List<T> items) builder;

  @override
  State<LoadsNear<T>> createState() => _LoadsNearState<T>();
}

class _LoadsNearState<T> extends State<LoadsNear<T>> {
  static const _near = 300.0;

  List<T> _items = const [];
  bool _asked = false;
  Timer? _first;
  ScrollPosition? _position;

  @override
  void initState() {
    super.initState();
    // Not while the page is still sliding in.
    _first = Timer(const Duration(milliseconds: 350), _look);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position == _position) return;
    _position?.removeListener(_look);
    _position = position;
    if (!_asked) position?.addListener(_look);
  }

  @override
  void dispose() {
    _first?.cancel();
    _position?.removeListener(_look);
    super.dispose();
  }

  void _look() {
    if (!mounted || _asked || _first?.isActive == true) return;
    final distance = distanceFromView(context);
    if (distance == null || distance >= _near) return;
    _asked = true;
    _position?.removeListener(_look);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final items = await widget.load();
      if (mounted) setState(() => _items = items);
    } catch (_) {
      // Nothing is missing without it.
    }
  }

  @override
  Widget build(BuildContext context) => _items.isEmpty
      ? const SizedBox(width: 1)
      : RiseIn(child: widget.builder(context, _items));
}

/// A part of a store page.
class StoreCard extends StatelessWidget {
  const StoreCard(this.name, {super.key, required this.title, required this.child, this.end});

  final String name;
  final String title;
  final Widget child;
  final Widget? end;

  @override
  Widget build(BuildContext context) => CssBox(
        name,
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: C.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(S.l),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: CssText(title,
                      style: gs(18, weight: 500, lineHeight: 24 / 18)),
                ),
                ?end,
              ],
            ),
            const SizedBox(height: 14),
            child,
          ],
        ),
      );
}

class RequirementsCard extends StatefulWidget {
  const RequirementsCard(this.needs, {super.key});

  final List<Requirements> needs;

  @override
  State<RequirementsCard> createState() => _RequirementsCardState();
}

class _RequirementsCardState extends State<RequirementsCard> {
  int _system = 0;

  Widget _column(String title, List<(String, String)> lines) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          CssText(title, style: gs(15, weight: 600, color: C.onSurface)),
          for (final (name, value) in lines)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (name.isNotEmpty)
                  CssText(name,
                      style: gs(13,
                          lineHeight: 18 / 13, color: C.onSurfaceVariant)),
                CssText(value,
                    style: gs(14, lineHeight: 20 / 14, color: C.onSurface)),
              ],
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final needs = widget.needs[_system.clamp(0, widget.needs.length - 1)];
    return StoreCard(
      'requirements',
      title: 'System requirements',
      end: widget.needs.length < 2
          ? CssText(needs.system, style: gs(14, color: C.onSurfaceVariant))
          : Row(
              spacing: 8,
              children: [
                for (final (index, other) in widget.needs.indexed)
                  ChipButton(
                    label: other.system,
                    selected: other == needs,
                    onTap: () => setState(() => _system = index),
                  ),
              ],
            ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 28,
        children: [
          if (needs.minimum.isNotEmpty)
            Expanded(child: _column('Minimum', needs.minimum)),
          if (needs.recommended.isNotEmpty)
            Expanded(child: _column('Recommended', needs.recommended)),
        ],
      ),
    );
  }
}

class CuratorsCard extends StatelessWidget {
  const CuratorsCard(this.curators, this.appid, {super.key});

  final List<SteamCurator> curators;
  final int appid;

  @override
  Widget build(BuildContext context) => StoreCard(
        'curators',
        title: 'What curators say',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            for (final curator in curators.take(4))
              if (curator.picks.where((pick) => pick.appid == appid).firstOrNull
                  case final pick?)
                CuratorRow(curator: curator, pick: pick),
          ],
        ),
      );
}

/// Someone who recommends games, and what they wrote about one.
class CuratorRow extends StatelessWidget {
  const CuratorRow({super.key, required this.curator, required this.pick});

  final SteamCurator curator;
  final CuratorPick pick;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (pick.verdict) {
      CuratorVerdict.recommended => ('Recommended', C.primary),
      CuratorVerdict.notRecommended => ('Not recommended', C.error),
      CuratorVerdict.informational => ('Informational', C.onSurfaceVariant),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(S.s),
          child: SizedBox.square(
            dimension: 44,
            child: ArtImage(url: curator.avatar),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  CssText.raw(curator.name,
                      style: gs(15, weight: 600, color: C.onSurface)),
                  CssText(label, style: gs(13, weight: 500, color: color)),
                  CssText('${thousands(curator.followers)} followers',
                      style: gs(13, color: C.onSurfaceVariant)),
                ],
              ),
              if (pick.text.isNotEmpty)
                CssText.raw(
                  pick.text,
                  style:
                      gs(14, lineHeight: 1.5, color: C.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class SimilarGames extends StatelessWidget {
  const SimilarGames(this.offers, {super.key, required this.onOpen, this.owned});

  final List<StoreOffer> offers;
  final ValueChanged<StoreOffer> onOpen;
  final bool Function(StoreOffer offer)? owned;

  static const _gap = 12.0;

  @override
  Widget build(BuildContext context) => StoreCard(
        'similar-games',
        title: 'More like this',
        child: LayoutBuilder(
          builder: (context, box) {
            final across =
                ((box.maxWidth + _gap) / (200 + _gap)).floor().clamp(2, 6);
            final width =
                ((box.maxWidth - _gap * (across - 1)) / across).floorToDouble();
            return Wrap(
              spacing: _gap,
              runSpacing: _gap,
              children: [
                // Only whole rows.
                for (final offer in offers.take(
                  offers.length < across
                      ? offers.length
                      : offers.length ~/ across * across,
                ))
                  SizedBox(
                    width: width,
                    child: StoreOfferCard(
                      offer: offer,
                      owned: owned?.call(offer) ?? false,
                      onTap: () => onOpen(offer),
                    ),
                  ),
              ],
            );
          },
        ),
      );
}
