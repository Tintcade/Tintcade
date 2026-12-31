import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../art_cache.dart';
import '../../css.dart';
import '../../notifications.dart';
import '../../steam.dart';
import '../../tokens.dart';
import '../../widgets.dart';
import '../steam_panel.dart' show thousands;
import 'sheet_dialog.dart';
import 'steam_loader.dart';

/// Steam's Points Shop: what the user's points buy.
class PointsDialog extends StatefulWidget {
  const PointsDialog({
    super.key,
    required this.user,
    this.points = steamPoints,
    this.load = steamPointsShop,
    this.buy = buyWithPoints,
  });

  final String user;
  final Future<int> Function(String user) points;
  final Future<PointsPage> Function(int kind, {String term, String after}) load;
  final Future<void> Function(PointsItem item) buy;

  @override
  State<PointsDialog> createState() => _PointsDialogState();
}

class _PointsDialogState extends State<PointsDialog> {
  final _search = TextEditingController();
  Timer? _typing;
  int _kind = pointsKinds.keys.first;
  String _term = '';
  int? _points;
  final _items = <PointsItem>[];
  String _next = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPoints());
  }

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadPoints() async {
    try {
      final points = await widget.points(widget.user);
      if (mounted) setState(() => _points = points);
    } catch (_) {
      // The list says what is wrong.
    }
  }

  Future<bool> _load() async {
    final (kind, term) = (_kind, _term);
    final page = await widget.load(kind, term: term, after: _next);
    if (kind != _kind || term != _term) return true;
    _items.addAll(page.items);
    _next = page.next;
    return true;
  }

  void _show(int kind, String term) => setState(() {
        _kind = kind;
        _term = term;
        _items.clear();
        _next = '';
      });

  Future<void> _more() async {
    if (_busy) return;
    setState(() => _busy = true);
    await steamChange('Points Shop', _load);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _buy(PointsItem item) async {
    if (_busy) return;
    final sure = await showDialog<bool>(
      context: context,
      barrierColor: fade(C.scrim, 0.65),
      builder: (context) => _Sure(item: item, points: _points ?? 0),
    );
    if (sure != true || !mounted) return;
    setState(() => _busy = true);
    final done = await steamChange('Points Shop', () => widget.buy(item));
    if (done) {
      notifications.notify(
        title: item.name,
        body: 'It is yours now.',
        icon: 'redeem',
      );
      await _loadPoints();
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _tile(PointsItem item) => Pressable(
        onTap: () => unawaited(_buy(item)),
        focusRadius: S.m,
        semanticLabel: item.name,
        builder: (context, state) => CssBox(
          'points-item',
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: fade(C.onSurface, state.hovered ? .1 : .04),
            borderRadius: BorderRadius.circular(S.m),
          ),
          child: Column(
            spacing: 4,
            children: [
              Expanded(
                child: SizedBox.expand(
                  child: ArtImage(url: item.image, fit: BoxFit.contain),
                ),
              ),
              CssText.raw(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: gs(12, lineHeight: 1.4, color: C.onSurface),
              ),
              CssText(
                thousands(item.cost),
                style: gs(12, weight: 600, lineHeight: 1.4, color: C.primary),
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => SheetDialog(
        title: 'Points Shop',
        width: 760,
        children: [
          Row(
            children: [
              Expanded(
                child: SearchField(
                  controller: _search,
                  hintText: tr('Search'),
                  onChanged: (text) {
                    _typing?.cancel();
                    _typing = Timer(const Duration(milliseconds: 400),
                        () => _show(_kind, text.trim()));
                  },
                ),
              ),
              const SizedBox(width: 16),
              CssText(
                _points == null ? '' : '${thousands(_points!)} points',
                style: gs(15, weight: 600, color: C.primary),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final MapEntry(key: kind, value: label)
                  in pointsKinds.entries)
                ChipButton(
                  label: label,
                  selected: kind == _kind,
                  onTap: () => _show(kind, _term),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: SteamLoader(
              key: ValueKey((_kind, _term)),
              load: _load,
              builder: (context, _, _) => _items.isEmpty
                  ? const Center(child: SteamHint('Nothing matches this.'))
                  : CustomScrollView(
                      slivers: [
                        SliverGrid.builder(
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 5,
                            childAspectRatio: .92,
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                          ),
                          itemCount: _items.length,
                          itemBuilder: (context, index) => _tile(_items[index]),
                        ),
                        if (_next.isNotEmpty)
                          SliverToBoxAdapter(
                            child: Center(
                              child: CssButton(
                                label: 'Show more',
                                kind: CssButtonKind.text,
                                enabled: !_busy,
                                onTap: () => unawaited(_more()),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
        ],
      );
}

class _Sure extends StatelessWidget {
  const _Sure({required this.item, required this.points});

  final PointsItem item;
  final int points;

  @override
  Widget build(BuildContext context) {
    final enough = points >= item.cost;
    return PopDialog(
      backgroundColor: C.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(S.xl)),
      child: SizedBox(
        width: 380,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              SizedBox(
                height: 150,
                width: double.infinity,
                child: ArtImage(url: item.image, fit: BoxFit.contain),
              ),
              CssText.raw(
                item.name,
                textAlign: TextAlign.center,
                style: gs(20, weight: 600, lineHeight: 1.3, color: C.onSurface),
              ),
              SteamHint(enough
                  ? 'Costs ${thousands(item.cost)} of your '
                      '${thousands(points)} points. Points do not come back.'
                  : 'Costs ${thousands(item.cost)} points. You have '
                      '${thousands(points)}.'),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  CssButton(
                    label: 'Cancel',
                    kind: CssButtonKind.text,
                    onTap: () => Navigator.pop(context, false),
                  ),
                  CssButton(
                    label: 'Get it',
                    enabled: enough,
                    onTap: () => Navigator.pop(context, true),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
