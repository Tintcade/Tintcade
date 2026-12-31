import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../game_library.dart';
import '../interests.dart';
import '../platform.dart' show errorText;
import '../profile_sidebar/parts.dart' show ProfileIconButton;
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/steam_loader.dart' show steamChange;
import 'dialogs/tag_dialog.dart';
import 'steam_panel.dart' show thousands;
import 'store_hover.dart';
import 'store_offer_card.dart';
import 'wish_button.dart';

/// A list of games and how far it was read. It outlives the page, so that the
/// way back from a game leads to the same place.
class BrowseModel extends ChangeNotifier {
  /// What Steam finds for [query].
  BrowseModel(this.store, StoreQuery query)
      : _query = query,
        load = null,
        arrange = null,
        _name = '',
        words = query.term,
        empty = 'No games match this.';

  /// A list that is there at once.
  BrowseModel.fixed(
    this.store,
    this._name,
    Future<List<FoundGame>> Function(String country) this.load, {
    this.empty = 'There is nothing here.',
    this.words = '',
    this.arrange,
  }) : _query = const StoreQuery();

  final Storefront store;
  final Future<List<FoundGame>> Function(String country)? load;

  /// Keeps the order the user gives the list. Null takes theirs away.
  final Future<void> Function(List<int>? order)? arrange;

  /// Whether games can be moved now: any other order is not the user's.
  bool get arranges =>
      arrange != null && _query.sort == StoreSort.relevance && !_query.specials;

  /// Puts [game] where [place] is, or first.
  Future<void> move(FoundGame game, [FoundGame? place]) async {
    final from = _games.indexOf(game);
    final to = place == null ? 0 : _games.indexOf(place);
    if (from < 0 || to < 0 || from == to) return;
    _games = [..._games]
      ..removeAt(from)
      ..insert(to, game);
    notifyListeners();
    await arrange!([for (final game in _games) ?game.offer.steamAppId]);
  }

  /// Goes back to the order the list came in.
  Future<void> disarrange() async {
    await arrange!(null);
    again();
  }
  final String _name;
  final String empty;

  /// What was searched for.
  final String words;

  StoreQuery _query;
  String _country = '';
  List<FoundGame> _games = const [];
  int _total = 0;
  int _next = 0;
  int _request = 0;
  bool _loading = false;
  bool _done = false;
  bool _gone = false;
  String _error = '';

  // Steam does not know about these.
  bool hideOwned = false;
  bool hideWished = false;

  StoreQuery get query => _query;
  bool get searches => load == null;
  String get title => _name.isEmpty ? _query.title : _name;
  String get country => _country;
  int get total => _total;
  bool get loading => _loading;
  bool get done => _done;
  String get error => _error;

  /// In the chosen order. Steam already sorts what it searches.
  List<FoundGame> get games {
    if (searches) return _games;
    final sort = _query.sort;
    final shown = [
      for (final game in _games)
        if (!_query.specials || (game.offer.price?.onSale ?? false)) game,
    ];
    if (sort == StoreSort.relevance) return shown;
    final never = DateTime(9999);
    int amount(FoundGame game, int none) => game.offer.price?.current ?? none;
    int compare(FoundGame a, FoundGame b) => switch (sort) {
          StoreSort.name =>
            a.offer.title.toLowerCase().compareTo(b.offer.title.toLowerCase()),
          StoreSort.released =>
            (b.releasedAt ?? never).compareTo(a.releasedAt ?? never),
          StoreSort.cheap => amount(a, 1 << 40).compareTo(amount(b, 1 << 40)),
          StoreSort.dear => amount(b, -1).compareTo(amount(a, -1)),
          _ => b.positive.compareTo(a.positive),
        };
    return shown..sort(compare);
  }

  void start(String country) {
    if (country == _country && (_loading || _done || _games.isNotEmpty)) return;
    _country = country;
    again();
  }

  void change(StoreQuery query) {
    _query = query;
    searches ? again() : notifyListeners();
  }

  void changed() => notifyListeners();

  void again() {
    _request++;
    _games = const [];
    _total = _next = 0;
    _done = _loading = false;
    unawaited(more());
  }

  Future<void> more() async {
    if (_loading || _done) return;
    final request = ++_request;
    _loading = true;
    _error = '';
    // It may be asked for while the page is being built.
    scheduleMicrotask(() {
      if (!_gone) notifyListeners();
    });
    try {
      if (load case final load?) {
        final games = await load(_country);
        if (_gone || request != _request) return;
        _games = games;
        _total = games.length;
        _done = true;
      } else {
        final page = await store.browse(_query, _country, start: _next);
        if (_gone || request != _request) return;
        final known = {for (final game in _games) game.offer.id};
        _games = [
          ..._games,
          for (final game in page.games)
            if (known.add(game.offer.id)) game,
        ];
        _total = page.total;
        _next += StoreBrowsing.pageSize;
        _done = _next >= page.total;
      }
    } catch (error) {
      if (_gone || request != _request) return;
      _error = errorText(error);
    }
    _loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}

/// Prices are asked for in whole units, which are worth very different things.
const _priceScale = {
  'JP': 100, 'KR': 1000, 'IN': 50, 'KZ': 500, 'UA': 25, 'CN': 5, 'NO': 10, //
  'SE': 10, 'DK': 5, 'CZ': 25, 'PL': 5, 'MX': 20, 'BR': 5,
};

/// Games as Steam lists them: one per row, with what narrows them beside it.
class StoreBrowse extends StatefulWidget {
  const StoreBrowse({
    super.key,
    required this.model,
    required this.country,
    required this.games,
    required this.onOpen,
  });

  final BrowseModel model;
  final String country;
  final List<Game> games;
  final ValueChanged<StoreOffer> onOpen;

  @override
  State<StoreBrowse> createState() => _StoreBrowseState();
}

class _StoreBrowseState extends State<StoreBrowse> {
  static const _side = 236.0;

  /// Where there is no room beside the list, the filters open over it.
  bool _filters = false;

  BrowseModel get _model => widget.model;
  StoreQuery get _query => _model.query;

  @override
  void initState() {
    super.initState();
    _model.start(widget.country);
  }

  @override
  void didUpdateWidget(covariant StoreBrowse oldWidget) {
    super.didUpdateWidget(oldWidget);
    _model.start(widget.country);
  }

  Future<void> _addTag() async {
    final Map<int, String> names;
    try {
      names = await _model.store.steamTags();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final tag = await showDialog<StoreTag>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => TagDialog(names: names),
    );
    if (tag == null || _query.tags.contains(tag)) return;
    _model.change(_query.copyWith(tags: [..._query.tags, tag]));
  }

  static Set<int> _toggle(Set<int> all, int one) =>
      all.contains(one) ? ({...all}..remove(one)) : {...all, one};

  List<Widget> _narrow() {
    final query = _query;
    final model = _model;
    void mine(VoidCallback change) {
      change();
      model.changed();
    }

    final scale = _priceScale[widget.country] ?? 1;
    return [
      if (model.searches)
        _Filters('Price', [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final most in const [null, 0, 5, 10, 20, 40])
                ChipButton(
                  label: most == null
                      ? 'Any'
                      : most == 0
                          ? 'Free'
                          : 'Under ${thousands(most * scale)}',
                  selected: query.maxPrice == (most == null ? null : most * scale),
                  onTap: () => model.change(query.copyWith(
                    maxPrice: () => most == null ? null : most * scale,
                  )),
                ),
            ],
          ),
          _Check(
            'Special offers',
            query.specials,
            () => model.change(query.copyWith(specials: !query.specials)),
          ),
          _Check(
            'Hide free games',
            query.hideFree,
            () => model.change(query.copyWith(hideFree: !query.hideFree)),
          ),
        ])
      else
        _Filters('Price', [
          _Check(
            'Special offers',
            query.specials,
            () => model.change(query.copyWith(specials: !query.specials)),
          ),
        ]),
      _Filters('Preferences', [
        _Check('Hide games in my library', model.hideOwned,
            () => mine(() => model.hideOwned = !model.hideOwned)),
        if (model.searches)
          _Check('Hide games on my wishlist', model.hideWished,
              () => mine(() => model.hideWished = !model.hideWished)),
      ]),
      if (model.searches) ...[
        _Filters('Categories', [
          if (query.tags.isNotEmpty)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final tag in query.tags)
                  ChipButton(
                    label: '${tag.name}  ×',
                    selected: true,
                    onTap: () => model.change(query.copyWith(tags: [
                      for (final other in query.tags)
                        if (other != tag) other,
                    ])),
                  ),
              ],
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: CssButton(
              label: 'Add',
              icon: 'add',
              iconSize: 18,
              kind: CssButtonKind.text,
              onTap: () => unawaited(_addTag()),
            ),
          ),
        ]),
        _Filters('Players', [
          for (final MapEntry(key: id, value: name)
              in StoreQuery.playerModes.entries)
            _Check(
              name,
              query.players.contains(id),
              () => model.change(
                  query.copyWith(players: _toggle(query.players, id))),
            ),
        ]),
        _Filters('Features', [
          for (final MapEntry(key: id, value: name)
              in StoreQuery.gameFeatures.entries)
            _Check(
              name,
              query.features.contains(id),
              () => model.change(
                  query.copyWith(features: _toggle(query.features, id))),
            ),
        ]),
        _Filters('Runs on', [
          _Check('Linux', query.linux,
              () => model.change(query.copyWith(linux: !query.linux))),
          _Check('Steam Deck, verified', query.deck,
              () => model.change(query.copyWith(deck: !query.deck))),
          _Check('Virtual reality', query.vr,
              () => model.change(query.copyWith(vr: !query.vr))),
        ]),
      ],
    ];
  }

  bool _shown(FoundGame game) {
    final appid = game.offer.steamAppId;
    return !(_model.searches && interests.ignores(appid)) &&
        !(_model.hideOwned && ownedGame(game.offer, widget.games) != null) &&
        !(_model.hideWished &&
            appid != null &&
            (wishlist.contains(appid) ?? false));
  }

  Widget _head(bool narrow) {
    final count = _model.total;
    return Row(
      spacing: 14,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CssText(
                _model.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gs(24, weight: 600, lineHeight: 1.3, color: C.onSurface),
              ),
              CssText(
                count > 0
                    ? '${thousands(count)} ${count == 1 ? 'game' : 'games'}'
                    : _model.loading
                        ? 'Looking for games…'
                        : ' ',
                style: gs(13, lineHeight: 1.4, color: C.onSurfaceVariant),
              ),
            ],
          ),
        ),
        if (narrow)
          ChipButton(
            label: 'Filters',
            selected: _filters,
            onTap: () => setState(() => _filters = !_filters),
          ),
        CssText('Sort by', style: gs(14, color: C.onSurfaceVariant)),
        ChoiceButton(
          width: 176,
          options: [for (final sort in StoreSort.values) sort.title],
          value: _query.sort.title,
          onChange: (title) => _model.change(_query.copyWith(
            sort: StoreSort.values.firstWhere((sort) => sort.title == title),
          )),
        ),
      ],
    );
  }

  void _move(FoundGame game, [FoundGame? place]) => unawaited(
      steamChange(_model.title, () => _model.move(game, place)));

  /// [row] with a handle to drag it and a way to the top.
  Widget _movable(FoundGame game, bool first, Widget row) {
    if (!_model.arranges) return row;
    return DragTarget<FoundGame>(
      onWillAcceptWithDetails: (drag) => drag.data != game,
      onAcceptWithDetails: (drag) => _move(drag.data, game),
      builder: (context, over, _) => CssBox(
        'wish-place',
        checked: over.isNotEmpty,
        decoration: BoxDecoration(
          color: over.isEmpty ? null : C.primaryContainer,
          borderRadius: BorderRadius.circular(S.m),
        ),
        child: Row(
          children: [
            Draggable<FoundGame>(
              data: game,
              axis: Axis.vertical,
              feedback: SizedBox(
                width: 186,
                height: 70,
                child: Opacity(
                  opacity: .85,
                  child: OfferArt(offer: game.offer),
                ),
              ),
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: SizedBox(
                  width: 34,
                  height: double.infinity,
                  child: Center(
                    child: SymbolIcon('drag_indicator',
                        size: 20, color: C.onSurfaceVariant),
                  ),
                ),
              ),
            ),
            Expanded(child: row),
            SizedBox(
              width: 44,
              child: first
                  ? null
                  : CssTip(
                      message: 'To the top',
                      child: ProfileIconButton(
                        icon: 'vertical_align_top',
                        label: 'Move ${game.offer.title} to the top',
                        onTap: () => _move(game),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _list() {
    final rows = _model.games.where(_shown).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_model.arranges && rows.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: CssText(
                    'Drag games into your own order. It stays in Tintcade, as '
                    'Steam only takes one on its own page.',
                    style: gs(13,
                        lineHeight: 19 / 13, color: C.onSurfaceVariant),
                  ),
                ),
                CssButton(
                  label: 'Use Steam’s order',
                  kind: CssButtonKind.text,
                  onTap: () => unawaited(
                      steamChange(_model.title, _model.disarrange)),
                ),
              ],
            ),
          ),
        if (rows.isNotEmpty)
          _Rows(
            count: rows.length,
            onEnd: _model.done || _model.error.isNotEmpty ? null : _model.more,
            builder: (index) => _movable(
              rows[index],
              index == 0,
              _Row(
                key: ValueKey(rows[index].offer.key),
                game: rows[index],
                owned: ownedGame(rows[index].offer, widget.games) != null,
                onTap: () => widget.onOpen(rows[index].offer),
              ),
            ),
          )
        else if (_model.done)
          CssText(_model.empty, style: gs(15, color: C.onSurfaceVariant))
        else if (!_model.loading &&
            _model.error.isEmpty &&
            _model.country.isNotEmpty)
          // All of this page is hidden.
          LoadMore(_model.more),
        if (_model.error.isNotEmpty)
          Row(
            children: [
              Expanded(
                child: CssText(_model.error, style: gs(14, color: C.error)),
              ),
              CssButton(
                label: 'Try again',
                kind: CssButtonKind.text,
                onTap: () => unawaited(_model.more()),
              ),
            ],
          )
        else if (_model.loading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: CssText('Loading games…',
                style: gs(14, color: C.onSurfaceVariant)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => ListenableBuilder(
          listenable: Listenable.merge([_model, interests, wishlist]),
          builder: (context, _) {
            final narrow = box.maxWidth < 820;
            final filters = CssBox(
              'store-filters',
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: C.surfaceContainer,
                borderRadius: BorderRadius.circular(S.l),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 18,
                children: _narrow(),
              ),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _head(narrow),
                const SizedBox(height: 14),
                if (narrow) ...[
                  if (_filters) ...[filters, const SizedBox(height: 14)],
                  _list(),
                ] else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _list()),
                      const SizedBox(width: 20),
                      SizedBox(width: _side, child: filters),
                    ],
                  ),
              ],
            );
          },
        ),
      );
}

/// Asks for more as soon as it is there.
class LoadMore extends StatefulWidget {
  const LoadMore(this.load, {super.key});

  final Future<void> Function() load;

  @override
  State<LoadMore> createState() => _LoadMoreState();
}

class _LoadMoreState extends State<LoadMore> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.load());
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _Filters extends StatelessWidget {
  const _Filters(this.title, this.children);

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: CssText(title,
                style: gs(14, weight: 600, color: C.onSurface)),
          ),
          ...children,
        ],
      );
}

class _Check extends StatelessWidget {
  const _Check(this.label, this.on, this.onTap);

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        focusRadius: S.s,
        semanticLabel: label,
        builder: (context, state) => CssBox(
          'store-filter',
          checked: on,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          decoration: BoxDecoration(
            color: fade(C.onSurface, state.hovered || state.pressed ? .06 : 0),
            borderRadius: BorderRadius.circular(S.s),
          ),
          child: Row(
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: on ? C.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                  border: on
                      ? null
                      : Border.all(color: C.onSurfaceVariant, width: 1.5),
                ),
                child: on
                    ? SymbolIcon('check', size: 15, color: C.onPrimary)
                    : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: CssText(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: gs(13,
                      lineHeight: 1.4,
                      color: on ? C.onSurface : C.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      );
}

/// Rows of one height, of which only those close to the view exist.
class _Rows extends StatefulWidget {
  const _Rows({required this.count, required this.builder, this.onEnd});

  final int count;
  final Widget Function(int index) builder;

  /// The last ones come into view.
  final VoidCallback? onEnd;

  @override
  State<_Rows> createState() => _RowsState();
}

class _RowsState extends State<_Rows> {
  static const _height = 76.0;
  static const _around = 5;

  int _first = 0;
  int _last = 14;
  ScrollPosition? _position;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position == _position) return;
    _position?.removeListener(_look);
    _position = position?..addListener(_look);
  }

  @override
  void didUpdateWidget(covariant _Rows oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void dispose() {
    _position?.removeListener(_look);
    super.dispose();
  }

  void _look() {
    if (!mounted) return;
    final box = context.findRenderObject();
    final view = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    if (view is! RenderBox || !view.hasSize) {
      if (_last < widget.count) setState(() => _last = widget.count);
      return;
    }
    final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
    final first = math.max(0, (-top / _height).floor() - _around);
    final last = ((view.size.height - top) / _height).ceil() + _around;
    if (first != _first || last != _last) {
      setState(() {
        _first = first;
        _last = last;
      });
    }
    if (last + 6 >= widget.count) widget.onEnd?.call();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        height: widget.count * _height,
        child: Stack(
          children: [
            for (var index = _first;
                index < math.min(_last, widget.count);
                index++)
              Positioned(
                key: ValueKey(index),
                top: index * _height,
                left: 0,
                right: 0,
                height: _height - 6,
                child: widget.builder(index),
              ),
          ],
        ),
      );
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.game,
    required this.owned,
    required this.onTap,
  });

  final FoundGame game;
  final bool owned;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final offer = game.offer;
    final wished = switch (offer.steamAppId) {
      final appid? => wishlist.contains(appid) ?? false,
      null => false,
    };
    final marks = [
      if (owned) 'In your library' else if (wished) 'On your wishlist',
      if (game.detail.isNotEmpty) game.detail,
    ];
    return StoreHover(
      offer: offer,
      child: Pressable(
        onTap: onTap,
        focusRadius: S.m,
        semanticLabel: offer.title,
        builder: (context, state) => CssBox(
          'browse-row',
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: state.hovered || state.pressed
                ? C.surfaceContainerHighest
                : C.surfaceContainer,
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: Opacity(
            // Steam dims what one already has as well.
            opacity: owned && !state.hovered ? .6 : 1,
            child: Row(
              children: [
                SizedBox(
                  width: 186,
                  height: 70,
                  child: OfferArt(offer: offer),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CssText.raw(
                        offer.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: gs(15,
                            weight: 600, lineHeight: 1.4, color: C.onSurface),
                      ),
                      if (marks.isNotEmpty || game.linux)
                        CssText(
                          marks.isNotEmpty
                              ? marks.join(' · ')
                              : 'Windows, Linux',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: gs(12,
                              lineHeight: 1.4,
                              color: marks.isNotEmpty
                                  ? C.primary
                                  : C.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 96,
                  child: CssText(
                    game.released,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: gs(13, color: C.onSurfaceVariant),
                  ),
                ),
                SizedBox(
                  width: 30,
                  child: game.rating.isEmpty
                      ? null
                      : CssTip(
                          message: game.reviews == 0
                              ? game.rating
                              : '${game.rating}\n${game.positive}% of '
                                  '${thousands(game.reviews)} reviews',
                          child: SymbolIcon(
                            game.positive >= 40 ? 'thumb_up' : 'thumb_down',
                            size: 18,
                            color: ratingColor(game.positive),
                          ),
                        ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 136,
                  child: Align(
                    alignment: Alignment.centerRight,
                    // Some currencies have long prices.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: PriceBlock(offer: offer),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
