import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import '../widgets/drop_panel.dart';
import 'store_offer_card.dart';

class StoreTop extends StatelessWidget {
  const StoreTop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// What the page under the bar is.
enum StorePlace { front, category, wishlist, other }

/// The way to all of a store, at the top of all its pages.
class StoreBar extends StatelessWidget {
  const StoreBar({
    super.key,
    required this.steam,
    required this.place,
    required this.region,
    required this.search,
    required this.onBack,
    required this.onHome,
    required this.onRegion,
    required this.onBrowse,
    required this.onPlayed,
    required this.onQueue,
    required this.onAllTags,
    this.onWishes,
    this.cart = 0,
    this.onCart,
    this.extras = const [],
  });

  final bool steam;
  final StorePlace place;
  final (String code, String name) region;
  final Widget search;

  /// Null when there is nothing to go back to.
  final VoidCallback? onBack;
  final VoidCallback onHome;
  final VoidCallback onRegion;
  final ValueChanged<StoreQuery> onBrowse;
  final VoidCallback onPlayed;
  final VoidCallback onQueue;
  final VoidCallback onAllTags;

  /// Null without a Steam account.
  final VoidCallback? onWishes;
  final int cart;
  final VoidCallback? onCart;

  /// More places in the first menu.
  final List<(String label, VoidCallback onTap)> extras;

  static const _sections = [
    ('Free to play', StoreQuery(tags: [(id: 113, name: 'Free to Play')])),
    ('Special offers', StoreQuery(specials: true, chart: StoreChart.sellers)),
    ('Early access', StoreQuery(tags: [(id: 493, name: 'Early Access')])),
    ('Great on Steam Deck', StoreQuery(deck: true)),
    ('Runs on Linux', StoreQuery(linux: true, chart: StoreChart.sellers)),
    ('Controller support', StoreQuery(features: {28})),
    ('Virtual reality', StoreQuery(vr: true)),
  ];

  static const _groups = <(String, List<StoreTag>)>[
    ('Genres', [
      (id: 19, name: 'Action'),
      (id: 21, name: 'Adventure'),
      (id: 122, name: 'RPG'),
      (id: 599, name: 'Simulation'),
      (id: 9, name: 'Strategy'),
      (id: 1774, name: 'Shooter'),
      (id: 1625, name: 'Platformer'),
      (id: 1664, name: 'Puzzle'),
      (id: 699, name: 'Racing'),
      (id: 701, name: 'Sports'),
      (id: 1743, name: 'Fighting'),
      (id: 597, name: 'Casual'),
    ]),
    ('Themes', [
      (id: 1695, name: 'Open World'),
      (id: 1662, name: 'Survival'),
      (id: 1667, name: 'Horror'),
      (id: 3942, name: 'Sci-fi'),
      (id: 1755, name: 'Space'),
      (id: 4115, name: 'Cyberpunk'),
      (id: 5716, name: 'Mystery'),
      (id: 4085, name: 'Anime'),
      (id: 1742, name: 'Story Rich'),
      (id: 3810, name: 'Sandbox'),
      (id: 1716, name: 'Roguelike'),
      (id: 29482, name: 'Souls-like'),
    ]),
    ('Players', [
      (id: 4182, name: 'Singleplayer'),
      (id: 3859, name: 'Multiplayer'),
      (id: 1685, name: 'Co-op'),
      (id: 3843, name: 'Online Co-Op'),
      (id: 3841, name: 'Local Co-Op'),
      (id: 7368, name: 'Local Multiplayer'),
      (id: 1775, name: 'PvP'),
      (id: 128, name: 'Massively Multiplayer'),
    ]),
  ];

  Widget _new(BuildContext context, VoidCallback close) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final chart in StoreChart.values)
            _Entry(chart.title, () {
              close();
              onBrowse(StoreQuery(chart: chart));
            }),
          _Entry('Special offers', () {
            close();
            onBrowse(const StoreQuery(
                specials: true, chart: StoreChart.sellers));
          }),
          _Entry('Most played', () {
            close();
            onPlayed();
          }),
          _Entry('Discovery queue', () {
            close();
            onQueue();
          }),
          for (final (label, onTap) in extras)
            _Entry(label, () {
              close();
              onTap();
            }),
        ],
      );

  Widget _categories(BuildContext context, VoidCallback close) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Expanded(
                child: _Group('Special sections', [
                  for (final (label, query) in _sections)
                    _Entry(label, () {
                      close();
                      onBrowse(query);
                    }),
                ]),
              ),
              for (final (title, tags) in _groups)
                Expanded(
                  child: _Group(title, [
                    for (final tag in tags)
                      _Entry(tag.name, () {
                        close();
                        onBrowse(StoreQuery(tags: [tag]));
                      }),
                  ]),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: CssButton(
              label: 'All categories',
              kind: CssButtonKind.text,
              onTap: () {
                close();
                onAllTags();
              },
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final tight = box.maxWidth < 1040;
          final (code, country) = region;
          return CssBox(
            'store-bar',
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: C.surfaceContainer,
              borderRadius: BorderRadius.circular(S.l),
            ),
            child: Row(
              children: [
                _Item(
                  label: 'Back',
                  icon: 'arrow_back',
                  bare: true,
                  onTap: onBack,
                ),
                _Item(
                  label: steam ? 'Your store' : 'Discover',
                  icon: tight ? '' : steam ? 'storefront' : 'explore',
                  chosen: place == StorePlace.front,
                  onTap: onHome,
                ),
                if (steam) ...[
                  DropPanel(
                    width: 220,
                    panel: _new,
                    builder: (context, show, open) => _Item(
                      label: tight ? 'New' : 'New & noteworthy',
                      more: true,
                      open: open,
                      onTap: show,
                    ),
                  ),
                  DropPanel(
                    width: 760,
                    panel: _categories,
                    builder: (context, show, open) => _Item(
                      label: 'Categories',
                      more: true,
                      open: open,
                      chosen: place == StorePlace.category,
                      onTap: show,
                    ),
                  ),
                ],
                if (onWishes case final onWishes?)
                  _Item(
                    label: 'Wishlist',
                    icon: tight ? '' : 'favorite',
                    chosen: place == StorePlace.wishlist,
                    onTap: onWishes,
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: search,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (cart > 0)
                  _Item(label: 'Cart ($cart)', onTap: onCart),
                CssTip(
                  message: 'Store region: $country',
                  child: _Item(
                    label: tight ? code : country,
                    icon: tight ? '' : 'public',
                    onTap: onRegion,
                  ),
                ),
              ],
            ),
          );
        },
      );
}

class _Item extends StatelessWidget {
  const _Item({
    required this.label,
    required this.onTap,
    this.icon = '',
    this.chosen = false,
    this.more = false,
    this.open = false,
    this.bare = false,
  });

  final String label;
  final String icon;
  final VoidCallback? onTap;
  final bool chosen;

  /// Whether something opens below it, and does now.
  final bool more;
  final bool open;

  /// Only the icon.
  final bool bare;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        enabled: onTap != null,
        focusRadius: S.m,
        semanticLabel: label,
        builder: (context, state) {
          final color = chosen ? C.onSecondaryContainer : C.onSurface;
          return CssBox(
            'store-bar-item',
            checked: chosen,
            height: 40,
            padding: EdgeInsets.symmetric(horizontal: bare ? 9 : 12),
            decoration: BoxDecoration(
              color: chosen
                  ? C.secondaryContainer
                  : fade(
                      C.onSurface,
                      state.pressed ? .12 : state.hovered || open ? .08 : 0,
                    ),
              borderRadius: BorderRadius.circular(S.m),
            ),
            child: Row(
              children: [
                if (icon.isNotEmpty)
                  SymbolIcon(
                    icon,
                    size: bare ? 22 : 19,
                    color: onTap == null
                        ? C.outlineVariant
                        : bare
                            ? color
                            : chosen
                                ? color
                                : C.onSurfaceVariant,
                  ),
                if (icon.isNotEmpty && !bare) const SizedBox(width: 8),
                if (!bare)
                  CssText(label, style: gs(14, weight: 600, color: color)),
                if (more) ...[
                  const SizedBox(width: 4),
                  SymbolIcon(
                    open ? 'keyboard_arrow_up' : 'keyboard_arrow_down',
                    size: 18,
                    color: chosen ? color : C.onSurfaceVariant,
                  ),
                ],
              ],
            ),
          );
        },
      );
}

class _Group extends StatelessWidget {
  const _Group(this.title, this.entries);

  final String title;
  final List<Widget> entries;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
            child: CssText(title,
                style: gs(13, weight: 600, color: C.primary)),
          ),
          ...entries,
        ],
      );
}

class _Entry extends StatelessWidget {
  const _Entry(this.label, this.onTap);

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        focusRadius: S.s,
        semanticLabel: label,
        builder: (context, state) => CssBox(
          'store-menu-item',
          height: 32,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: fade(
              C.onSurface,
              state.pressed ? .14 : state.hovered ? .09 : 0,
            ),
            borderRadius: BorderRadius.circular(S.s),
          ),
          child: CssText(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: gs(14, color: C.onSurface),
          ),
        ),
      );
}

/// A search that names games while it is typed. Enter lists all of them.
class StoreSearch extends StatefulWidget {
  const StoreSearch({
    super.key,
    required this.controller,
    required this.hint,
    required this.find,
    required this.onOpen,
    required this.onAll,
    this.owned,
  });

  final bool Function(StoreOffer offer)? owned;
  final TextEditingController controller;
  final String hint;
  final Future<List<StoreOffer>> Function(String term) find;
  final ValueChanged<StoreOffer> onOpen;
  final ValueChanged<String> onAll;

  @override
  State<StoreSearch> createState() => _StoreSearchState();
}

class _StoreSearchState extends State<StoreSearch> {
  static const _most = 6;

  final _focus = FocusNode();
  Timer? _typing;
  List<StoreOffer> _found = const [];
  int _request = 0;
  int _picked = -1;
  bool _open = false;

  String get _term => widget.controller.text.trim();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    _typing?.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (_focus.hasFocus) {
      if (_term.isNotEmpty && _found.isNotEmpty) setState(() => _open = true);
      return;
    }
    // A click on a suggestion takes the focus first.
    Timer(const Duration(milliseconds: 160), () {
      if (mounted && !_focus.hasFocus) setState(() => _open = false);
    });
  }

  void _typed(String _) {
    _typing?.cancel();
    _request++;
    if (_term.isEmpty) {
      setState(() {
        _open = false;
        _found = const [];
      });
      return;
    }
    _typing = Timer(const Duration(milliseconds: 220), _ask);
  }

  Future<void> _ask() async {
    final request = ++_request;
    List<StoreOffer> found;
    try {
      found = await widget.find(_term);
    } catch (_) {
      // The page that lists all of them says what is wrong.
      found = const [];
    }
    if (!mounted || request != _request) return;
    setState(() {
      _found = found.take(_most).toList();
      _picked = -1;
      _open = true;
    });
  }

  void _leave(VoidCallback then) {
    _typing?.cancel();
    _request++;
    setState(() {
      _open = false;
      _picked = -1;
    });
    _focus.unfocus();
    then();
  }

  void _enter() {
    if (_term.isEmpty) return;
    if (_open && _picked >= 0) {
      final offer = _found[_picked];
      return _leave(() => widget.onOpen(offer));
    }
    final term = _term;
    _leave(() => widget.onAll(term));
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (!_open || event is KeyUpEvent) return KeyEventResult.ignored;
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      _ => 0,
    };
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      setState(() => _open = false);
      return KeyEventResult.handled;
    }
    if (step == 0) return KeyEventResult.ignored;
    setState(() =>
        _picked = (_picked + step).clamp(-1, _found.length - 1));
    return KeyEventResult.handled;
  }

  Widget _row(int index) {
    final offer = _found[index];
    return Pressable(
      onTap: () => _leave(() => widget.onOpen(offer)),
      focusable: false,
      semanticLabel: offer.title,
      builder: (context, state) => CssBox(
        'store-suggestion',
        checked: index == _picked,
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: fade(
            C.onSurface,
            index == _picked || state.hovered ? .1 : 0,
          ),
          borderRadius: BorderRadius.circular(S.m),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(S.xs),
              child: SizedBox(
                width: 92,
                height: 43,
                child: OfferArt(offer: offer),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CssText.raw(
                    offer.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(14,
                        weight: 600, lineHeight: 1.4, color: C.onSurface),
                  ),
                  if (widget.owned?.call(offer) ?? false)
                    CssText(
                      'In your library',
                      style: gs(13, lineHeight: 1.4, color: C.primary),
                    )
                  else
                    PriceTag(offer: offer, size: 13),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => DropPanel(
        width: 400,
        onHover: false,
        open: _open,
        panel: (context, _) => TextFieldTapRegion(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_found.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: CssText('Nothing has that name.',
                      style: gs(14, color: C.onSurfaceVariant)),
                ),
              for (var index = 0; index < _found.length; index++) _row(index),
              const SizedBox(height: 4),
              _Entry('See all results for “$_term”', () {
                final term = _term;
                _leave(() => widget.onAll(term));
              }),
            ],
          ),
        ),
        builder: (context, _, _) => Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _key,
          child: SearchField(
            controller: widget.controller,
            focusNode: _focus,
            hintText: tr(widget.hint),
            onChanged: _typed,
            onSubmitted: _enter,
          ),
        ),
      );
}
