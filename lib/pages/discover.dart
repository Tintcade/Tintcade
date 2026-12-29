import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../game_library.dart';
import '../platform.dart' show errorText;
import '../steam_wallet.dart';
import '../storefront.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'dialogs/picker_dialog.dart';
import 'store_game.dart';
import 'store_offer_card.dart';

class DiscoverView extends StatefulWidget {
  const DiscoverView({
    super.key,
    required this.active,
    required this.config,
    required this.onChange,
    required this.games,
    required this.wallet,
    required this.onOpenGame,
    this.store,
  });

  /// Nothing is requested before the page is first shown.
  final bool active;
  final Config config;
  final ValueChanged<Config> onChange;
  final List<Game> games;
  final SteamWalletModel wallet;
  final void Function(int id, String trigger) onOpenGame;
  final Storefront? store;

  @override
  State<DiscoverView> createState() => _DiscoverViewState();
}

class _DiscoverViewState extends State<DiscoverView> {
  final _search = TextEditingController();
  Timer? _typing;
  bool _started = false;

  StoreResults<StoreSection>? _sections;
  StoreResults<StoreOffer>? _found;
  int _sectionsRequest = 0;
  int _searchRequest = 0;

  /// The region the shown prices were requested for.
  String _loadedCountry = '';

  StoreOffer? _open;
  double _listOffset = 0;

  Storefront get _store => widget.store ?? storefront;
  String get _automaticCountry => resolveStoreCountry(
        wallet: widget.wallet.value.wallet?.country,
        balance: widget.wallet.value.wallet?.balance,
        system: PlatformDispatcher.instance.locale.countryCode,
      );
  String get _country => widget.config.storeCountry.isEmpty
      ? _automaticCountry
      : widget.config.storeCountry;
  String get _term => _search.text.trim();

  @override
  void initState() {
    super.initState();
    widget.wallet.addListener(_onWallet);
    _start();
  }

  @override
  void didUpdateWidget(covariant DiscoverView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wallet != widget.wallet) {
      oldWidget.wallet.removeListener(_onWallet);
      widget.wallet.addListener(_onWallet);
    }
    if (!_started) {
      _start();
      return;
    }
    if (_loadedCountry != _country) _reload();
  }

  @override
  void dispose() {
    widget.wallet.removeListener(_onWallet);
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _start() {
    if (!widget.active) return;
    _started = true;
    _reload();
  }

  void _onWallet() {
    if (_started && _loadedCountry != _country) setState(_reload);
  }

  void _reload() {
    _loadedCountry = _country;
    unawaited(_loadSections());
    if (_term.isNotEmpty) unawaited(_runSearch());
  }

  Future<void> _loadSections() async {
    final request = ++_sectionsRequest;
    _sections = null;
    final result = await _store.discover(_country);
    if (!mounted || request != _sectionsRequest) return;
    setState(() => _sections = result);
  }

  void _typed(String _) {
    _typing?.cancel();
    if (_term.isEmpty) {
      _searchRequest++;
      setState(() => _found = null);
      return;
    }
    _typing = Timer(const Duration(milliseconds: 350), _runSearch);
  }

  Future<void> _runSearch() async {
    final request = ++_searchRequest;
    setState(() => _found = null);
    final result = await _store.search(_term, _country);
    if (!mounted || request != _searchRequest) return;
    setState(() => _found = result);
  }

  void _scrollTo(double offset) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final position = Scrollable.maybeOf(context)?.position;
      if (position == null) return;
      position.jumpTo(offset.clamp(0, position.maxScrollExtent));
    });
  }

  void _openOffer(StoreOffer offer) {
    _listOffset = Scrollable.maybeOf(context)?.position.pixels ?? 0;
    setState(() => _open = offer);
    _scrollTo(0);
  }

  void _closeOffer() {
    setState(() => _open = null);
    _scrollTo(_listOffset);
  }

  Future<void> _pickCountry() async {
    final chosen = widget.config.storeCountry;
    final automatic = _automaticCountry;
    final choice = await showDialog<String>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => PickerDialog(
        title: 'Store region',
        description: 'Prices and currency follow the region. '
            'You can only buy in the region of your store account.',
        children: [
          PickerOption(
            label: 'Automatic (${storeCountries[automatic] ?? automatic})',
            leading: const SymbolIcon('public', size: 22),
            selected: chosen.isEmpty,
            onTap: () => Navigator.pop(context, ''),
          ),
          for (final MapEntry(key: code, value: name)
              in storeCountries.entries)
            PickerOption(
              label: name,
              leading: Text(
                code,
                style: gs(14, weight: 600, color: C.onSurfaceVariant),
              ),
              selected: chosen == code,
              onTap: () => Navigator.pop(context, code),
            ),
        ],
      ),
    );
    if (choice == null || !mounted || choice == widget.config.storeCountry) {
      return;
    }
    widget.onChange(widget.config.copyWith(storeCountry: choice));
  }

  @override
  Widget build(BuildContext context) {
    final open = _open;
    if (open != null) {
      return StoreGameView(
        key: ValueKey('${open.key}:$_country'),
        offer: open,
        country: _country,
        store: _store,
        games: widget.games,
        onBack: _closeOffer,
        onOpenGame: widget.onOpenGame,
      );
    }
    final searching = _term.isNotEmpty;
    final errors = searching ? _found?.errors : _sections?.errors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: SearchField(
                controller: _search,
                hintText: 'Search Steam and Epic Games',
                onChanged: _typed,
              ),
            ),
            const SizedBox(width: 12),
            CssButton(
              label: storeCountries[_country] ?? _country,
              icon: 'public',
              iconSize: 20,
              kind: CssButtonKind.tonal,
              horizontalPadding: 16,
              onTap: _pickCountry,
            ),
          ],
        ),
        const SizedBox(height: 24),
        if (errors != null && errors.isNotEmpty) ...[
          _errors(errors, searching ? _runSearch : _retrySections),
          const SizedBox(height: 24),
        ],
        if (searching) ..._results() else ..._discover(),
      ],
    );
  }

  Future<void> _retrySections() async {
    setState(() {});
    await _loadSections();
  }

  List<Widget> _discover() {
    final sections = _sections;
    if (sections == null) return [_note('Loading the stores…')];
    return [
      for (final section in sections.items)
        if (section.offers.isNotEmpty) ...[
          Row(
            children: [
              StoreIcon(section.store, size: 22),
              const SizedBox(width: 10),
              Text(
                section.title,
                style: gs(22, weight: 500, lineHeight: 1.3, color: C.onSurface),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _grid(section.offers.take(8).toList()),
          const SizedBox(height: 32),
        ],
    ];
  }

  List<Widget> _results() {
    final found = _found;
    if (found == null) return [_note('Searching…')];
    if (found.items.isEmpty) {
      return [if (found.errors.isEmpty) _note('No games match “$_term”.')];
    }
    return [_grid(found.items)];
  }

  Widget _grid(List<StoreOffer> offers) {
    const spacing = 16.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / 270).floor().clamp(2, 6);
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: 20,
          children: [
            for (final (index, offer) in offers.indexed)
              SizedBox(
                key: ValueKey(offer.key),
                // Rounding must never push the last card to the next row.
                width: width.floorToDouble(),
                child: RiseIn(
                  order: index.clamp(0, 11),
                  child: StoreOfferCard(
                    offer: offer,
                    owned: ownedGame(offer, widget.games) != null,
                    onTap: () => _openOffer(offer),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _errors(Map<String, String> errors, VoidCallback retry) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
      decoration: BoxDecoration(
        color: C.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(S.l),
      ),
      child: Row(
        children: [
          const SymbolIcon('error', color: C.error),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              errors.values.map(errorText).join('\n'),
              style: gs(14, lineHeight: 20 / 14, color: C.onSurface),
            ),
          ),
          CssButton(
            label: 'Try again',
            kind: CssButtonKind.text,
            onTap: retry,
          ),
        ],
      ),
    );
  }

  Widget _note(String text) => Text(
        text,
        style: gs(15, lineHeight: 22 / 15, color: C.onSurfaceVariant),
      );
}
