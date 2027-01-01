import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../game_library.dart';
import '../pages/discover.dart';
import '../pages/store_bar.dart' show StoreTop;
import '../pages/store_game_parts.dart' show StoreLink;
import '../steam_wallet.dart';
import '../storefront.dart';
import '../widgets.dart';
import 'couch_mode.dart' show PadHandler;
import 'keyboard.dart';
import 'pad.dart';

class BigStorePage extends StatefulWidget {
  const BigStorePage({
    super.key,
    required this.config,
    required this.onChange,
    required this.games,
    required this.wallet,
    required this.onOpenGame,
    required this.onAdded,
    required this.onHandler,
    this.store,
  });

  final Config config;
  final ValueChanged<Config> onChange;
  final List<Game> games;
  final SteamWalletModel wallet;
  final void Function(int id, String trigger) onOpenGame;
  final VoidCallback onAdded;
  final ValueChanged<PadHandler> onHandler;
  final Storefront? store;

  @override
  State<BigStorePage> createState() => _BigStorePageState();
}

class _BigStorePageState extends State<BigStorePage> {
  final _discover = GlobalKey<DiscoverViewState>();
  final _body = FocusNode(
    debugLabel: 'Couch mode store',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _scroll = ScrollController();
  final _left = <Offset?>[];

  late String _shop = widget.config.stores.contains('Epic') &&
          !widget.config.stores.contains('Steam')
      ? 'Epic'
      : 'Steam';

  FocusNode? _on;
  Offset? _spot;
  Offset? _aim;
  Timer? _seeking;
  int _tries = 0;
  FocusNode? _waiting;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
    _settleSoon();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    _seeking?.cancel();
    _body.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _current => mounted && (ModalRoute.of(context)?.isCurrent ?? true);

  void _onFocus() {
    final now = FocusManager.instance.primaryFocus;
    final before = _on;
    if (before != null &&
        !identical(before, now) &&
        (before.parent == null || !before.canRequestFocus)) {
      _on = null;
      _aim = _spot;
      return _settleSoon();
    }
    if (now == null || !now.ancestors.contains(_body)) return;
    _on = now;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && now.hasPrimaryFocus && now.context != null) {
        _spot = now.rect.center;
      }
    });
  }

  void _moved(bool back) {
    if (back) {
      _aim = _left.isEmpty ? null : _left.removeLast();
    } else {
      _left.add(_spot);
      _aim = null;
    }
    _on = null;
    _settleSoon();
  }

  void _settleSoon() {
    _seeking?.cancel();
    _tries = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => _settle());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  List<FocusNode> get _nodes => [
        for (final node in _body.traversalDescendants)
          if (node.context != null &&
              node is! FocusScopeNode &&
              node.context!.findAncestorWidgetOfExactType<StoreLink>() == null)
            node,
      ];

  void _settle() {
    if (!_current) return;
    final nodes = _nodes.where((node) => !_inBar(node)).toList();
    if (nodes.isEmpty) return _seek();
    final spot = _aim;
    double far(FocusNode node) => spot == null
        ? node.rect.left.round() * 100000 + node.rect.top
        : (node.rect.center - spot).distanceSquared;
    final best = nodes.reduce((a, b) => far(b) < far(a) ? b : a);
    _choose(best);
    if (spot == null &&
        best.rect.left > MediaQuery.sizeOf(context).width / 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _seek());
    }
  }

  bool _inBar(FocusNode node) =>
      node.context!.findAncestorWidgetOfExactType<StoreTop>() != null;

  void _choose(FocusNode node) {
    node.requestFocus();
    for (final policy in const [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      Scrollable.ensureVisible(node.context!, alignmentPolicy: policy);
    }
  }

  void _seek() {
    _waiting = FocusManager.instance.primaryFocus;
    _seeking?.cancel();
    if (_tries++ > 100) return;
    _seeking = Timer(const Duration(milliseconds: 150), () {
      final now = FocusManager.instance.primaryFocus;
      if (now == null || now is FocusScopeNode || identical(_waiting, now)) {
        _settle();
      }
    });
  }

  void _page(int way) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    position.jumpTo((position.pixels + way * position.viewportDimension * .7)
        .clamp(0, position.maxScrollExtent));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_current) return;
        final box = context.findRenderObject()! as RenderBox;
        final view = box.localToGlobal(Offset.zero) & box.size;
        final seen = [
          for (final node in _nodes)
            if (node.rect.top >= view.top && node.rect.bottom <= view.bottom)
              node,
        ];
        if (seen.isEmpty) return;
        seen
            .reduce((a, b) => b.rect.top < a.rect.top ||
                    b.rect.top == a.rect.top && b.rect.left < a.rect.left
                ? b
                : a)
            .requestFocus();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _search() {
    final field = _nodes
        .where((node) =>
            node.context!.findAncestorStateOfType<EditableTextState>() != null)
        .firstOrNull;
    if (field == null) return;
    _scroll.jumpTo(0);
    field.requestFocus();
    typeInto(field.context);
  }

  bool _onPad(PadKey key) {
    switch (key) {
      case PadKey.back:
        return _discover.currentState?.back() ?? false;
      case PadKey.north:
        _search();
      case PadKey.l2 || PadKey.r2:
        _page(key == PadKey.l2 ? -1 : 1);
      default:
        return false;
    }
    return true;
  }

  void _show(String shop) {
    if (shop == _shop) return;
    _left.clear();
    _aim = null;
    setState(() => _shop = shop);
  }

  @override
  Widget build(BuildContext context) {
    widget.onHandler(_onPad);
    return SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(56, 12, 56, 24),
      child: Focus(
        focusNode: _body,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StoreTop(
              child: Row(
                spacing: 10,
                children: [
                  for (final (shop, name) in const [
                    ('Steam', 'Steam'),
                    ('Epic', 'Epic Games'),
                  ])
                    ChipButton(
                      label: name,
                      selected: shop == _shop,
                      onTap: () => _show(shop),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            DiscoverView(
              key: _discover,
              shop: _shop,
              active: true,
              config: widget.config,
              onChange: widget.onChange,
              games: widget.games,
              wallet: widget.wallet,
              onOpenGame: widget.onOpenGame,
              onAdded: widget.onAdded,
              onMove: _moved,
              store: widget.store,
            ),
          ],
        ),
      ),
    );
  }
}
