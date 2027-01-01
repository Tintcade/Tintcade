import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../css.dart';
import '../pages/dialogs/sheet_dialog.dart';
import '../pages/steam_panel.dart' show thousands;
import '../platform.dart' show errorText;
import '../steam.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'layout_view.dart';

enum _Shelf {
  official('Recommended'),
  templates('Templates'),
  community('Community');

  const _Shelf(this.label);

  final String label;
}

/// Picks what a controller does in a game, and changes single buttons.
class ControllerDialog extends StatefulWidget {
  const ControllerDialog({
    super.key,
    required this.appid,
    required this.title,
    this.open = ControllerLayouts.open,
  });

  final int appid;
  final String title;
  final Future<ControllerLayouts?> Function() open;

  @override
  State<ControllerDialog> createState() => _ControllerDialogState();
}

class _ControllerDialogState extends State<ControllerDialog> {
  final _search = TextEditingController();
  Timer? _typing;
  ControllerLayouts? _layouts;
  List<String> _types = const [];
  String _type = '';
  LayoutChoice _current = automaticLayout;
  LayoutOffer? _inUse;
  LayoutOffer? _own;
  _Shelf _shelf = _Shelf.official;
  List<LayoutOffer>? _offers;
  int _total = 0;
  int _page = 1;
  int _asked = 0;
  bool _busy = false;
  String _error = '';

  /// The one being looked at, and how it is with the changes made to it.
  LayoutOffer? _shown;
  ControllerLayout? _layout;
  bool _changed = false;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      final layouts = await widget.open();
      final types = await layouts?.controllers() ?? const [];
      if (!mounted) return;
      if (layouts == null || types.isEmpty) {
        setState(() {
          _error = 'Log in to Steam first.';
          _offers = const [];
        });
        return;
      }
      _layouts = layouts;
      _types = types;
      await _pickController(types.first);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = errorText(error);
        _offers ??= const [];
      });
    }
  }

  Future<void> _pickController(String type) async {
    setState(() => _type = type);
    await _readCurrent();
    if (!mounted || _type != type) return;
    await _load();
    // Most games have none.
    if (mounted &&
        _type == type &&
        _shelf == _Shelf.official &&
        (_offers?.isEmpty ?? false)) {
      _shelf = _Shelf.templates;
      await _load();
    }
  }

  Future<void> _readCurrent() async {
    final layouts = _layouts!;
    final type = _type;
    final current = await layouts.current(widget.appid, type);
    final own = await layouts.own(widget.appid, type);
    LayoutOffer? inUse;
    try {
      inUse = await layouts.find(widget.appid, type, current);
    } catch (_) {
      // Its name is only known online.
    }
    if (!mounted || type != _type) return;
    setState(() {
      _current = current;
      _own = own;
      _inUse = inUse;
    });
  }

  Future<void> _load({bool more = false}) async {
    final layouts = _layouts!;
    final asked = ++_asked;
    if (!more) _page = 1;
    setState(() {
      _error = '';
      if (!more) _offers = null;
    });
    try {
      final page = more ? _page + 1 : 1;
      final found = switch (_shelf) {
        _Shelf.official => await layouts.official(widget.appid, _type),
        _Shelf.templates => await layouts.templates(_type),
        _Shelf.community => null,
      };
      final community = found != null
          ? null
          : await layouts.community(
              widget.appid,
              _type,
              search: _search.text.trim(),
              page: page,
            );
      if (!mounted || asked != _asked) return;
      setState(() {
        _page = page;
        _total = community?.total ?? 0;
        _offers = found ?? [if (more) ...?_offers, ...community!.offers];
      });
    } catch (error) {
      if (!mounted || asked != _asked) return;
      setState(() {
        _error = errorText(error);
        _offers ??= const [];
      });
    }
  }

  Future<void> _show(LayoutOffer offer) async {
    setState(() {
      _shown = offer;
      _layout = null;
      _changed = false;
      _reading = true;
      _error = '';
    });
    ControllerLayout? layout;
    var error = '';
    try {
      layout = await _layouts!.read(widget.appid, _type, offer);
    } catch (problem) {
      error = errorText(problem);
    }
    if (!mounted || _shown != offer) return;
    setState(() {
      _layout = layout;
      _reading = false;
      _error = error;
    });
  }

  void _back() => setState(() {
        _shown = null;
        _layout = null;
        _error = '';
      });

  Future<void> _apply(Future<void> Function() change) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await change();
      await _readCurrent();
      if (mounted) _back();
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _use(LayoutChoice choice) =>
      _apply(() => _layouts!.use(widget.appid, _type, choice));

  Future<void> _edit(LayoutButton button) async {
    final binding = await showDialog<String>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (_) => BindingDialog(button: button.name),
    );
    final layout = _layout;
    if (binding == null || layout == null || !mounted) return;
    setState(() {
      _layout = layout.withBinding(button, binding);
      _changed = true;
    });
  }

  Widget _note(String text, {Color? color}) => CssText(
        text,
        style: gs(14, lineHeight: 20 / 14, color: color ?? C.onSurfaceVariant),
      );

  Widget _row(LayoutOffer offer, {String? above}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: SettingRow(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          focusable: true,
          onTap: () => unawaited(_show(offer)),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (above != null)
                      CssText(above, style: gs(12, color: C.primary)),
                    CssText.raw(
                      offer.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: gs(15, weight: 600, lineHeight: 20 / 15),
                    ),
                    if (offer.text.isNotEmpty)
                      CssText.raw(
                        offer.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: gs(13,
                            lineHeight: 18 / 13, color: C.onSurfaceVariant),
                      ),
                    if (offer.users > 0)
                      CssText(
                        '${thousands(offer.users)} players',
                        style: gs(12, color: C.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (offer.choice == _current)
                SymbolIcon('check', size: 22, color: C.primary)
              else
                CssButton(
                  label: 'Use',
                  kind: CssButtonKind.tonal,
                  enabled: !_busy,
                  onTap: () => unawaited(_use(offer.choice)),
                ),
            ],
          ),
        ),
      );

  List<Widget> _list() {
    final offers = _offers;
    final own = _own;
    final more = _shelf == _Shelf.community &&
        offers != null &&
        offers.isNotEmpty &&
        _page * ControllerLayouts.pageSize < _total;
    return [
      if (_types.length > 1)
        Choice(
          label: 'Controller',
          options: [for (final type in _types) steamControllers[type]!],
          value: steamControllers[_type]!,
          onChange: (name) => unawaited(_pickController(
            _types.firstWhere((type) => steamControllers[type] == name),
          )),
        ),
      const SizedBox(height: 10),
      if (_inUse case final offer?)
        _row(offer, above: 'In use')
      else if (_type.isNotEmpty)
        _note(
          _current == automaticLayout
              ? 'Steam picks the layout for this game.'
              : 'You picked a layout that cannot be shown now.',
        ),
      if (own != null && own.choice != _current) _row(own),
      const SizedBox(height: 6),
      Wrap(
        spacing: 8,
        children: [
          for (final shelf in _Shelf.values)
            ChipButton(
              label: shelf.label,
              selected: _shelf == shelf,
              enabled: _layouts != null,
              onTap: () {
                _shelf = shelf;
                unawaited(_load());
              },
            ),
        ],
      ),
      const SizedBox(height: 10),
      if (_shelf == _Shelf.community) ...[
        SearchField(
          controller: _search,
          hintText: tr('Search layouts'),
          onChanged: (_) {
            _typing?.cancel();
            _typing = Timer(
              const Duration(milliseconds: 500),
              () => unawaited(_load()),
            );
          },
        ),
        const SizedBox(height: 10),
      ],
      Expanded(
        child: offers == null || offers.isEmpty
            ? Center(
                child: _note(offers == null
                    ? 'Loading…'
                    : _error.isEmpty
                        ? 'Nothing here for this controller.'
                        : ''),
              )
            : ListView.builder(
                itemCount: offers.length + (more ? 1 : 0),
                itemBuilder: (context, index) => index < offers.length
                    ? _row(offers[index])
                    : Center(
                        child: CssButton(
                          label: 'Show more',
                          kind: CssButtonKind.text,
                          onTap: () => unawaited(_load(more: true)),
                        ),
                      ),
              ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final layout = _layout;
    return SheetDialog(
      title: shown?.title ?? 'Controller · ${widget.title}',
      width: 720,
      actions: [
        if (shown == null) ...[
          if (_current != automaticLayout)
            CssButton(
              label: 'Let Steam choose',
              kind: CssButtonKind.text,
              enabled: !_busy,
              onTap: () => unawaited(_use(automaticLayout)),
            ),
          CssButton(
            label: 'Open in Steam',
            kind: CssButtonKind.text,
            onTap: () => unawaited(_openSteam()),
          ),
        ] else ...[
          CssButton(label: 'Back', kind: CssButtonKind.text, onTap: _back),
          if (_changed)
            CssButton(
              label: 'Save as my own',
              enabled: !_busy,
              onTap: () => unawaited(_apply(
                () => _layouts!.save(widget.appid, _type, layout!),
              )),
            )
          else if (shown.choice != _current)
            CssButton(
              label: 'Use',
              enabled: !_busy,
              onTap: () => unawaited(_use(shown.choice)),
            ),
        ],
      ],
      children: [
        if (shown == null)
          ..._list()
        else
          Expanded(
            child: layout == null
                ? Center(
                    child: _note(_reading
                        ? 'Loading…'
                        : _error.isEmpty
                            ? 'Only Steam can show what this one does. '
                                'You can still use it.'
                            : ''),
                  )
                : LayoutView(
                    layout: layout,
                    about: shown.text,
                    onEdit: (button) => unawaited(_edit(button)),
                  ),
          ),
        const SizedBox(height: 8),
        if (_error.isNotEmpty)
          _note(_error, color: C.error)
        else
          _note(
            _busy
                ? 'Changing the layout…'
                : 'An open Steam restarts when you change this. Layouts need '
                    'Steam Input to be on for your controller.',
          ),
      ],
    );
  }

  Future<void> _openSteam() async {
    try {
      await openSteamLayouts(widget.appid);
    } catch (error) {
      if (mounted) setState(() => _error = errorText(error));
    }
  }
}
